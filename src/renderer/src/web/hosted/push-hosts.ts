// The account's hosts the page does not show get this browser's Web Push subscription too, each
// over the relay for the moment it takes, as clearing reaches them; each once for a subscription
// and the choices it went with, which this browser remembers.

import type { Hello } from '@shared/remote/protocol'
import type { KeyPair } from '@shared/remote/noise'
import { hello, HostLink } from '@shared/remote/link'
import type { SettingsFile } from '@shared/settings'
import { pushWish, syncPush } from '../push'
import { foldedHosted, relayDial, type HostedHost } from './hosts'
import type { HostedRelay } from './relay-regions'

/** How long one host has to connect and take the subscription. */
const HAND_MS = 15_000

const HANDED_KEY = 'kettu.pushHanded'

function handed(key: string): Record<string, string> {
  try {
    const value: unknown = JSON.parse(localStorage.getItem(key) ?? '{}')
    return typeof value === 'object' && value !== null ? (value as Record<string, string>) : {}
  } catch {
    return {}
  }
}

function keep(key: string, record: Record<string, string>): void {
  try {
    localStorage.setItem(key, JSON.stringify(record))
  } catch {
    // Not remembered, the next page hands it again.
  }
}

function connected(link: HostLink, signal: AbortSignal): Promise<boolean> {
  if (signal.aborted || link.state.kind === 'stopped') return Promise.resolve(false)
  if (link.state.kind === 'connected') return Promise.resolve(true)
  return new Promise((resolve) => {
    const abort = () => done(false)
    const done = (ok: boolean): void => {
      signal.removeEventListener('abort', abort)
      off()
      resolve(ok)
    }
    const off = link.onState((state) => {
      if (state.kind === 'connected') done(true)
      else if (state.kind === 'stopped') done(false)
    })
    signal.addEventListener('abort', abort, { once: true })
  })
}

export interface HandOptions {
  accountId: string
  signal: AbortSignal
  others: HostedHost[]
  relays: HostedRelay
  key: KeyPair
  client: Hello['client']
  settings: SettingsFile
}

let pending: HandOptions | null = null
let handing: Promise<void> | null = null

/** Hands the subscription to each other host that does not have it as it is now. */
export function handPushToOthers(options: HandOptions): Promise<void> {
  if (options.signal.aborted || options.others.length === 0) return Promise.resolve()
  pending = options
  return (handing ??= handPending())
}

async function handPending(): Promise<void> {
  try {
    while (pending) {
      const options = pending
      pending = null
      try {
        await hand(options)
      } catch (error) {
        if (!options.signal.aborted) {
          console.warn("Could not sync this browser's notifications to its other hosts", error)
        }
      }
    }
  } finally {
    handing = null
  }
}

async function hand(options: HandOptions): Promise<void> {
  const { accountId, signal } = options
  if (signal.aborted) return
  const wish = await pushWish(options.settings, signal)
  if (!wish || signal.aborted) return
  const key = `${HANDED_KEY}:${accountId}`
  const record = handed(key)
  for (const host of options.others) {
    if (signal.aborted) return
    if (foldedHosted(host, accountId) || record[host.relay.id] === wish) continue
    const deadline = AbortSignal.any([signal, AbortSignal.timeout(HAND_MS)])
    const link = new HostLink({
      dial: relayDial(
        host.relay,
        () => options.relays.token(),
        () => {},
        options.relays,
        deadline,
      ),
      hostKey: host.hostKey,
      key: options.key,
      hello: hello(options.client, undefined, accountId),
    })
    link.start()
    try {
      if (!(await connected(link, deadline))) continue
      const synced = await syncPush(link, options.settings, host.relay.id, { signal: deadline })
      if (synced?.wish && !deadline.aborted) {
        record[host.relay.id] = synced.wish
        keep(key, { ...handed(key), [host.relay.id]: synced.wish })
      }
    } catch (error) {
      if (!signal.aborted) {
        console.warn(`Could not hand ${host.name} this browser's notifications`, error)
      }
    } finally {
      link.stop()
    }
  }
}
