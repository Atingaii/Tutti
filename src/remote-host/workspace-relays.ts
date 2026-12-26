import type { KnownHost } from '@shared/remote/hosts'
import { RECENT_DROP_COOLDOWN_MS, type PathTimes } from '@shared/remote/paths'
import { RELAY_CLOSE, TOKEN_GRACE_MS } from '@shared/remote/relay'
import { dialRelay } from '@shared/remote/relay-device'
import { RelayHost, type RelayHostOptions } from '@shared/remote/relay-host'
import { webSocketTransport } from '@shared/remote/websocket-transport'
import {
  workspaceCandidates,
  workspaceGrants,
  workspaceLegs,
  type WorkspaceBinding,
  type WorkspaceGrant,
} from '@shared/remote/workspace'
import type { RegionDrained, RelayClient } from './client'
import type { DataLaneRelayPolicy } from './data-lane'
import { pathKey, RelayMissed, type RelayRoute } from './dial'

type Peer = { id: string; relayId: string; hostKey: string }
type Endpoint = { id: string; url: string }

interface WorkspaceDial {
  client: RelayClient
  relayId: string
  host(): KnownHost | null
  selection(): string
  timeoutMs: number
  drained?: RegionDrained
  times?: PathTimes
  data?: DataLaneRelayPolicy
}

// Limit the head start of a silent path. An explicit refusal advances immediately.
const WORKSPACE_STAGGER_MS = 250

// The account service backdates edge tickets by the verifier's grace period.
// Only the relay can verify the signature. Reject misplaced credentials before sending.
function edgeExpiry(token: string, binding: WorkspaceBinding): number {
  try {
    const claims = JSON.parse(Buffer.from(token.split('.')[1]!, 'base64url').toString())
    if (
      claims.k === 'edge' &&
      claims.a === binding.accountId &&
      claims.f === binding.familyId &&
      Number.isSafeInteger(claims.e)
    )
      return claims.e + TOKEN_GRACE_MS
  } catch {
    return 0
  }
  return 0
}

export class WorkspaceRelays {
  private readonly controls = new Map<string, RelayHost>()
  private readonly cooldown = new Map<string, number>()
  private grants: (WorkspaceGrant & { expires: number })[] = []
  private mainLegs: Record<string, number> = {}
  private peers = new Map<string, Peer>()
  private until = 0

  constructor(
    private readonly options: Pick<RelayHostOptions, 'openSocket' | 'openControlSocket' | 'log'> & {
      key: RelayHostOptions['key'] | null
      binding: WorkspaceBinding
      primaryRtt(): number | null | undefined
      available(ids: ReadonlySet<string>): void
      accepted(socket: WebSocket, id: string): void
    },
  ) {}

  resume(): void {
    this.cooldown.clear()
    if (Date.now() < this.until) {
      for (const host of this.controls.values()) host.resume()
    }
  }

  legs(): Record<string, number> {
    const legs: Record<string, number> = {}
    for (const [id, host] of this.controls) {
      const leg = host.legs()[0]
      if (leg) legs[id] = Math.round(leg.hostRtt ?? 100)
    }
    return legs
  }

  update(value: unknown, mainLegs?: unknown, members: readonly Peer[] = [], until = 0): void {
    const { binding } = this.options
    const now = Date.now()
    this.until = until
    this.peers = new Map(
      members.map((m) => [Buffer.from(m.hostKey, 'base64url').toString('base64'), m]),
    )
    this.mainLegs = workspaceLegs(mainLegs)
    const signingKey = this.options.key
    const grants = signingKey && now < until ? workspaceGrants(value) : []
    const previous = this.grants
    this.grants = grants.flatMap((grant) => {
      const expires = edgeExpiry(grant.token, binding)
      if (
        grant.url === binding.origin ||
        expires <= now ||
        grants.some((other) => other !== grant && other.token === grant.token)
      )
        return []
      return [{ ...grant, expires }]
    })
    for (const [key, expires] of this.cooldown) {
      if (!until || expires <= now) this.cooldown.delete(key)
    }
    for (const [id, host] of this.controls) {
      if (!this.grants.some((r) => r.id === id && r.url === host.options.main)) {
        host.stop()
        this.controls.delete(id)
      }
    }
    if (!signingKey) return
    const appeared = new Set<string>()
    for (const { id, url, name, token, hosts, online } of this.grants) {
      const before = previous.find((g) => g.id === id && g.url === url)
      for (const peer of Object.keys(hosts)) {
        if (before?.hosts[peer] === undefined || (online && !before.online)) appeared.add(peer)
      }
      let host = this.controls.get(id)
      if (!host) {
        host = new RelayHost({
          ...this.options,
          id: binding.relayId,
          key: signingKey,
          main: url,
          accepted: (socket) => this.options.accepted(socket, id),
          own: { id, url, name },
          // Presence comes from the authenticated roster. Do not expose device names to edges.
          fetchInfo: async () => null,
          changed: () => {},
          timings: { pingMs: 20000, pongMs: 6500 },
        })
        this.controls.set(id, host)
        host.start()
      }
      host.setToken(token)
    }
    if (appeared.size) this.options.available(appeared)
  }

  private matches({ client, host, relayId }: WorkspaceDial): boolean {
    const current = host()
    if (!current || current.removed || current.relay?.id !== relayId) return false
    const peer = this.peers.get(current.publicKey)
    const { binding } = this.options
    return (
      Date.now() < this.until &&
      client.workspace?.() === this &&
      client.main === binding.origin &&
      current.account === binding.accountId &&
      peer?.relayId === relayId &&
      peer.id === current.clientId
    )
  }

  private credential(dial: WorkspaceDial, endpoint: Endpoint): string | null {
    const fixed = dial.selection()
    if ((fixed && fixed !== 'fixed:' + endpoint.id) || !this.matches(dial)) return null
    const token = dial.client.token()
    if (!token) return null
    if (endpoint.id === 'main') return endpoint.url === this.options.binding.origin ? token : null
    const grant = this.grants.find((g) => g.id === endpoint.id && g.url === endpoint.url)
    if (
      !grant ||
      grant.expires <= Date.now() ||
      grant.hosts[dial.relayId] === undefined ||
      grant.token === token
    )
      return null
    return grant.token
  }

  plan(dial: WorkspaceDial) {
    const { relayId, times, data } = dial
    if (!this.matches(dial) || !dial.client.token()) return null
    const primary = this.options.binding.origin
    const now = Date.now()
    const grants = this.grants.filter((g) => g.expires > now)
    const cooling = (url: string) =>
      (this.cooldown.get(relayId + ' ' + url) ?? 0) > now ||
      !!times?.isCoolingDown(pathKey({ relay: url }))
    const candidates = workspaceCandidates(primary, relayId, grants, dial.selection(), {
      mainRtt: this.mainLegs[relayId],
      latency: (url) => {
        if (url === primary) return this.options.primaryRtt() ?? undefined
        const grant = grants.find((g) => g.url === url)
        return grant ? (this.controls.get(grant.id)?.legs()[0]?.hostRtt ?? undefined) : undefined
      },
      bulk: !!data,
    })
      .filter((entry) => data !== 'no-official' && (data !== 'no-main' || entry.id !== 'main'))
      .sort((a, b) => Number(cooling(a.url)) - Number(cooling(b.url)))

    return {
      candidates,
      route: (only?: Endpoint) =>
        this.route(dial, only ? candidates.filter((c) => c === only) : candidates),
    }
  }

  private route(dial: WorkspaceDial, endpoints: Endpoint[]): RelayRoute {
    const { client, relayId, timeoutMs, drained } = dial
    const key = (url: string) => relayId + ' ' + url
    return async (signal) => {
      let joined: WebSocket | null = null
      let primaryToken: string | null = null
      const cool = (url: string) =>
        this.cooldown.set(key(url), Date.now() + RECENT_DROP_COOLDOWN_MS)
      // An account update can withdraw a candidate while it waits for TLS or
      // another relay's head start. Resolve its credential again at socket open.
      const result = await dialRelay({
        id: relayId,
        relays: endpoints.map((endpoint) => ({
          url: endpoint.url,
          workspaceBridge:
            !dial.data &&
            endpoint.id === 'main' &&
            endpoint.url === this.options.binding.origin &&
            process.env.TUTTI_WORKSPACE_BRIDGE !== '0',
          credential: () => {
            const token = this.credential(dial, endpoint)
            if (endpoint.id === 'main') primaryToken = token
            return token
          },
        })),
        token: null,
        openSocket: (address) => {
          const url = new URL(address).origin.replace(/^ws/, 'http')
          const endpoint = endpoints.find((e) => e.url === url)
          if (!endpoint || !this.credential(dial, endpoint))
            throw new Error('Workspace relay withdrawn')
          if (endpoint.id !== 'main') return this.options.openSocket(address)
          const socket = client.openSocket(address)
          socket.addEventListener('close', (event) => {
            if (
              event.code === RELAY_CLOSE.unauthorized &&
              primaryToken &&
              primaryToken === client.token()
            )
              client.unauthorized?.(primaryToken)
          })
          return socket
        },
        timeoutMs,
        staggerMs: WORKSPACE_STAGGER_MS,
        signal,
        attempted: (url, outcome) => {
          if (outcome !== 'joined') return cool(url)
          this.cooldown.delete(key(url))
          // A silent earlier attempt loses the race without reporting a close.
          for (const endpoint of endpoints) {
            if (endpoint.url === url) break
            cool(endpoint.url)
          }
        },
        drained: (url) => {
          cool(url)
          if (drained) drained(url, () => joined?.close())
          else joined?.close()
        },
      })
      if (result.kind !== 'joined') {
        if (result.kind === 'aborted') throw new Error('Dialing is over')
        throw new RelayMissed(
          result.kind === 'offline'
            ? 'host_offline'
            : result.kind === 'forbidden'
              ? 'wrong_account'
              : 'unreachable',
        )
      }
      joined = result.socket
      const winner = endpoints.find((endpoint) => endpoint.url === result.relay)!
      if (signal.aborted || !this.credential(dial, winner)) {
        joined.close()
        throw new RelayMissed('unreachable')
      }
      return {
        transport: await webSocketTransport(joined, true),
        relay: result.relay,
        own: false,
      }
    }
  }
}
