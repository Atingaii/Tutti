import {
  TUTTI_ORIGIN,
  WORKSPACE_RELAY_PATH,
  workspaceCandidates,
  type WorkspaceRoute,
} from '@shared/remote/workspace'
import en from '@shared/locales/en/web.json'
import zh from '@shared/locales/zh-CN/web.json'
import { RelayNetwork } from './relay-network'
import { readJson, writeJson } from '@renderer/lib/storage'

interface Sample {
  at: number
  rtt: number
}
type PolicyListener = (hosts?: ReadonlySet<string>, reset?: boolean) => void
const MAX_AGE = 90_000

// Never store grants in localStorage. Measurements are shared by the computers in one
// signed-in browser, but last-good routes and failures are specific to each computer.
export class WorkspaceRouter {
  readonly network = new RelayNetwork()
  private readonly times = new Map<string, Sample>()
  private readonly updates = new Set<PolicyListener>()
  private readonly listeners = new Set<() => void>()
  private revision = 0
  version = () => this.revision
  private readonly overrides = new Map<string, string>()
  private readonly history = new Map<
    string,
    { at: number; url: string; reason: 'joined' | 'moved' | 'lost' | 'failed' }[]
  >()
  private selection: string
  private readonly joined = new Map<string, { url: string; ms: number; at: number; rtt?: number }>()
  private readonly preference: string
  private lastProbe = -Infinity
  private pending?: Promise<void>
  private catalog: WorkspaceRoute[]
  constructor(
    account: string,
    routes: WorkspaceRoute[],
    private mainLegs: Record<string, number> = {},
  ) {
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

  override(host: string) {
    if (!this.overrides.has(host)) {
      const raw = readJson<unknown>(this.preference + '.' + host, '')
      this.overrides.set(host, typeof raw === 'string' ? raw : '')
    }
    return this.overrides.get(host) ?? ''
  }
  policy(host: string) {
    const choice = this.override(host) || this.selection
    return choice === 'auto' ? '' : choice
  }
  events(host: string) {
    return this.history.get(host) ?? []
  }
  private record(host: string, url: string, reason: 'joined' | 'moved' | 'lost' | 'failed') {
    this.history.set(host, [{ at: Date.now(), url, reason }, ...this.events(host)].slice(0, 8))
    this.notify()
  }
  failed(host: string, url: string) {
    this.record(host, url, 'failed')
  }
  sample(host: string, url: string, ms: number) {
    const current = this.joined.get(host)
    if (current?.url !== url) return
    this.joined.set(host, { ...current, rtt: Math.round(ms) })
    this.notify()
  }
  select(id: string, host?: string) {
    if (host) {
      this.overrides.set(host, id)
      writeJson(this.preference + '.' + host, id)
      this.changed(host, true)
      return
    }
    this.selection = id
    writeJson(this.preference, id)
    this.changed(undefined, true)
  }

  subscribe = (fn: () => void) => {
    this.listeners.add(fn)
    return () => {
      this.listeners.delete(fn)
    }
  }

  onPolicyChange(fn: PolicyListener, signal: AbortSignal) {
    if (signal.aborted) return
    this.updates.add(fn)
    signal.addEventListener('abort', () => this.updates.delete(fn), { once: true })
  }

  private notify() {
    this.revision++
    for (const notify of this.listeners) notify()
  }
  private changed(host?: string, reset = false) {
    this.notify()
    const targets = host ? new Set([host]) : undefined
    for (const recheck of this.updates) recheck(targets, reset)
  }

  update(routes: WorkspaceRoute[], mainLegs: Record<string, number> = {}) {
    this.mainLegs = mainLegs
    const previous = new Map(this.catalog.map((route) => [route.id, route]))
    const affected = new Set<string>()
    let endpointsChanged = false
    for (const route of routes) {
      const old = previous.get(route.id)
      previous.delete(route.id)
      const replaced = old?.url !== route.url
      endpointsChanged ||= replaced
      const changed = replaced || old?.priority !== route.priority || old.online !== route.online
      for (const host of Object.keys(route.hosts)) {
        if (changed || old.hosts[host] === undefined) affected.add(host)
      }
      for (const host of Object.keys(old?.hosts ?? {})) {
        if (route.hosts[host] === undefined) affected.add(host)
      }
    }
    for (const removed of previous.values()) {
      endpointsChanged = true
      for (const host of Object.keys(removed.hosts)) affected.add(host)
    }
    this.catalog = routes
    this.network.update(routes)
    if (endpointsChanged) this.lastProbe = -Infinity
    if (!document.hidden) void this.measure()
    this.notify()
    // A presence change on one computer must not cancel another computer's handshake.
    if (affected.size)
      queueMicrotask(() => {
        for (const recheck of this.updates) recheck(affected)
      })
    return endpointsChanged
  }
  online(host: string) {
    return this.catalog.some((r) => r.online && r.hosts[host] !== undefined)
  }
  connection(host: string) {
    const relay = this.selected(host)?.url ?? this.primary
    if (relay === this.primary)
      return {
        relay,
        region: en.workspace.routing.primary,
        regionNames: { 'zh-CN': zh.workspace.routing.primary, en: en.workspace.routing.primary },
      }
    const region = this.catalog.find((node) => node.url === relay)?.name
    return region ? { relay, region } : { relay }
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
    if (!this.catalog.length || (!force && performance.now() - this.lastProbe < MAX_AGE)) return
    this.lastProbe = performance.now()
    if (window.tutti?.workspaceRequest) {
      this.pending = window.tutti
        .workspaceRequest({ method: 'GET', path: '/route-latency' })
        .then(({ status, text }) => {
          if (status !== 200) return
          const times = JSON.parse(text)
          this.times.clear()
          for (const url of [this.primary, ...this.catalog.map((r) => r.url)]) {
            if (Number.isSafeInteger(times[url]))
              this.times.set(url, { at: performance.now(), rtt: times[url] })
          }
        })
        .catch(() => {})
        .finally(() => {
          this.pending = undefined
          this.notify()
        })
      return this.pending
    }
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
          if (response.status !== 204) {
            this.times.delete(url)
            return
          }
          this.times.set(url, { at: performance.now(), rtt: Math.round(performance.now() - start) })
        } catch {
          this.times.delete(url)
        }
      }),
    )
      .then(() => {})
      .finally(() => {
        this.pending = undefined
        this.notify()
      })
    return this.pending
  }

  plan(host: string, bulk = false) {
    return workspaceCandidates(this.primary, host, this.catalog, this.policy(host), {
      mainRtt: this.mainLegs[host],
      latency: (url) => this.latency(url),
      bulk,
    })
  }

  connected(host: string, url?: string, ms = 0) {
    const previous = this.selected(host)
    if (url) this.joined.set(host, { url, ms: Math.round(ms), at: performance.now() })
    else this.joined.delete(host)
    if (url !== previous?.url)
      this.record(host, url ?? previous?.url ?? '', url ? (previous ? 'moved' : 'joined') : 'lost')
    else this.notify()
  }
}
