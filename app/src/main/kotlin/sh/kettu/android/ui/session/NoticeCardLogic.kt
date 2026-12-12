package cn.sparkon.tutti.ui.session

import sh.kettu.kit.model.NoticeEntry
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.ThreadEntry

/** Machine-readable `NoticeEntry.cause` values from Kettu's thread protocol. */
internal object NoticeCauses {
    const val TURN_FAILED = "turn_failed"
    const val AGENT_STOPPED = "agent_stopped"
    const val OUT_OF_CREDIT = "out_of_credit"
    const val REPORTS_PAUSED = "reports_paused"
    const val UPDATE_RESUMED = "update_resumed"
    const val UPDATE_RESUME_BLOCKED = "update_resume_blocked"
}

/** Visual tone for rendering a [NoticeEntry]. */
internal enum class NoticeVisualTone {
    ERROR,
    WARNING,
    INFO,
}

/** Semantic leading icon for a [NoticeEntry]. */
internal enum class NoticeIconKind {
    ERROR,
    WARNING,
    WALLET,
    PAUSE,
    INFO,
}

/** Primary recovery action offered on the latest actionable [NoticeEntry]. */
internal enum class NoticePrimaryAction {
    /** Re-runs the failed turn via `sessions.retry`. */
    RETRY,

    /** Continues a cut or restart-blocked turn via `sessions.queue("Continue")`. */
    RESUME,
}

/**
 * Presentation attributes derived from [NoticeEntry] severity and semantic `cause`.
 * Raw protocol `cause` strings are never shown as user-facing text.
 */
internal data class NoticePresentation(
    val tone: NoticeVisualTone,
    val icon: NoticeIconKind,
)

/** Action affordances resolved for a specific [NoticeEntry] in a thread. */
internal data class NoticeCardActions(
    val primaryAction: NoticePrimaryAction? = null,
    val showUsageAction: Boolean = false,
    val showCopyDetails: Boolean = false,
) {
    val hasAnyAction: Boolean
        get() = primaryAction != null || showUsageAction || showCopyDetails
}

private val RETRYABLE_NOTICE_CAUSES = setOf(
    NoticeCauses.TURN_FAILED,
    NoticeCauses.OUT_OF_CREDIT,
)

private val RESUMABLE_NOTICE_CAUSES = setOf(
    NoticeCauses.AGENT_STOPPED,
    NoticeCauses.UPDATE_RESUME_BLOCKED,
)

/**
 * Resolves the visual tone and icon for [entry] based on its `cause` and `severity`,
 * aligning with Desktop (`basic.tsx` / `out-of-credit.tsx` / `update-resume-notice.tsx`)
 * and iOS (`EntryViews.swift`).
 */
internal fun resolveNoticePresentation(entry: NoticeEntry): NoticePresentation = when (entry.cause) {
    NoticeCauses.OUT_OF_CREDIT -> NoticePresentation(
        tone = NoticeVisualTone.WARNING,
        icon = NoticeIconKind.WALLET,
    )
    NoticeCauses.UPDATE_RESUME_BLOCKED -> NoticePresentation(
        tone = NoticeVisualTone.WARNING,
        icon = NoticeIconKind.WARNING,
    )
    NoticeCauses.UPDATE_RESUMED -> NoticePresentation(
        tone = NoticeVisualTone.INFO,
        icon = NoticeIconKind.INFO,
    )
    NoticeCauses.REPORTS_PAUSED -> NoticePresentation(
        tone = NoticeVisualTone.INFO,
        icon = NoticeIconKind.PAUSE,
    )
    NoticeCauses.AGENT_STOPPED -> NoticePresentation(
        tone = NoticeVisualTone.ERROR,
        icon = NoticeIconKind.ERROR,
    )
    else -> when (entry.severity) {
        NoticeEntry.Severity.ERROR -> NoticePresentation(
            tone = NoticeVisualTone.ERROR,
            icon = NoticeIconKind.ERROR,
        )
        NoticeEntry.Severity.WARNING -> NoticePresentation(
            tone = NoticeVisualTone.WARNING,
            icon = NoticeIconKind.WARNING,
        )
        NoticeEntry.Severity.INFO -> NoticePresentation(
            tone = NoticeVisualTone.INFO,
            icon = NoticeIconKind.INFO,
        )
    }
}

/**
 * Builds the plain-text details copied by the "Copy details" action.
 * Intentionally excludes raw protocol `cause` identifiers.
 */
internal fun formatNoticeCopyText(entry: NoticeEntry): String =
    listOfNotNull(
        entry.title.trim().takeIf { it.isNotEmpty() },
        entry.description?.trim()?.takeIf { it.isNotEmpty() },
    ).joinToString("\n")

/**
 * Computes actionable notice affordances by entry id for the current thread snapshot.
 *
 * Rules aligned with Desktop (`failed-turn.tsx`, `cut-turn.tsx`, `update-resume.ts`, `thread.ts`)
 * and iOS (`EntryViews.swift`):
 * - No action buttons while offline, archived, or when the session is not idle (`ready` / `closed`).
 * - At most one trailing turn-ending notice receives actions; historical notices and non-retryable
 *   error notices (such as mode-switch errors with `cause == null`) never show Retry.
 * - `turn_failed` and `out_of_credit` offer Retry on non-subagent sessions (plus View usage for
 *   `out_of_credit`).
 * - `agent_stopped` and `update_resume_blocked` offer Resume on top-level `user` sessions while
 *   still in the latest turn.
 */
internal fun resolveNoticeCardActionsMap(
    entries: List<ThreadEntry>,
    hasOlder: Boolean,
    status: SessionStatus?,
    origin: SessionOrigin?,
    isOnline: Boolean,
    isArchived: Boolean = false,
): Map<String, NoticeCardActions> {
    if (!isOnline || isArchived) return emptyMap()
    if (status != SessionStatus.READY && status != SessionStatus.CLOSED) return emptyMap()

    val retryable = if (origin != SessionOrigin.SUBAGENT) {
        findTrailingRetryableNotice(entries = entries, hasOlder = hasOlder)
    } else {
        null
    }
    if (retryable != null) {
        return mapOf(
            retryable.id to NoticeCardActions(
                primaryAction = NoticePrimaryAction.RETRY,
                showUsageAction = retryable.cause == NoticeCauses.OUT_OF_CREDIT,
                showCopyDetails = true,
            ),
        )
    }

    val resumable = if (origin == SessionOrigin.USER) {
        findLatestTurnResumableNotice(entries)
    } else {
        null
    }
    if (resumable != null) {
        return mapOf(
            resumable.id to NoticeCardActions(
                primaryAction = NoticePrimaryAction.RESUME,
                showUsageAction = false,
                showCopyDetails = true,
            ),
        )
    }

    return emptyMap()
}

/**
 * Mirrors Desktop `retryableTurn` + `trailingRetryableNotice` (`kettu/src/shared/thread.ts`):
 * finds the trailing `turn_failed` or `out_of_credit` notice of the latest turn, ignoring
 * trailing non-turn-ending notices and git events, while stopping if newer work, a turn end,
 * or another turn-ending notice came after it.
 */
private fun findTrailingRetryableNotice(
    entries: List<ThreadEntry>,
    hasOlder: Boolean,
): NoticeEntry? {
    var candidate: NoticeEntry? = null
    for (i in entries.lastIndex downTo 0) {
        when (val item = entries[i]) {
            is ThreadEntry.User -> {
                if (item.entry.steered != true) {
                    return candidate
                }
            }
            is ThreadEntry.Notice -> {
                if (candidate == null) {
                    val cause = item.entry.cause
                    if (cause in RETRYABLE_NOTICE_CAUSES) {
                        candidate = item.entry
                    } else if (cause in RESUMABLE_NOTICE_CAUSES) {
                        // A newer agent_stopped / update_resume_blocked supersedes earlier failures.
                        return null
                    }
                }
            }
            is ThreadEntry.Git -> Unit
            else -> {
                if (candidate == null) return null
            }
        }
    }
    // Without an opening user prompt on this page, retry is valid only when earlier pages exist
    // (matching Desktop `failed-turn.tsx` and host `sessions.retry` for paged threads).
    return if (hasOlder) candidate else null
}

/**
 * Mirrors Desktop `CutTurnEnd` (`cut-turn.tsx`) and `UpdateResumeBlockedNotice`
 * (`update-resume.ts`): finds the latest `agent_stopped` or `update_resume_blocked` notice
 * within the latest turn (no newer non-steered user message, turn completion, or newer
 * retryable failure after it).
 */
private fun findLatestTurnResumableNotice(entries: List<ThreadEntry>): NoticeEntry? {
    for (i in entries.lastIndex downTo 0) {
        when (val item = entries[i]) {
            is ThreadEntry.User -> {
                if (item.entry.steered != true) return null
            }
            is ThreadEntry.Notice -> {
                val cause = item.entry.cause
                if (cause in RESUMABLE_NOTICE_CAUSES) return item.entry
                if (cause in RETRYABLE_NOTICE_CAUSES) return null
            }
            is ThreadEntry.TurnEnd -> return null
            else -> Unit
        }
    }
    return null
}
