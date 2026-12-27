package cn.sparkon.tutti.ui.overview

import kotlinx.coroutines.CancellationException

/** Action rendered at the trailing edge of a Panorama Live Work row. */
internal enum class PanoramaLiveJobRowAction {
    Resume,
    CancelWorkflow,
    Stop,
    None,
}

/** Resolves the trailing action for a Panorama Live Work row. */
internal fun resolvePanoramaLiveJobRowAction(
    kind: OverviewLiveJobKind,
    canResume: Boolean,
    canStop: Boolean,
): PanoramaLiveJobRowAction = when {
    canResume -> PanoramaLiveJobRowAction.Resume
    canStop && kind == OverviewLiveJobKind.Workflow -> PanoramaLiveJobRowAction.CancelWorkflow
    canStop -> PanoramaLiveJobRowAction.Stop
    else -> PanoramaLiveJobRowAction.None
}

internal fun resolvePanoramaLiveJobRowAction(job: OverviewLiveJob): PanoramaLiveJobRowAction =
    resolvePanoramaLiveJobRowAction(
        kind = job.kind,
        canResume = job.canResume,
        canStop = job.canStop,
    )

/**
 * Pure snapshot of a Panorama live job row used by [PanoramaWorkflowCancelState] and
 * [PanoramaWorkflowCancelCoordinator] so confirmation and reconciliation logic is unit-testable
 * without Android UI dependencies.
 */
internal data class PanoramaWorkflowCancelCandidate(
    val jobId: String,
    val hostId: String,
    val taskId: String,
    val title: String,
    val kind: OverviewLiveJobKind,
    val state: OverviewLiveJobState,
    val canStop: Boolean,
    val hasBranch: Boolean = false,
) {
    /** True only for a running workflow task that can currently be cancelled from Panorama. */
    val isCancellableWorkflow: Boolean
        get() = kind == OverviewLiveJobKind.Workflow &&
            state == OverviewLiveJobState.Running &&
            canStop &&
            taskId.isNotBlank()
}

internal fun OverviewLiveJob.toWorkflowCancelCandidate(): PanoramaWorkflowCancelCandidate =
    PanoramaWorkflowCancelCandidate(
        jobId = id,
        hostId = host.id,
        taskId = taskId ?: targetId,
        title = title,
        kind = kind,
        state = state,
        canStop = canStop,
        hasBranch = !taskBranch.isNullOrBlank(),
    )

/** Running workflow task awaiting explicit confirmation before `tasks.cancel` is invoked. */
internal data class PendingWorkflowCancel(
    val jobId: String,
    val hostId: String,
    val taskId: String,
    val title: String,
    val hasBranch: Boolean = false,
) {
    fun matches(candidate: PanoramaWorkflowCancelCandidate): Boolean =
        candidate.jobId == jobId &&
            candidate.hostId == hostId &&
            candidate.taskId == taskId
}

internal sealed interface PanoramaWorkflowCancelConfirmResult {
    /** Confirmation is valid; caller must invoke `tasks.cancel` once for [target]. */
    data class Proceed(
        val target: PendingWorkflowCancel,
        val nextState: PanoramaWorkflowCancelState,
    ) : PanoramaWorkflowCancelConfirmResult

    /** Confirmation was ignored (no dialog open, another cancel in flight, or task already ended). */
    data class Ignored(
        val nextState: PanoramaWorkflowCancelState,
    ) : PanoramaWorkflowCancelConfirmResult
}

/**
 * Immutable state machine governing Panorama's destructive workflow cancellation confirmation flow.
 *
 * Guarantees:
 * - Tapping Cancel opens confirmation without invoking `tasks.cancel`.
 * - Dismissing keeps the workflow task running.
 * - Reconciling against updated live jobs auto-clears pending confirmation if the workflow finishes,
 *   disappears, or leaves the cancellable running state, and refreshes mutable metadata otherwise.
 * - Confirming atomically validates against the latest live jobs and locks [inFlightJobId] so
 *   `tasks.cancel` is invoked at most once for the exact matching `(hostId, taskId)`.
 */
internal data class PanoramaWorkflowCancelState(
    val pending: PendingWorkflowCancel? = null,
    val inFlightJobId: String? = null,
) {
    /** Opens confirmation for a running workflow task without invoking `tasks.cancel`. */
    fun requestCancel(candidate: PanoramaWorkflowCancelCandidate): PanoramaWorkflowCancelState {
        if (inFlightJobId != null || !candidate.isCancellableWorkflow) return this
        return copy(
            pending = PendingWorkflowCancel(
                jobId = candidate.jobId,
                hostId = candidate.hostId,
                taskId = candidate.taskId,
                title = candidate.title,
                hasBranch = candidate.hasBranch,
            ),
        )
    }

    /** Dismisses any pending confirmation dialog while leaving the workflow running. */
    fun dismiss(): PanoramaWorkflowCancelState =
        if (pending == null) this else copy(pending = null)

    /**
     * Reconciles [pending] against the latest [liveJobs] snapshot.
     * Clears [pending] if the task finished, disappeared, or stopped being a cancellable running
     * workflow; refreshes [PendingWorkflowCancel.title] and [PendingWorkflowCancel.hasBranch]
     * if it is still running.
     */
    fun reconcile(liveJobs: List<PanoramaWorkflowCancelCandidate>): PanoramaWorkflowCancelState {
        val current = pending ?: return this
        val matched = liveJobs.firstOrNull { current.matches(it) && it.isCancellableWorkflow }
            ?: return copy(pending = null)
        val refreshed = current.copy(
            title = matched.title,
            hasBranch = matched.hasBranch,
        )
        return if (refreshed == current) this else copy(pending = refreshed)
    }

    /**
     * Validates [pending] against the latest [liveJobs] snapshot, dismisses the confirmation dialog,
     * and marks [inFlightJobId] so the matching workflow task can be cancelled at most once.
     */
    fun confirm(liveJobs: List<PanoramaWorkflowCancelCandidate>): PanoramaWorkflowCancelConfirmResult {
        if (inFlightJobId != null) {
            return PanoramaWorkflowCancelConfirmResult.Ignored(copy(pending = null))
        }
        val reconciled = reconcile(liveJobs)
        val target = reconciled.pending
            ?: return PanoramaWorkflowCancelConfirmResult.Ignored(reconciled)
        return PanoramaWorkflowCancelConfirmResult.Proceed(
            target = target,
            nextState = reconciled.copy(
                pending = null,
                inFlightJobId = target.jobId,
            ),
        )
    }

    /** Releases [inFlightJobId] when the cancel RPC settles. */
    fun finishInFlight(jobId: String): PanoramaWorkflowCancelState =
        if (inFlightJobId == jobId) copy(inFlightJobId = null) else this
}

/**
 * Coordinates Panorama workflow cancel confirmation state transitions with the asynchronous
 * `tasks.cancel` RPC, preserving [CancellationException] and guaranteeing in-flight cleanup.
 */
internal class PanoramaWorkflowCancelCoordinator(
    private val cancelTask: suspend (hostId: String, taskId: String) -> Unit,
    private val onCancelled: (PendingWorkflowCancel) -> Unit = {},
    private val onError: (Throwable) -> Unit = {},
    private val isBusyExternally: () -> Boolean = { false },
    private val onStateChanged: (PanoramaWorkflowCancelState) -> Unit = {},
) {
    var state: PanoramaWorkflowCancelState = PanoramaWorkflowCancelState()
        private set

    private fun update(next: PanoramaWorkflowCancelState) {
        if (next != state) {
            state = next
            onStateChanged(next)
        }
    }

    /** Opens confirmation for [candidate] without invoking [cancelTask]. */
    fun requestCancel(candidate: PanoramaWorkflowCancelCandidate): Boolean {
        if (isBusyExternally()) return false
        val next = state.requestCancel(candidate)
        update(next)
        return next.pending != null && next.pending.matches(candidate)
    }

    /** Dismisses the confirmation dialog without cancelling the workflow task. */
    fun dismiss() {
        update(state.dismiss())
    }

    /** Auto-clears or refreshes pending confirmation when [liveJobs] changes. */
    fun reconcile(liveJobs: List<PanoramaWorkflowCancelCandidate>) {
        update(state.reconcile(liveJobs))
    }

    /**
     * Confirms cancellation against the latest [liveJobs] snapshot and invokes [cancelTask] at most
     * once for the matching `(hostId, taskId)`.
     */
    suspend fun confirm(liveJobs: List<PanoramaWorkflowCancelCandidate>): Boolean {
        if (isBusyExternally()) {
            update(state.reconcile(liveJobs))
            return false
        }
        return when (val result = state.confirm(liveJobs)) {
            is PanoramaWorkflowCancelConfirmResult.Ignored -> {
                update(result.nextState)
                false
            }
            is PanoramaWorkflowCancelConfirmResult.Proceed -> {
                update(result.nextState)
                val target = result.target
                try {
                    cancelTask(target.hostId, target.taskId)
                    onCancelled(target)
                    true
                } catch (ce: CancellationException) {
                    throw ce
                } catch (err: Throwable) {
                    onError(err)
                    false
                } finally {
                    update(state.finishInFlight(target.jobId))
                }
            }
        }
    }
}
