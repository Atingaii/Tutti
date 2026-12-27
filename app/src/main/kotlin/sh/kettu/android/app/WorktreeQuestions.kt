package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import sh.kettu.kit.client.inspectTaskWorktree
import sh.kettu.kit.client.inspectWorktree
import sh.kettu.kit.client.removeTaskWorktree
import sh.kettu.kit.client.removeWorktree
import sh.kettu.kit.client.sessionSummary
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotDeliveryChoice
import sh.kettu.kit.model.BotDeliveryEntry
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskKeptWorktree
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.WorktreeHold
import sh.kettu.kit.model.WorktreeInspection
import sh.kettu.kit.model.WorktreeRemoval
import sh.kettu.kit.model.WorktreeRemoved
import java.util.UUID

/** What a question about removing a worktree is about, and what its answer does. */
class WorktreeQuestion(
    val title: String,
    /** What else the answer does, or what it leaves; null when the facts say it all. */
    val note: String? = null,
    val path: String?,
    val branch: String?,
    val base: String?,
    /** The worktree's own branch goes too, whatever it holds. */
    val dropsBranch: Boolean = false,
    /** The button's words; null for those that name what is removed. */
    val confirm: String? = null,
    /** False while the worktree is being made or is gone already, so there is only its state to see. */
    val removable: Boolean = true,
    /** The computer the worktree is on. */
    val host: HostModel,
    val removal: WorktreeRemoval,
    /** The Bot delivery it settles; the question closes once that was settled elsewhere. */
    val delivery: DeliveryWork? = null,
    /** Runs once it is removed, with what to say; null when the sheet itself says it. */
    val done: (String?) -> Unit = {},
) {
    val id: String = UUID.randomUUID().toString()
}

/** The work a Bot's delivery is of, on the Bot's own computer [host]. */
data class DeliveryWork(
    val host: HostModel,
    val requestId: String,
    val sessionId: String?,
    val branch: String?,
    val summary: String,
    val targetHostId: String?,
)

/** The work this card's delivery is of, in a chat on [host]. */
internal fun BotDeliveryEntry.work(host: HostModel) = DeliveryWork(
    host = host,
    requestId = requestId,
    sessionId = sessionId,
    branch = branch,
    summary = delivery.summary.ifBlank { title },
    targetHostId = targetHostId,
)

/** The work this request's delivery is of, on [host], the Bot's own computer. */
internal fun BotRequest.work(host: HostModel) = DeliveryWork(
    host = host,
    requestId = id,
    sessionId = sessionId,
    branch = branch,
    summary = delivery?.summary?.takeIf { it.isNotBlank() } ?: title,
    targetHostId = targetHostId,
)

/** True once nothing is left to answer on a delivery. */
internal val BotDelivery.isSettled: Boolean
    get() = isMerged || cleanedAt != null || choice == BotDeliveryChoice.DISCARD

/** The one question about removing a worktree that is open, and where each comes from. */
class WorktreeQuestions(private val hostById: (String) -> HostModel?) {
    private val _open = MutableStateFlow<WorktreeQuestion?>(null)
    val open: StateFlow<WorktreeQuestion?> = _open.asStateFlow()

    fun ask(question: WorktreeQuestion) {
        _open.value = question
    }

    fun close(question: WorktreeQuestion) {
        _open.compareAndSet(question, null)
    }

    /** Discards whose worktree is being read, so a second tap starts nothing. */
    private val reading = mutableSetOf<String>()

    /**
     * Sends the user's answer on a delivery. A discard that would lose work asks first: the result
     * is then null, and [done] runs once the user went on with it.
     */
    suspend fun answerDelivery(
        work: DeliveryWork,
        action: BotDeliveryAction,
        done: () -> Unit = {},
    ): Result<BotRequest?> {
        if (action == BotDeliveryAction.DISCARD && asksAboutDiscard(work, done)) return Result.success(null)
        return work.host.botDeliveryAction(work.requestId, action)
    }

    /**
     * A discard takes the worktree and its branch along, so one that would lose work first shows
     * what it loses. True when it asks, or is about to; false when there is nothing to ask.
     */
    suspend fun asksAboutDiscard(work: DeliveryWork, done: () -> Unit = {}): Boolean {
        // The computer the work is on; none when this device has not paired it. When what the
        // worktree holds cannot be read there, the discard goes out without it, and the host then
        // keeps a worktree that holds work.
        val target = (if (work.targetHostId == null) work.host else hostById(work.targetHostId)) ?: return false
        val sessionId = work.sessionId ?: return false
        val key = "${work.host.id}/${work.requestId}"
        if (!synchronized(reading) { reading.add(key) }) return true
        try {
            val losses = discardLosses(target, sessionId) ?: return false
            ask(discardQuestion(work, target, sessionId, losses, done))
            return true
        } finally {
            synchronized(reading) { reading.remove(key) }
        }
    }

    /**
     * What a discard would lose; null when that is nothing, when it cannot be read, and from an
     * older host, which cannot say.
     */
    private suspend fun discardLosses(target: HostModel, sessionId: String): WorktreeInspection? {
        if (!target.isOnline) return null
        return try {
            target.client.inspectWorktree(sessionId).takeIf { it.saysWhatIsLost && it.isAtStake }
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }
    }

    private fun discardQuestion(
        work: DeliveryWork,
        target: HostModel,
        sessionId: String,
        losses: WorktreeInspection,
        done: () -> Unit,
    ): WorktreeQuestion {
        val worktree = target.state.value.session(sessionId)?.worktree
        return WorktreeQuestion(
            title = KettuStrings.tf("Discard “%@”?", work.summary),
            note = KettuStrings.t("Its worktree and branch are deleted."),
            path = worktree?.path,
            branch = worktree?.branch ?: work.branch,
            base = worktree?.base,
            dropsBranch = true,
            confirm = KettuStrings.t("Discard"),
            host = target,
            removal = WorktreeRemoval(
                inspected = losses,
                inspect = { target.client.inspectWorktree(sessionId) },
                remove = { shown ->
                    val request = work.host.botDeliveryAction(work.requestId, BotDeliveryAction.DISCARD, shown).getOrThrow()
                    val cleaned = request.delivery?.cleanedAt != null
                    // The answer is about the request; where the commits went is on its session.
                    val left = if (cleaned) {
                        runCatching { target.client.sessionSummary(sessionId) }.getOrNull()
                    } else {
                        null
                    }
                    WorktreeRemoved(
                        text = KettuStrings.t(
                            if (cleaned) "Discarded · worktree cleaned up" else "Discarded · worktree kept",
                        ),
                        saved = left?.worktree?.saved.orEmpty(),
                    )
                },
            ),
            delivery = work,
            done = { done() },
        )
    }

    /** The session menu's worktree page. The conversation stays either way. */
    fun askAboutSession(host: HostModel, summary: SessionSummary, title: String, done: (String?) -> Unit) {
        val worktree = summary.worktree ?: return
        ask(
            WorktreeQuestion(
                title = if (worktree.canRemove) {
                    KettuStrings.tf("Delete worktree for “%@”?", title)
                } else {
                    KettuStrings.t("Session worktree")
                },
                note = KettuStrings.t(
                    "The conversation stays. While the branch remains, the next message recreates the worktree.",
                ).takeIf { worktree.canRemove },
                path = worktree.path,
                branch = worktree.branch,
                base = worktree.base,
                removable = worktree.canRemove,
                host = host,
                removal = WorktreeRemoval(
                    inspect = { host.client.inspectWorktree(summary.id) },
                    remove = { shown ->
                        val deleteBranch = shown.choice == WorktreeInspection.Choice.BRANCH
                        host.endTerminals(worktree.path, host.sessionsWorkingFor(shown.others + summary.id))
                        val next = host.client.removeWorktree(summary.id, deleteBranch, shown)
                        val kept = next.worktree?.kept.orEmpty()
                        WorktreeRemoved(
                            text = when {
                                kept.isNotEmpty() ->
                                    KettuStrings.tf("Part of the worktree of %@ was kept", worktree.branch)
                                next.worktree?.state == "gone" ->
                                    KettuStrings.tf("Removed the worktree and the branch %@", worktree.branch)
                                deleteBranch -> KettuStrings.tf(
                                    "Removed the worktree. Kept the branch %@, since Git couldn't confirm it was merged.",
                                    worktree.branch,
                                )
                                else -> KettuStrings.tf("Removed the worktree of %@", title)
                            },
                            kept = kept.map { it.reason },
                            saved = next.worktree?.saved.orEmpty(),
                        )
                    },
                ),
                done = done,
            ),
        )
    }

    /** A worktree an ended task left on disk. [updated] gets the task as it is afterwards. */
    fun askAboutTask(
        host: HostModel,
        task: TaskView,
        kept: TaskKeptWorktree,
        updated: (TaskView) -> Unit,
        done: (String?) -> Unit,
    ) {
        ask(
            WorktreeQuestion(
                title = KettuStrings.tf("Delete the worktree of %@?", kept.branch),
                path = kept.path,
                branch = null,
                base = task.summary.branch,
                host = host,
                removal = WorktreeRemoval(
                    inspect = { host.client.inspectTaskWorktree(task.id, kept.lane) },
                    remove = { shown ->
                        host.endTerminals(kept.path)
                        val result = host.client.removeTaskWorktree(task.id, kept.lane, shown)
                        updated(result.task)
                        val left = result.kept.orEmpty()
                        WorktreeRemoved(
                            text = KettuStrings.tf(
                                if (left.isEmpty()) "Removed the worktree of %@" else "Part of the worktree of %@ was kept",
                                kept.branch,
                            ),
                            kept = holdReasons(left),
                            saved = result.saved.orEmpty(),
                        )
                    },
                ),
                done = done,
            ),
        )
    }

    companion object {
        /** Why a worktree stays, a reason each; each names its repository when there are several. */
        fun holdReasons(holds: List<WorktreeHold>): List<String> {
            val several = holds.map { it.path }.distinct().size > 1
            return holds.map { hold ->
                val count = hold.count ?: 1
                val why = when (hold.why) {
                    WorktreeHold.Why.UNCOMMITTED ->
                        KettuStrings.tf("%lld uncommitted files", count)
                    WorktreeHold.Why.UNPUSHED ->
                        KettuStrings.tf("%lld commits not pushed or merged", count)
                    WorktreeHold.Why.UNKNOWN -> KettuStrings.t("Could not be checked. Its drive may not be connected.")
                    WorktreeHold.Why.FAILED -> KettuStrings.tf("Could not be removed: %@", hold.message.orEmpty())
                }
                if (several) KettuStrings.tf("%@: %@", folderName(hold.repo), why) else why
            }
        }

        fun folderName(path: String): String = path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
    }
}
