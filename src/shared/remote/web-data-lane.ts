// Adapted from https://github.com/KettuAI/Kettu/tree/v0.1.83
import { REMOTE_DESKTOP_PLUGIN_ID } from '../native-plugins'
import { P2pPunchError } from './p2p'
import { PortRequestError } from '../port-rpc'
import {
  DATA_LANE_FEATURE,
  DATA_LANE_IDLE_MS,
  isPortService,
  type DataLaneControlMessage,
  type LaneTarget,
} from './data-lane'
import type { DeviceChannel } from './device-channel'
import {
  DEVICE_KEEPALIVE,
  KEEPALIVE_VERSION,
  Keepalive,
  keepaliveMessage,
  type Ping,
  type Pong,
} from './keepalive'
import { awaitWelcome, openChannel, type Dial, type HostLink } from './link'

import { StreamMux, type MuxStream, type OpenStreamOptions } from './stream-mux'
import type { Transport } from './transport'

const WELCOME_TIMEOUT_MS = 15_000

export type WebDataLaneRouteKind = 'workspace' | 'p2p' | 'lan-direct' | 'direct' | 'own-relay'

export interface WebDataLaneOptions {
  link: HostLink
  /** An explicit route for a viewer. Null permits only WebRTC. Omitted on file lanes. */
  direct?: { dial: Dial; routeKind: 'lan-direct' | 'direct' | 'own-relay' } | null
  idleMs?: number
}

interface ActiveWebLane {
  readonly channel: DeviceChannel
  readonly transport: Transport
  readonly mux: StreamMux
  readonly routeKind: WebDataLaneRouteKind
  readonly keepalive: Keepalive | null
  idleTimer: ReturnType<typeof setTimeout> | null
  closed: boolean
  close(): void
}

type LaneDialResult = { lane: ActiveWebLane } | { error: unknown }

interface LaneWaiter {
  bypassBackoff: boolean
  settle(result: LaneDialResult): void
}

interface PendingWebLane {
  controller: AbortController
  waiters: Set<LaneWaiter>
}

export interface OpenedWebDataStream {
  stream: MuxStream
  routeKind: WebDataLaneRouteKind
}

/** A lazy authenticated file lane. It shares neither request IDs nor backpressure with control. */
export class WebDataLane {
  private active: ActiveWebLane | null = null
  private pending: PendingWebLane | null = null
  private disposed = false

  constructor(private readonly options: WebDataLaneOptions) {}

  get routeKind(): WebDataLaneRouteKind | null {
    return this.active && !this.active.closed ? this.active.routeKind : null
  }

  /** Configured non-official-relay route kind, or null on hosted P2P-only pages. */
  get directRouteKind(): 'lan-direct' | 'direct' | 'own-relay' | null {
    return this.options.direct?.routeKind ?? null
  }

  async openStream(
    target: LaneTarget,
    options?: OpenStreamOptions & { bypassP2pBackoff?: boolean },
  ): Promise<OpenedWebDataStream> {
    if (this.disposed) {
      throw new PortRequestError({ code: 'unavailable', message: 'Web data lane is closed' })
    }
    const screen = target.kind === 'plugin' && target.pluginId === REMOTE_DESKTOP_PLUGIN_ID
    if (this.options.link.relayOnly && (screen || isPortService(target))) {
      throw new PortRequestError({ code: 'forbidden', message: 'Unsupported workspace stream' })
    }
    if (screen !== (this.options.direct !== undefined)) {
      throw new PortRequestError({
        code: 'restricted',
        message: 'The requested stream needs a different data lane',
      })
    }
    const existing = this.active
    if (existing && !existing.closed) {
      try {
        const stream = await existing.mux.openStream(target, options)
        return { stream, routeKind: existing.routeKind }
      } catch (error) {
        if (!existing.closed || options?.signal?.aborted || this.disposed) throw error
      }
    }

    const lane = await this.acquire(options?.signal, options?.bypassP2pBackoff === true)
    const stream = await lane.mux.openStream(target, options)
    return { stream, routeKind: lane.routeKind }
  }

  close(): void {
    this.disposed = true
    const pending = this.pending
    if (pending) {
      const error = new PortRequestError({
        code: 'unavailable',
        message: 'Web data lane is closed',
      })
      this.finishDial(pending, { error })
      pending.controller.abort(error)
    }
    this.active?.close()
    this.active = null
  }

  private async acquire(signal?: AbortSignal, bypassBackoff = false): Promise<ActiveWebLane> {
    signal?.throwIfAborted()
    if (this.active && !this.active.closed) return this.active
    const pending = this.pending ?? {
      controller: new AbortController(),
      waiters: new Set<LaneWaiter>(),
    }
    const opened = new Promise<ActiveWebLane>((resolve, reject) => {
      const waiter: LaneWaiter = {
        bypassBackoff,
        settle(result) {
          signal?.removeEventListener('abort', onAbort)
          if ('lane' in result) resolve(result.lane)
          else reject(result.error)
        },
      }
      const onAbort = (): void => {
        pending.waiters.delete(waiter)
        waiter.settle({ error: signal?.reason })
        if (pending.waiters.size === 0 && this.pending === pending) {
          this.pending = null
          pending.controller.abort()
        }
      }
      pending.waiters.add(waiter)
      signal?.addEventListener('abort', onAbort, { once: true })
    })
    if (this.pending !== pending) {
      this.pending = pending
      void this.dial(pending).then(
        (lane) => this.finishDial(pending, { lane }),
        (error) => this.finishDial(pending, { error }),
      )
    }
    return opened
  }

  private finishDial(pending: PendingWebLane, result: LaneDialResult): void {
    if (this.pending !== pending) {
      if ('lane' in result) result.lane.close()
      return
    }
    this.pending = null
    if ('lane' in result) this.active = result.lane
    for (const waiter of pending.waiters) waiter.settle(result)
    pending.waiters.clear()
  }

  private async dial(pending: PendingWebLane): Promise<ActiveWebLane> {
    const { signal } = pending.controller
    const { link } = this.options
    const creds = link.dataCredentials
    const viewer = this.options.direct
    if ((viewer === undefined && !link.dataDial) || link.state.kind !== 'connected')
      throw new Error('Workspace is offline')
    const bypassRequested = () => [...pending.waiters].some((waiter) => waiter.bypassBackoff)
    const openP2p = async (stop: AbortSignal): Promise<Transport> => {
      const bypassBackoff = bypassRequested()
      try {
        return await link.openP2pDataTransport(stop, { bypassBackoff })
      } catch (error) {
        // Only the local cooldown supplies retryAfterMs.
        if (
          stop.aborted ||
          bypassBackoff ||
          !(error instanceof P2pPunchError) ||
          error.reason !== 'rate_limited' ||
          !('retryAfterMs' in error) ||
          !bypassRequested()
        ) {
          throw error
        }
        return link.openP2pDataTransport(stop, { bypassBackoff: true })
      }
    }
    const connect = async (routeKind: WebDataLaneRouteKind, stop: AbortSignal) => {
      const dial = () =>
        routeKind === 'p2p'
          ? openP2p(stop)
          : routeKind === 'workspace'
            ? link.dataDial!(stop)
            : viewer!.dial(stop)
      const opened = await openChannel(dial, { ...creds, signal: stop })
      const answer = await awaitWelcome(opened, WELCOME_TIMEOUT_MS, stop)
      if (
        !('welcome' in answer) ||
        (creds.hello.account && answer.welcome.account !== creds.hello.account)
      ) {
        opened.channel.close()
        throw new Error('Data channel refused')
      }
      if (!answer.welcome.features.includes(DATA_LANE_FEATURE)) {
        opened.channel.close()
        throw new PortRequestError({
          code: 'unavailable',
          message: 'Host does not support binary data lanes',
        })
      }

      if (signal.aborted) {
        opened.channel.close()
        throw new PortRequestError({ code: 'unavailable', message: 'Web data lane aborted' })
      }

      return { opened, answer, routeKind }
    }
    const direct = async () => {
      if (
        link.relayOnly ||
        link.state.kind !== 'connected' ||
        !link.state.welcome.features.includes('p2p-data')
      )
        return null
      const deadline = AbortSignal.timeout(2500)
      try {
        return await connect('p2p', AbortSignal.any([deadline, signal]))
      } catch (error) {
        if (signal.aborted) throw error
        if (deadline.aborted) link.peerTimedOut()
        return null
      }
    }
    // A screen stream cannot share the platform relay, even if a file lane is already open.
    const connectScreen = async () => {
      if (viewer) return connect(viewer.routeKind, signal)
      try {
        return await connect('p2p', signal)
      } catch (error) {
        if (signal.aborted || error instanceof PortRequestError) throw error
        throw new PortRequestError({
          code: 'restricted',
          message: 'Remote desktop needs a direct connection',
          data: {
            officialRelayRestricted: true,
            p2pReason: error instanceof P2pPunchError ? error.reason : 'ice_failed',
          },
        })
      }
    }
    const { opened, answer, routeKind } =
      viewer === undefined
        ? ((await direct()) ?? (await connect('workspace', signal)))
        : await connectScreen()
    const idleMs = this.options.idleMs ?? DATA_LANE_IDLE_MS
    let laneClosed = false
    let idleTimer: ReturnType<typeof setTimeout> | null = null
    let keepalive: Keepalive | null = null
    let activeLaneRef: ActiveWebLane | null = null

    const closeLane = (): void => {
      if (laneClosed) return
      laneClosed = true
      if (activeLaneRef) activeLaneRef.closed = true
      if (idleTimer !== null) {
        clearTimeout(idleTimer)
        idleTimer = null
        if (activeLaneRef) activeLaneRef.idleTimer = null
      }
      keepalive?.stop()
      mux.close({ code: 'unavailable', message: 'Web data lane closed' })
      opened.channel.close()
      if (activeLaneRef && this.active === activeLaneRef) this.active = null
    }

    const armIdle = (): void => {
      if (laneClosed || idleTimer !== null || mux.activeCount > 0) return
      idleTimer = setTimeout(() => {
        idleTimer = null
        if (activeLaneRef) activeLaneRef.idleTimer = null
        if (!laneClosed && mux.activeCount === 0) closeLane()
      }, idleMs)
      if (activeLaneRef) activeLaneRef.idleTimer = idleTimer
    }

    const mux = new StreamMux({
      role: 'initiator',
      transport: {
        sendJson: (message: DataLaneControlMessage) => opened.channel.send(message),
        sendBytes: (stream: number, data: Uint8Array) => opened.channel.sendBytes(stream, data),
        buffered: () => opened.transport.buffered(),
        drained: () => opened.transport.drained(),
      },
      onActiveCountChange: (count) => {
        if (laneClosed) return
        if (count > 0 && idleTimer !== null) {
          clearTimeout(idleTimer)
          idleTimer = null
          if (activeLaneRef) activeLaneRef.idleTimer = null
        } else if (count === 0) {
          armIdle()
        }
      },
    })

    keepalive =
      answer.welcome.protocol >= KEEPALIVE_VERSION
        ? new Keepalive({
            ...DEVICE_KEEPALIVE,
            ping: () => {
              void opened.channel.send({ type: 'ping' } satisfies Ping).catch(() => {})
            },
            silent: () => closeLane(),
          })
        : null

    const lane: ActiveWebLane = {
      channel: opened.channel,
      transport: opened.transport,
      mux,
      routeKind,
      keepalive,
      idleTimer,
      closed: laneClosed,
      close: closeLane,
    }
    activeLaneRef = lane

    const handleJson = (value: unknown): void => {
      if (lane.closed) return
      keepalive?.heard()
      const pingPong = keepaliveMessage(value)
      if (pingPong === 'ping') {
        void opened.channel.send({ type: 'pong' } satisfies Pong).catch(() => {})
      }
      if (pingPong) return
      mux.handleMessage({ kind: 'json', value })
    }

    const handleBytes = (stream: number, data: Uint8Array): void => {
      if (lane.closed) return
      keepalive?.heard()
      mux.handleMessage({ kind: 'bytes', stream, data })
    }

    opened.channel.onMessage(handleJson)
    opened.channel.onBytes(handleBytes)
    void opened.channel.closed.then(() => closeLane())

    for (const item of answer.later) {
      if (item.kind === 'json') handleJson(item.value)
      else handleBytes(item.stream, item.data)
    }

    armIdle()
    return lane
  }
}
