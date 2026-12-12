import type { HostLink } from '@shared/remote/link'
import type { Hello } from '@shared/remote/protocol'
import { generateKeyPair, type KeyPair } from '@shared/remote/noise'
import { currentPrimitives } from '@shared/remote/primitives'
import { encodeRelayBytes, hostsPath, parseRelayHosts } from '@shared/remote/relay'
import { TUTTI_ORIGIN, workspaceRelayAddress } from '@shared/remote/workspace'
import { unsubscribePush } from '../push'
import { clearPushStore } from '../push-store'
import { HOSTED_STORE, run } from '../storage'
import {
  authenticate,
  issueEnrollment,
  issueRelayToken,
  readWorkspace,
  WorkspaceError,
  workspaceWrite,
  type AuthAction,
  type Credentials,
  type WorkspaceMachine,
  type WorkspaceSnapshot,
} from './api'

const DEVICE_RECORD = 'workspace-device'
const SESSION_LOCK = 'kettu.workspace.session'
const WORKSPACE_CHANNEL = 'kettu.workspace.changed'
const REFRESH_MS = 8_000
const TOKEN_RENEW_MS = 15_000

interface SessionDevice {
  sessionId: string
  key: KeyPair
}

const loadDevice = (): Promise<SessionDevice | undefined> =>
  run('readonly', (store) => store.get(DEVICE_RECORD), HOSTED_STORE)

const saveDevice = (device: SessionDevice): Promise<IDBValidKey> =>
  run('readwrite', (store) => store.put(device, DEVICE_RECORD), HOSTED_STORE)

const deleteDevice = (): Promise<undefined> =>
  run('readwrite', (store) => store.delete(DEVICE_RECORD), HOSTED_STORE)

const locked = <T>(work: () => Promise<T>): Promise<T> =>
  navigator.locks
    ? navigator.locks.request(SESSION_LOCK, { signal: AbortSignal.timeout(15_000) }, work)
    : work()

let loginChannel: BroadcastChannel | undefined

function changed(): void {
  if (loginChannel) {
    loginChannel.postMessage(null)
    return
  }
  if (typeof BroadcastChannel === 'undefined') return
  const channel = new BroadcastChannel(WORKSPACE_CHANNEL)
  channel.postMessage(null)
  channel.close()
}

export type WorkspaceNotice = 'session-ended' | 'computer-unavailable'

export function workspaceHome(notice?: WorkspaceNotice): string {
  return notice ? `/?notice=${notice}` : '/'
}

export function computerPage(id: string): string {
  return `/?computer=${encodeURIComponent(id)}`
}

export function loadWorkspace(): Promise<WorkspaceSnapshot | null> {
  return locked(async () => {
    const snapshot = await readWorkspace()
    if (!snapshot && (await loadDevice().catch(() => null))) {
      clearBrowserState()
      await deleteDevice().catch(() => {})
      await clearNotifications()
    }
    return snapshot
  })
}

export function signIn(action: AuthAction, credentials: Credentials): Promise<void> {
  return locked(async () => {
    await authenticate(action, credentials)
    clearBrowserState()
    changed()
    await deleteDevice().catch(() => {})
    await clearNotifications()
  })
}

function clearBrowserState(): void {
  if (window.tutti?.workspaceRequest) return
  for (const kind of ['localStorage', 'sessionStorage'] as const) {
    try {
      window[kind].clear()
    } catch {
      continue
    }
  }
}

async function clearNotifications(): Promise<void> {
  if (window.tutti?.workspaceRequest) return
  const registration = await navigator.serviceWorker?.getRegistration().catch(() => undefined)
  for (const notification of (await registration?.getNotifications().catch(() => [])) ?? []) {
    notification.close()
  }
  await Promise.allSettled([unsubscribePush(), clearPushStore()])
}

export class WorkspaceSession {
  private signedOut = false
  private key: Promise<KeyPair> | null = null
  private token: Awaited<ReturnType<typeof issueRelayToken>> | null = null
  private issuing: Promise<string> | null = null

  updateLink?: (machine: WorkspaceMachine) => HostLink | undefined

  constructor(
    private readonly identity: WorkspaceSnapshot,
    private readonly client: Hello['client'],
  ) {}

  async snapshot(): Promise<WorkspaceSnapshot> {
    const snapshot = await readWorkspace()
    if (
      snapshot?.sessionId !== this.identity.sessionId ||
      snapshot.account.id !== this.identity.account.id
    ) {
      throw new WorkspaceError(401)
    }
    return snapshot
  }

  deviceKey(): Promise<KeyPair> {
    return (this.key ??= locked(async () => {
      const old = await loadDevice()
      const kept = old?.sessionId === this.identity.sessionId ? old.key : null
      const key =
        kept?.publicKey instanceof Uint8Array &&
        kept.publicKey.length === 32 &&
        currentPrimitives().isPrivateKey(kept.privateKey)
          ? kept
          : await generateKeyPair()
      if (key !== kept) {
        await this.snapshot()
        await saveDevice({ sessionId: this.identity.sessionId, key })
      }
      await workspaceWrite(
        '/device-key',
        'PUT',
        { key: encodeRelayBytes(key.publicKey) },
        this.identity.sessionId,
      )
      return key
    }).catch((error: unknown) => {
      this.key = null
      throw error
    }))
  }

  relayToken(): Promise<string> {
    if (this.token && this.token.expiresAt - TOKEN_RENEW_MS > Date.now()) {
      return Promise.resolve(this.token.token)
    }
    return (this.issuing ??= locked(async () => {
      this.token = await issueRelayToken(this.identity.sessionId)
      return this.token.token
    }).finally(() => {
      this.issuing = null
    }))
  }

  forgetRelayToken(): void {
    this.token = null
  }

  async onlineMachines(machines: WorkspaceMachine[]): Promise<Set<string>> {
    if (machines.length === 0) return new Set()
    const origin = location.origin
    const endpoint = workspaceRelayAddress(origin, new URL(hostsPath(), origin).href)
    let response: Response
    for (const retry of [false, true]) {
      const token = await this.relayToken()
      response = await fetch(endpoint, {
        credentials: 'omit',
        redirect: 'error',
        cache: 'no-store',
        signal: AbortSignal.timeout(10_000),
        headers: { Authorization: `Bearer ${token}` },
      })
      if (response.ok) {
        const online = parseRelayHosts(await response.json())
        if (!online) throw new Error('Invalid workspace presence')
        const owned = new Map(machines.map((machine) => [machine.id, machine]))
        const present = new Set<string>()
        for (const host of online) {
          const machine = host.clientId ? owned.get(host.clientId) : undefined
          if (machine?.relayId === host.id && machine.hostKey === host.key) present.add(machine.id)
        }
        return present
      }
      if (response.status !== 401 || retry) break
      if (this.token?.token === token) this.forgetRelayToken()
    }
    throw new Error('Workspace presence failed')
  }

  addMachine(): ReturnType<typeof issueEnrollment> {
    return locked(() =>
      issueEnrollment(
        window.tutti?.workspaceRequest ? TUTTI_ORIGIN : location.origin,
        this.identity.sessionId,
      ),
    )
  }

  setUsername(currentPassword: string, username: string): Promise<void> {
    return locked(async () => {
      await workspaceWrite(
        '/username',
        'POST',
        { currentPassword, username },
        this.identity.sessionId,
      )
      changed()
    })
  }

  changePassword(currentPassword: string, password: string): Promise<void> {
    return locked(async () => {
      await workspaceWrite(
        '/password',
        'POST',
        { currentPassword, password },
        this.identity.sessionId,
      )
      changed()
    })
  }

  async updateComputer(id: string): Promise<void> {
    const machine = (await this.snapshot()).machines.find((item) => item.id === id)
    if (!machine?.update || machine.update.state === 'current') throw new WorkspaceError(409)
    const legacy = machine.update.revision === null
    const post = (body: object) =>
      workspaceWrite('/update-computer', 'POST', body, this.identity.sessionId)
    const response = await post(legacy ? { id, legacy: 'terminal' } : { id })
    if (legacy) {
      const { job, origin, key } = await response.json()
      if (typeof job === 'string') {
        try {
          const { withUpdateLink, startLegacyUpdate } = await import('./legacy-update')
          await withUpdateLink(this, this.client, machine, this.identity.account.id, (link) =>
            startLegacyUpdate(link, origin, key),
          )
        } catch (error) {
          await post({ id, failed: job }).catch(() => {})
          throw error
        }
      }
    }
    changed()
  }

  revokeMachine(id: string): Promise<void> {
    return locked(async () => {
      const snapshot = await this.snapshot()
      if (snapshot.machines.some((machine) => machine.id === id)) {
        try {
          await workspaceWrite(
            `/machines/${encodeURIComponent(id)}`,
            'DELETE',
            {},
            this.identity.sessionId,
          )
        } catch (error) {
          if (!(error instanceof WorkspaceError) || error.status !== 404) throw error
        }
        changed()
      }
    })
  }

  async signOut(): Promise<void> {
    await locked(async () => {
      try {
        await workspaceWrite('/logout', 'POST', {}, this.identity.sessionId)
      } catch (error) {
        if (!expiredSession(error)) throw error
        if (await this.clearDevice()) {
          clearBrowserState()
          await clearNotifications()
        }
        return
      }
      this.signedOut = true
      clearBrowserState()
      changed()
      await this.clearDevice()
      await clearNotifications()
    })
  }

  returnToLogin(): void {
    // The logout broadcast can wake this tab's own account and connection watchers.
    void this.discard()
      .catch(() => {})
      .finally(() =>
        window.tutti?.workspaceRequest
          ? location.reload()
          : location.replace(this.signedOut ? '/login' : workspaceHome('session-ended')),
      )
  }

  private discard(): Promise<void> {
    return locked(async () => {
      if (await this.clearDevice()) {
        clearBrowserState()
        await clearNotifications()
      }
    })
  }

  private async clearDevice(): Promise<boolean> {
    this.key = null
    this.token = null
    if ((await loadDevice())?.sessionId !== this.identity.sessionId) return false
    await deleteDevice()
    return true
  }
}

export const expiredSession = (error: unknown): boolean =>
  error instanceof WorkspaceError && error.status === 401

// Other desktop windows share the cookie jar. A successful login wakes signed-out windows.
export function watchAccountLogin(refresh: () => Promise<void>): () => void {
  const channel = new BroadcastChannel(WORKSPACE_CHANNEL)
  loginChannel = channel
  channel.addEventListener('message', refresh)
  window.addEventListener('online', refresh)
  void refresh()
  return () => {
    if (loginChannel === channel) loginChannel = undefined
    channel.close()
    window.removeEventListener('online', refresh)
  }
}

export function watchWorkspace(refresh: () => Promise<void>, interval = REFRESH_MS): () => void {
  let running = false
  const check = (): void => {
    if (running) return
    running = true
    void refresh().finally(() => {
      running = false
    })
  }
  const timer = window.setInterval(check, interval)
  const channel =
    typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel(WORKSPACE_CHANNEL)
  channel?.addEventListener('message', check)
  window.addEventListener('online', check)
  document.addEventListener('visibilitychange', check)
  check()
  return () => {
    window.clearInterval(timer)
    channel?.close()
    window.removeEventListener('online', check)
    document.removeEventListener('visibilitychange', check)
  }
}
