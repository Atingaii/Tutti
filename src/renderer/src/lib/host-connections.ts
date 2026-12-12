import type { TuttiApi } from '@shared/ipc'
import type { HostsStatus } from '@shared/remote/hosts'

type Hosts = TuttiApi['hosts']
type Connections = Pick<Hosts, 'onChanged' | 'onSession' | 'request' | 'status' | 'retry'>
let account: Connections | undefined
let remote: HostsStatus['hosts'] = null
let native: HostsStatus | undefined
const changes = new Set<Parameters<Hosts['onChanged']>[0]>()
const sessions = new Set<Parameters<Hosts['onSession']>[0]>()
const accountIds = new Set<string>()

// Account lists are transient. They must never be written to the local pairings cache.
export function isAccountHost(id: string): boolean {
  return accountIds.has(id)
}

function combined(local: HostsStatus): HostsStatus {
  if (!remote?.length) return local
  const hosts = local.hosts ?? []
  return { ...local, hosts: [...hosts, ...remote.filter((h) => !hosts.some((n) => n.id === h.id))] }
}

function publish() {
  if (native) for (const notify of changes) notify(combined(native))
}

function usesAccount(id: string) {
  return isAccountHost(id) && !native?.hosts?.some((h) => h.id === id)
}

export function addAccountConnections(peers: Connections, signal: AbortSignal) {
  account = peers
  const off = peers.onChanged(({ hosts }) => {
    remote = hosts
    for (const host of hosts ?? []) accountIds.add(host.id)
    publish()
  })
  const close = peers.onSession((id, event) => {
    if (event.kind === 'open') accountIds.add(id)
    if (usesAccount(id)) for (const notify of sessions) notify(id, event)
  })
  signal.addEventListener(
    'abort',
    () => {
      off()
      close()
      account = undefined
      remote = null
      publish()
    },
    { once: true },
  )
}

const desktop: Connections = {
  async status() {
    native = await window.tutti.hosts.status()
    return combined(native)
  },
  onChanged(listener) {
    changes.add(listener)
    const off = window.tutti.hosts.onChanged((value) => {
      native = value
      listener(combined(value))
    })
    return () => {
      changes.delete(listener)
      off()
    }
  },
  onSession(listener) {
    sessions.add(listener)
    const off = window.tutti.hosts.onSession(listener)
    return () => {
      sessions.delete(listener)
      off()
    }
  },
  async request(id, method, params) {
    if (!usesAccount(id)) return window.tutti.hosts.request(id, method, params)
    if (!account) throw new Error('The account session has ended')
    return account.request(id, method, params)
  },
  async retry() {
    await Promise.all([window.tutti.hosts.retry(), account?.retry()])
  },
}

export function hostConnections(): Connections {
  return window.tutti.workspaceRequest ? desktop : window.tutti.hosts
}
