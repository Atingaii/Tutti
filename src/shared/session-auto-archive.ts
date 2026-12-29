// Adapted from https://github.com/KettuAI/Kettu/blob/v0.2.0/src/shared/session-auto-archive.ts
import type { SessionSummary } from './agent-host'
import { botDeliveryWaits, isBotDeliveryPendingDecision, type BotDelivery } from './bot-delivery'
import type { BotRequestSource, BotRequestStatus } from './bots'
import { canArchiveSession, type ArchivableSession } from './session-archive'

/** Metadata set on a session auto-archived after posting an Inbox summary; cleared on restore. */
export interface SessionAutoArchived {
  at: number
  inboxItemId?: string
}

const EMPTY_NOT_DONE_RE =
  /^(?:无|暂无|无遗留|无未完成|没有|没有了|无未做|none|nothing(?:\s+(?:left|remaining|else))?|n\/a|na|nil|[-–—]+)$/i

/**
 * Normalizes a summary's `not_done` / "没做的" text, treating empty or sentinel phrases such as
 * "无", "没有", "None", or "N/A" as omitted so the UI never displays "没做的 无".
 */
export function normalizeArchiveNotDone(raw: string | null | undefined): string | undefined {
  if (typeof raw !== 'string') return undefined
  const trimmed = raw
    .trim()
    .replace(/^(?:\*\*|__)(.*)(?:\*\*|__)$/, '$1')
    .trim()
  if (!trimmed) return undefined
  const bare = trimmed.replace(/[.。!！;；]+$/g, '').trim()
  if (!bare || EMPTY_NOT_DONE_RE.test(bare)) return undefined
  return trimmed
}

/** User settings governing whether agents or Bots may auto-archive finished sessions. */
export interface AutoArchiveSettings {
  /** Allow agents/automation to auto-archive finished top-level user sessions. */
  finishedSessions: boolean
  /** Allow Bots/automation to auto-archive finished Bot work sessions (`origin === 'bot_work'`). */
  finishedBotWork: boolean
}

export const DEFAULT_AUTO_ARCHIVE_SETTINGS: AutoArchiveSettings = {
  finishedSessions: true,
  finishedBotWork: false,
}

export type AutoArchiveBlockReason = 'bot_work_disabled' | 'user_session_disabled'

export type AutoArchiveDecision =
  { allowed: true } | { allowed: false; reason: AutoArchiveBlockReason }

export interface AutoArchivePolicyInput {
  origin?: SessionSummary['origin'] | null
  parentId?: string | null
  startedBy?: string | null
  settings: AutoArchiveSettings
}

/**
 * Evaluates whether an automated/agent-initiated archive is permitted for a session.
 *
 * Guardrails:
 * 1. Respect `settings.finishedBotWork` for `bot_work` sessions.
 * 2. Respect `settings.finishedSessions` for top-level user sessions (`origin === 'user'` with no parent/starter).
 * 3. Parent-started non-`bot_work` child sessions remain manageable by their orchestrator.
 */
export function checkAutoArchivePolicy(input: AutoArchivePolicyInput): AutoArchiveDecision {
  const origin = input.origin ?? 'user'
  if (origin === 'bot_work') {
    if (!input.settings.finishedBotWork) {
      return { allowed: false, reason: 'bot_work_disabled' }
    }
    return { allowed: true }
  }
  if (
    origin === 'user' &&
    (input.parentId ?? null) === null &&
    (input.startedBy ?? null) === null
  ) {
    if (!input.settings.finishedSessions) {
      return { allowed: false, reason: 'user_session_disabled' }
    }
  }
  return { allowed: true }
}

/** Formats a clear agent-facing refusal message for a blocked automatic archive attempt. */
export function autoArchiveRefusalMessage(
  reason: AutoArchiveBlockReason,
  sessionTitle: string,
): string {
  switch (reason) {
    case 'bot_work_disabled':
      return (
        `Cannot auto-archive Bot work session "${sessionTitle}" because auto-archiving finished ` +
        'Bot work sessions is turned off in Settings > Conversation. Leave it in the sidebar for the user to review and archive.'
      )
    case 'user_session_disabled':
      return (
        `Cannot archive "${sessionTitle}" because allowing agents to archive sessions is turned off ` +
        'in Settings > Conversation. Leave it in the sidebar for the user to archive manually.'
      )
  }
}

export type FinishedCandidateSummary = ArchivableSession &
  Pick<
    SessionSummary,
    | 'id'
    | 'pinnedAt'
    | 'permissionCount'
    | 'directPermissionCount'
    | 'workPending'
    | 'stillRunning'
    | 'lastTurn'
  >

export interface FinishedCandidateNode {
  summary: FinishedCandidateSummary
  children: readonly FinishedCandidateNode[]
  subagents?: readonly Pick<
    SessionSummary,
    'status' | 'archivedAt' | 'permissionCount' | 'stillRunning'
  >[]
}

function isBusyOrWaitingSummary(
  summary: Pick<
    SessionSummary,
    'status' | 'permissionCount' | 'directPermissionCount' | 'workPending' | 'stillRunning'
  > & { archivedAt?: number | null },
): boolean {
  if (summary.archivedAt != null) return false
  if (
    summary.status === 'running' ||
    summary.status === 'starting' ||
    summary.status === 'awaiting_permission'
  ) {
    return true
  }
  if ((summary.permissionCount ?? 0) > 0 || (summary.directPermissionCount ?? 0) > 0) {
    return true
  }
  if (summary.workPending === true || summary.stillRunning != null) {
    return true
  }
  return false
}

function hasActiveSubtree(node: FinishedCandidateNode): boolean {
  if (isBusyOrWaitingSummary(node.summary)) return true
  if (
    node.subagents?.some(
      (sub) =>
        sub.archivedAt == null &&
        (sub.status === 'running' ||
          sub.status === 'starting' ||
          sub.status === 'awaiting_permission' ||
          (sub.permissionCount ?? 0) > 0 ||
          sub.stillRunning != null),
    )
  ) {
    return true
  }
  return node.children.some((child) => hasActiveSubtree(child))
}

export interface FinishedArchiveOptions {
  /** Returns true when a Bot work session still has an active linked BotRequest. */
  isActiveBotWork?: (sessionId: string) => boolean
}

/**
 * Whether a single session is finished and safe to include in a user-triggered
 * "Archive finished sessions" batch sweep (excludes pinned, active, waiting, or untouched blank sessions).
 */
export function isFinishedArchivableSession(
  summary: FinishedCandidateSummary,
  options?: FinishedArchiveOptions,
): boolean {
  const activeBotRequest =
    summary.origin === 'bot_work' && options?.isActiveBotWork?.(summary.id) === true
  if (!canArchiveSession(activeBotRequest ? { ...summary, activeBotRequest } : summary)) {
    return false
  }
  if (summary.pinnedAt != null) return false
  if (isBusyOrWaitingSummary(summary)) return false
  return (
    summary.lastTurn != null ||
    summary.status === 'closed' ||
    summary.status === 'failed' ||
    summary.origin === 'bot_work'
  )
}

/**
 * Collects top-level finished archivable session IDs from a project/group session tree.
 * Skips any session that is pinned, untouched, active, waiting for input, or has active descendants.
 */
export function collectFinishedArchivableIds(
  nodes: readonly FinishedCandidateNode[],
  options?: FinishedArchiveOptions,
): string[] {
  const ids: string[] = []
  for (const node of nodes) {
    if (!isFinishedArchivableSession(node.summary, options)) continue
    if (hasActiveSubtree(node)) continue
    ids.push(node.summary.id)
  }
  return ids
}

export interface BotWorkAutoArchiveInput {
  /** Whether `general.autoArchiveFinishedBotWork` is turned on. */
  enabled: boolean
  /** Current BotRequest status; only normally finished (`delivered`) work auto-archives. */
  status: BotRequestStatus
  /** Request source kind (`routine` runs own `origin: 'routine'` sessions, not `bot_work`). */
  sourceKind: BotRequestSource['kind']
  /** Non-null when the request is already archived. */
  archivedAt: number | null
  /** Set when this attempt was superseded by a retry. */
  supersededBy?: string
  /** Underlying work session ID. */
  sessionId: string | null
  /** Whether this work ran in an isolated Git worktree. */
  hasWorktree: boolean
  /** Reported delivery metadata, if any. */
  delivery?: BotDelivery
  /** Whether an undelivered worktree has already been cleanly removed. */
  worktreeCleaned: boolean
  /** Whether completion reporting to the Bot chat is still pending or in flight. */
  reportPending: boolean
  /** Whether finish, rework, stop, cleanup, or auto-archive is currently in flight. */
  lifecycleBusy: boolean
  /** Whether child folder work or outgoing nested hand-offs are still open. */
  hasOpenChildWork: boolean
  /** Whether the underlying session (or any descendant) is active, held, waiting, pinned, detached, or gone. */
  sessionBlocked: boolean
}

/**
 * Evaluates whether the host should automatically archive a finished Bot work session when
 * `general.autoArchiveFinishedBotWork` is enabled.
 */
export function shouldAutoArchiveFinishedBotWork(input: BotWorkAutoArchiveInput): boolean {
  if (!input.enabled) return false
  if (input.status !== 'delivered') return false
  if (input.sourceKind === 'routine') return false
  if (input.archivedAt !== null || input.supersededBy || !input.sessionId) return false
  if (
    input.reportPending ||
    input.lifecycleBusy ||
    input.hasOpenChildWork ||
    input.sessionBlocked
  ) {
    return false
  }
  if (input.delivery) {
    if (botDeliveryWaits(input.delivery) || isBotDeliveryPendingDecision(input.delivery)) {
      return false
    }
    if (input.delivery.steps.some((step) => step.state === 'running')) {
      return false
    }
    if (input.hasWorktree && input.delivery.cleanedAt === undefined) {
      return false
    }
  } else if (input.hasWorktree && !input.worktreeCleaned) {
    return false
  }
  return true
}
