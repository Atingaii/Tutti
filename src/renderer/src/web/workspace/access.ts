// Account access must work before the renderer, encrypted link and push client load.
import type { KeyPair } from '@shared/remote/noise'
import { HOSTED_STORE, run } from '../storage'
import {
  authenticate,
  readWorkspace,
  type AuthAction,
  type Credentials,
  type WorkspaceSnapshot,
} from './api'

const DEVICE_RECORD = 'workspace-device'
const SESSION_LOCK = 'kettu.workspace.session'
export const WORKSPACE_CHANNEL = 'kettu.workspace.changed'

interface SessionDevice {
  sessionId: string
  key: KeyPair
}

export const loadDevice = (): Promise<SessionDevice | undefined> =>
  run('readonly', (store) => store.get(DEVICE_RECORD), HOSTED_STORE)

export const saveDevice = (device: SessionDevice): Promise<IDBValidKey> =>
  run('readwrite', (store) => store.put(device, DEVICE_RECORD), HOSTED_STORE)

export const deleteDevice = (): Promise<undefined> =>
  run('readwrite', (store) => store.delete(DEVICE_RECORD), HOSTED_STORE)

export const locked = <T>(work: () => Promise<T>): Promise<T> =>
  navigator.locks
    ? navigator.locks.request(SESSION_LOCK, { signal: AbortSignal.timeout(15_000) }, work)
    : work()

let loginChannel: BroadcastChannel | undefined

export function changed(): void {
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

export function workspaceDestination(): 'admin' | 'market' | null {
  const next = new URLSearchParams(location.search).get('next')
  if (location.pathname === '/admin' || location.pathname === '/market')
    return location.pathname === '/admin' ? 'admin' : 'market'
  return next === 'admin' || next === 'market' ? next : null
}

export function computerPage(id: string): string {
  return `/?computer=${encodeURIComponent(id)}`
}

export function loadWorkspace(): Promise<WorkspaceSnapshot | null> {
  return locked(async () => {
    const snapshot = await readWorkspace({ initial: true })
    if (!snapshot && (await loadDevice().catch(() => null))) {
      clearBrowserState()
      await deleteDevice().catch(() => {})
      await clearNotifications()
    }
    return snapshot
  })
}

export function signIn(action: AuthAction, credentials: Credentials): Promise<void> {
  return completeLogin(() => authenticate(action, credentials))
}

export function completeLogin(request: () => Promise<unknown>) {
  return locked(async () => {
    await request()
    clearBrowserState()
    changed()
    await deleteDevice().catch(() => {})
    await clearNotifications()
  })
}

export function clearBrowserState(): void {
  if (window.tutti?.workspaceRequest) return
  for (const kind of ['localStorage', 'sessionStorage'] as const) {
    try {
      window[kind].clear()
    } catch {
      continue
    }
  }
}

export async function clearNotifications(): Promise<void> {
  if (window.tutti?.workspaceRequest) return
  const registration = await navigator.serviceWorker?.getRegistration().catch(() => undefined)
  for (const notification of (await registration?.getNotifications().catch(() => [])) ?? []) {
    notification.close()
  }
  await Promise.allSettled([
    import('../push').then(({ unsubscribePush }) => unsubscribePush()),
    import('../push-store').then(({ clearPushStore }) => clearPushStore()),
  ])
}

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
