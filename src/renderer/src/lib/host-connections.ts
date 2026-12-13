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
const routed = new Set<string>()
let stopNativeSessions: (() => void) | undefined

// Account lists are transient. They must never be written to the local pairings cache.
export function excludeFromLocalCache(id: string): boolean {
  return accountIds.has(id)
}

function combined(local: HostsStatus): HostsStatus {
  if (!remote?.length) return local
  const hosts = local.hosts ?? []
  return {
    ...local,
    hosts: [
      ...hosts
        .filter((h) => !isAccountHost(h.id))
        .map((host) => {
          // A live manual pairing keeps its transport. Only the same key may add account metadata.
          const peer = remote?.find((h) => h.id === host.id && h.publicKey === host.publicKey)
          if (!peer || (host.account && host.account !== peer.account)) return host
          return { ...host, account: peer.account, clientId: peer.clientId }
        }),
      ...remote.filter((h) => isAccountHost(h.id)),
    ],
  }
}

function publish() {
  if (native) for (const notify of changes) notify(combined(native))
}

export function isAccountHost(id: string) {
  return routed.has(id)
}

export function addAccountConnections(peers: Connections, signal: AbortSignal) {
  if (signal.aborted) return
  account = peers
  function roster(hosts: HostsStatus['hosts']) {
    const toOpen: string[] = []
    remote = hosts
    for (const id of routed) {
      if (!hosts?.some((host) => host.id === id)) {
        routed.delete(id)
        if (native?.hosts?.some((host) => host.id === id && host.connection.state === 'online')) {
          toOpen.push(id)
        }
      }
    }
    for (const host of hosts ?? []) {
      // An offline manual pairing must not mask the same computer reached through Tutti.
      // Keep a live manual session on its original transport until it disconnects.
      if (
        !routed.has(host.id) &&
        !native?.hosts?.some((local) => local.id === host.id && local.connection.state === 'online')
      ) {
        accountIds.add(host.id)
        routed.add(host.id)
      }
    }
    publish()
    for (const id of toOpen) for (const notify of sessions) notify(id, { kind: 'open' })
  }
  const off = peers.onChanged(({ hosts }) => {
    if (account === peers) roster(hosts)
  })
  const close = peers.onSession((id, event) => {
    if (account !== peers) return
    if (isAccountHost(id)) for (const notify of sessions) notify(id, event)
  })
  signal.addEventListener(
    'abort',
    () => {
      off()
      close()
      if (account !== peers) return
      account = undefined
      roster(null)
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
    stopNativeSessions ??= window.tutti.hosts.onSession((id, event) => {
      if (isAccountHost(id)) return
      for (const notify of sessions) notify(id, event)
      if (event.kind !== 'closed') return
      const peer = remote?.find((h) => h.id === id)
      if (!peer) return
      routed.add(id)
      accountIds.add(id)
      publish()
      if (peer.connection.state === 'online')
        for (const notify of sessions) notify(id, { kind: 'open' })
    })
    return () => {
      sessions.delete(listener)
      if (!sessions.size) {
        stopNativeSessions?.()
        stopNativeSessions = undefined
      }
    }
  },
  async request(id, method, params) {
    if (!isAccountHost(id)) return window.tutti.hosts.request(id, method, params)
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
