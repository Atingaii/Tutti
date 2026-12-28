import {
  isP2pMessage,
  P2P_DATA_FEATURE,
  P2P_DATA_LABEL,
  P2P_FEATURE,
  P2pBackoff,
  P2pPunchError,
  parseP2p,
  PeerOffer,
  type P2pFailureReason,
  type PeerSystem,
} from './p2p'
// A device's connection to a host, which the web client and the other clients share: the encrypted
// channel over what the caller dials (a WebSocket to the host's direct port, or the relay), then
// hello and welcome, then the host protocol as a window's port carries it, with binary values going
// as byte streams both ways. It reconnects with backoff while the client is visible, and stops for
// good once the host says this device may not connect.
// A host of version 2 keeps the session through a drop for a while: the link acknowledges what it
// receives, resumes with the welcome's token, and sends again the requests the host did not read.
// Given several routes, as a relay's regions, it races them to a finished handshake, says hello on
// the winner alone, and later moves the session to a route clearly faster than the one it is on.

import type { PortError, PortErrorCode } from '../port-rpc'
import { BEFORE_FIRST_CONNECTION, HeldInput, terminalInput } from '../terminal-input'
import { Acknowledger } from './acks'
import { BYTES_PER_FRAME, decodeChannelJson, MAX_MESSAGE, type ChannelMessage } from './channel'
import { HandshakeDropped, startDeviceChannel, type DeviceChannel } from './device-channel'
import { downloadFields, DownloadIdle } from './download-response'
import { isHostAdminEvent, workspacePortAnswer, type HostAdminEvent } from './host-admin'
import {
  DEVICE_KEEPALIVE,
  DEVICE_RELAY_KEEPALIVE,
  Keepalive,
  KEEPALIVE_VERSION,
  keepaliveMessage,
  type KeepaliveTimings,
  type Ping,
  type Pong,
} from './keepalive'
import type { KeyPair } from './noise'
import {
  CompareTimer,
  PathTimes,
  PROBE_TIMEOUT_MS,
  rankPaths,
  shouldMove,
  type PathRef,
} from './paths'
import { bytesOf, isBinary } from './places'
import {
  DEVICE_LIST_WATCH_FEATURE,
  IMAGE_REFS_FEATURE,
  MIN_PROTOCOL_VERSION,
  PROTOCOL_VERSION,
  RESPONSE_STREAM_FEATURE,
  RESUME_MS,
  RESUME_VERSION,
  STRUCTURED_DIFF_FEATURE,
  TOOL_DIGESTS_FEATURE,
  LAYERFS_FEATURE,
  TOOL_OUTPUT_APPEND_FEATURE,
  parseClosing,
  parseWelcome,
  type ClosingReason,
  type Hello,
  type Pace,
  type Welcome,
} from './protocol'
import { AsideConnection } from './standby'
import type { Transport } from './transport'
import { webSocketTransport } from './websocket-transport'

/** What a transport may hold before an upload waits for it to drain, as the host's downloads do. */
const HIGH_WATER = 256 * 1024

/** How long a known host has from the handshake to its welcome. */
const WELCOME_TIMEOUT_MS = 15_000
const DIAL_TIMEOUT_MS = 15_000
const RELAY_DIAL_TIMEOUT_MS = 30_000
const WORKSPACE_HANDSHAKE_MS = 7_000
const RELAY_HEAD_START_MS = 1_800

/** How long a connection kept aside has to answer its promotion with a welcome. */
const PROMOTE_TIMEOUT_MS = 5_000

/** The longest wait between tries. */
const MAX_RETRY_MS = 30_000

/** Deeper than any request or result nests, so nothing below it is looked at. */
const MAX_DEPTH = 64

/**
 * Handshakes the host dropped in a row before this browser counts as unknown there, as after it
 * was removed while away; one alone can be a host busy with other handshakes.
 */
const DROPS_UNKNOWN = 2

/** The path the host takes the channel's WebSocket on. */
export const CHANNEL_PATH = '/channel'

/** `other_account`: the host is signed in to another Tutti account than the one the hello named. */
export type LinkStop = 'removed' | 'update_client' | 'update_host' | 'other_account'

/** Whether a host's closing reason stops the link for good. */
function stops(reason: ClosingReason | null): reason is LinkStop {
  return (
    reason === 'removed' ||
    reason === 'update_client' ||
    reason === 'update_host' ||
    reason === 'other_account'
  )
}

export type LinkState =
  | { kind: 'connecting' }
  | { kind: 'connected'; welcome: Welcome }
  /**
   * Connected before; `reason` is what the host said as it ended, if it said anything. `kept`
   * while the host keeps the session for the link to resume, so nothing in flight is lost yet.
   */
  | { kind: 'reconnecting'; reason: ClosingReason | null; kept: boolean }
  | { kind: 'stopped'; reason: LinkStop }

/** A request's failure as the renderer reads a port's: a plain object with the code. */
export interface LinkError extends PortError {
  name: 'PortRequestError'
}

function linkError(code: PortErrorCode, message: string, data?: unknown): LinkError {
  return { name: 'PortRequestError', code, message, ...(data === undefined ? {} : { data }) }
}

/** The DOMException an aborted fetch rejects with, so callers tell it apart as they do there. */
function aborted(): DOMException {
  return new DOMException('The request was aborted', 'AbortError')
}

function settingsEdit(method: string): boolean {
  return method === 'settings.update' || method === 'workflows.setSettings'
}

/** The WebSocket address of the channel on this page's own origin. */
export function channelUrl(location: { protocol: string; host: string }): string {
  return `${location.protocol === 'https:' ? 'wss' : 'ws'}://${location.host}${CHANNEL_PATH}`
}

/** Give a resumable session one fast try before the normal jittered backoff. */
export function retryDelay(failures: number, resuming = false): number {
  if (resuming && failures === 1) return Math.round(150 + Math.random() * 150)
  const attempt = resuming ? failures - 1 : failures
  const base = Math.min(MAX_RETRY_MS, 1000 * 2 ** Math.max(0, attempt - 1))
  return Math.round(base * (0.8 + Math.random() * 0.4))
}

// A relay can join the WebSocket but lose the host's first reply and close
// notification. Bound this phase separately from dialing and the welcome.
async function workspaceHandshake(
  opened: Promise<DeviceChannel>,
  signal: AbortSignal,
): Promise<DeviceChannel> {
  if (signal.aborted) throw aborted()
  let cancel!: () => void
  let timer!: ReturnType<typeof setTimeout>
  const stopped = new Promise<never>((_, reject) => {
    cancel = () => reject(aborted())
    timer = setTimeout(() => reject(new HandshakeDropped()), WORKSPACE_HANDSHAKE_MS)
    signal.addEventListener('abort', cancel, { once: true })
  })
  try {
    return await Promise.race([opened, stopped])
  } finally {
    clearTimeout(timer)
    signal.removeEventListener('abort', cancel)
  }
}

/** Opens a transport to the host; tests give one of their own. */
export type Dial = (signal?: AbortSignal) => Promise<Transport>

/** One way to the host: a key that names it for ranking, whether a relay carries it, its dial. */
export interface LinkRoute {
  /** Workspace routes in a lower tier start first. Untiered links retain their own policy. */
  tier?: number
  key: string
  relay: boolean
  /** Optional server-reported load penalty in ms for relay routes. */
  penaltyMs?: number
  dial: Dial
}

async function untilAborted<T>(
  start: () => Promise<T>,
  signal: AbortSignal,
  closeLate: (value: T) => void,
): Promise<T> {
  signal.throwIfAborted()
  let onAbort!: () => void
  try {
    return await new Promise<T>((resolve, reject) => {
      onAbort = () => reject(signal.reason)
      signal.addEventListener('abort', onAbort, { once: true })
      void start()
        .then((value) => {
          if (signal.aborted) closeLate(value)
          else resolve(value)
        }, reject)
        .catch(reject)
    })
  } finally {
    signal.removeEventListener('abort', onAbort)
  }
}

async function dialTransport(
  dial: (signal: AbortSignal) => Promise<Transport>,
  parent?: AbortSignal,
  timeoutMs = DIAL_TIMEOUT_MS,
): Promise<Transport> {
  const deadline = new AbortController()
  const signal = parent ? AbortSignal.any([parent, deadline.signal]) : deadline.signal
  const timer = setTimeout(
    () => deadline.abort(new Error('The connection attempt timed out')),
    timeoutMs,
  )
  try {
    return await untilAborted(
      () => dial(signal),
      signal,
      (late) => late.close(),
    )
  } finally {
    clearTimeout(timer)
  }
}

export function dialWebSocket(url: string, signal?: AbortSignal): Dial {
  return (attempt) =>
    dialTransport(
      async (opening) => {
        const socket = new WebSocket(url)
        const onAbort = (): void => {
          try {
            socket.close(1000)
          } catch {
            // Already closing.
          }
        }
        opening.addEventListener('abort', onAbort, { once: true })
        try {
          return await webSocketTransport(socket)
        } finally {
          opening.removeEventListener('abort', onAbort)
        }
      },
      signal && attempt ? AbortSignal.any([signal, attempt]) : (signal ?? attempt),
    )
}

interface Pending {
  resolve(value: unknown): void
  // An AbortError once its caller gave it up.
  reject(error: LinkError | DOMException): void
}

/** A request not answered yet; its id once its message went, on the session it went on. */
interface Outgoing {
  method: string
  params: unknown
  pending: Pending
  /** When it was made. */
  at: number
  id: number | null
  /** Its caller gave it up: what its answer brings is cancelled, not read. */
  aborted: boolean
  /** The byte streams its answer brings, while they come. */
  streams: number[]
}

interface Download {
  owner: number[]
  expected?: number
  budget?: { remaining: number }
  chunks: Uint8Array[]
  size: number
  idle: DownloadIdle
  resolve(bytes: ArrayBuffer): void
  reject(error: LinkError): void
}

type PendingDownload = Omit<Download, 'chunks' | 'size' | 'idle'>

/** One welcomed connection. */
interface Session {
  channel: DeviceChannel
  transport: Transport
  route: LinkRoute
  welcome: Welcome
  closing: ClosingReason | null
  draining?: boolean
  /** From version 3, notices a host that stopped answering on an open connection. */
  keepalive: Keepalive | null
  /** When the last ping went, until its pong times the route. */
  pingedAt: number | null
}

/** A connection kept aside of the session, and how it reaches the host. */
type Aside = AsideConnection<{ route: LinkRoute; transport: Transport }>

/** A connection whose handshake is done, waiting for the host's first word. */
export interface Opened {
  channel: DeviceChannel
  transport: Transport
}

/** What came after the welcome before its taker listened, JSON and stream bytes in order. */
export type Later = ChannelMessage

/**
 * Starts the device's side of a connection and resolves once the host answered the handshake;
 * the hello goes with it. Pairing passes the code's secret.
 */
export async function openChannel(
  dial: Dial,
  options: {
    hostKey: Uint8Array
    key: KeyPair
    psk?: Uint8Array
    hello: Hello
    signal?: AbortSignal
  },
): Promise<Opened> {
  const { signal, ...channelOptions } = options
  if (signal?.aborted) throw aborted()
  const transport = await dial()
  if (signal?.aborted) {
    transport.close()
    throw aborted()
  }
  const onAbort = (): void => transport.close()
  signal?.addEventListener('abort', onAbort, { once: true })
  try {
    const { opened } = await startDeviceChannel({ transport, ...channelOptions })
    const channel = await opened
    if (signal?.aborted) {
      channel.close()
      throw aborted()
    }
    return { channel, transport }
  } catch (error) {
    transport.close()
    throw signal?.aborted ? aborted() : error
  } finally {
    signal?.removeEventListener('abort', onAbort)
  }
}

/**
 * The host's answer to the hello: the welcome, or why it closed the connection. Ends the
 * connection itself when the welcome does not come within `timeoutMs`; null waits as long as the
 * owner takes to decide on a pairing.
 */
export function awaitWelcome(
  opened: Opened,
  timeoutMs: number | null,
  signal?: AbortSignal,
): Promise<Answer> {
  return new Promise((resolve) => {
    let closing: ClosingReason | null = null
    let done = false
    const later: Later[] = []
    const onAbort = (): void => {
      opened.channel.close()
      settle({ closing })
    }
    const timer = timeoutMs === null ? null : setTimeout(() => opened.channel.close(), timeoutMs)
    const settle = (value: Answer): void => {
      if (done) return
      done = true
      if (timer) clearTimeout(timer)
      signal?.removeEventListener('abort', onAbort)
      resolve(value)
    }
    if (signal?.aborted) {
      onAbort()
      return
    }
    signal?.addEventListener('abort', onAbort, { once: true })
    opened.channel.onMessage((value) => {
      // What follows the welcome before its taker listens, for the taker.
      if (done) return void later.push({ kind: 'json', value })
      const welcome = parseWelcome(value)
      if (welcome) return settle({ welcome, later })
      closing = parseClosing(value)?.reason ?? closing
    })
    opened.channel.onBytes((stream, data) => {
      if (done) later.push({ kind: 'bytes', stream, data: data.slice() })
    })
    void opened.channel.closed.then(() => settle({ closing }))
  })
}

export type Answer = { welcome: Welcome; later: Later[] } | { closing: ClosingReason | null }

/** `account`: the Tutti account the device is signed in to, which the host checks against its own. */
export function hello(
  client: Hello['client'],
  device?: Hello['device'],
  account?: string | null,
): Hello {
  return {
    type: 'hello',
    protocol: { min: MIN_PROTOCOL_VERSION, max: PROTOCOL_VERSION },
    client,
    ...(device ? { device } : {}),
    // The web client loads stored images by hash, expands digested tool calls on demand,
    // applies incremental tool outputs, renders structured diff hunks natively, and watches
    // the device list only while a device list view is visible.
    features: [
      IMAGE_REFS_FEATURE,
      TOOL_DIGESTS_FEATURE,
      LAYERFS_FEATURE,
      TOOL_OUTPUT_APPEND_FEATURE,
      STRUCTURED_DIFF_FEATURE,
      DEVICE_LIST_WATCH_FEATURE,
      RESPONSE_STREAM_FEATURE,
    ],
    ...(account ? { account } : {}),
  }
}

export interface HostLinkOptions {
  peers?: PeerSystem | null
  punched?: (opened: boolean, reason?: P2pFailureReason) => void
  bulk?: Dial
  dial: Dial
  /** The routes to race and move between, read at each try; `dial` alone, without a relay, when absent. */
  routes?: () => LinkRoute[]
  /**
   * Key of the user-selected relay route when manual relay preference is active, or null in
   * automatic mode. When set, background comparisons stay on the preferred relay (while direct
   * routes still win over relays) and move directly to it when on a different relay.
   */
  preferredRelay?: () => string | null
  /** A signed-in workspace confirms removals via its roster, never by counting transport drops. */
  managedRoster?: boolean
  /** Called whenever the active session's route changes (welcomed on a route or disconnected). */
  onRoute?: (route: LinkRoute | null) => void
  /** Called whenever a route drops unexpectedly, drains, or fails to take over. */
  onRouteFailed?: (route: LinkRoute) => void
  onRtt?: (route: LinkRoute, ms: number) => void
  hostKey: Uint8Array
  key: KeyPair
  hello: Hello
  /** A connection pairing left open and welcomed, which the link takes as its first. */
  adopt?: { opened: Opened; welcome: Welcome; later: Later[]; route?: LinkRoute }
  /** Whether the page is in front; a link in the back waits to reconnect until it is. */
  visible?: () => boolean
  retryDelay?: (failures: number, resuming: boolean) => number
  /** When a quiet host is pinged and given up, DEVICE_KEEPALIVE unless a test shortens it. */
  keepalive?: KeepaliveTimings
}

/** The host protocol over the channel, kept connected. */
export class HostLink {
  private session: Session | null = null
  private current: LinkState = { kind: 'connecting' }
  private connecting = false
  private dialing: { started: number; controller: AbortController; routes: LinkRoute[] } | null =
    null
  private stopped = false
  private generation = 0
  private readonly stopController = new AbortController()
  private readonly pendingClose = new Set<() => void>()
  private failures = 0
  private drops = 0
  private timer: ReturnType<typeof setTimeout> | null = null
  // Rising in the order the requests go, so the host's last one read says which went before it.
  private nextId = 1
  // Odd and rising, as the host takes a device's stream ids.
  private nextUpload = 1
  /** Every request not answered yet, in the order it was made. */
  private readonly outgoing = new Set<Outgoing>()
  /** The typing in terminals that waits for a session. */
  private readonly held = new HeldInput<Outgoing>((outgoing) => {
    this.settle(outgoing).reject(linkError('unavailable', 'The host was not connected'))
  })
  private readonly inFlight = new Map<number, Outgoing>()
  private readonly downloads = new Map<number, Download>()
  /** The token of the last welcome, while the host keeps the session for the link to resume. */
  private resumeToken: string | null = null
  /** What the host sent on the session, which a host of version 2 hears of. */
  private readonly acks = new Acknowledger((ack) => this.send({ ...ack }))
  /** Gives up a session the host keeps once it would no longer, while the link cannot reach it. */
  private keptTimer: ReturnType<typeof setTimeout> | null = null
  private keptUntil = 0
  private paceMs = 0
  private readonly hostListeners = new Set<(event: unknown) => void>()
  private readonly terminalListeners = new Set<(event: unknown) => void>()
  private readonly remoteDesktopListeners = new Set<(event: unknown) => void>()
  private readonly deviceListeners = new Set<(event: unknown) => void>()
  private readonly adminListeners = new Set<(event: HostAdminEvent) => void>()
  private readonly stateListeners = new Set<(state: LinkState) => void>()
  private readonly messageListeners = new Set<(message: Record<string, unknown>) => void>()
  /** Each route's round trips and failures, which moving to the fastest goes by. */
  private readonly times = new PathTimes()
  /** Moving the session to another route, or taking it over on a connection kept aside. */
  private taking = false
  private comparing: Promise<boolean> | null = null
  private routeSince = 0
  private routeEpoch = 0
  private readonly compares = new CompareTimer(() => void this.compare())
  /** The connection a move left, until its move is welcomed or it takes the session back. */
  private aside: Aside | null = null

  // Adapted from https://github.com/KettuAI/Kettu/tree/v0.1.83
  /** Active outbound P2P offers keyed by attempt id. */
  private readonly p2pOffers = new Map<string, PeerOffer>()
  /** Reusable established RTCPeerConnection for single-PC dual-channel sharing. */
  private activePeer: PeerOffer | null = null
  /** Exponential backoff after failed P2P punches. */
  private readonly p2pBackoff = new P2pBackoff()

  constructor(private readonly options: HostLinkOptions) {}

  private routes(): LinkRoute[] {
    return this.options.routes?.() ?? [{ key: 'host', relay: false, dial: this.options.dial }]
  }

  get state(): LinkState {
    return this.current
  }

  get relayOnly(): boolean {
    return this.options.managedRoster === true
  }

  /** The route carrying the active session, or null while disconnected. */
  get welcomeFeatures(): readonly string[] {
    return this.session?.welcome.features ?? []
  }

  onRemoteDesktopEvent(listener: (event: unknown) => void): () => void {
    this.remoteDesktopListeners.add(listener)
    return () => {
      this.remoteDesktopListeners.delete(listener)
    }
  }

  get currentRoute(): LinkRoute | null {
    return this.session?.route ?? null
  }

  get dataCredentials(): {
    hostKey: Uint8Array
    key: KeyPair
    hello: Hello
  } {
    return {
      hostKey: this.options.hostKey,
      key: this.options.key,
      hello: { ...this.options.hello, role: 'data' },
    }
  }

  /**
   * Opens a WebRTC `kettu-data` DataChannel transport over this active Control Lane session.
   * Reuses an already-open `RTCPeerConnection` when possible (single-PC dual-channel) and reports
   * anonymous punch outcomes via `options.punched`.
   */
  async openP2pDataTransport(
    signal?: AbortSignal,
    options?: { bypassBackoff?: boolean },
  ): Promise<Transport> {
    const session = this.session
    if (this.stopped || !session) {
      throw new P2pPunchError('closed', 'Host session is offline')
    }
    const features = session.welcome.features
    if (!features.includes(P2P_DATA_FEATURE) && !features.includes(P2P_FEATURE)) {
      throw new P2pPunchError('unsupported', 'Host does not support WebRTC P2P')
    }
    const system = this.relayOnly ? null : this.options.peers
    if (!system) {
      throw new P2pPunchError('unsupported', 'Browser WebRTC is unavailable')
    }
    if (signal?.aborted) throw aborted()

    if (this.activePeer?.isReusable) {
      try {
        const transport = await this.activePeer.openChannel(P2P_DATA_LABEL)
        if (this.stopped) {
          transport.close()
          throw new P2pPunchError('closed', 'Host session is offline')
        }
        if (signal?.aborted) {
          transport.close()
          throw aborted()
        }
        this.p2pBackoff.recordSuccess()
        this.options.punched?.(true)
        return transport
      } catch (error) {
        if (this.stopped || signal?.aborted) throw error
        this.activePeer = null
      }
    }

    if (options?.bypassBackoff) {
      this.p2pBackoff.reset()
    } else if (!this.p2pBackoff.canAttempt()) {
      const waitMs = this.p2pBackoff.retryAfterMs()
      const err = new P2pPunchError('rate_limited', `P2P punch cooling down (${waitMs}ms)`)
      throw Object.assign(err, { retryAfterMs: waitMs })
    }

    const offer = new PeerOffer({
      system,
      label: P2P_DATA_LABEL,
      send: (message) => {
        if (this.session === session) this.send({ ...message })
      },
    })
    this.p2pOffers.set(offer.id, offer)
    const onAbort = (): void => offer.close()
    signal?.addEventListener('abort', onAbort, { once: true })

    try {
      const transport = await offer.opened
      if (this.stopped) {
        transport.close()
        throw new P2pPunchError('closed', 'Host session is offline')
      }
      if (signal?.aborted) {
        transport.close()
        throw aborted()
      }
      this.activePeer = offer
      this.p2pBackoff.recordSuccess()
      this.options.punched?.(true)
      return transport
    } catch (error) {
      if (signal?.aborted) throw aborted()
      if (this.stopped) throw new P2pPunchError('closed', 'Host session is offline')
      const reason: P2pFailureReason = error instanceof P2pPunchError ? error.reason : 'ice_failed'
      this.p2pBackoff.recordFailure(reason)
      this.options.punched?.(false, reason)
      throw error instanceof P2pPunchError ? error : new P2pPunchError(reason)
    } finally {
      signal?.removeEventListener('abort', onAbort)
      this.p2pOffers.delete(offer.id)
    }
  }

  peerTimedOut(): void {
    this.p2pBackoff.recordFailure('timeout')
  }

  private closeP2pOffers(): void {
    for (const offer of [...this.p2pOffers.values()]) offer.close()
    this.p2pOffers.clear()
    this.activePeer?.close()
    this.activePeer = null
  }

  onStop(fn: () => void) {
    if (this.stopped) fn()
    else this.stopController.signal.addEventListener('abort', fn, { once: true })
  }
  get dataDial() {
    return this.options.bulk
  }
  /** Triggers an immediate route comparison (or reconnect try) after a relay preference change. */
  recheckRoutes(reset = false): void {
    if (reset) {
      this.times.clearFailures()
      this.p2pBackoff.reset()
    }
    if (this.stopped) return
    this.routeEpoch++
    if (this.connecting || this.taking) {
      // Never cancel a hello that might already have spent its resume token.
      const routes = this.routes()
      if (!this.dialing) return
      // Newly discovered alternatives can wait for comparison. A revoked
      // endpoint or an explicit change must end its pending handshake now.
      if (
        this.options.managedRoster &&
        !reset &&
        routes.length &&
        this.dialing.routes.every((route) => routes.some((next) => next.key === route.key))
      )
        return
      if (reset || routes.length === 0 || routes.some((r) => r.tier !== undefined))
        this.dialing.controller.abort()
      return
    }
    if (this.session) {
      this.compareSoon(0)
      return
    }
    if (this.timer && (!this.options.visible || this.options.visible())) {
      clearTimeout(this.timer)
      this.timer = null
      void this.connect()
    }
  }

  private isStale(gen: number): boolean {
    return this.stopped || this.generation !== gen
  }

  private trackPending(close: () => void): () => void {
    this.pendingClose.add(close)
    return () => {
      this.pendingClose.delete(close)
    }
  }

  private closePendingAttempts(): void {
    for (const close of [...this.pendingClose]) {
      this.pendingClose.delete(close)
      try {
        close()
      } catch {
        // Already closed.
      }
    }
  }

  start(): void {
    if (this.stopped) {
      this.options.adopt?.opened.channel.close()
      return
    }
    const adopted = this.options.adopt
    if (adopted) {
      const route = adopted.route ?? this.routes()[0]!
      this.welcomed(adopted.opened, adopted.welcome, adopted.later, false, route)
    } else void this.connect()
  }

  /** Check a live connection without interrupting a dial or bypassing retry backoff. */
  ping(): void {
    this.session?.keepalive?.pingNow()
  }

  /**
   * Tries at once, as when the page comes to the front or the network changed; connected, it
   * pings the host, so a connection that went is noticed soon, and compares the routes again.
   */
  wake(): void {
    if (this.stopped || this.taking) return
    if (this.connecting) {
      // Online and visibility events often arrive together. Keep a fresh dial, and
      // never interrupt a hello that may already have spent the resume token.
      if (this.dialing && Date.now() - this.dialing.started >= 3000) {
        this.dialing.controller.abort()
      }
      return
    }
    if (this.session) {
      this.ping()
      if (this.options.managedRoster) return this.compares.slow()
      return this.compareSoon(0)
    }
    if (this.timer) clearTimeout(this.timer)
    this.timer = null
    void this.connect()
  }

  stop(): void {
    this.stopped = true
    this.generation++
    if (!this.stopController.signal.aborted) {
      this.stopController.abort()
    }
    this.dialing?.controller.abort()
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
    this.compares.stop()
    this.acks.pause()
    if (this.keptTimer) {
      clearTimeout(this.keptTimer)
      this.keptTimer = null
    }
    this.closePendingAttempts()
    this.session?.keepalive?.stop()
    this.session?.channel.close()
    if (this.session) {
      this.session = null
      this.options.onRoute?.(null)
    }
    this.aside?.close()
    this.aside = null
    this.cancelRequests()
  }

  /** How often the host may send patches, in milliseconds; 0 as they come. */
  setPace(ms: number): void {
    if (ms === this.paceMs) return
    this.paceMs = ms
    const session = this.session
    if (session && resumable(session)) this.send({ type: 'pace', ms } satisfies Pace)
  }

  onState(listener: (state: LinkState) => void): () => void {
    this.stateListeners.add(listener)
    listener(this.current)
    return () => {
      this.stateListeners.delete(listener)
    }
  }

  /** The agent host's events. */
  onHostEvent(listener: (event: unknown) => void): () => void {
    this.hostListeners.add(listener)
    return () => {
      this.hostListeners.delete(listener)
    }
  }

  /** The host's own events for its owner, such as its settings changing; kept from the others. */
  onAdminEvent(listener: (event: HostAdminEvent) => void): () => void {
    this.adminListeners.add(listener)
    return () => {
      this.adminListeners.delete(listener)
    }
  }

  /** The terminal host's events, which share the channel. */
  /** The device host's events, frames with their data in base64 as the host sends them. */
  onDeviceEvent(listener: (event: unknown) => void): () => void {
    this.deviceListeners.add(listener)
    return () => {
      this.deviceListeners.delete(listener)
    }
  }

  onTerminalEvent(listener: (event: unknown) => void): () => void {
    this.terminalListeners.add(listener)
    return () => {
      this.terminalListeners.delete(listener)
    }
  }

  /** The channel's own messages around the host protocol, such as `renamed` and `terminal`. */
  onMessage(listener: (message: Record<string, unknown>) => void): () => void {
    this.messageListeners.add(listener)
    return () => {
      this.messageListeners.delete(listener)
    }
  }

  /** Sends one of the channel's own messages, such as `rename`; dropped while disconnected. */
  send(message: Record<string, unknown>): void {
    if (this.relayOnly && (message.type === 'forward.open' || isP2pMessage(message))) return
    void this.session?.channel.send(message).catch(() => {})
  }

  /**
   * A request to the host. Once `signal` aborts, it fails at once: a request not sent yet is not
   * sent, and the byte streams of its answer, whether coming or still to come, are cancelled.
   */
  request(method: string, params: unknown, signal?: AbortSignal): Promise<unknown> {
    if (this.stopped) {
      return Promise.reject(
        linkError('host_restarted', 'This browser no longer connects to the host'),
      )
    }
    if (signal?.aborted) return Promise.reject(aborted())
    if (this.relayOnly) {
      const answer = workspacePortAnswer(method, params)
      if (answer) {
        return 'error' in answer
          ? Promise.reject(linkError(answer.error.code, answer.error.message))
          : Promise.resolve(answer.result)
      }
    }
    if (settingsEdit(method) && !this.session) {
      return Promise.reject(linkError('unavailable', 'The host is not connected'))
    }
    return new Promise((resolve, reject) => {
      const outgoing: Outgoing = {
        method,
        params,
        pending: { resolve, reject },
        at: this.current.kind === 'connecting' ? BEFORE_FIRST_CONNECTION : Date.now(),
        id: null,
        aborted: false,
        streams: [],
      }
      this.outgoing.add(outgoing)
      this.syncKeepaliveWaiting()
      if (this.session) void this.post(this.session, outgoing)
      else this.hold(outgoing)
      signal?.addEventListener('abort', () => this.abort(outgoing), { once: true })
    })
  }

  /** Typing in a terminal waits only for a moment; anything else until there is a session. */
  private hold(outgoing: Outgoing): void {
    const input = terminalInput(outgoing.method, outgoing.params)
    if (input) this.held.hold(outgoing, input, outgoing.at)
  }

  private syncKeepaliveWaiting(session: Session | null = this.session): void {
    session?.keepalive?.setWaiting(this.outgoing.size > 0 || this.downloads.size > 0)
  }

  private abort(outgoing: Outgoing): void {
    if (outgoing.aborted) return
    outgoing.aborted = true
    const { reject } = outgoing.pending
    outgoing.pending = { resolve: () => {}, reject: () => {} }
    reject(aborted())
    // Not sent, or sent and not answered yet: nothing more goes, and the answer finds it aborted.
    if (outgoing.id === null) this.settle(outgoing)
    for (const stream of outgoing.streams) this.cancelDownload(stream, outgoing.streams)
  }

  /** Gives up a download the page no longer wants, so the host stops sending it. */
  private cancelDownload(
    stream: number,
    owner: number[],
    error = linkError('internal', 'The download was cancelled'),
  ): void {
    const download = this.downloads.get(stream)
    if (download?.owner !== owner) return
    this.takeDownload(stream)
    download.reject(error)
    this.send({ type: 'stream.cancel', stream })
  }

  private addDownload(stream: number, download: PendingDownload): void {
    const idle = new DownloadIdle(() => {
      if (this.session === null) return idle.progress()
      this.cancelDownload(
        stream,
        download.owner,
        linkError('timeout', 'The host download timed out'),
      )
    })
    this.downloads.set(stream, { ...download, idle, chunks: [], size: 0 })
    idle.progress()
  }

  private takeDownload(stream: number): Download | undefined {
    const download = this.downloads.get(stream)
    if (!download) return undefined
    this.downloads.delete(stream)
    download.idle.clear()
    this.syncKeepaliveWaiting()
    return download
  }

  private setState(state: LinkState): void {
    this.current = state
    for (const listener of this.stateListeners) {
      try {
        listener(state)
      } catch (error) {
        console.error('A connection listener failed', error)
      }
    }
  }

  private async connect(): Promise<void> {
    if (this.stopped || this.session || this.connecting || this.taking) return
    const gen = this.generation
    this.connecting = true
    const controller = new AbortController()
    this.dialing = { started: Date.now(), controller, routes: [] }
    let opened: Opened
    let route: LinkRoute
    const resume = this.resumeToken
      ? { token: this.resumeToken, received: this.acks.received }
      : null
    try {
      const routes = this.routes()
      this.dialing.routes = routes
      const preferred = this.options.preferredRelay?.() ?? null
      const tiered = routes.some((route) => route.tier !== undefined)
      const preferredHealthy = !tiered && preferred !== null && !this.times.isCoolingDown(preferred)
      const healthy = routes.filter((entry) => !this.times.isCoolingDown(entry.key))
      const primary = preferredHealthy
        ? routes.filter((entry) => !entry.relay || entry.key === preferred)
        : !tiered && healthy.length > 0
          ? healthy
          : routes
      const primaryKeys = new Set(primary.map((entry) => entry.key))
      const fallback = routes.filter((entry) => !primaryKeys.has(entry.key))
      try {
        ;({ opened, route } = await this.race(
          primary.length > 0 ? primary : routes,
          gen,
          controller.signal,
        ))
      } catch (primaryError) {
        if (
          this.isStale(gen) ||
          controller.signal.aborted ||
          fallback.length === 0 ||
          primaryError instanceof HandshakeDropped
        ) {
          throw primaryError
        }
        ;({ opened, route } = await this.race(fallback, gen, controller.signal))
      }
      this.dialing = null
      if (this.isStale(gen) || controller.signal.aborted) {
        opened.channel.close()
        opened.transport.close()
        this.connecting = false
        return void this.connect()
      }
      // Said on the winner alone, so a losing route never spends the token.
      void opened.channel
        .send(resume ? { ...this.options.hello, resume } : this.options.hello)
        .catch(() => opened.channel.close())
    } catch (error) {
      this.connecting = false
      this.dialing = null
      if (controller.signal.aborted) return void this.connect()
      if (this.isStale(gen)) return
      // The host took the WebSocket and dropped the handshake: it may not know this key now.
      if (
        !this.options.managedRoster &&
        error instanceof HandshakeDropped &&
        ++this.drops >= DROPS_UNKNOWN
      ) {
        return this.end('removed')
      }
      this.expireKept()
      return this.retry(
        null,
        this.options.managedRoster && error instanceof HandshakeDropped ? 'joined' : 'normal',
      )
    }
    this.drops = 0
    this.times.sample(route.key, opened.channel.handshakeMs)
    const untrackOpened = this.trackPending(() => {
      opened.channel.close()
      opened.transport.close()
    })
    let answer: Answer
    try {
      answer = await awaitWelcome(opened, WELCOME_TIMEOUT_MS, this.stopController.signal)
    } finally {
      untrackOpened()
    }
    this.connecting = false
    if (this.isStale(gen)) {
      opened.channel.close()
      opened.transport.close()
      return
    }
    if ('welcome' in answer) {
      return this.welcomed(opened, answer.welcome, answer.later, resume !== null, route)
    }
    const reason = answer.closing
    if (stops(reason)) {
      return this.end(reason)
    }
    this.expireKept()
    this.retry(reason)
  }

  private retry(
    reason: ClosingReason | null = null,
    mode: 'normal' | 'joined' | 'draining' = 'normal',
  ): void {
    if (this.stopped) return
    if (this.current.kind === 'connected' || this.current.kind === 'reconnecting') {
      this.setState({ kind: 'reconnecting', reason, kept: this.resumeToken !== null })
    }
    if (this.options.visible && !this.options.visible()) return
    const delay = (this.options.retryDelay ?? retryDelay)(
      ++this.failures,
      mode !== 'draining' && (this.resumeToken !== null || mode === 'joined'),
    )
    this.timer = setTimeout(() => {
      this.timer = null
      void this.connect()
    }, delay)
  }

  private end(reason: LinkStop): void {
    if (this.stopped) return
    this.stopped = true
    this.generation++
    if (!this.stopController.signal.aborted) {
      this.stopController.abort()
    }
    if (this.timer) {
      clearTimeout(this.timer)
      this.timer = null
    }
    this.compares.stop()
    this.acks.pause()
    if (this.keptTimer) {
      clearTimeout(this.keptTimer)
      this.keptTimer = null
    }
    this.closePendingAttempts()
    this.aside?.close()
    this.aside = null
    this.cancelRequests()
    this.setState({ kind: 'stopped', reason })
  }

  private cancelRequests(): void {
    this.resumeToken = null
    const ended = linkError('host_restarted', 'This browser no longer connects to the host')
    this.lose(ended)
    for (const outgoing of [...this.outgoing]) this.settle(outgoing).reject(ended)
  }

  /** `askedResume`: the hello named the last session, which the host may have kept. */
  private welcomed(
    opened: Opened,
    welcome: Welcome,
    later: Later[],
    askedResume: boolean,
    route: LinkRoute,
  ): void {
    if (this.stopped) {
      opened.channel.close()
      opened.transport.close()
      return
    }
    const session: Session = {
      ...opened,
      route,
      welcome,
      closing: null,
      keepalive: null,
      pingedAt: null,
    }
    if (welcome.protocol >= KEEPALIVE_VERSION) {
      const timings =
        this.options.keepalive ?? (route.relay ? DEVICE_RELAY_KEEPALIVE : DEVICE_KEEPALIVE)
      session.keepalive = new Keepalive({
        ...timings,
        ping: () => {
          session.pingedAt = Date.now()
          void session.channel.send({ type: 'ping' } satisfies Ping).catch(() => {})
        },
        earlyCompare: () => {
          if (this.session === session && !this.stopped) void this.compareEarly(session)
        },
        // Ended now as if the network went, so the link reconnects and resumes the session: a
        // stopped host never finishes the close.
        silent: () => {
          session.channel.close()
          this.ended(session)
        },
      })
    }
    const resumed = askedResume && welcome.resumed !== undefined
    if (this.keptTimer) clearTimeout(this.keptTimer)
    this.keptTimer = null
    // A move's welcome: the connection it left goes, the host having dropped it too.
    this.aside?.close()
    this.aside = null
    if (!resumed) {
      // The host has none of the last session, so what was in flight on it is lost.
      this.lose(linkError('host_restarted', 'The connection to the host ended'))
      this.nextId = 1
      if (this.current.kind === 'reconnecting' && this.current.kept) {
        this.setState({ ...this.current, kept: false })
      }
    }
    this.resumeToken = welcome.resume ?? null
    // Replay only requests from before this connection. Event and state listeners
    // can submit new ones synchronously once the session is installed.
    const waiting = [...this.outgoing]
    this.session = session
    this.syncKeepaliveWaiting(session)
    this.routeSince = Date.now()
    this.options.onRoute?.(route)
    this.options.onRtt?.(route, this.times.rtt(route.key) ?? opened.channel.handshakeMs)
    if (route.tier !== undefined && resumable(session) && this.resumeToken) {
      const selected = this.options.preferredRelay?.()
      this.compareSoon(
        selected && selected !== route.key && !this.times.isCoolingDown(selected) ? 0 : 60_000,
      )
    }
    for (const message of later.splice(0)) {
      if (message.kind === 'json') this.receive(session, message.value)
      else this.receiveBytes(session, message.stream, message.data)
    }
    // A multi-frame response can take longer than a ping timeout. It is not an ACK.
    opened.channel.onProgress?.(() => {
      if (this.session === session) session.keepalive?.heard()
    })
    opened.channel.onMessage((value) => this.receive(session, value))
    opened.channel.onBytes((stream, data) => this.receiveBytes(session, stream, data))
    void opened.channel.closed.then(() => this.ended(session))
    if (resumable(session) && this.paceMs !== 0) {
      this.send({ type: 'pace', ms: this.paceMs } satisfies Pace)
    }
    this.setState({ kind: 'connected', welcome })
    // The host read the requests up to the one it names; the rest go again, as new ones.
    const read = resumed ? welcome.resumed!.request : 0
    // What went and was not read is as old as what never went.
    for (const outgoing of waiting) {
      if (this.outgoing.has(outgoing) && outgoing.id !== null && outgoing.id > read)
        this.hold(outgoing)
    }
    this.held.release()
    for (const outgoing of waiting) {
      if (!this.outgoing.has(outgoing)) continue
      // Given up while the host was away: its answer is not wanted.
      if (outgoing.aborted) {
        this.settle(outgoing)
        continue
      }
      if (outgoing.id !== null && outgoing.id <= read) continue
      if (outgoing.id !== null) this.inFlight.delete(outgoing.id)
      outgoing.id = null
      void this.post(session, outgoing)
    }
  }

  private ended(session: Session): void {
    session.keepalive?.stop()
    if (this.session !== session) return
    this.session = null
    this.options.onRoute?.(null)
    this.acks.pause()
    const reason = session.closing
    if (stops(reason)) {
      return this.end(reason)
    }
    if (reason === null) {
      this.times.failed(session.route.key)
      this.options.onRouteFailed?.(session.route)
    }
    this.dropped(reason, resumable(session), session.draining)
  }

  /** The session's connection went: it is resumed when the host keeps it, or begun anew. */
  private dropped(reason: ClosingReason | null, resumes: boolean, draining = false): void {
    // A route that repeatedly welcomes and drops us must not get a fast retry every time.
    if (Date.now() - this.routeSince >= DEVICE_KEEPALIVE.quietMs) this.failures = 0
    // A host that says why ends the session; one that just went keeps it for a while.
    if (reason !== null || !resumes) this.resumeToken = null
    if (this.resumeToken === null) {
      this.lose(linkError('host_restarted', 'The connection to the host ended'))
    } else if (!this.keptTimer) {
      this.keptUntil = Date.now() + RESUME_MS
      this.keptTimer = setTimeout(() => {
        this.keptTimer = null
        this.expireKept()
      }, RESUME_MS)
    }
    // A planned restart takes longer than our first fast retry. Allow the controller
    // to sign back in, but keep the same resume token and the pending requests.
    this.retry(reason, draining ? 'draining' : 'normal')
  }

  /** Compares the routes after `delay`, once, however often it is asked meanwhile, the soonest. */
  private compareSoon(delay: number): void {
    if (!this.stopped) this.compares.soon(delay)
  }

  /** One comparison at a time: one asked while another runs gets false. */
  private compare(failing = false, earlySession?: Session): Promise<boolean> {
    if (this.comparing) return Promise.resolve(false)
    const comparing = this.compareNow(failing, earlySession).finally(() => {
      this.comparing = null
    })
    this.comparing = comparing
    return comparing
  }

  private compareEarly(session: Session): Promise<boolean> {
    return this.compare(false, session)
  }

  /**
   * Opens the other routes to a finished handshake each, for their round trips, and moves the
   * session to the best when it is clearly better by composite score. Respects a manually
   * selected relay route while keeping direct routes preferred over any relay.
   */
  private async compareNow(failing: boolean, earlySession?: Session): Promise<boolean> {
    const session = this.session
    if (this.stopped || this.connecting || this.taking || !session) return false
    if (!resumable(session) || this.resumeToken === null) return false
    const epoch = this.routeEpoch
    const tiered = session.route.tier !== undefined
    const preferred = this.options.preferredRelay?.() ?? null
    const suspect = failing || earlySession !== undefined
    const routes = this.routes()
    const currentTier = routes.find((r) => r.key === session.route.key)?.tier ?? Infinity
    if (tiered && !suspect) {
      if (this.options.visible?.() === false) return false
      if (routes.some((r) => r.key !== session.route.key && (r.tier ?? 0) <= currentTier)) {
        this.compareSoon(60_000)
      }
    }
    const allOthers = routes.filter((route) => {
      if (route.key === session.route.key) return false
      if (!tiered || suspect) return true
      if (this.times.isCoolingDown(route.key)) return false
      return (route.tier ?? 0) <= currentTier
    })
    const others =
      !tiered && !suspect && preferred !== null
        ? !session.route.relay || session.route.key === preferred
          ? allOthers.filter((route) => !route.relay)
          : allOthers.filter((route) => !route.relay || route.key === preferred)
        : allOthers
    if (others.length === 0) return false
    this.compares.started()
    const candidates = tiered ? others.slice(0, 3) : others
    const probed =
      tiered && suspect && candidates.length > 1
        ? await this.rescue(candidates)
        : await Promise.all(candidates.map((route) => this.probe(route)))
    const opened = probed.flatMap(({ opened, ...route }) => (opened ? [{ ...route, opened }] : []))
    for (const path of probed) {
      if (path.opened) this.times.sample(path.key, path.opened.channel.handshakeMs)
      else this.times.failed(path.key)
    }
    const current: PathRef = {
      key: session.route.key,
      relay: session.route.relay,
      penaltyMs:
        routes.find((r) => r.key === session.route.key)?.penaltyMs ?? session.route.penaltyMs ?? 0,
    }
    const effectiveFailing =
      failing || (earlySession === session && session.keepalive?.pingPending === true)
    const moving =
      this.session === session && !this.taking && !this.stopped && epoch === this.routeEpoch
    if (tiered && epoch !== this.routeEpoch) this.compareSoon(0)
    let target: (LinkRoute & { opened: Opened }) | null = null
    if (moving) {
      if (tiered && !effectiveFailing) {
        // Match the native failback dwell. A deliberate user selection can move immediately.
        const higher = opened.filter((r) => (r.tier ?? 0) < currentTier)
        if (
          higher.length &&
          (Date.now() - this.routeSince >= 60_000 ||
            currentTier === Infinity ||
            preferred === higher[0]?.key)
        ) {
          const bestTier = Math.min(...higher.map((r) => r.tier ?? 0))
          target =
            rankPaths(
              higher.filter((r) => r.tier === bestTier),
              this.times,
            )[0] ?? null
        }
        if (!target) {
          const best = rankPaths(
            opened.filter((r) => r.tier === currentTier),
            this.times,
          )[0]
          if (best && shouldMove(current, best, this.times, false)) target = best
        }
      } else if (!effectiveFailing && preferred !== null) {
        const directOpened = opened.filter((path) => !path.relay)
        if (directOpened.length > 0) {
          const rankedDirect: PathRef[] = rankPaths([current, ...directOpened], this.times)
          const bestDirect = directOpened.find((path) => path === rankedDirect[0])
          if (bestDirect && shouldMove(current, bestDirect, this.times, false)) {
            target = bestDirect
          }
        }
        if (!target && session.route.relay && session.route.key !== preferred) {
          // Manual switch to a different reachable relay bypasses MOVE_RATIO so selection applies immediately.
          target = opened.find((path) => path.key === preferred) ?? null
        }
      } else {
        const ranked: PathRef[] = rankPaths([current, ...opened], this.times)
        // Off a failing or unresponsive route, the best of the others will do.
        const best = opened.find(
          (path) => path === (effectiveFailing ? ranked.find((r) => r !== current) : ranked[0]),
        )
        target = best && shouldMove(current, best, this.times, effectiveFailing) ? best : null
      }
    }
    for (const path of opened) if (path !== target) path.opened.channel.close()
    if (!target) return false
    await this.move(target.opened, target)
    return true
  }

  /**
   * The relay region the route `key` goes through drains: a session on it moves to another route,
   * or leaves it and resumes elsewhere when none opens; any other connection through it leaves.
   */
  drained(key: string, leave: () => void): void {
    const session = this.session
    if (!session || session.route.key !== key || this.taking) return leave()
    if (this.options.managedRoster) session.draining = true
    this.times.failed(key)
    void (async () => {
      // A comparison under way may move the session already; a failing one follows it.
      while (this.comparing) await this.comparing
      const moved = this.session === session && (await this.compare(true))
      if (!moved && this.session === session) leave()
    })()
  }

  // A silent route has only the rest of its keepalive deadline. Waiting on
  // the slowest candidate can discard a perfectly usable resume token.
  private async rescue(candidates: LinkRoute[]): Promise<(LinkRoute & { opened: Opened })[]> {
    const controller = new AbortController()
    const abort = () => controller.abort()
    const timeout = setTimeout(abort, PROBE_TIMEOUT_MS)
    this.stopController.signal.addEventListener('abort', abort, { once: true })
    try {
      const { opened, route } = await this.race(candidates, this.generation, controller.signal)
      return [{ ...route, opened }]
    } catch {
      return []
    } finally {
      clearTimeout(timeout)
      this.stopController.signal.removeEventListener('abort', abort)
    }
  }

  /** A route's connection past its handshake, without a hello, or null within the probe's time. */
  private async probe(route: LinkRoute): Promise<LinkRoute & { opened: Opened | null }> {
    const gen = this.generation
    if (this.isStale(gen)) return { ...route, opened: null }
    let transport: Transport | null = null
    let untrackTransport: (() => void) | null = null
    const probe = new AbortController()
    const onStop = (): void => {
      probe.abort()
      transport?.close()
    }
    this.stopController.signal.addEventListener('abort', onStop, { once: true })
    const timer = setTimeout(onStop, PROBE_TIMEOUT_MS)
    try {
      transport = await untilAborted(
        () => route.dial(probe.signal),
        probe.signal,
        (late) => late.close(),
      )
      if (probe.signal.aborted || this.isStale(gen)) throw new Error('Too late')
      const dialed = transport
      untrackTransport = this.trackPending(() => dialed.close())
      const { opened } = await startDeviceChannel({
        transport,
        hostKey: this.options.hostKey,
        key: this.options.key,
        hello: null,
      })
      if (probe.signal.aborted || this.isStale(gen)) {
        void opened.then(
          (lateChannel) => lateChannel.close(),
          () => {},
        )
        throw new Error('Too late')
      }
      const channel = await untilAborted(
        () => opened,
        probe.signal,
        (late) => late.close(),
      )
      if (probe.signal.aborted || this.isStale(gen)) {
        channel.close()
        throw new Error('Too late')
      }
      return { ...route, opened: { channel, transport } }
    } catch {
      transport?.close()
      return { ...route, opened: null }
    } finally {
      untrackTransport?.()
      this.stopController.signal.removeEventListener('abort', onStop)
      clearTimeout(timer)
    }
  }

  /** Race authenticated handshakes. A lower tier starts after silence or immediately on failure. */
  private race(
    routes: LinkRoute[],
    gen: number,
    signal: AbortSignal,
  ): Promise<{ opened: Opened; route: LinkRoute }> {
    return new Promise((resolve, reject) => {
      if (this.isStale(gen)) return reject(aborted())
      if (routes.length === 0) return reject(new Error('No route to the host'))
      let remaining = routes.length
      let dropped = false
      let done = false
      // Tier scheduling adapted from https://github.com/KettuAI/Kettu/blob/v0.1.83/src/shared/remote/relay-device.ts
      const attempts = new Set<AbortController>()
      const groups = new Map<number, LinkRoute[]>()
      for (const route of routes) {
        const tier =
          route.tier === undefined
            ? 0
            : route.tier + (this.times.isCoolingDown(route.key) ? 1000 : 0)
        const group = groups.get(tier) ?? []
        group.push(route)
        groups.set(tier, group)
      }
      const tiers = [...groups.entries()]
        .sort(([a], [b]) => a - b)
        .flatMap(([, group]) => {
          if (group[0]?.tier === undefined) return [group]
          const sorted = rankPaths(group, this.times)
          const batches: LinkRoute[][] = []
          for (let i = 0; i < sorted.length; i += 3) batches.push(sorted.slice(i, i + 3))
          return batches
        })
      let timer: ReturnType<typeof setTimeout> | undefined
      let next = 0
      const finish = () => {
        done = true
        clearTimeout(timer)
        signal.removeEventListener('abort', onStop)
        for (const controller of attempts) controller.abort()
      }
      const onStop = (): void => {
        if (done) return
        finish()
        reject(aborted())
      }
      if (signal.aborted) return onStop()
      signal.addEventListener('abort', onStop, { once: true })
      const markFailed = (route: LinkRoute) => {
        if (route.tier === undefined) return
        this.times.failed(route.key)
        this.options.onRouteFailed?.(route)
      }
      // A relay can join but never deliver the host's first frame. In a single-route
      // workspace keep the slow transport viable and let one fresh handshake finish
      // first. Neither carries a hello, a resume token or an application request.
      const retrySilent = (route: LinkRoute) => {
        const deadline = Date.now() + WORKSPACE_HANDSHAKE_MS
        timer = setTimeout(() => {
          if (done || this.options.visible?.() === false) return
          const retry = this.routes().find((next) => next.key === route.key && next.relay)
          const budget = deadline - Date.now()
          if (!retry || budget <= 0) return
          remaining++
          tiers.push([retry])
          advance()
          if (done) return
          timer = setTimeout(() => {
            if (done) return
            finish()
            markFailed(route)
            reject(new HandshakeDropped())
          }, budget)
        }, RELAY_HEAD_START_MS)
      }
      const advance = () => {
        if (done || next >= tiers.length) return
        clearTimeout(timer)
        const index = next++
        const group = tiers[index]!
        let pending = group.length
        if (next < tiers.length) timer = setTimeout(advance, RELAY_HEAD_START_MS)
        for (const [rank, route] of group.entries()) {
          const controller = new AbortController()
          attempts.add(controller)
          void (async () => {
            let transport: Transport | null = null
            let untrackTransport: (() => void) | null = null
            try {
              if (route.tier !== undefined && rank > 0) {
                await new Promise<void>((resolve) => {
                  const delay = setTimeout(resolve, rank * 90)
                  controller.signal.addEventListener(
                    'abort',
                    () => {
                      clearTimeout(delay)
                      resolve()
                    },
                    { once: true },
                  )
                })
                if (done || controller.signal.aborted) return
              }
              transport = await dialTransport(
                (signal) => route.dial(signal),
                controller.signal,
                route.relay ? RELAY_DIAL_TIMEOUT_MS : DIAL_TIMEOUT_MS,
              )
              if (done || this.isStale(gen)) {
                transport.close()
                return
              }
              controller.signal.addEventListener('abort', () => transport?.close(), { once: true })
              const dialed = transport
              untrackTransport = this.trackPending(() => dialed.close())
              const { opened } = await startDeviceChannel({
                transport,
                hostKey: this.options.hostKey,
                key: this.options.key,
                hello: null,
              })
              if (done || this.isStale(gen)) {
                transport.close()
                void opened.then(
                  (lateChannel) => lateChannel.close(),
                  () => {},
                )
                return
              }
              if (
                index === 0 &&
                routes.length === 1 &&
                this.options.managedRoster &&
                this.failures === 0 &&
                route.relay &&
                route.tier !== undefined &&
                this.dialing?.controller.signal === signal
              )
                retrySilent(route)
              const channel = this.options.managedRoster
                ? await workspaceHandshake(opened, controller.signal)
                : await opened
              if (done || this.isStale(gen)) {
                channel.close()
                transport.close()
                return
              }
              attempts.delete(controller)
              finish()
              resolve({ opened: { channel, transport }, route })
            } catch (error) {
              transport?.close()
              if (done) return
              remaining--
              if (routes.length > 1 || remaining === 0) markFailed(route)
              if (error instanceof HandshakeDropped) dropped = true
              if (remaining === 0) {
                finish()
                reject(dropped ? new HandshakeDropped() : error)
              } else if (--pending === 0 && next === index + 1) advance()
            } finally {
              attempts.delete(controller)
              untrackTransport?.()
            }
          })()
        }
      }
      advance()
    })
  }

  /**
   * Moves the session to a connection past its handshake. From the hello on, the old connection
   * carries nothing of the session: the host sends again on the new one what came after what was
   * counted here, and says which requests it read. A move that fails takes the session back on
   * the old connection.
   */
  private async move(opened: Opened, route: LinkRoute): Promise<void> {
    const gen = this.generation
    const from = this.session
    const token = this.resumeToken
    if (this.isStale(gen) || !from || token === null) {
      opened.channel.close()
      opened.transport.close()
      return
    }
    this.taking = true
    from.keepalive?.stop()
    this.session = null
    this.acks.pause()
    this.aside = new AsideConnection(
      from.channel,
      { route: from.route, transport: from.transport },
      { ...(this.options.keepalive ? { timings: this.options.keepalive } : {}) },
    )
    void opened.channel
      .send({ ...this.options.hello, resume: { token, received: this.acks.received } })
      .catch(() => opened.channel.close())
    const untrackOpened = this.trackPending(() => {
      opened.channel.close()
      opened.transport.close()
    })
    let answer: Answer
    try {
      answer = await awaitWelcome(opened, WELCOME_TIMEOUT_MS, this.stopController.signal)
    } finally {
      untrackOpened()
    }
    this.taking = false
    if (this.isStale(gen)) {
      opened.channel.close()
      opened.transport.close()
      return
    }
    if ('welcome' in answer) return this.welcomed(opened, answer.welcome, answer.later, true, route)
    this.times.failed(route.key)
    this.options.onRouteFailed?.(route)
    this.fallBack(answer.closing)
  }

  /** A try to take the session over failed: the connection a move left takes it back, if open. */
  private fallBack(reason: ClosingReason | null): void {
    const aside = this.aside
    this.aside = null
    if (reason === null && aside?.open && this.resumeToken !== null) return void this.promote(aside)
    aside?.close()
    if (stops(reason)) {
      return this.end(reason)
    }
    this.dropped(reason, true)
  }

  /** Takes the session over on a connection kept aside; nothing shows a drop meanwhile. */
  private async promote(aside: Aside): Promise<void> {
    const gen = this.generation
    if (this.isStale(gen)) return aside.close()
    this.taking = true
    const opened: Opened = {
      channel: aside.promote(this.acks.received),
      transport: aside.via.transport,
    }
    const untrackOpened = this.trackPending(() => {
      opened.channel.close()
      opened.transport.close()
    })
    let answer: Answer
    try {
      answer = await awaitWelcome(opened, PROMOTE_TIMEOUT_MS, this.stopController.signal)
    } finally {
      untrackOpened()
    }
    this.taking = false
    if (this.isStale(gen)) {
      opened.channel.close()
      opened.transport.close()
      return
    }
    if ('welcome' in answer) {
      return this.welcomed(opened, answer.welcome, answer.later, true, aside.via.route)
    }
    this.fallBack(answer.closing)
  }

  /**
   * Gives up the session the host kept once it would keep it no longer, unless a try that names
   * it is under way, whose welcome says.
   */
  private expireKept(): void {
    if (this.resumeToken === null || this.session || this.connecting) return
    if (Date.now() < this.keptUntil) return
    this.resumeToken = null
    this.lose(linkError('host_restarted', 'The connection to the host ended'))
    if (this.current.kind === 'reconnecting') this.setState({ ...this.current, kept: false })
  }

  /**
   * The session is gone: the requests that went on it fail, as do the downloads; the ones that
   * never went wait for the next.
   */
  private lose(error: LinkError): void {
    this.closeP2pOffers()
    this.acks.reset()
    for (const outgoing of [...this.outgoing]) {
      if (outgoing.id !== null || settingsEdit(outgoing.method)) this.settle(outgoing).reject(error)
    }
    const downloads = [...this.downloads.values()]
    this.downloads.clear()
    this.syncKeepaliveWaiting()
    for (const { idle, reject } of downloads) {
      idle.clear()
      reject(error)
    }
  }

  /** Forgets an answered or failed request, for its caller to hear. */
  private settle(outgoing: Outgoing): Pending {
    this.outgoing.delete(outgoing)
    if (outgoing.id !== null) this.inFlight.delete(outgoing.id)
    this.syncKeepaliveWaiting()
    return outgoing.pending
  }

  private async post(session: Session, outgoing: Outgoing): Promise<void> {
    try {
      const params = await this.withUploads(session, outgoing.params, 0)
      // The connection went while uploading: the request goes again on the next one.
      if (this.session !== session || !this.outgoing.has(outgoing)) return
      const id = this.nextId++
      outgoing.id = id
      this.inFlight.set(id, outgoing)
      await session.channel.send({ type: 'request', id, method: outgoing.method, params })
    } catch (error) {
      if (this.session !== session || !this.outgoing.has(outgoing)) return
      this.settle(outgoing).reject(
        typeof error === 'object' && error !== null && 'code' in error
          ? (error as LinkError)
          : linkError('internal', (error as Error).message),
      )
    }
  }

  /** A copy of `value` with each binary value sent ahead as an upload and named in its place. */
  private async withUploads(session: Session, value: unknown, depth: number): Promise<unknown> {
    if (isBinary(value)) return { $stream: await this.upload(session, bytesOf(value)) }
    if (typeof value !== 'object' || value === null || depth >= MAX_DEPTH) return value
    if (Array.isArray(value)) {
      const copy: unknown[] = []
      for (const item of value) copy.push(await this.withUploads(session, item, depth + 1))
      return copy
    }
    const copy: Record<string, unknown> = {}
    for (const [key, item] of Object.entries(value)) {
      copy[key] = await this.withUploads(session, item, depth + 1)
    }
    return copy
  }

  private async upload(session: Session, bytes: Uint8Array): Promise<number> {
    const stream = this.nextUpload
    this.nextUpload += 2
    const { channel, transport } = session
    await channel.send({ type: 'stream.open', stream, size: bytes.length })
    for (let offset = 0; offset < bytes.length; offset += BYTES_PER_FRAME) {
      await channel.sendBytes(stream, bytes.subarray(offset, offset + BYTES_PER_FRAME))
      if (transport.buffered() > HIGH_WATER) await transport.drained()
      if (this.session !== session) throw linkError('host_restarted', 'The connection ended')
    }
    await channel.send({ type: 'stream.end', stream })
    return stream
  }

  private receive(session: Session, value: unknown): void {
    if (this.session !== session || typeof value !== 'object' || value === null) return
    if (session.keepalive) {
      session.keepalive.heard()
      const own = keepaliveMessage(value)
      if (own === 'ping') void session.channel.send({ type: 'pong' } satisfies Pong).catch(() => {})
      if (own === 'pong' && session.pingedAt !== null) {
        // A ping far slower than before: another route may do better now.
        if (this.times.sample(session.route.key, Date.now() - session.pingedAt) && !this.stopped) {
          this.compares.slow()
        }
        this.options.onRtt?.(session.route, this.times.rtt(session.route.key) ?? 0)
        session.pingedAt = null
      }
      if (own) return
    }
    if (isP2pMessage(value)) {
      const signal = parseP2p(value)
      if (signal) this.p2pOffers.get(signal.id)?.signal(signal)
      return
    }
    const message = value as Record<string, unknown>
    if (message.type !== 'closing' && resumable(session)) this.acks.counted()
    switch (message.type) {
      case 'response.stream':
        return this.streamedResponse(message)
      case 'response': {
        const outgoing = this.takeOutgoing(message.id)
        if (!outgoing) return
        return this.fieldResponse(message, outgoing)
      }
      case 'error': {
        const pending = this.takeOutgoing(message.id)?.pending
        if (!pending) return
        const error = message.error as Partial<PortError> | undefined
        pending.reject(
          typeof error?.code === 'string' && typeof error.message === 'string'
            ? linkError(error.code, error.message, error.data)
            : linkError('internal', 'The host sent a malformed error'),
        )
        return
      }
      case 'event': {
        const event = message.event as { type?: unknown } | undefined
        if (typeof event?.type !== 'string') return
        if (isHostAdminEvent(event)) return emit(this.adminListeners, event)
        if (event.type.startsWith('device.') || event.type.startsWith('devices.')) {
          return emit(this.deviceListeners, event)
        }
        if (event.type.startsWith('remoteDesktop.')) return emit(this.remoteDesktopListeners, event)
        const terminal = event.type.startsWith('terminal.')
        return emit(terminal ? this.terminalListeners : this.hostListeners, event)
      }
      case 'stream.end': {
        const download = this.takeDownload(message.stream as number)
        if (!download) return
        if (download.expected !== undefined && download.size !== download.expected) {
          return download.reject(linkError('internal', 'The streamed response was incomplete'))
        }
        download.resolve(joined(download.chunks, download.size))
        return
      }
      case 'stream.cancel': {
        const download = this.takeDownload(message.stream as number)
        if (!download) return
        const error = message.error as Partial<PortError> | undefined
        download.reject(
          linkError(
            typeof error?.code === 'string' ? error.code : 'internal',
            typeof error?.message === 'string' ? error.message : 'The host gave up a download',
          ),
        )
        return
      }
      case 'closing': {
        session.closing = parseClosing(message)?.reason ?? session.closing
        return
      }
    }
    for (const listener of this.messageListeners) listener(message)
  }

  private streamedResponse(message: Record<string, unknown>): void {
    const { stream, size, encoding } = message
    const outgoing = this.takeOutgoing(message.id)
    if (
      typeof stream !== 'number' ||
      !Number.isSafeInteger(stream) ||
      stream < 1 ||
      stream > 0xffffffff ||
      stream % 2 !== 0 ||
      this.downloads.has(stream)
    ) {
      outgoing?.pending.reject(linkError('internal', 'Invalid response stream'))
      return
    }
    if (
      !outgoing ||
      outgoing.aborted ||
      typeof size !== 'number' ||
      !Number.isSafeInteger(size) ||
      size <= 0 ||
      size > MAX_MESSAGE ||
      (encoding !== undefined && encoding !== 'deflate')
    ) {
      this.send({ type: 'stream.cancel', stream })
      outgoing?.pending.reject(linkError('internal', 'Invalid response stream header'))
      return
    }
    outgoing.streams.push(stream)
    this.addDownload(stream, {
      owner: outgoing.streams,
      expected: size,
      resolve: (bytes) => {
        void decodeChannelJson(new Uint8Array(bytes), encoding === 'deflate').then(
          (result) => outgoing.pending.resolve(result),
          () =>
            outgoing.pending.reject(
              linkError('internal', 'The streamed response could not be decoded'),
            ),
        )
      },
      reject: (error) => outgoing.pending.reject(error),
    })
    this.syncKeepaliveWaiting()
  }

  private receiveBytes(session: Session, stream: number, data: Uint8Array): void {
    if (this.session !== session) return
    session.keepalive?.heard()
    if (resumable(session)) this.acks.counted(data.length)
    const download = this.downloads.get(stream)
    if (!download || data.length === 0) return
    const { budget, expected } = download
    if (
      (expected !== undefined && data.length > expected - download.size) ||
      (budget !== undefined && data.length > budget.remaining)
    ) {
      return this.cancelDownload(
        stream,
        download.owner,
        linkError('internal', 'The host sent more bytes than allowed'),
      )
    }
    if (budget) budget.remaining -= data.length
    download.chunks.push(data.slice())
    download.size += data.length
    download.idle.progress()
  }

  private takeOutgoing(id: unknown): Outgoing | null {
    if (typeof id !== 'number') return null
    const outgoing = this.inFlight.get(id)
    if (!outgoing) return null
    // A reply proves both directions work. Keep a small backoff for a flaky
    // route, without carrying a long outage's retry budget into the next one.
    if (this.options.managedRoster && this.failures > 1) this.failures = 1
    this.settle(outgoing)
    return outgoing
  }

  private fieldResponse(message: Record<string, unknown>, outgoing: Outgoing): void {
    const { fields, valid } = downloadFields(
      message,
      outgoing.method,
      (stream) => this.downloads.has(stream),
      true,
    )
    if (!valid || outgoing.aborted) {
      for (const stream of fields.keys()) this.send({ type: 'stream.cancel', stream })
      outgoing.pending.reject(linkError('internal', 'The host sent an invalid field download'))
      return
    }
    if (fields.size === 0) {
      outgoing.pending.resolve(message.result)
      return
    }
    const owner = outgoing.streams
    const budget = { remaining: MAX_MESSAGE }
    const downloads: Promise<void>[] = []
    for (const [stream, { place, expected, file }] of fields) {
      owner.push(stream)
      downloads.push(
        new Promise((resolve, reject) => {
          this.addDownload(stream, {
            owner,
            ...(expected === undefined ? {} : { expected }),
            ...(file ? {} : { budget }),
            resolve: (bytes) => {
              place.holder[place.key] = bytes
              resolve()
            },
            reject,
          })
        }),
      )
    }
    this.syncKeepaliveWaiting()
    void Promise.all(downloads).then(
      () => outgoing.pending.resolve(message.result),
      (error: LinkError) => {
        for (const stream of owner) this.cancelDownload(stream, owner)
        outgoing.pending.reject(error)
      },
    )
  }
}

/** Whether the host keeps this session through a drop and hears acknowledgements. */
function resumable(session: Session): boolean {
  return session.welcome.protocol >= RESUME_VERSION
}

function emit<T>(listeners: ReadonlySet<(event: T) => void>, event: T): void {
  for (const listener of listeners) {
    try {
      listener(event)
    } catch (error) {
      console.error('A host event listener failed', error)
    }
  }
}

function joined(chunks: Uint8Array[], size: number): ArrayBuffer {
  const out = new Uint8Array(size)
  let offset = 0
  for (const chunk of chunks) {
    out.set(chunk, offset)
    offset += chunk.length
  }
  return out.buffer
}
