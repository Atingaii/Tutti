package cn.sparkon.tutti.ui.overview

import androidx.compose.material3.SnackbarDuration
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.SnackbarResult
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AgentInboxStore
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.UserContent
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

internal const val OVERVIEW_UNDO_HOLD_OFF_PROMPT_KEY =
    "Hold on — I undid my last approval. Pause before proceeding with that action and wait for my next instruction."

/**
 * Coordinates Overview Snackbars and their asynchronous Undo actions across stage and screen
 * lifecycle boundaries:
 * - Presenting the Snackbar runs on [uiScope] (owned by [OverviewScreen], so it survives closing
 *   [OverviewDecisionStage]).
 * - Running the Undo action delegates to [launchAction] (backed by [cn.sparkon.tutti.app.AppModel]'s
 *   long-lived scope), so an in-flight Undo RPC survives leaving [OverviewScreen] and is never
 *   cancelled when a follow-up Snackbar replaces the previous one.
 * - If [uiScope] is already cancelled when [show] is called, feedback falls back to [onFallbackToast].
 */
internal class OverviewSnackbarController(
    private val snackbarHostState: SnackbarHostState,
    private val uiScope: CoroutineScope,
    private val launchAction: (suspend () -> Unit) -> Job,
    private val onFallbackToast: (
        message: String,
        actionLabel: String?,
        onAction: (suspend () -> Unit)?,
    ) -> Unit = { _, _, _ -> },
) {
    constructor(
        snackbarHostState: SnackbarHostState,
        uiScope: CoroutineScope,
        actionScope: CoroutineScope,
        onFallbackToast: (
            message: String,
            actionLabel: String?,
            onAction: (suspend () -> Unit)?,
        ) -> Unit = { _, _, _ -> },
    ) : this(
        snackbarHostState = snackbarHostState,
        uiScope = uiScope,
        launchAction = { block -> actionScope.launch { block() } },
        onFallbackToast = onFallbackToast,
    )

    private val generation = AtomicLong(0L)
    private val currentShowJob = AtomicReference<Job?>(null)

    fun show(
        message: String,
        actionLabel: String? = null,
        duration: SnackbarDuration = SnackbarDuration.Short,
        onAction: (suspend () -> Unit)? = null,
    ) {
        val currentGen = generation.incrementAndGet()
        if (!uiScope.isActive) {
            currentShowJob.getAndSet(null)?.cancel()
            snackbarHostState.currentSnackbarData?.dismiss()
            onFallbackToast(message, actionLabel, onAction)
            return
        }

        val actionTriggered = AtomicBoolean(false)
        val job = uiScope.launch(start = CoroutineStart.LAZY) {
            val result = snackbarHostState.showSnackbar(
                message = message,
                actionLabel = actionLabel,
                duration = duration,
            )
            if (
                result == SnackbarResult.ActionPerformed &&
                onAction != null &&
                generation.get() == currentGen &&
                actionTriggered.compareAndSet(false, true)
            ) {
                launchAction(onAction)
            }
        }
        currentShowJob.getAndSet(job)?.cancel()
        snackbarHostState.currentSnackbarData?.dismiss()
        job.start()
    }
}

/**
 * Sends a hold-off prompt to [sessionId] on [host] after undoing a blocking decision approval,
 * reporting either confirmation or an error message through [onShowFeedback].
 */
internal suspend fun sendOverviewUndoHoldOff(
    host: HostModel,
    sessionId: String,
    onShowFeedback: (String) -> Unit,
): Result<Unit> = sendOverviewUndoHoldOff(
    sendPrompt = { sid, text ->
        host.sendOnce.send("undo", sid, listOf(text)) { requestId ->
            host.client.prompt(sessionId = sid, content = listOf(UserContent.Text(text)), requestId = requestId)
        }
    },
    failureWords = host::sendFailureWords,
    sessionId = sessionId,
    onShowFeedback = onShowFeedback,
)

internal suspend fun sendOverviewUndoHoldOff(
    sendPrompt: suspend (sessionId: String, text: String) -> Unit,
    sessionId: String,
    onShowFeedback: (String) -> Unit,
    failureWords: (Throwable) -> String? = { it.message },
): Result<Unit> {
    return try {
        sendPrompt(sessionId, KettuStrings.t(OVERVIEW_UNDO_HOLD_OFF_PROMPT_KEY))
        onShowFeedback(KettuStrings.t("Undone — asked the agent to hold off"))
        Result.success(Unit)
    } catch (e: CancellationException) {
        throw e
    } catch (t: Throwable) {
        onShowFeedback(failureWords(t)?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Undo failed"))
        Result.failure(t)
    }
}

/**
 * Reopens a resolved `agentInbox` item when Undo is tapped on the Overview Snackbar, reporting
 * confirmation or error feedback through [onShowFeedback].
 */
internal suspend fun undoOverviewInboxDecision(
    agentInbox: AgentInboxStore,
    host: HostModel,
    itemId: String,
    onShowFeedback: (String) -> Unit,
): Result<AgentInboxItem> = undoOverviewInboxDecision(
    reopen = { agentInbox.reopen(host, itemId) },
    onShowFeedback = onShowFeedback,
)

internal suspend fun undoOverviewInboxDecision(
    reopen: suspend () -> Result<AgentInboxItem>,
    onShowFeedback: (String) -> Unit,
): Result<AgentInboxItem> {
    val result = reopen()
    result.onSuccess {
        onShowFeedback(KettuStrings.t("Reopened in Needs review"))
    }.onFailure { err ->
        onShowFeedback(err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Undo failed"))
    }
    return result
}

/**
 * Runs an `agentInbox` decision mutation (archive / decline / answer) via [launchAction] so an
 * optimistic `DONE` transition that immediately unmounts [OverviewDecisionStage] on the last review
 * item cannot cancel the in-flight RPC or drop the Undo Snackbar.
 */
internal fun launchOverviewInboxDecision(
    launchAction: (suspend () -> Unit) -> Job,
    perform: suspend () -> Result<AgentInboxItem>,
    reopen: suspend () -> Result<AgentInboxItem>,
    successMessage: String,
    shouldAutoBack: Boolean,
    isStageStillActive: () -> Boolean,
    onSettled: () -> Unit,
    onSuccessLocalCleanup: () -> Unit = {},
    onAutoBack: () -> Unit,
    onInlineError: (String?) -> Unit,
    onShowToast: (message: String, undoLabel: String?, onUndo: (suspend () -> Unit)?) -> Unit,
): Job = launchAction {
    val res = perform()
    val stillActive = isStageStillActive()
    if (stillActive) {
        onSettled()
    }
    res.onSuccess {
        if (stillActive) {
            onSuccessLocalCleanup()
            if (shouldAutoBack) {
                onAutoBack()
            }
        }
        onShowToast(successMessage, KettuStrings.t("Undo")) {
            undoOverviewInboxDecision(
                reopen = reopen,
                onShowFeedback = { msg -> onShowToast(msg, null, null) },
            )
        }
    }.onFailure { err ->
        val message = err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Action failed")
        if (stillActive) {
            onInlineError(err.message ?: message)
        } else {
            onShowToast(message, null, null)
        }
    }
}
