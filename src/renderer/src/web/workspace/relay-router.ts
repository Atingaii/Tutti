import {
  TUTTI_ORIGIN,
  WORKSPACE_RELAY_PATH,
  workspaceCandidates,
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
  private readonly updates = new Set<() => void>()
  private readonly listeners = new Set<() => void>()
  private selection: string
  private readonly joined = new Map<string, { url: string; ms: number; at: number }>()
  private readonly preference: string
  private lastProbe = -Infinity
  private pending?: Promise<void>
  private catalog: WorkspaceRoute[]
  constructor(account: string, routes: WorkspaceRoute[]) {
    this.preference = 'tutti.workspace.route.' + account
    const stored = readJson<unknown>(this.preference, '')
    this.selection = typeof stored === 'string' ? stored : ''
    this.catalog = routes
    this.network.update(routes)
  }
  get primary() {
    return window.tutti?.workspaceRequest ? TUTTI_ORIGIN : location.origin
  }
  get preferred() {
    return this.selection
  }

  select(id: string) {
    this.selection = id
    writeJson(this.preference, id)
    this.changed()
  }

  subscribe = (fn: () => void) => {
    this.listeners.add(fn)
    return () => {
      this.listeners.delete(fn)
    }
  }

  onPolicyChange(fn: () => void, signal: AbortSignal) {
    if (signal.aborted) return
    this.updates.add(fn)
    signal.addEventListener('abort', () => this.updates.delete(fn), { once: true })
  }

  private changed() {
    for (const notify of this.listeners) notify()
    for (const recheck of this.updates) recheck()
  }

  update(routes: WorkspaceRoute[]) {
    const previous = this.catalog
    const changed =
      routes.length !== previous.length ||
      routes.some((r, i) => {
        const old = previous[i]
        if (
          !old ||
          r.id !== old.id ||
          r.url !== old.url ||
          r.priority !== old.priority ||
          r.online !== old.online
        )
          return true
        const hosts = Object.keys(r.hosts)
        return (
          hosts.length !== Object.keys(old.hosts).length ||
          hosts.some((host) => old.hosts[host] === undefined)
        )
      })
    this.catalog = routes
    this.network.update(routes)
    if (changed) {
      this.lastProbe = -Infinity
      queueMicrotask(() => this.changed())
    }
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

  plan(host: string) {
    return workspaceCandidates(this.primary, host, this.catalog, this.preferred)
  }

  connected(host: string, url?: string, ms = 0) {
    if (url) this.joined.set(host, { url, ms: Math.round(ms), at: performance.now() })
    else this.joined.delete(host)
    for (const notify of this.listeners) notify()
  }
}
