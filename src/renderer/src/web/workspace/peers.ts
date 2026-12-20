import { isRemoteDesktopRemoteMethod, type RemoteDesktopEvent } from '@shared/remote-desktop'
import { runtimePeers } from '@shared/remote/p2p'
import { hostRead } from '../host-read'
import type { HostEvent } from '@shared/agent-host'
import { isOtherHostMethod, type HostSessionChange } from '@shared/host-sessions'
import type { TuttiApi } from '@shared/ipc'
import { deviceId } from '@shared/remote/device'
import type { HostsStatus, HostStatus, RelayProblem } from '@shared/remote/hosts'
import { hello, HostLink, retryDelay, type Dial, type LinkRoute } from '@shared/remote/link'
import type { KeyPair } from '@shared/remote/noise'
import { BACKGROUND_PACE_MS, type Hello } from '@shared/remote/protocol'
import { decodeRelayBytes } from '@shared/remote/relay'
import { dialRelay } from '@shared/remote/relay-device'
import { webSocketTransport } from '@shared/remote/websocket-transport'
import { workspaceRelayAddress } from '@shared/remote/workspace'
import type { TerminalEvent } from '@shared/terminal-host'
import {
  WorkspaceError,
  computerLabels,
  type WorkspaceMachine,
  type WorkspaceSnapshot,
} from './api'
import type { WorkspaceSession } from './session'

const ROSTER_GRACE_MS = 12_000
const RELAY_TIMEOUT_MS = 15_000
const RESUME_GRACE_MS = 5_000

export function workspaceLinks(
  session: WorkspaceSession,
  machine: WorkspaceMachine,
  lifetime: AbortSignal,
  welcomed: () => boolean,
  onRelayResult?: (reason?: RelayProblem) => void,
) {
  const { router } = session
  const host = machine.relayId
  const durations = new Map<string, number>()
  let firstJoin: number | undefined
  let link: HostLink | undefined
  const via =
    (id: string, url: string, data = false): Dial =>
    async (attempt) => {
      const signal = attempt ? AbortSignal.any([lifetime, attempt]) : lifetime
      signal.throwIfAborted()
      // A freshly registered browser may reach a computer before its next roster refresh.
      if (!welcomed() && firstJoin !== undefined) {
        const wait = ROSTER_GRACE_MS - (performance.now() - firstJoin)
        if (wait > 0) {
          await new Promise<void>((resolve, reject) => {
            const timer = window.setTimeout(() => {
              signal.removeEventListener('abort', abort)
              resolve()
            }, wait)
            function abort() {
              window.clearTimeout(timer)
              reject(signal.reason)
            }
            signal.addEventListener('abort', abort, { once: true })
          })
        }
      }
      signal.throwIfAborted()
      const token = await session.relayToken().catch((error: unknown) => {
        if (!signal.aborted)
          onRelayResult?.(
            error instanceof WorkspaceError && error.status === 401 ? 'signed_out' : 'unreachable',
          )
        throw error
      })
      signal.throwIfAborted()
      void router.measure()
      await router.network.prepare(url)
      signal.throwIfAborted()
      const allowed = router.plan(host).find((n) => n.id === id && n.url === url)
      const credential = allowed && session.relayCredential(allowed, token)
      if (!credential) throw new Error('Relay is no longer authorized')
      const start = performance.now()
      const joined = await dialRelay({
        relays: [{ url, token: credential }],
        id: host,
        token: null,
        openSocket: (address) => {
          const relay = new URL(address).origin.replace(/^ws/, 'http')
          if (relay !== url) throw new Error('Unlisted relay')
          return router.network.open(
            url === router.primary ? workspaceRelayAddress(url, address) : address,
            url,
          )
        },
        timeoutMs: RELAY_TIMEOUT_MS,
        drained: () => {
          if (joined.kind !== 'joined') return
          const leave = () => joined.socket.close()
          if (link) link.drained(url, leave)
          else leave()
        },
        signal,
      })
      if (
        joined.kind === 'forbidden' ||
        (joined.kind === 'refused' && joined.reason === 'unauthorized')
      )
        session.forgetRelayToken()
      if (signal.aborted && joined.kind === 'joined') joined.socket.close()
      signal.throwIfAborted()
      if (!data)
        onRelayResult?.(
          joined.kind === 'offline'
            ? 'host_offline'
            : joined.kind === 'unreachable'
              ? 'unreachable'
              : joined.kind === 'forbidden'
                ? 'wrong_account'
                : undefined,
        )
      if (joined.kind !== 'joined') throw new Error(`Could not reach the computer: ${joined.kind}`)
      if (!data) durations.set(url, performance.now() - start)
      firstJoin ??= performance.now()
      return webSocketTransport(joined.socket, true, router.network.bufferType(joined.socket))
    }
  return {
    attach(current: HostLink) {
      link = current
      router.onPolicyChange((target, reset) => {
        if (!target || host === target) current.recheckRoutes(reset)
      }, lifetime)
    },
    options: {
      dial: via('main', router.primary),
      peers: runtimePeers(),
      bulk: async (signal?: AbortSignal) => {
        for (const path of router.plan(host, true)) {
          const timeout = AbortSignal.timeout(4500)
          try {
            return await via(
              path.id,
              path.url,
              true,
            )(signal ? AbortSignal.any([signal, timeout]) : timeout)
          } catch {
            if (signal?.aborted || lifetime.aborted) break
          }
        }
        throw new Error('No available file route')
      },
      routes: (): LinkRoute[] =>
        router.plan(host).map(({ id, url, tier, penaltyMs }) => ({
          penaltyMs,
          key: url,
          tier,
          relay: true,
          dial: via(id, url),
        })),
      preferredRelay: () => router.plan(host).find((n) => n.tier === -1)?.url ?? null,
      onRtt: (route: LinkRoute, ms: number) => router.sample(host, route.key, ms),
      onRouteFailed: (route: LinkRoute) => router.failed(host, route.key),
      onRoute: (route: LinkRoute | null) => {
        router.connected(host, route?.key, route ? durations.get(route.key) : undefined)
        if (route) onRelayResult?.()
      },
    },
  }
}

type HostApi = TuttiApi['hosts']
type Peer = {
  machine: WorkspaceMachine
  link: HostLink
  abort: AbortController
  status: HostStatus
  recovery?: { since: number; timer: number; pending: AbortController }
}

// Bridge the account's other computers to the same per-host requests, path mapping and
// session store used by the desktop client. Only the account roster can introduce a link.
export function workspacePeers(
  primary: WorkspaceMachine | null,
  session: WorkspaceSession,
  key: KeyPair,
  client: Hello['client'],
  account: string,
  signal: AbortSignal,
) {
  const peers = new Map<string, Peer>()
  const changed = new Set<Parameters<HostApi['onChanged']>[0]>()
  const sessions = new Set<Parameters<HostApi['onSession']>[0]>()
  let self: HostsStatus['self'] = {
    name: primary?.name ?? '',
    platform: 'linux',
    version: '',
    model: '',
  }
  let label = primary?.name ?? ''
  const status = (): HostsStatus => ({
    self,
    hosts: Array.from(peers.values(), (p) => p.status),
    plainTextKey: false,
    keyFailed: false,
  })
  function publish() {
    const value = status()
    for (const notify of changed) notify(value)
  }
  function send(id: string, change: HostSessionChange) {
    for (const notify of sessions) notify(id, change)
  }
  function finishRecovery(peer: Peer, resumed: boolean) {
    const recovery = peer.recovery
    if (!recovery) return
    delete peer.recovery
    window.clearTimeout(recovery.timer)
    // Requests made during the gap may only run on the original session.
    if (!resumed) recovery.pending.abort()
  }
  function drop(id: string, peer: Peer) {
    peers.delete(id)
    finishRecovery(peer, false)
    peer.abort.abort()
    peer.link.stop()
    if (peer.status.connection.state === 'online') send(id, { kind: 'closed' })
  }

  function connect(id: string, machine: WorkspaceMachine, name: string) {
    const abort = new AbortController()
    const hostKey = decodeRelayBytes(machine.hostKey)!
    let welcomed = false
    let failure: RelayProblem | undefined
    const routing = workspaceLinks(
      session,
      machine,
      abort.signal,
      () => welcomed,
      (failed) => {
        failure = failed
      },
    )
    const link = new HostLink({
      ...routing.options,
      hostKey,
      key,
      hello: hello(client, undefined, account),
      retryDelay(failures, resuming) {
        // HostLink stays in its initial connecting state until its first welcome.
        const { connection } = peer.status
        if (
          !abort.signal.aborted &&
          (connection.state === 'connecting' ||
            (connection.state === 'offline' && connection.relay !== failure))
        ) {
          peer.status = {
            ...peer.status,
            connection: failure ? { state: 'offline', relay: failure } : { state: 'offline' },
          }
          publish()
        }
        return retryDelay(failures, resuming)
      },
      visible: () => document.visibilityState === 'visible',
    })
    routing.attach(link)
    const peer: Peer = {
      machine,
      link,
      abort,
      status: {
        id,
        publicKey: btoa(String.fromCharCode(...hostKey)),
        name,
        platform: 'linux',
        version: '',
        addresses: [],
        relay: {
          id: machine.relayId,
          urls: [session.router.primary],
        },
        deviceName: '',
        addedAt: Date.now(),
        lastOnlineAt: null,
        removed: false,
        account,
        clientId: machine.id,
        connection: { state: 'connecting' },
      },
    }
    peers.set(id, peer)
    const online = () => peers.get(id) === peer && peer.status.connection.state === 'online'
    function disconnected(connection: HostStatus['connection']) {
      const wasOnline = online()
      const lastOnlineAt = wasOnline
        ? (peer.recovery?.since ?? Date.now())
        : peer.status.lastOnlineAt
      finishRecovery(peer, false)
      if (
        !wasOnline &&
        peer.status.connection.state === connection.state &&
        !(
          connection.state === 'offline' &&
          peer.status.connection.state === 'offline' &&
          connection.relay !== peer.status.connection.relay
        )
      )
        return
      peer.status = { ...peer.status, lastOnlineAt, connection }
      publish()
      if (wasOnline) send(id, { kind: 'closed' })
    }
    link.onState((state) => {
      if (abort.signal.aborted || state.kind === 'connecting') return
      const wasOnline = online()
      // A kept session replays missed events before its next connected notification.
      // Keep its subscriptions alive, but never extend the grace period on retries.
      if (state.kind === 'reconnecting' && state.kept && wasOnline) {
        peer.recovery ??= {
          since: Date.now(),
          pending: new AbortController(),
          timer: window.setTimeout(
            () => disconnected({ state: 'offline', relay: failure }),
            RESUME_GRACE_MS,
          ),
        }
        return
      }
      if (state.kind === 'connected') {
        const { welcome } = state
        if (welcome.account !== account || welcome.clientId !== machine.id) {
          drop(id, peer)
          publish()
          return
        }
        welcomed = true
        finishRecovery(peer, welcome.resumed !== undefined)
        peer.status = {
          ...peer.status,
          platform: welcome.host.platform,
          version: welcome.host.version,
          lastOnlineAt: Date.now(),
          deviceName: welcome.device.name,
          connection: {
            state: 'online',
            ...session.router.connection(machine.relayId),
            features: welcome.features,
            ...(welcome.terminal ? { terminal: true } : {}),
          },
        }
        publish()
        if (!wasOnline) send(id, { kind: 'open' })
      } else {
        disconnected(
          state.kind === 'stopped'
            ? { state: 'stopped', reason: state.reason }
            : { state: 'offline', relay: failure },
        )
      }
    })
    link.onHostEvent((event) => {
      if (online()) send(id, { kind: 'event', event: event as HostEvent })
    })
    link.onRemoteDesktopEvent((event) => {
      if (online()) send(id, { kind: 'event', event: event as RemoteDesktopEvent })
    })
    link.onTerminalEvent((event) => {
      if (online()) send(id, { kind: 'event', event: event as TerminalEvent })
    })
    link.onMessage((message) => {
      if (!online()) return
      if (message.type === 'resync') send(id, { kind: 'resync' })
      if (message.type === 'terminals.restarted' && Array.isArray(message.ids)) {
        send(id, { kind: 'terminals-restarted', ids: message.ids })
      }
      const connection = peer.status.connection
      if (message.type === 'terminal' && connection.state === 'online') {
        const rest = { ...connection }
        delete rest.terminal
        peer.status = {
          ...peer.status,
          connection: message.allowed ? { ...rest, terminal: true } : rest,
        }
        publish()
      }
    })
    link.setPace(document.hidden ? BACKGROUND_PACE_MS : 0)
    link.start()
  }

  // A focus refresh can overlap a roster poll while device IDs are being derived.
  // Apply snapshots in order so each host has at most one live link.
  let sync = Promise.resolve()
  function reconcile(snapshot: WorkspaceSnapshot) {
    const next = sync.then(() => applyRoster(snapshot))
    sync = next.catch(() => {})
    return next
  }

  async function applyRoster(snapshot: WorkspaceSnapshot) {
    if (signal.aborted || snapshot.account.id !== account) return
    const machines = new Map(snapshot.machines.map((m) => [m.id, m]))
    const labels = computerLabels(snapshot.machines)
    let dirty = false
    for (const [id, peer] of peers) {
      const machine = machines.get(peer.machine.id)
      if (
        !machine ||
        peer.machine.hostKey !== machine.hostKey ||
        peer.machine.relayId !== machine.relayId ||
        peer.machine.deviceKey !== machine.deviceKey
      ) {
        drop(id, peer)
        dirty = true
      } else {
        const name = labels.get(machine.id)!
        if (name !== peer.status.name) {
          peer.status = { ...peer.status, name }
          dirty = true
        }
        const connection = peer.status.connection
        if (connection.state === 'online' && 'relay' in connection) {
          const route = session.router.connection(machine.relayId)
          if (
            route.region &&
            route.relay === connection.relay &&
            route.region !== connection.region
          ) {
            peer.status = { ...peer.status, connection: { ...connection, ...route } }
            dirty = true
          }
        }
        machines.delete(machine.id)
      }
    }
    if (primary) {
      if (!self.hostId) {
        const key = decodeRelayBytes(primary.hostKey)
        if (key) {
          const hostId = await deviceId(key)
          if (signal.aborted) return
          self = { ...self, hostId }
          dirty = true
        }
      }
      machines.delete(primary.id)
      label = labels.get(primary.id) ?? primary.name
    }
    if (self.name !== label) {
      self = { ...self, name: label }
      dirty = true
    }
    for (const machine of machines.values()) {
      const id = await deviceId(decodeRelayBytes(machine.hostKey)!)
      if (signal.aborted) return
      if (peers.has(id)) continue
      connect(id, machine, labels.get(machine.id)!)
      dirty = true
    }
    if (dirty) publish()
  }

  let lastWake = -Infinity
  const wake = () => {
    const now = performance.now()
    const probe = !document.hidden && now - lastWake >= 400
    if (probe) lastWake = now
    for (const { link } of peers.values()) {
      link.setPace(document.hidden ? BACKGROUND_PACE_MS : 0)
      if (probe) link.wake()
    }
  }
  window.addEventListener('online', wake, { signal })
  window.addEventListener('pageshow', wake, { signal })
  window.addEventListener('focus', wake, { signal })
  const network = (navigator as Navigator & { connection?: EventTarget }).connection
  network?.addEventListener('change', wake, { signal })
  document.addEventListener('visibilitychange', wake, { signal })
  signal.addEventListener(
    'abort',
    () => {
      for (const [id, peer] of peers) drop(id, peer)
      changed.clear()
      sessions.clear()
    },
    { once: true },
  )

  function api(base: HostApi, main?: HostLink): HostApi {
    session.updateLink = (target) => {
      const matches = (m: WorkspaceMachine) =>
        m.id === target.id &&
        m.hostKey === target.hostKey &&
        m.relayId === target.relayId &&
        m.deviceKey === target.deviceKey
      if (primary && matches(primary)) return main
      return Array.from(peers.values()).find((peer) => matches(peer.machine))?.link
    }
    main?.onState((state) => {
      if (state.kind !== 'connected') return
      self = { ...self, ...state.welcome.host, name: label }
      publish()
    })
    return {
      ...base,
      status: async () => status(),
      onChanged(listener) {
        changed.add(listener)
        listener(status())
        return () => changed.delete(listener)
      },
      onSession(listener) {
        sessions.add(listener)
        for (const [id, peer] of peers) {
          if (peer.status.connection.state === 'online') listener(id, { kind: 'open' })
        }
        return () => sessions.delete(listener)
      },
      async request(id, method, params) {
        const peer = peers.get(id)
        if (!peer || peer.status.connection.state !== 'online' || !isOtherHostMethod(method)) {
          throw new Error('The selected computer is unavailable')
        }
        if (isRemoteDesktopRemoteMethod(method) && method !== 'remoteDesktop.status')
          throw new Error('Remote desktop requires a direct connection')
        const request = new AbortController()
        const cancel = () => request.abort()
        const pending = peer.recovery?.pending.signal
        pending?.addEventListener('abort', cancel, { once: true })
        peer.abort.signal.addEventListener('abort', cancel, { once: true })
        try {
          return await hostRead(peer.link, method, params, request.signal)
        } finally {
          pending?.removeEventListener('abort', cancel)
          peer.abort.signal.removeEventListener('abort', cancel)
        }
      },
      async retry() {
        if (main?.state.kind === 'reconnecting') main.wake()
        for (const peer of peers.values()) {
          if (peer.recovery || peer.status.connection.state === 'offline') peer.link.wake()
        }
      },
    }
  }
  function peerLink(id: string) {
    const peer = peers.get(id)
    if (!peer || peer.status.connection.state !== 'online' || peer.abort.signal.aborted)
      throw new Error('The selected computer is unavailable')
    return peer.link
  }
  return { reconcile, api, peerLink }
}
