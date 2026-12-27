import { execFile } from 'node:child_process'
import { createHash } from 'node:crypto'
import { readFile } from 'node:fs/promises'
import os from 'node:os'
import path from 'node:path'
import { deviceId, normalizeDeviceName, type NewDevice } from '@shared/remote/device'
import { isClientId } from '@shared/remote/protocol'
import { RELAY_HOST_ID } from '@shared/remote/relay'
import type { WorkspaceBinding } from '@shared/remote/workspace'
import type { HostClient } from './client'
import type { RemoteServer } from './server'

const POLL_MS = 6_000
// Bound extra account-service reads when several devices arrive between polls.
const JOIN_REFRESH_MS = 1_000
const LEASE_MS = 20_000
const REQUEST_MS = 4_000
const MAX_ROSTER = 256
const ROSTER_TAG = /^"[A-Za-z0-9_-]{43}"$/
const UPDATE_JOB = /^[0-9a-f-]{36}$/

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

interface Snapshot {
  credential: string
  tag: string
  membersTag: string | null
  unchanged: number
  members: Roster
  relays: unknown
  mainLegs: unknown
  update: unknown
}

function rawKey(value: unknown): value is string {
  if (typeof value !== 'string' || value.length !== 43) return false
  const key = Buffer.from(value, 'base64url')
  return key.length === 32 && key.toString('base64url') === value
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

// With one peer, a quiet minute of membership hints costs more than resending
// the keys on ticket rotation. Resume hints once two changes are close together.
function worthSendingMembership(
  members: Roster,
  previous: Snapshot | null,
  update: unknown,
): boolean {
  return (
    !!update ||
    members.computers.length > 1 ||
    members.browsers.length > 2 ||
    (previous?.unchanged ?? 0) < 2
  )
}

// Use the same JSON projection as rosterView, including the local machine and its keys.
function membershipTag({ accountId, machines, browsers }: Record<string, unknown>): string {
  const body = JSON.stringify({ accountId, machines, browsers })
  return '"' + createHash('sha256').update(body).digest('base64url') + '"'
}

function rosterChanges(previous: Snapshot, body: Record<string, unknown>): Snapshot | null {
  const { membersTag, rosterTag: tag, changes: fields, ...extra } = body
  const changes = record(fields)
  if (
    !previous.membersTag ||
    membersTag !== previous.membersTag ||
    typeof tag !== 'string' ||
    !ROSTER_TAG.test(tag) ||
    tag === previous.tag ||
    Object.keys(extra).length ||
    !changes
  )
    return null
  const { relays, mainLegs, updateRequest: update, ...other } = changes
  if (Object.keys(other).length) return null
  if (relays !== undefined || mainLegs !== undefined) {
    if (!Array.isArray(relays) || !record(mainLegs)) return null
  }
  if (update !== undefined && (typeof update !== 'string' || !UPDATE_JOB.test(update))) return null
  return {
    credential: previous.credential,
    members: previous.members,
    unchanged: 0,
    membersTag: relays || update ? previous.membersTag : null,
    tag,
    relays,
    mainLegs,
    update,
  }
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
        !UPDATE_JOB.test(id) ||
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
  private request: {
    credential: string | null
    controller: AbortController
    done: Promise<void>
  } | null = null
  private nextJoinRefresh = 0
  private snapshot: Snapshot | null = null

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
    await this.request?.done
  }

  refresh(): void {
    if (this.stopped) return
    const credential = this.options.token()
    if (credential !== this.snapshot?.credential) this.snapshot = null
    if (this.request) {
      if (credential !== this.request.credential) this.request.controller.abort()
      return
    }
    if (this.timer) clearTimeout(this.timer)
    const controller = new AbortController()
    let retry = false
    const done = this.read(credential, controller.signal)
      .catch(() => {
        retry = this.active
      })
      .finally(() => {
        this.request = null
        if (!this.stopped) {
          if (controller.signal.aborted || credential !== this.options.token())
            return this.refresh()
          // Retry transient failures within the existing lease, without extending trust.
          this.timer = setTimeout(
            () => this.refresh(),
            retry ? 1000 + Math.random() * 1000 : POLL_MS,
          )
          this.timer.unref()
        }
      })
    this.request = { credential, controller, done }
  }

  async stop(): Promise<void> {
    this.stopped = true
    this.request?.controller.abort()
    if (this.timer) clearTimeout(this.timer)
    if (this.expiry) clearTimeout(this.expiry)
    await this.request?.done
    await this.withdraw()
  }

  private async read(credential: string | null, signal: AbortSignal): Promise<void> {
    const { binding, key, token } = this.options
    if (!credential) return this.withdraw()
    const stale = () => signal.aborted || credential !== token()
    const extra = await this.options.updater?.headers()
    if (stale()) return
    const legs = this.options.edges?.legs()
    const primaryRtt = this.options.primaryRtt?.()
    if (legs && primaryRtt != null) legs.main = Math.round(primaryRtt)
    const previous = this.active ? this.snapshot : null
    const hint =
      previous?.membersTag && worthSendingMembership(previous.members, previous, previous.update)
        ? previous.membersTag
        : null
    const response = await this.options.fetch(`${binding.origin}/api/workspace/roster`, {
      headers: {
        ...extra,
        ...(previous && { 'if-none-match': previous.tag }),
        ...(hint && { 'x-tutti-members': hint }),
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
      signal: AbortSignal.any([signal, AbortSignal.timeout(REQUEST_MS)]),
    })
    if (stale()) return
    if (response.status === 401 || response.status === 403) {
      await this.withdraw()
      if (!stale()) this.options.onRevoked()
      return
    }
    if (response.status !== 304 && !response.ok) {
      if (response.status >= 500) throw new Error('Roster unavailable')
      return
    }
    let tag = response.headers.get('etag')
    let body: Record<string, unknown> | null = null
    if (response.status === 200 && tag?.startsWith('W/') && ROSTER_TAG.test(tag.slice(2))) {
      // Compression can weaken the origin's tag. Recover it only by hashing
      // the decoded body. A 304 still requires an exact, strong match.
      const bytes = Buffer.from(await response.arrayBuffer())
      const digest = '"' + createHash('sha256').update(bytes).digest('base64url') + '"'
      tag = tag === 'W/' + digest ? digest : null
      body = record(JSON.parse(bytes.toString('utf8')))
    } else if (response.status !== 304) body = record(await response.json())
    if (stale() || (previous && (!this.active || this.snapshot !== previous))) return
    let current
    if (response.status === 304) {
      current = previous && tag === previous.tag ? previous : null
      if (current) current.unchanged++
    } else if (body && 'membersTag' in body) {
      current = hint && previous && response.status === 200 ? rosterChanges(previous, body) : null
      this.snapshot = current
    } else {
      const members = roster(body, binding, key)
      if (!members || !body) return this.withdraw()
      current = {
        members,
        relays: body.relays,
        mainLegs: body.mainLegs,
        update: body.updateRequest,
      }
      this.snapshot = null
      if (tag && ROSTER_TAG.test(tag)) {
        const dynamic = body.updateRequest || (body.relays && members.computers.length)
        this.snapshot = {
          ...current,
          credential,
          tag,
          unchanged: 0,
          membersTag:
            dynamic && worthSendingMembership(members, previous, current.update)
              ? membershipTag(body)
              : null,
        }
      }
    }
    if (!current) {
      this.snapshot = null
      throw new Error('Roster needs a full refresh')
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
    if (stale() || !this.active) return
    if (extra?.['x-tutti-revision']) this.options.updater?.check(current.update)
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
    const keys = new Map<string, NewDevice & { hostKey?: string }>()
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
    // The authenticated connection identifies a device key. The reverse RPC needs the
    // distinct host key bound to it by this account, never an id supplied in a request.
    for (const computer of computers) {
      const publicKey = storedKey(computer.deviceKey)
      keys.set(publicKey, {
        publicKey,
        hostKey: storedKey(computer.hostKey),
        name: computer.name,
        kind: 'daemon',
        platform: 'linux',
        model: '',
        account,
      })
    }
    const peers = new Map(computers.map((computer) => [storedKey(computer.hostKey), computer]))
    const hosts = client?.options.hosts
    const routes = new Map(hosts?.list().map((host) => [host.publicKey, host.id]))

    // Remove permission before introducing new entries, including during an in-progress handshake.
    const removed = devices.list().filter((device) => {
      const current = keys.get(device.publicKey)
      if (!current || current.kind !== device.kind) return true
      return current.hostKey && hosts && routes.get(current.hostKey) !== device.workspaceHostId
    })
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
    await Promise.all(
      newDevices.map(async ({ hostKey, ...device }) => {
        const workspaceHostId = hostKey
          ? (routes.get(hostKey) ?? (await deviceId(Buffer.from(hostKey, 'base64'))))
          : undefined
        if (this.active) await devices.add({ ...device, workspaceHostId }, 'workspace')
      }),
    )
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
