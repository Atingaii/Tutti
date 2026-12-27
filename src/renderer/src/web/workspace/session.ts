import { WorkspaceRouter } from './relay-router'
import { forcedRestartSessions } from '@shared/update-resume'
import type { HostLink } from '@shared/remote/link'
import type { Hello } from '@shared/remote/protocol'
import { generateKeyPair, type KeyPair } from '@shared/remote/noise'
import { currentPrimitives } from '@shared/remote/primitives'
import { encodeRelayBytes, hostsPath, parseRelayHosts } from '@shared/remote/relay'
import { TUTTI_ORIGIN, workspaceCredential, workspaceRelayAddress } from '@shared/remote/workspace'
import {
  issueEnrollment,
  issueRelayToken,
  readWorkspace,
  workspaceGet,
  WorkspaceError,
  workspaceWrite,
  type WorkspaceMachine,
  type WorkspaceSnapshot,
} from './api'

import {
  locked,
  WORKSPACE_CHANNEL,
  loadDevice,
  saveDevice,
  deleteDevice,
  changed,
  clearBrowserState,
  clearNotifications,
  workspaceHome,
} from './access'
export {
  loadWorkspace,
  watchAccountLogin,
  workspaceHome,
  computerPage,
  signIn,
  type WorkspaceNotice,
} from './access'

const REFRESH_MS = 8_000
const TOKEN_RENEW_MS = 15_000

export class WorkspaceSession {
  private signingOut: Promise<void> | null = null
  private key: Promise<KeyPair> | null = null
  private token: Awaited<ReturnType<typeof issueRelayToken>> | null = null
  private issuing: Promise<string> | null = null

  updateLink?: (machine: WorkspaceMachine) => HostLink | undefined

  readonly router: WorkspaceRouter
  private readId = 0
  private directory: { readId: number; snapshot?: WorkspaceSnapshot }

  constructor(
    private readonly identity: WorkspaceSnapshot,
    private readonly client: Hello['client'],
  ) {
    this.directory = { readId: 0, snapshot: identity }
    this.router = new WorkspaceRouter(identity.account.id, identity.relays ?? [], identity.mainLegs)
    void this.router.measure()
  }

  // One tick per signed-in workspace. Readers that are due on the same tick
  // share poll(), but slow presence checks never hold up access revocation.
  private readonly readers = new Set<(forced: boolean) => void>()
  private stopWatching?: () => void
  private lastRead = performance.now()

  watch(
    refresh: () => Promise<void>,
    { interval = REFRESH_MS, immediate = true }: { interval?: number; immediate?: boolean } = {},
  ): () => void {
    let next = this.lastRead + interval
    let running = false
    let queued = false
    const check = (forced: boolean) => {
      // A private network can reach this origin even when the browser reports offline.
      // Always consume the initial presence result and keep checking the actual lease.
      if (!this.readers.has(check)) return
      const now = performance.now()
      if (!forced && now + 50 < next) return
      if (running) {
        queued ||= forced
        return
      }
      next = forced || next + interval <= now ? now + interval : next + interval
      running = true
      void refresh().finally(() => {
        running = false
        if (queued) {
          queued = false
          check(true)
        }
      })
    }
    this.readers.add(check)
    this.stopWatching ??= watchWorkspace((forced) => {
      for (const read of this.readers) read(forced)
    })
    check(immediate)
    return () => {
      this.readers.delete(check)
      if (this.readers.size === 0) {
        this.stopWatching?.()
        this.stopWatching = undefined
      }
    }
  }

  private polling?: Promise<WorkspaceSnapshot>
  poll(): Promise<WorkspaceSnapshot> {
    return (this.polling ??= this.snapshot().finally(() => {
      this.polling = undefined
    }))
  }

  async snapshot(): Promise<WorkspaceSnapshot> {
    const web = !window.tutti?.workspaceRequest
    if (web && this.signingOut) throw new WorkspaceError(401)
    const readId = ++this.readId
    const snapshot = await readWorkspace({ previous: web ? this.directory.snapshot : undefined })
    if (
      snapshot?.sessionId !== this.identity.sessionId ||
      snapshot.account.id !== this.identity.account.id ||
      (web && this.signingOut)
    ) {
      this.directory = { readId: this.readId }
      throw new WorkspaceError(401)
    }
    if (web) {
      // A direct read can finish ahead of a poll. Never restore older keys or routes.
      if (readId <= this.directory.readId) {
        if (!this.directory.snapshot) throw new WorkspaceError(401)
        return this.directory.snapshot
      }
      this.directory = { readId, snapshot }
      // Rebuild the cached navigation and command list after a live role change.
      if (snapshot.admin !== this.identity.admin) location.reload()
    }
    if (this.router.update(snapshot.relays ?? [], snapshot.mainLegs)) this.forgetRelayToken()
    this.lastRead = performance.now()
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
        // Reconfirm the owner before replacing an existing record. A first registration
        // is already session-bound by the PUT and the same cross-tab lock.
        if (old) await this.snapshot()
        await saveDevice({ sessionId: this.identity.sessionId, key })
      }
      const registered = await workspaceWrite(
        '/device-key',
        'PUT',
        { key: encodeRelayBytes(key.publicKey) },
        this.identity.sessionId,
      )
      void registered.text().catch(() => {})
      return key
    }).catch((error: unknown) => {
      this.key = null
      throw error
    }))
  }

  relayToken(): Promise<string> {
    if (this.signingOut) return Promise.reject(new WorkspaceError(401))
    if (this.token && this.token.expiresAt - TOKEN_RENEW_MS > Date.now()) {
      return Promise.resolve(this.token.token)
    }
    if (this.issuing) return this.issuing
    // Issuing a session-bound grant never changes the shared device key. Let the two
    // round trips overlap, but discard an answer after sign-out or a catalog change.
    const pending = issueRelayToken(this.identity.sessionId)
      .then((grant) => {
        if (this.issuing !== pending || this.signingOut) throw new WorkspaceError(409)
        this.token = grant
        return grant.token
      })
      .finally(() => {
        if (this.issuing === pending) this.issuing = null
      })
    this.issuing = pending
    return pending
  }

  relayCredential(endpoint: { id: string; url: string }, token: string) {
    if (!this.token || this.token.token !== token) return undefined
    return workspaceCredential(this.router.primary, endpoint, token, this.token.relays)
  }

  forgetRelayToken(refused?: string): void {
    if (refused && this.token?.token !== refused) return
    this.token = null
    if (!refused) this.issuing = null
  }

  /** Regional presence is available immediately. Missing machines may still be on the primary. */
  presence(machines: WorkspaceMachine[], { initial = false } = {}) {
    const confirmed = new Set(
      machines.filter((m) => this.router.online(m.relayId)).map((m) => m.id),
    )
    const online =
      confirmed.size === machines.length
        ? Promise.resolve(confirmed)
        : this.primaryPresence(machines, confirmed, initial)
    return { confirmed, online }
  }

  private async primaryPresence(
    machines: WorkspaceMachine[],
    regional: ReadonlySet<string>,
    initial: boolean,
  ): Promise<ReadonlySet<string>> {
    const origin = location.origin
    const endpoint = workspaceRelayAddress(origin, new URL(hostsPath(), origin).href)
    let response: Response
    for (const retry of [false, true]) {
      const token = await this.relayToken()
      try {
        response = await workspaceGet(endpoint, {
          credentials: 'omit',
          initial: initial && !retry && !regional.size,
          timeoutMs: regional.size ? 1800 : 10_000,
          headers: { Authorization: `Bearer ${token}` },
        })
      } catch (error) {
        if (regional.size) return regional
        throw error
      }
      if (response.ok) {
        const online = parseRelayHosts(await response.json())
        if (!online) throw new Error('Invalid workspace presence')
        const owned = new Map(machines.map((machine) => [machine.id, machine]))
        const present = new Set(regional)
        for (const host of online) {
          const machine = host.clientId ? owned.get(host.clientId) : undefined
          if (machine?.relayId === host.id && machine.hostKey === host.key) present.add(machine.id)
        }
        return present
      }
      if (response.status !== 401 || retry) break
      this.forgetRelayToken(token)
    }
    if (regional.size) return regional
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

  async updateImpact(id: string) {
    const machine = (await this.snapshot()).machines.find((m) => m.id === id)
    if (!machine) throw new WorkspaceError(409)
    const { withUpdateLink } = await import('./legacy-update')
    return withUpdateLink(this, this.client, machine, this.identity.account.id, async (link) => {
      if (link.state.kind !== 'connected' || !link.state.welcome.terminal)
        throw new WorkspaceError(403)
      const work = (await link.request(
        'updates.runningWork',
        undefined,
        AbortSignal.timeout(7000),
      )) as import('@shared/ipc').RunningWork & { incomplete?: boolean }
      return summarizeUpdateImpact(work)
    })
  }

  async updateComputer(id: string, confirmed?: number): Promise<void> {
    const machine = (await this.snapshot()).machines.find((item) => item.id === id)
    if (!machine?.update || machine.update.state === 'current') throw new WorkspaceError(409)
    if (confirmed !== undefined) {
      if (
        machine.update.revision === null ||
        machine.update.migration ||
        confirmed !== machine.update.target ||
        confirmed <= machine.update.revision
      )
        throw new WorkspaceError(409)
      const { withUpdateLink, startConfirmedUpdate } = await import('./legacy-update')
      await withUpdateLink(this, this.client, machine, this.identity.account.id, (link) =>
        startConfirmedUpdate(link, confirmed),
      )
      changed()
      return
    }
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

  signOut(): Promise<void> {
    this.directory = { readId: this.readId }
    return (this.signingOut ??= this.revokeSession().catch((error: unknown) => {
      this.signingOut = null
      throw error
    }))
  }

  private revokeSession(): Promise<void> {
    return locked(async () => {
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
      clearBrowserState()
      changed()
      await this.clearDevice()
      await clearNotifications()
    })
  }

  returnToLogin(): void {
    // An explicit logout owns navigation. Its caller may still need to persist the cloud switch.
    if (this.signingOut) return
    this.directory = { readId: this.readId }
    void this.discard()
      .catch(() => {})
      .finally(() => {
        if (this.signingOut) return
        if (window.tutti?.workspaceRequest) location.reload()
        else location.replace(workspaceHome('session-ended'))
      })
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
    this.router.network.update([])
    this.key = null
    this.forgetRelayToken()
    if ((await loadDevice())?.sessionId !== this.identity.sessionId) return false
    await deleteDevice()
    return true
  }
}

export const expiredSession = (error: unknown): boolean =>
  error instanceof WorkspaceError && error.status === 401

function watchWorkspace(tick: (forced: boolean) => void): () => void {
  const check = () => tick(true)
  // A tab can receive pageshow, visibilitychange and online for the same wake.
  // A cross-tab sign-out always bypasses this coalescing.
  let wake: number | undefined
  const resume = () => {
    if (wake !== undefined) return
    wake = window.setTimeout(() => {
      wake = undefined
      check()
    }, 0)
  }
  let last = Date.now()
  const timer = window.setInterval(() => {
    if (!document.hidden || Date.now() - last >= 60_000) {
      last = Date.now()
      tick(false)
    }
  }, REFRESH_MS)
  const visible = () => {
    if (!document.hidden) resume()
  }
  const channel =
    typeof BroadcastChannel === 'undefined' ? null : new BroadcastChannel(WORKSPACE_CHANNEL)
  channel?.addEventListener('message', check)
  window.addEventListener('online', resume)
  document.addEventListener('visibilitychange', visible)
  window.addEventListener('pageshow', visible)
  return () => {
    window.clearTimeout(wake)
    window.clearInterval(timer)
    channel?.close()
    window.removeEventListener('online', resume)
    document.removeEventListener('visibilitychange', visible)
    window.removeEventListener('pageshow', visible)
  }
}

export function summarizeUpdateImpact(
  work: import('@shared/ipc').RunningWork & { incomplete?: boolean },
) {
  const safe = forcedRestartSessions(work, Date.now())
  if (!safe || !Array.isArray(work.terminals)) throw new WorkspaceError(409)
  const ids = new Set(safe.map((item) => item.sessionId))
  return {
    sessions: work.sessions.map((item) => ({
      id: item.sessionId,
      title: item.title || item.agentId,
      eligible: ids.has(item.sessionId),
    })),
    eligible: ids.size,
    terminals: work.terminals.length,
  }
}
export type UpdateImpact = ReturnType<typeof summarizeUpdateImpact>
