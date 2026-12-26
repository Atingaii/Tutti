import { execFile } from 'node:child_process'
import { readFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { normalizeDeviceName, type NewDevice } from '@shared/remote/device'
import { isClientId } from '@shared/remote/protocol'
import { decodeRelayBytes, encodeRelayBytes, RELAY_HOST_ID } from '@shared/remote/relay'
import type { WorkspaceBinding } from '@shared/remote/workspace'
import type { HostClient } from './client'
import type { RemoteServer } from './server'

const POLL_MS = 6_000
// Bound extra account-service reads when several devices arrive between polls.
const JOIN_REFRESH_MS = 1_000
const LEASE_MS = 20_000
const REQUEST_MS = 4_000
const MAX_ROSTER = 256

interface Computer {
  id: string
  relayId: string
  name: string
  hostKey: string
  deviceKey: string
}

interface Browser {
  id: string
  key: string
}

interface Roster {
  computers: Computer[]
  browsers: Browser[]
}

function rawKey(value: unknown): value is string {
  if (typeof value !== 'string' || value.length !== 43) return false
  const key = decodeRelayBytes(value)
  return key?.length === 32 && encodeRelayBytes(key) === value
}

function record(value: unknown): Record<string, unknown> | null {
  return value && typeof value === 'object' && !Array.isArray(value)
    ? (value as Record<string, unknown>)
    : null
}

function roster(value: unknown, binding: WorkspaceBinding, key: string): Roster | null {
  const input = record(value)
  if (
    input?.accountId !== binding.accountId ||
    !Array.isArray(input.machines) ||
    !Array.isArray(input.browsers) ||
    input.machines.length + input.browsers.length > MAX_ROSTER
  ) {
    return null
  }
  const computers: Computer[] = []
  const browsers: Browser[] = []
  for (const value of input.machines) {
    const computer = record(value)
    if (!computer) return null
    const { id, relayId, hostKey, deviceKey } = computer
    const name = normalizeDeviceName(computer.name)
    if (
      !isClientId(id) ||
      typeof relayId !== 'string' ||
      !RELAY_HOST_ID.test(relayId) ||
      !rawKey(hostKey) ||
      !rawKey(deviceKey) ||
      !name
    ) {
      return null
    }
    computers.push({ id, relayId, hostKey, deviceKey, name })
  }
  for (const value of input.browsers) {
    const browser = record(value)
    if (!browser || !isClientId(browser.id) || !rawKey(browser.key)) return null
    browsers.push({ id: browser.id, key: browser.key })
  }
  const own = computers.find((computer) => computer.id === binding.familyId)
  if (own?.relayId !== binding.relayId || own.hostKey !== key) return null
  return { computers: computers.filter((computer) => computer !== own), browsers }
}

// Only the managed Linux installation may start the preinstalled oneshot service.
// The account server can signal a check but cannot supply a command or a download URL.
export function workspaceUpdater(data: string) {
  const home = path.join(os.homedir(), '.local', 'share', 'tutti')
  if (process.platform !== 'linux' || data !== path.join(home, 'data')) return
  let current = ''
  let result = ''
  let last = 0
  let busy = false
  return {
    async headers(): Promise<Record<string, string>> {
      const trust = await readFile(path.join(home, 'update-trust'), 'utf8').catch(() => '')
      const revision = trust.trim().split('\n')[1]
      if (!revision || !/^\d{1,15}$/.test(revision)) return {}
      let wait: string | undefined
      if (busy || result.endsWith(':deferred')) {
        try {
          const entry = record(
            JSON.parse(await readFile(path.join(data, 'update-wait.json'), 'utf8')),
          )
          if (
            entry &&
            typeof entry.at === 'number' &&
            Date.now() - entry.at >= 0 &&
            Date.now() - entry.at < 60_000 &&
            typeof entry.target === 'number' &&
            Number.isSafeInteger(entry.target) &&
            entry.target > Number(revision) &&
            typeof entry.reason === 'string' &&
            /^(connection|terminal|background|approval|tool|queue|session|saving)$/.test(
              entry.reason,
            )
          ) {
            wait = String(entry.target) + ':' + entry.reason
          }
        } catch {
          /* Older installers do not report readiness. */
        }
      }
      return {
        'x-tutti-revision': revision,
        ...(result && { 'x-tutti-result': result }),
        ...(wait && { 'x-tutti-wait': wait }),
      }
    },
    check(id: unknown) {
      if (
        busy ||
        typeof id !== 'string' ||
        !/^[0-9a-f-]{36}$/.test(id) ||
        current === id ||
        Date.now() - last < 10_000
      )
        return
      current = id
      last = Date.now()
      result = ''
      busy = true
      execFile(
        '/usr/bin/systemctl',
        ['--user', 'start', 'kettu-workspace-update.service'],
        { timeout: 15 * 60_000 },
        (error) => {
          busy = false
          // Successful installs replace this process. If it survives, the installer
          // deferred the upgrade or failed and rolled back.
          result = id + (error ? ':failed' : ':deferred')
        },
      )
    },
  }
}

interface WorkspaceTrustOptions {
  primaryRtt?: () => number | null | undefined
  edges?: import('./workspace-relays').WorkspaceRelays
  updater?: ReturnType<typeof workspaceUpdater>
  binding: WorkspaceBinding
  key: string
  token(): string | null
  client(): HostClient | null
  server: RemoteServer
  fetch: typeof fetch
  onRevoked(): void
  changed(): void
}

function storedKey(key: string): string {
  return Buffer.from(key, 'base64url').toString('base64')
}

/** Only keys vouched for by a current account-service response can reach the Noise handshake. */
export class WorkspaceTrust {
  private until = 0
  private stopped = false
  private timer: ReturnType<typeof setTimeout> | null = null
  private expiry: ReturnType<typeof setTimeout> | null = null
  private request: Promise<void> | null = null
  private nextJoinRefresh = 0
  private snapshot: {
    credential: string
    tag: string
    members: Roster
    relays: unknown
    mainLegs: unknown
    update: unknown
  } | null = null

  constructor(private readonly options: WorkspaceTrustOptions) {}

  get active(): boolean {
    return !this.stopped && this.until > Date.now()
  }

  async refreshOnJoin(): Promise<void> {
    if (!this.active) return
    if (!this.request && Date.now() >= this.nextJoinRefresh) {
      this.nextJoinRefresh = Date.now() + JOIN_REFRESH_MS
      this.refresh()
    }
    await this.request
  }

  refresh(): void {
    if (this.stopped || this.request) return
    if (this.timer) clearTimeout(this.timer)
    let retry = false
    this.request = this.read()
      .catch(() => {
        retry = this.active
      })
      .finally(() => {
        this.request = null
        if (!this.stopped) {
          // Retry transient failures within the existing lease, without extending trust.
          this.timer = setTimeout(
            () => this.refresh(),
            retry ? 1000 + Math.random() * 1000 : POLL_MS,
          )
          this.timer.unref()
        }
      })
  }

  async stop(): Promise<void> {
    this.stopped = true
    if (this.timer) clearTimeout(this.timer)
    if (this.expiry) clearTimeout(this.expiry)
    await this.request
    await this.withdraw()
  }

  private async read(): Promise<void> {
    const { binding, key, token } = this.options
    const credential = token()
    if (!credential) return this.withdraw()
    const extra = await this.options.updater?.headers()
    if (this.stopped || credential !== token()) return
    const legs = this.options.edges?.legs()
    const primaryRtt = this.options.primaryRtt?.()
    if (legs && primaryRtt != null) legs.main = Math.round(primaryRtt)
    const previous = this.active && this.snapshot?.credential === credential ? this.snapshot : null
    const response = await this.options.fetch(`${binding.origin}/api/workspace/roster`, {
      headers: {
        ...extra,
        ...(previous && { 'if-none-match': previous.tag }),
        ...(legs
          ? {
              'x-tutti-legs': JSON.stringify({
                ...legs,
                active: this.options.server.workspaceRoutes(),
              }),
            }
          : {}),
        authorization: `Bearer ${credential}`,
      },
      redirect: 'error',
      signal: AbortSignal.timeout(REQUEST_MS),
    })
    if (this.stopped || credential !== token()) return
    if (response.status === 401 || response.status === 403) {
      await this.withdraw()
      this.options.onRevoked()
      return
    }
    if (response.status !== 304 && !response.ok) {
      if (response.status >= 500) throw new Error('Roster unavailable')
      return
    }
    const tag = response.headers.get('etag')
    let current
    if (response.status === 304) {
      if (!previous || this.snapshot !== previous || tag !== previous.tag || !this.active) {
        this.snapshot = null
        throw new Error('Roster needs a full refresh')
      }
      current = previous
    } else {
      const body = record(await response.json())
      if (this.stopped || credential !== token()) return
      const members = roster(body, binding, key)
      if (!members || !body) return this.withdraw()
      current = {
        members,
        relays: body.relays,
        mainLegs: body.mainLegs,
        update: body.updateRequest,
      }
      this.snapshot =
        tag && /^"[A-Za-z0-9_-]{43}"$/.test(tag) ? { ...current, credential, tag } : null
    }

    const wasActive = this.active
    this.until = Date.now() + LEASE_MS
    if (this.expiry) clearTimeout(this.expiry)
    this.expiry = setTimeout(() => void this.withdraw().catch(() => {}), LEASE_MS)
    this.expiry.unref()
    this.options.edges?.update(
      current.relays,
      current.mainLegs,
      current.members.computers,
      this.until,
    )
    await this.reconcile(current.members)
    if (extra?.['x-tutti-revision'] && this.active) this.options.updater?.check(current.update)
    if (!wasActive) this.options.changed()
  }

  private async withdraw(): Promise<void> {
    this.snapshot = null
    this.options.edges?.update([])
    const hadLease = this.until !== 0
    this.until = 0
    if (hadLease) this.options.changed()
    await this.reconcile({ computers: [], browsers: [] }, 'unavailable')
  }

  private async reconcile(
    { computers, browsers }: Roster,
    reason: 'removed' | 'unavailable' = 'removed',
  ): Promise<void> {
    const { binding, server } = this.options
    const { devices } = server.options
    const client = this.options.client()
    const account = binding.accountId
    const keys = new Map<string, NewDevice>()
    for (const browser of browsers) {
      const publicKey = storedKey(browser.key)
      keys.set(publicKey, {
        publicKey,
        name: 'Browser',
        kind: 'web',
        platform: 'web',
        model: '',
        account,
      })
    }
    for (const computer of computers) {
      const publicKey = storedKey(computer.deviceKey)
      keys.set(publicKey, {
        publicKey,
        name: computer.name,
        kind: 'daemon',
        platform: 'linux',
        model: '',
        account,
      })
    }
    const peers = new Map(computers.map((computer) => [storedKey(computer.hostKey), computer]))
    const hosts = client?.options.hosts

    // Remove permission before introducing new entries, including during an in-progress handshake.
    const removed = devices.list().filter((device) => !keys.has(device.publicKey))
    const obsolete =
      hosts?.list().filter((host) => host.removed || !peers.has(host.publicKey)) ?? []
    await Promise.all([
      ...removed.map((device) => server.removeDevice(device.id, 'owner', reason)),
      ...obsolete.map((host) => client!.remove(host.id)),
    ])
    if (!this.active) return
    const newDevices = [...keys.values()].filter(
      (device) => !devices.withKey(Buffer.from(device.publicKey, 'base64')),
    )
    await Promise.all(newDevices.map((device) => devices.add(device, 'workspace')))
    if (newDevices.length) server.options.changed()
    if (!client || !hosts || !this.active) return
    const known = new Set(hosts.list().map((host) => host.publicKey))
    const added = await Promise.all(
      [...peers.entries()]
        .filter(([publicKey]) => !known.has(publicKey))
        .map(([publicKey, computer]) =>
          hosts.add(
            {
              publicKey,
              clientId: computer.id,
              name: computer.name,
              platform: 'linux',
              version: 'unknown',
              addresses: [],
              deviceName: 'Tutti',
              account,
              relay: { id: computer.relayId, urls: [binding.origin] },
              relayRoute: 'official',
            },
            'workspace',
          ),
        ),
    )
    if (added.some(Boolean) && this.active) {
      client.start()
      client.options.changed()
    }
  }
}
