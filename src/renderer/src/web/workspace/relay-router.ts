import {
  TUTTI_ORIGIN,
  WORKSPACE_RELAY_PATH,
  type WorkspaceGrant,
  type WorkspaceRoute,
} from '@shared/remote/workspace'
import { RelayNetwork } from './relay-network'
import { readJson, writeJson } from '@renderer/lib/storage'

interface Sample {
  at: number
  rtt: number
}
const MAX_AGE = 90_000

// Never store grants in localStorage. Measurements are shared by the computers in one
// signed-in browser, but last-good routes and failures are specific to each computer.
export class WorkspaceRouter {
  readonly network = new RelayNetwork()
  private readonly times = new Map<string, Sample>()
  private readonly failed = new Map<string, number>()
  private readonly joined = new Map<string, { url: string; ms: number; at: number }>()
  private readonly preference: string
  private lastProbe = -Infinity
  private pending?: Promise<void>
  private catalog: WorkspaceRoute[]
  constructor(account: string, routes: WorkspaceRoute[]) {
    this.preference = 'tutti.workspace.route.' + account
    this.catalog = routes
    this.network.update(routes)
  }
  get primary() {
    return window.tutti?.workspaceRequest ? TUTTI_ORIGIN : location.origin
  }
  get preferred() {
    const id = readJson<string>(this.preference, '')
    return id === 'main' || this.catalog.some((r) => r.id === id) ? id : ''
  }
  select(id: string) {
    writeJson(this.preference, id)
  }
  update(routes: WorkspaceRoute[]) {
    const changed =
      routes.length !== this.catalog.length || routes.some((r, i) => r.id !== this.catalog[i]?.id)
    this.catalog = routes
    this.network.update(routes)
    if (changed) this.lastProbe = -Infinity
    return changed
  }
  online(host: string) {
    return this.catalog.some((r) => r.hosts[host] !== undefined)
  }
  selected(host: string) {
    return this.joined.get(host)
  }
  latency(url: string) {
    const sample = this.times.get(url)
    return sample && performance.now() - sample.at < MAX_AGE ? sample.rtt : undefined
  }
  async measure(force = false) {
    if (this.pending) return this.pending
    if (
      window.tutti?.workspaceRequest ||
      !this.catalog.length ||
      (!force && performance.now() - this.lastProbe < MAX_AGE)
    )
      return
    this.lastProbe = performance.now()
    this.pending = Promise.all(
      [this.primary, ...this.catalog.map((r) => r.url)].map(async (url) => {
        const start = performance.now()
        try {
          const path = url === this.primary ? WORKSPACE_RELAY_PATH : ''
          const response = await this.network.ping(url + path + '/v1/ping', {
            cache: 'no-store',
            credentials: 'omit',
            redirect: 'error',
            signal: AbortSignal.timeout(2500),
          })
          if (response.status !== 204) return
          this.times.set(url, { at: performance.now(), rtt: Math.round(performance.now() - start) })
        } catch {
          this.times.delete(url)
        }
      }),
    )
      .then(() => {})
      .finally(() => {
        this.pending = undefined
      })
    return this.pending
  }

  plan(host: string, grants: WorkspaceGrant[], token: string, mainRtt = 100) {
    const primary = this.primary
    const previous = this.joined.get(host)
    const now = performance.now()
    const preferred = this.preferred
    const score = (id: string, url: string, priority: number, rtt: number, online: boolean) => {
      const recent = previous?.url === url && now - previous.at < 300_000
      const delay = this.latency(url) ?? (recent ? Math.min(previous.ms / 3, 500) : 120)
      return (this.failed.get(host + url) ?? 0) > now
        ? 100000 + delay
        : id === preferred
          ? -10000
          : delay + rtt + priority * 2 + (online ? 0 : 500) - (recent ? 50 : 0)
    }
    const choices = [{ url: primary, token, rank: score('main', primary, 50, mainRtt, true) }]
    for (const grant of grants) {
      const node = this.catalog.find((r) => r.id === grant.id && r.url === grant.url)
      if (!node) continue
      const leg = node.hosts[host] ?? grant.hosts[host]
      if (leg === undefined) continue
      choices.push({
        url: grant.url,
        token: grant.token,
        rank: score(node.id, node.url, node.priority, leg, node.online),
      })
    }
    return choices.sort((a, b) => a.rank - b.rank)
  }
  miss(host: string, url: string) {
    this.failed.set(host + url, performance.now() + 30_000)
  }
  win(host: string, url: string, ms: number) {
    this.failed.delete(host + url)
    this.joined.set(host, { url, ms: Math.round(ms), at: performance.now() })
  }
}
