// Bridges a Desktop renderer Remote Desktop viewer MessagePort directly to a remote host's
// binary Data Lane (`rd/control` + `rd/video`) with zero base64, zero main-process hop, and
// strict fail-closed semantics (never falls back to official relays).

import { randomUUID } from 'node:crypto'
import { REMOTE_DESKTOP_PLUGIN_ID } from '@shared/native-plugins'
import type { PortChannel } from '@shared/port-channel'
import { PortRequestError } from '@shared/port-rpc'
import {
  encodeRemoteDesktopControlMessage,
  REMOTE_DESKTOP_CONTROL_CHANNEL,
  REMOTE_DESKTOP_VIDEO_CHANNEL,
  RemoteDesktopControlDecoder,
  type RemoteDesktopBinaryViewerOpenParams,
  type RemoteDesktopHostToViewerControl,
  type RemoteDesktopRouteKind,
  type RemoteDesktopViewerError,
  type RemoteDesktopViewerInbound,
  type RemoteDesktopViewerOutbound,
  type RemoteDesktopViewerToHostControl,
} from '@shared/remote-desktop'
import type { MuxStream } from '@shared/remote/stream-mux'
import type { LogFn } from '../agent-host/storage'
import type { HostClient, HostRouteInfo } from './client'
import type { DataLaneRouteKind } from './data-lane'
import { createVideoStreamDecoder } from './rd-video'

const MAX_CONTROL_FRAMES = 128
const CONTROL_WINDOW_BYTES = 262_144
const CONTROL_TIMEOUT_MS = 5_000

interface PendingControl {
  data: Uint8Array
  move: boolean
  expires: number
}

function toViewerRouteKind(route: DataLaneRouteKind): RemoteDesktopRouteKind {
  if (route === 'official-relay' || route === 'main-relay') return 'relay'
  return route
}

function rpcFallbackRoute(info: HostRouteInfo): RemoteDesktopRouteKind | null {
  if (!info.online || info.supportsDataLane || info.onOfficialRelay) return null
  return info.routeKind === 'main-relay' || info.routeKind === 'official-relay'
    ? null
    : info.routeKind
}

function viewerErrorOf(error: unknown): RemoteDesktopViewerError {
  if (error instanceof PortRequestError) {
    const data =
      error.data && typeof error.data === 'object' && !Array.isArray(error.data)
        ? (error.data as Record<string, unknown>)
        : null
    return {
      code: error.code,
      message: error.message,
      ...(data?.officialRelayRestricted === true ? { officialRelayRestricted: true } : {}),
      ...(typeof data?.p2pReason === 'string' ? { p2pReason: data.p2pReason } : {}),
      ...(typeof data?.retryAfterMs === 'number' && data.retryAfterMs > 0
        ? { retryAfterMs: data.retryAfterMs }
        : {}),
    }
  }
  return {
    code: 'unavailable',
    message: error instanceof Error && error.message ? error.message : 'Remote Desktop failed',
  }
}

/**
 * Runs one Desktop binary Remote Desktop viewer session over `port`, connecting to `hostId` via
 * `rd/control` + `rd/video` binary Data Lane streams (strictly `'no-official'`).
 */
export function attachRemoteDesktopViewerPort(
  client: HostClient | null,
  hostId: string,
  params: RemoteDesktopBinaryViewerOpenParams | undefined,
  port: PortChannel<RemoteDesktopViewerInbound>,
  log: LogFn,
): void {
  const aborting = new AbortController()
  let closed = false
  let controlStream: MuxStream | null = null
  let videoStream: MuxStream | null = null
  let activeRoute: RemoteDesktopRouteKind | undefined
  let receivedServerClose = false
  const pending: PendingControl[] = []
  let pendingBytes = 0
  let writing = false
  let timer: ReturnType<typeof setTimeout> | undefined

  const sendToRenderer = (msg: RemoteDesktopViewerInbound): void => {
    if (closed) return
    try {
      port.send(msg)
    } catch {
      cleanup()
    }
  }

  const cleanup = (): void => {
    if (closed) return
    closed = true
    aborting.abort(new Error('Viewer closed'))
    clearTimeout(timer)
    pending.length = 0
    pendingBytes = 0
    const ctrl = controlStream
    const vid = videoStream
    controlStream = null
    videoStream = null
    if (vid && !vid.closed) void vid.cancel().catch(() => {})
    if (ctrl && !ctrl.closed) void ctrl.cancel().catch(() => {})
    port.close()
  }

  const failControl = (error: RemoteDesktopViewerError): void => {
    sendToRenderer({ type: 'error', error })
    cleanup()
  }

  const expired = (): void => {
    failControl({ code: 'timeout', message: 'Remote desktop input timed out.' })
  }

  const drainControl = async (): Promise<void> => {
    if (writing || !controlStream || closed) return
    writing = true
    try {
      while (pending.length > 0) {
        const frame = pending[0]!
        const remaining = frame.expires - performance.now()
        if (remaining <= 0) return expired()
        timer = setTimeout(expired, remaining)
        await controlStream.write(frame.data, { signal: aborting.signal })
        clearTimeout(timer)
        if (closed) return
        pending.shift()
        pendingBytes -= frame.data.byteLength
      }
    } catch (error) {
      if (!closed) failControl(viewerErrorOf(error))
    } finally {
      writing = false
    }
  }

  const writeControl = (message: RemoteDesktopViewerToHostControl): void => {
    if (closed) return
    let data: Uint8Array
    try {
      data = encodeRemoteDesktopControlMessage(message)
    } catch {
      return
    }
    // Only an unsent absolute position can be superseded. Relative moves accumulate.
    const move = message.type === 'input' && message.event?.kind === 'mouseMove'
    if (move && pending.length > (writing ? 1 : 0) && pending.at(-1)?.move) {
      pendingBytes -= pending.pop()!.data.byteLength
    }
    if (
      pending.length >= MAX_CONTROL_FRAMES ||
      pendingBytes + data.byteLength > CONTROL_WINDOW_BYTES
    ) {
      // Dropping just the tail could lose a key or mouse button release.
      return failControl({ code: 'busy', message: 'Remote desktop input is backed up.' })
    }
    pending.push({ data, move, expires: performance.now() + CONTROL_TIMEOUT_MS })
    pendingBytes += data.byteLength
    void drainControl()
  }

  port.onMessage((raw) => {
    if (closed || !raw || typeof raw !== 'object') return
    const msg = raw as RemoteDesktopViewerOutbound
    if (msg.type === 'close') {
      cleanup()
      return
    }
    if (msg.type === 'control' && msg.message && typeof msg.message === 'object') {
      writeControl(msg.message)
    }
  })

  port.onClose(() => cleanup())

  if (!client) {
    sendToRenderer({
      type: 'error',
      error: { code: 'unavailable', message: 'Host client is not running' },
    })
    cleanup()
    return
  }

  void (async () => {
    const info = client.hostRouteInfo(hostId)
    // Legacy host without Data Lane support: ONLY allow RPC fallback on non-official-relay paths!
    const fallback = rpcFallbackRoute(info)
    if (fallback) {
      sendToRenderer({ type: 'fallback-rpc', routeKind: fallback })
      cleanup()
      return
    }

    sendToRenderer({
      type: 'phase',
      phase: info.onOfficialRelay ? 'p2p' : 'connecting',
    })

    const viewerId = `rd_${randomUUID().replaceAll('-', '').slice(0, 16)}`
    const controlMeta: Record<string, unknown> = {
      viewerId,
      mode: params?.mode ?? 'view',
      ...(params?.takeOver === true ? { takeOver: true } : {}),
      ...(params?.quality ? { quality: params.quality } : {}),
      ...(params?.codec ? { codec: params.codec } : {}),
      ...(typeof params?.displayIndex === 'number' ? { displayIndex: params.displayIndex } : {}),
      ...(typeof params?.mapPrimaryModifier === 'boolean'
        ? { mapPrimaryModifier: params.mapPrimaryModifier }
        : {}),
      ...(typeof params?.localCursor === 'boolean' ? { localCursor: params.localCursor } : {}),
    }

    let openedControl: Awaited<ReturnType<HostClient['openDataStreamWithLane']>>
    try {
      openedControl = await client.openDataStreamWithLane(
        hostId,
        {
          kind: 'plugin',
          pluginId: REMOTE_DESKTOP_PLUGIN_ID,
          channel: REMOTE_DESKTOP_CONTROL_CHANNEL,
        },
        controlMeta,
        {
          relayPolicy: 'no-official',
          signal: aborting.signal,
          initWindow: CONTROL_WINDOW_BYTES,
          ...(params?.bypassP2pBackoff ? { bypassP2pBackoff: true } : {}),
        },
      )
    } catch (error) {
      if (closed || aborting.signal.aborted) return
      // Fallback to RPC ONLY if host lacks Data Lane on a non-official-relay route.
      const latestFallback = rpcFallbackRoute(client.hostRouteInfo(hostId))
      if (error instanceof PortRequestError && error.code === 'unavailable' && latestFallback) {
        sendToRenderer({ type: 'fallback-rpc', routeKind: latestFallback })
        cleanup()
        return
      }
      sendToRenderer({ type: 'error', error: viewerErrorOf(error) })
      cleanup()
      return
    }

    if (closed) {
      void openedControl.stream.cancel().catch(() => {})
      return
    }

    controlStream = openedControl.stream
    activeRoute = toViewerRouteKind(openedControl.lane.routeKind)

    const controlDecoder = new RemoteDesktopControlDecoder()
    controlStream.onData((chunk) => {
      controlStream?.consume(chunk.byteLength)
      const decoded = controlDecoder.push(chunk)
      if (!decoded.ok) {
        log('warn', `Invalid rd/control packet from host ${hostId}: ${decoded.message}`)
        return
      }
      for (const raw of decoded.messages) {
        if (!raw || typeof raw !== 'object') continue
        const msg = raw as RemoteDesktopHostToViewerControl
        if (msg.type === 'session.closed') {
          receivedServerClose = true
        }
        sendToRenderer({ type: 'control', message: msg })
      }
    })

    controlStream.onClose(() => {
      if (closed) return
      if (!receivedServerClose) {
        sendToRenderer({
          type: 'closed',
          transportDropped: true,
          ...(activeRoute ? { routeKind: activeRoute } : {}),
        })
      }
      cleanup()
    })

    void drainControl()
    if (closed) return

    // Open binary `rd/video` on the exact same Data Lane (`lane.openStream`).
    try {
      videoStream = await openedControl.lane.openStream(
        {
          kind: 'plugin',
          pluginId: REMOTE_DESKTOP_PLUGIN_ID,
          channel: REMOTE_DESKTOP_VIDEO_CHANNEL,
        },
        { viewerId },
        {
          signal: aborting.signal,
          initWindow: 1_048_576,
        },
      )
    } catch (error) {
      if (closed || aborting.signal.aborted) return
      sendToRenderer({ type: 'error', error: viewerErrorOf(error) })
      cleanup()
      return
    }

    if (closed) {
      void videoStream.cancel().catch(() => {})
      return
    }

    const videoDecoder = createVideoStreamDecoder()
    videoStream.onData((chunk) => {
      videoStream?.consume(chunk.byteLength)
      const decoded = videoDecoder.push(chunk)
      if (!decoded.ok) {
        log('warn', `Invalid rd/video packet from host ${hostId}: ${decoded.message}`)
        return
      }
      for (const packet of decoded.packets) {
        sendToRenderer({ type: 'video', packet })
      }
    })

    videoStream.onClose(() => {
      if (closed) return
      if (!receivedServerClose) {
        sendToRenderer({
          type: 'closed',
          transportDropped: true,
          ...(activeRoute ? { routeKind: activeRoute } : {}),
        })
      }
      cleanup()
    })

    sendToRenderer({ type: 'phase', phase: 'live', routeKind: activeRoute })
  })()
}
