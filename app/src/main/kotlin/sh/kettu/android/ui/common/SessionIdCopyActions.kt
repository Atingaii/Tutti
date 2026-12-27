package cn.sparkon.tutti.ui.common

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView

/**
 * Availability of the PR / CLI resume / Session ID action group inside a session context menu.
 *
 * All actions in this group operate on local metadata (opening a known PR URL or copying strings
 * to the clipboard), so they stay enabled even when the host is offline.
 */
internal data class SessionContextCopyActions(
    val pullRequestUrl: String?,
    val pullRequestNumber: Int?,
    val resumeCommand: String?,
    val sessionId: String?,
) {
    val hasPullRequest: Boolean
        get() = !pullRequestUrl.isNullOrBlank() && pullRequestNumber != null

    val hasCopyResumeCommand: Boolean
        get() = !resumeCommand.isNullOrBlank()

    val hasCopySessionId: Boolean
        get() = !sessionId.isNullOrBlank()

    val hasAnyAction: Boolean
        get() = hasPullRequest || hasCopyResumeCommand || hasCopySessionId
}

/** Long-press menu mode for an expanded child row inside a project session tree. */
internal enum class ChildRowMenuKind {
    /** No context menu (for example, an unstarted workflow step without a backing session). */
    NONE,

    /** Full session context menu for a user sub-session row. */
    FULL_SESSION,

    /** Copy-only context menu for a workflow step row backed by a Kettu session ID. */
    STEP_COPY_ONLY,
}

/** Resolved long-press context menu state for a child row in the project session tree. */
internal data class ChildRowContextMenuState(
    val kind: ChildRowMenuKind,
    val resumeCommand: String?,
    val sessionId: String?,
) {
    val hasContextMenu: Boolean
        get() = kind != ChildRowMenuKind.NONE

    val hasCopyResumeCommand: Boolean
        get() = !resumeCommand.isNullOrBlank()

    val hasCopySessionId: Boolean
        get() = !sessionId.isNullOrBlank()
}

/**
 * Pure Kettu session-ID resolution and context-menu availability helpers.
 *
 * Always selects Kettu's own `sessionId` (never the underlying agent's `acpSessionId`) so copied
 * IDs work directly with Kettu session tools, while leaving CLI resume commands on `acpSessionId`.
 */
internal object SessionIdCopyActions {

    /** Returns the first non-blank Kettu session ID from [candidates], trimmed of whitespace. */
    fun resolveKettuSessionId(vararg candidates: String?): String? =
        candidates.firstOrNull { !it.isNullOrBlank() }?.trim()

    /**
     * Returns Kettu's own session ID for [summary], ignoring [SessionSummary.acpSessionId].
     * Returns null when [SessionSummary.id] is blank.
     */
    fun sessionIdToCopy(summary: SessionSummary): String? =
        resolveKettuSessionId(summary.id)

    /**
     * Resolves Kettu's own session ID for an open session screen or Session Info sheet.
     * Never reads [SessionSummary.acpSessionId].
     */
    fun sessionIdToCopy(
        sessionId: String?,
        view: SessionView? = null,
        summary: SessionSummary? = null,
    ): String? = resolveKettuSessionId(sessionId, view?.id, summary?.id)

    /** Computes the PR / CLI resume / Kettu session ID context-menu actions for [session]. */
    fun contextActionsFor(session: SessionSummary): SessionContextCopyActions {
        val pr = session.pr
        return SessionContextCopyActions(
            pullRequestUrl = pr?.url?.takeIf { it.isNotBlank() },
            pullRequestNumber = pr?.number,
            resumeCommand = ProjectRpcActions.resumeCommandOf(session),
            sessionId = sessionIdToCopy(session),
        )
    }

    /**
     * Computes long-press context menu availability for a child row (user sub-session or workflow
     * task step) in the project session tree.
     */
    fun resolveChildRowContextMenu(
        stepSessionId: String?,
        session: SessionSummary?,
        isStepRow: Boolean,
    ): ChildRowContextMenuState {
        if (!isStepRow && session != null) {
            return ChildRowContextMenuState(
                kind = ChildRowMenuKind.FULL_SESSION,
                resumeCommand = ProjectRpcActions.resumeCommandOf(session),
                sessionId = sessionIdToCopy(session),
            )
        }
        val kettuId = resolveKettuSessionId(stepSessionId, session?.id)
        val resumeCmd = session?.let { ProjectRpcActions.resumeCommandOf(it) }
        val kind = if (kettuId != null || resumeCmd != null) {
            ChildRowMenuKind.STEP_COPY_ONLY
        } else {
            ChildRowMenuKind.NONE
        }
        return ChildRowContextMenuState(
            kind = kind,
            resumeCommand = resumeCmd,
            sessionId = kettuId,
        )
    }
}

/**
 * Copies Kettu's [sessionId] to the system clipboard and displays the localized confirmation toast.
 * Returns true if a non-blank session ID was written to the clipboard.
 */
internal fun copySessionIdToClipboard(
    context: Context,
    app: AppModel?,
    sessionId: String?,
): Boolean {
    val targetId = SessionIdCopyActions.resolveKettuSessionId(sessionId) ?: return false
    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
    cm.setPrimaryClip(ClipData.newPlainText("session ID", targetId))
    app?.showToast(KettuStrings.t("Session ID copied"))
    return true
}

/**
 * Copies a CLI [resumeCommand] to the system clipboard and displays the localized confirmation toast.
 * Returns true if a non-blank command was written to the clipboard.
 */
internal fun copyResumeCommandToClipboard(
    context: Context,
    app: AppModel?,
    resumeCommand: String?,
): Boolean {
    val targetCmd = resumeCommand?.takeIf { it.isNotBlank() } ?: return false
    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return false
    cm.setPrimaryClip(ClipData.newPlainText("resume command", targetCmd))
    app?.showToast(KettuStrings.t("Copied"))
    return true
}
