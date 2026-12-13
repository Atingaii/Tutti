import type { AgentStatus, SessionBranchesResult, SessionSummary } from '@shared/agent-host'
import type { SessionView } from '@shared/thread'
import { hostAt } from '@renderer/lib/host'
import { hostOfSession } from '@renderer/stores/sessions'

export type BranchSwitchBlockReason = 'running' | 'starting' | 'rewound' | 'archived'

const MAX_CACHED_BRANCHES = 64

interface CachedBranches {
  key: string
  data: SessionBranchesResult
}

const branchCache = new Map<string, CachedBranches>()
const branchesInFlight = new Map<string, { key: string; promise: Promise<SessionBranchesResult> }>()

function touchBranchCache(sessionId: string, entry: CachedBranches): void {
  branchCache.delete(sessionId)
  branchCache.set(sessionId, entry)
  while (branchCache.size > MAX_CACHED_BRANCHES) {
    const oldest = branchCache.keys().next().value
    if (oldest === undefined) break
    branchCache.delete(oldest)
  }
}

/** Reads cached native branch metadata for `sessionId` when its refresh key still matches. */
export function getCachedSessionBranches(
  sessionId: string,
  refreshKey: string,
): SessionBranchesResult | null {
  const entry = branchCache.get(sessionId)
  if (!entry || entry.key !== refreshKey) return null
  touchBranchCache(sessionId, entry)
  return entry.data
}

/** Updates the cached native branch snapshot for `sessionId` under `refreshKey`. */
export function setCachedSessionBranches(
  sessionId: string,
  refreshKey: string,
  data: SessionBranchesResult,
): void {
  touchBranchCache(sessionId, { key: refreshKey, data })
}

/** Drops cached native branch metadata for a forgotten session. */
export function forgetSessionBranches(sessionId: string): void {
  branchCache.delete(sessionId)
  branchesInFlight.delete(sessionId)
}

/** Invalidates cached native branch metadata (e.g. on host reconnect). */
export function invalidateSessionBranches(only?: (sessionId: string) => boolean): void {
  if (!only) {
    branchCache.clear()
    branchesInFlight.clear()
    return
  }
  for (const sessionId of [...branchCache.keys()]) {
    if (only(sessionId)) branchCache.delete(sessionId)
  }
  for (const sessionId of [...branchesInFlight.keys()]) {
    if (only(sessionId)) branchesInFlight.delete(sessionId)
  }
}

/** Native session branches are shown only for non-subagent sessions whose harness advertises them. */
export function supportsNativeBranches(
  agent: Pick<AgentStatus, 'capabilities'> | undefined,
  summary: Pick<SessionSummary, 'origin'>,
): boolean {
  return agent?.capabilities.branches === true && summary.origin !== 'subagent'
}

/**
 * Why switching branches is currently blocked for this session, or null when switching is allowed.
 * Mirrors the host-side checks in `SessionManager.switchBranch`.
 */
export function branchSwitchBlockReason(
  session: Pick<SessionView, 'status' | 'waitingBackground' | 'rewound'> | undefined,
  summary: Pick<SessionSummary, 'status' | 'phase'>,
  archived: boolean,
): BranchSwitchBlockReason | null {
  if (archived) return 'archived'
  if (session?.rewound) return 'rewound'
  const status = session?.status ?? summary.status
  if (status === 'starting') return 'starting'
  const waitingBackground =
    status === 'running' &&
    (session ? session.waitingBackground === true : summary.phase === 'waiting_background')
  if ((status === 'running' && !waitingBackground) || status === 'awaiting_permission') {
    return 'running'
  }
  return null
}

/** Fetches the native branch tree for a session from its owning host (local or remote). */
export function fetchSessionBranches(
  summary: Pick<SessionSummary, 'id' | 'projectPath'>,
): Promise<SessionBranchesResult> {
  return hostAt(hostOfSession(summary), 'sessions.branches', { sessionId: summary.id })
}

/**
 * Cached & in-flight-deduplicated branch fetch keyed by `refreshKey`, preventing redundant
 * `sessions.branches` RPCs when switching back and forth between sessions or split panes.
 */
export function fetchSessionBranchesCached(
  summary: Pick<SessionSummary, 'id' | 'projectPath'>,
  refreshKey: string,
): Promise<SessionBranchesResult> {
  const cached = getCachedSessionBranches(summary.id, refreshKey)
  if (cached) return Promise.resolve(cached)
  const existing = branchesInFlight.get(summary.id)
  if (existing && existing.key === refreshKey) return existing.promise
  const promise = fetchSessionBranches(summary)
    .then((data) => {
      setCachedSessionBranches(summary.id, refreshKey, data)
      return data
    })
    .finally(() => {
      if (branchesInFlight.get(summary.id)?.promise === promise) {
        branchesInFlight.delete(summary.id)
      }
    })
  branchesInFlight.set(summary.id, { key: refreshKey, promise })
  return promise
}

/** Switches the session's native branch on its owning host, syncing history and next-turn context. */
export function switchSessionBranch(
  summary: Pick<SessionSummary, 'id' | 'projectPath'>,
  branchId: string,
): Promise<SessionBranchesResult> {
  return hostAt(hostOfSession(summary), 'sessions.switchBranch', {
    sessionId: summary.id,
    branchId,
  })
}

/** Formats a branch segment timestamp concisely (time only for today, short date + time earlier). */
export function formatBranchTime(
  timestamp: number | null,
  locale: string,
  now = Date.now(),
): string | null {
  if (timestamp === null || !Number.isFinite(timestamp)) return null
  const date = new Date(timestamp)
  const current = new Date(now)
  const sameDay =
    date.getFullYear() === current.getFullYear() &&
    date.getMonth() === current.getMonth() &&
    date.getDate() === current.getDate()
  try {
    return sameDay
      ? new Intl.DateTimeFormat(locale, { hour: '2-digit', minute: '2-digit' }).format(date)
      : new Intl.DateTimeFormat(locale, {
          month: 'short',
          day: 'numeric',
          hour: '2-digit',
          minute: '2-digit',
        }).format(date)
  } catch {
    return date.toISOString().slice(11, 16)
  }
}
