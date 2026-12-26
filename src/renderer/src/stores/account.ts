import { openWorkspaceSettings } from './workspace'
import { create } from 'zustand'
import type { AccountStatus } from '@shared/account'

/** Minimum gap between automatic account refreshes triggered by window focus. */
export const FOCUS_CHECK_COOLDOWN_MS = 10 * 60_000

interface AccountStore {
  /** What main has; null until the first read. */
  status: AccountStatus | null
}

export const useAccountStore = create<AccountStore>()(() => ({ status: null }))

let lastCheckedAt = 0
let revision = 0
let inFlight: Promise<void> | null = null

function shouldRecordCheck(status: AccountStatus): boolean {
  return status.state !== 'signed-in' || !status.refreshProblem
}

function take(call: () => Promise<AccountStatus>, what: string, checking = false): Promise<void> {
  const started = ++revision
  if (!checking) lastCheckedAt = 0
  const request = (async () => {
    try {
      const status = await call()
      if (started === revision) useAccountStore.setState({ status })
      return useAccountStore.getState().status
    } catch (error) {
      console.error(`Could not ${what}`, error)
      return null
    }
  })().then((status) => {
    if (inFlight !== request) return
    inFlight = null
    if (checking) lastCheckedAt = status && shouldRecordCheck(status) ? Date.now() : 0
  })
  inFlight = request
  return request
}

/**
 * Reads the status and follows main's changes, then reads the account from the service, at start,
 * on network recovery, and on window focus (throttled by {@link FOCUS_CHECK_COOLDOWN_MS}) so the
 * sidebar's row stays current without polling on every rapid window switch. Called once at
 * bootstrap.
 */
export async function initAccount(): Promise<void> {
  if (window.tutti.workspaceRequest) return
  window.tutti.account.onChanged((status) => {
    revision++
    const prev = useAccountStore.getState().status
    const prevId = prev?.state === 'signed-in' ? prev.account.id : null
    const nextId = status.state === 'signed-in' ? status.account.id : null
    if (prevId !== nextId || prev?.state !== status.state) {
      lastCheckedAt = 0
      inFlight = null
    }
    useAccountStore.setState({ status })
  })
  window.addEventListener('focus', () => {
    if (Date.now() - lastCheckedAt < FOCUS_CHECK_COOLDOWN_MS) return
    void checkAccount()
  })
  window.addEventListener('online', () => void checkAccount())
  await take(() => window.tutti.account.status(), 'read the account')
  await checkAccount()
}

/** Reads the account from the service again, as when Settings › Account shows. */
export function checkAccount(): Promise<void> {
  if (window.tutti.workspaceRequest) return Promise.resolve()
  return inFlight ?? take(() => window.tutti.account.check(), 'check the account', true)
}

export async function signIn(): Promise<void> {
  if (window.tutti.workspaceRequest) {
    openWorkspaceSettings()
    return
  }
  await take(() => window.tutti.account.signIn(), 'start signing in')
}

export async function cancelSignIn(): Promise<void> {
  await take(() => window.tutti.account.cancelSignIn(), 'cancel signing in')
}

export async function signOut(): Promise<void> {
  await take(() => window.tutti.account.signOut(), 'sign out')
}
