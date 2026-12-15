import type { BusySession } from './host-control'

// One-shot manifest of user sessions interrupted when the app or a workspace host restarts to install an update.

export const UPDATE_RESUME_FILE = 'update-resume.json'

/** Ignore records older than this so a failed update launched hours later never resumes old work. */
export const UPDATE_RESUME_MAX_AGE_MS = 30 * 60 * 1000

/** Tolerate minor wall-clock adjustments while rejecting far-future timestamps. */
export const UPDATE_RESUME_FUTURE_SKEW_MS = 60 * 1000

/** Bound the number of sessions processed at startup. */
export const UPDATE_RESUME_MAX_SESSIONS = 100

export interface UpdateResumeSession {
  /** Workspace updates must match the exact turn at shutdown. */
  startedAt?: number
  sessionId: string
  /** True when the interrupted turn was blocked awaiting user approval or input. */
  waitingForUser: boolean
  /** True when the session was waiting on background tasks, timers, or subagents. */
  waitingBackground?: boolean
}

export interface UpdateResumeFile {
  version: 1
  createdAt: number
  fromVersion: string
  /** The signed workspace revision that must have connected before automatic continuation. */
  workspaceRevision?: number
  sessions: UpdateResumeSession[]
}

export function isUpdateResumeSession(value: unknown): value is UpdateResumeSession {
  if (typeof value !== 'object' || value === null) return false
  const { sessionId, waitingForUser, waitingBackground, startedAt } = value as Record<
    string,
    unknown
  >
  return (
    (startedAt === undefined ||
      (typeof startedAt === 'number' && Number.isSafeInteger(startedAt) && startedAt > 0)) &&
    typeof sessionId === 'string' &&
    sessionId.length > 0 &&
    sessionId.length <= 256 &&
    typeof waitingForUser === 'boolean' &&
    (waitingBackground === undefined || typeof waitingBackground === 'boolean')
  )
}

/** Deduplicates sessions by id; if any duplicate was waiting for the user, keep the safer flag. */
export function normalizeUpdateResumeSessions(
  sessions: readonly UpdateResumeSession[],
): UpdateResumeSession[] {
  const byId = new Map<string, UpdateResumeSession>()
  for (const item of sessions) {
    if (!isUpdateResumeSession(item)) continue
    const waitingBackground = item.waitingBackground === true ? true : undefined
    const existing = byId.get(item.sessionId)
    if (existing) {
      if (item.waitingForUser) existing.waitingForUser = true
      if (waitingBackground) existing.waitingBackground = true
    } else if (byId.size < UPDATE_RESUME_MAX_SESSIONS) {
      byId.set(item.sessionId, {
        sessionId: item.sessionId,
        ...(item.startedAt !== undefined ? { startedAt: item.startedAt } : {}),
        waitingForUser: item.waitingForUser,
        ...(waitingBackground ? { waitingBackground: true } : {}),
      })
    }
  }
  return [...byId.values()]
}

/** Validates raw JSON read from `update-resume.json`; returns null when malformed. */
export function parseUpdateResumeFile(raw: unknown): UpdateResumeFile | null {
  if (typeof raw !== 'object' || raw === null || Array.isArray(raw)) return null
  const { version, createdAt, fromVersion, sessions, workspaceRevision } = raw as Record<
    string,
    unknown
  >
  if (
    version !== 1 ||
    typeof createdAt !== 'number' ||
    !Number.isFinite(createdAt) ||
    createdAt <= 0 ||
    typeof fromVersion !== 'string' ||
    fromVersion.length > 256 ||
    !Array.isArray(sessions)
  ) {
    return null
  }
  const normalized = normalizeUpdateResumeSessions(sessions.filter(isUpdateResumeSession))
  if (
    workspaceRevision !== undefined &&
    (typeof workspaceRevision !== 'number' ||
      !Number.isSafeInteger(workspaceRevision) ||
      !/^[1-9]\d{0,14}$/.test(fromVersion) ||
      workspaceRevision <= Number(fromVersion) ||
      normalized.length !== sessions.length ||
      normalized.some((item) => !item.startedAt || item.waitingForUser || item.waitingBackground))
  )
    return null
  return {
    version: 1,
    ...(typeof workspaceRevision === 'number' ? { workspaceRevision } : {}),
    createdAt,
    fromVersion,
    sessions: normalized,
  }
}

/** Whether a parsed update-resume record is within its validity window. */
export function isFreshUpdateResume(
  file: Pick<UpdateResumeFile, 'createdAt'>,
  now = Date.now(),
  maxAgeMs = UPDATE_RESUME_MAX_AGE_MS,
): boolean {
  return file.createdAt <= now + UPDATE_RESUME_FUTURE_SKEW_MS && now - file.createdAt <= maxAgeMs
}

/** A confirmed replacement can recover a safe subset. Never change the all-idle
 * policy of a scheduled update or infer capabilities from an older host. */
export function forcedRestartSessions(
  work: { sessions: readonly BusySession[]; incomplete?: boolean },
  now: number,
): UpdateResumeSession[] | null {
  if (work.incomplete !== false || work.sessions.length > UPDATE_RESUME_MAX_SESSIONS) return null
  const seen = new Set<string>()
  const ready: UpdateResumeSession[] = []
  for (const item of work.sessions) {
    const { sessionId, turnStartedAt: startedAt } = item
    if (!sessionId || sessionId.length > 256 || seen.has(sessionId)) return null
    seen.add(sessionId)
    if (
      item.canResumeAfterUpdate !== true ||
      item.background ||
      item.updateBlock ||
      !startedAt ||
      !Number.isSafeInteger(startedAt) ||
      startedAt < 0 ||
      now - startedAt < 30_000
    )
      continue
    ready.push({ sessionId, startedAt, waitingForUser: false })
  }
  return ready.sort((a, b) => (a.sessionId < b.sessionId ? -1 : 1))
}
