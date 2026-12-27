package sh.kettu.kit.model

import kotlinx.coroutines.CancellationException

/**
 * A sidebar step row under a workflow task, preserving distinct historical round sessions after
 * retries or send-backs (mirrors Desktop `src/shared/workflow-step-rows.ts`).
 */
data class WorkflowStepRow(
    /** Stable key: the round's session ID, or `"${taskId}/${stepId}"` for a sessionless step. */
    val id: String,
    val step: TaskStepSummary,
    val sessionId: String?,
    val agentId: String?,
    val hostId: String? = null,
    val hostName: String? = null,
    val projectPath: String? = null,
    /** 1-based round number shown only when a step has multiple distinct round sessions. */
    val roundNumber: Int? = null,
    /** True for the step's active/latest row; false for preserved historical round rows. */
    val isLatestRound: Boolean = true,
)

/**
 * Builds the sidebar rows for a task's started steps in chronological order.
 * - Single-session steps emit one row matching the latest session.
 * - Multi-round steps with distinct historical sessions emit one row per distinct session so
 *   retries and send-backs never hide an earlier conversation the user worked in.
 */
fun buildWorkflowStepRows(task: TaskSummary): List<WorkflowStepRow> {
    val started = task.steps
        .filter { step ->
            step.rounds > 0 && (
                step.startedAt != null ||
                    !step.sessionId.isNullOrBlank() ||
                    step.roundSessions?.any { it.sessionId.isNotBlank() } == true
                )
        }
        .sortedWith(compareBy<TaskStepSummary> { it.startedAt ?: Double.MAX_VALUE }.thenBy { it.id })

    val rows = mutableListOf<WorkflowStepRow>()
    for (step in started) {
        val history = step.roundSessions?.filter { it.sessionId.isNotBlank() }.orEmpty()
        if (history.size <= 1) {
            val only = history.firstOrNull()
            val sessionId = step.sessionId?.takeIf { it.isNotBlank() }
                ?: only?.sessionId?.takeIf { it.isNotBlank() }
            rows.add(
                WorkflowStepRow(
                    id = sessionId ?: "${task.id}/${step.id}",
                    step = step,
                    sessionId = sessionId,
                    agentId = step.agentId ?: only?.agentId,
                    hostId = step.hostId ?: only?.hostId,
                    hostName = step.hostName ?: only?.hostName,
                    projectPath = step.projectPath ?: only?.projectPath,
                    roundNumber = null,
                    isLatestRound = true,
                ),
            )
            continue
        }
        history.forEachIndexed { index, ref ->
            val isLatest = index == history.lastIndex
            rows.add(
                WorkflowStepRow(
                    id = ref.sessionId,
                    step = step,
                    sessionId = ref.sessionId,
                    agentId = ref.agentId ?: if (isLatest) step.agentId else null,
                    hostId = ref.hostId,
                    hostName = ref.hostName,
                    projectPath = ref.projectPath,
                    roundNumber = ref.n,
                    isLatestRound = isLatest,
                ),
            )
        }
    }
    return rows
}

/** Collects every unique non-blank session ID referenced by a task's steps (including prior rounds). */
fun allTaskStepSessionIds(task: TaskSummary): List<String> {
    val ids = LinkedHashSet<String>()
    for (step in task.steps) {
        step.roundSessions?.forEach { ref ->
            if (ref.sessionId.isNotBlank()) ids.add(ref.sessionId)
        }
        step.sessionId?.takeIf { it.isNotBlank() }?.let { ids.add(it) }
    }
    return ids.toList()
}

/**
 * Host RPC capability gates matching the Kettu desktop host releases that introduced each workflow
 * recovery method, plus runtime fallback when a host rejects a method as unavailable.
 */
object WorkflowHostCapabilities {
    const val METHOD_RETRY = "tasks.retry"
    const val METHOD_REOPEN_ROUND = "tasks.reopenRound"
    const val METHOD_EXTEND_CIRCUIT_BREAKER = "tasks.extendCircuitBreaker"
    const val METHOD_RETRIGGER_STEP = "tasks.retriggerStep"
    const val METHOD_RESUME_INTERRUPTED = "sessions.resumeInterrupted"
    const val METHOD_DISMISS_INTERRUPTED = "sessions.dismissInterrupted"

    /** Earliest desktop host version implementing `tasks.reopenRound`. */
    const val MIN_REOPEN_ROUND_VERSION = "0.1.53"

    /** Earliest desktop host version implementing `tasks.extendCircuitBreaker`. */
    const val MIN_EXTEND_CIRCUIT_BREAKER_VERSION = "0.1.70"

    /** Earliest desktop host version implementing `tasks.retriggerStep`. */
    const val MIN_RETRIGGER_STEP_VERSION = "0.1.77"

    /** Earliest desktop host version accepting `requestId` idempotency on `tasks.retriggerStep`. */
    const val MIN_RETRIGGER_REQUEST_ID_VERSION = "0.1.102"

    /** Default extension increments matching desktop `DEFAULT_EXTEND_ROUNDS` / `DEFAULT_EXTEND_DURATION_MINUTES`. */
    const val DEFAULT_EXTEND_ROUNDS = 10
    const val DEFAULT_EXTEND_DURATION_MINUTES = 30

    private fun isDevVersion(version: String): Boolean {
        val core = version.trim().removePrefix("v").removePrefix("V").substringBefore('-')
        return core == "0.0.0"
    }

    private fun versionAtLeast(hostVersion: String?, minVersion: String): Boolean {
        val trimmed = hostVersion?.trim()?.takeIf { it.isNotEmpty() } ?: return false
        if (isDevVersion(trimmed)) return true
        return FleetUpdateCoordinator.compareVersions(trimmed, minVersion) >= 0
    }

    fun supportsRetry(unsupportedMethods: Set<String> = emptySet()): Boolean =
        METHOD_RETRY !in unsupportedMethods

    fun supportsReopenRound(
        hostVersion: String?,
        unsupportedMethods: Set<String> = emptySet(),
    ): Boolean = METHOD_REOPEN_ROUND !in unsupportedMethods &&
        versionAtLeast(hostVersion, MIN_REOPEN_ROUND_VERSION)

    fun supportsExtendCircuitBreaker(
        hostVersion: String?,
        unsupportedMethods: Set<String> = emptySet(),
    ): Boolean = METHOD_EXTEND_CIRCUIT_BREAKER !in unsupportedMethods &&
        versionAtLeast(hostVersion, MIN_EXTEND_CIRCUIT_BREAKER_VERSION)

    fun supportsRetriggerStep(
        hostVersion: String?,
        unsupportedMethods: Set<String> = emptySet(),
    ): Boolean = METHOD_RETRIGGER_STEP !in unsupportedMethods &&
        versionAtLeast(hostVersion, MIN_RETRIGGER_STEP_VERSION)

    fun supportsRetriggerRequestId(hostVersion: String?): Boolean =
        versionAtLeast(hostVersion, MIN_RETRIGGER_REQUEST_ID_VERSION)
}

/** Which host RPC continues an interrupted workflow task. */
enum class WorkflowContinueAction(val rpcMethod: String) {
    /** Calls `tasks.retry(taskId, stepId)` while the task is still running. */
    RETRY_STEP(WorkflowHostCapabilities.METHOD_RETRY),

    /** Calls `tasks.reopenRound(taskId, roundId)` on a running task whose round stopped without a live round. */
    REOPEN_ROUND(WorkflowHostCapabilities.METHOD_REOPEN_ROUND),

    /** Calls `tasks.retriggerStep(taskId, stepId)` to resume a cancelled/stopped task from a step. */
    RETRIGGER_STEP(WorkflowHostCapabilities.METHOD_RETRIGGER_STEP),

    /** Calls `tasks.extendCircuitBreaker(taskId, ...)` when paused by the global circuit breaker. */
    EXTEND_CIRCUIT_BREAKER(WorkflowHostCapabilities.METHOD_EXTEND_CIRCUIT_BREAKER),
}

enum class WorkflowInterruptionKind {
    STUCK,
    BLOCKED,
    END_MERGE,
    CIRCUIT_BREAKER,
    CANCELLED,
    STOPPED_ROUND,
}

/**
 * Resolved interruption state for a workflow task: names the exact step where it stopped, its step
 * session (when one exists), and the host-supported action to continue (or null when the host
 * version is too old or the state cannot be auto-continued).
 */
data class WorkflowTaskInterruption(
    val taskId: String,
    val taskTitle: String,
    val kind: WorkflowInterruptionKind,
    val stepId: String,
    val stepName: String,
    val roundId: String?,
    val stepSessionId: String?,
    val stepHostId: String? = null,
    val stuckReason: StuckReason? = null,
    val blockedReason: BlockedReason? = null,
    val circuitBreakerNeed: TaskNeed.CircuitBreaker? = null,
    val detail: String? = null,
    /** Null when the computer does not support continuing this state or manual config is required. */
    val continueAction: WorkflowContinueAction?,
)

/**
 * Finds the owning workflow task for a session opened in `SessionScreen`:
 * - for a step session (`sessionTaskRef != null`), returns that task;
 * - otherwise returns the latest non-archived task started from this session (`from.sessionId`),
 *   mirroring desktop `taskFrom()`.
 */
fun findOwningWorkflowTask(
    tasks: List<TaskSummary>,
    sessionId: String,
    sessionTaskRef: SessionTaskRef?,
): TaskSummary? {
    if (sessionTaskRef != null && sessionTaskRef.taskId.isNotBlank()) {
        val matched = tasks.firstOrNull { it.id == sessionTaskRef.taskId }
        if (matched != null && matched.archivedAt == null) return matched
    }
    // Step session fallback when `view.task` hasn't loaded yet or isn't set on older hosts.
    val byStepSession = tasks.firstOrNull { task ->
        task.archivedAt == null && sessionId in allTaskStepSessionIds(task)
    }
    if (byStepSession != null) return byStepSession
    var latest: TaskSummary? = null
    for (task in tasks) {
        if (task.archivedAt != null) continue
        if (task.from?.sessionId != sessionId) continue
        if (latest == null || task.createdAt > latest.createdAt) latest = task
    }
    return latest
}

/**
 * Resolves whether a workflow task is interrupted/stopped mid-way, which step it stopped at, which
 * step session corresponds to that step, and whether the host supports continuing it.
 */
fun resolveWorkflowTaskInterruption(
    summary: TaskSummary,
    view: TaskView? = null,
    hostVersion: String? = null,
    localeKey: String = "en",
    unsupportedMethods: Set<String> = emptySet(),
): WorkflowTaskInterruption? {
    if (summary.archivedAt != null) return null
    val effectiveStatus = view?.status ?: summary.status
    if (effectiveStatus == TaskStatus.DONE || effectiveStatus == TaskStatus.DROPPED) return null

    val taskTitle = summary.title.ifBlank { summary.workflowName }
    val stepsById = summary.steps.associateBy { it.id }

    fun stepNameOf(stepId: String): String =
        view?.workflow?.stepName(stepId, localeKey)
            ?: stepsById[stepId]?.name?.takeIf { it.isNotBlank() }
            ?: stepId

    fun roundFor(stepId: String, roundId: String? = null): RoundView? {
        val rounds = view?.rounds.orEmpty()
        if (roundId != null) rounds.firstOrNull { it.id == roundId }?.let { return it }
        return rounds.lastOrNull { it.stepId == stepId }
    }

    fun sessionIdFor(stepId: String, round: RoundView?): String? =
        round?.sessionId?.takeIf { it.isNotBlank() }
            ?: stepsById[stepId]?.sessionId?.takeIf { it.isNotBlank() }
            ?: stepsById[stepId]?.roundSessions?.lastOrNull { it.sessionId.isNotBlank() }?.sessionId

    fun hostIdFor(stepId: String, round: RoundView?): String? =
        round?.hostId?.takeIf { it.isNotBlank() }
            ?: stepsById[stepId]?.hostId?.takeIf { it.isNotBlank() }

    if (effectiveStatus == TaskStatus.RUNNING) {
        val needs = view?.needs.orEmpty()

        // 1. Circuit breaker pause blocks retry/retrigger until extended.
        val breaker = needs.firstOrNull { it is TaskNeed.CircuitBreaker } as? TaskNeed.CircuitBreaker
        if (breaker != null) {
            val stepId = breaker.stepId.ifBlank {
                view?.rounds?.lastOrNull { it.pausedByCircuitBreaker }?.stepId
                    ?: view?.rounds?.lastOrNull()?.stepId
                    ?: summary.steps.firstOrNull()?.id
                    ?: ""
            }
            if (stepId.isEmpty()) return null
            val round = roundFor(stepId)
            val action = if (WorkflowHostCapabilities.supportsExtendCircuitBreaker(hostVersion, unsupportedMethods)) {
                WorkflowContinueAction.EXTEND_CIRCUIT_BREAKER
            } else {
                null
            }
            return WorkflowTaskInterruption(
                taskId = summary.id,
                taskTitle = taskTitle,
                kind = WorkflowInterruptionKind.CIRCUIT_BREAKER,
                stepId = stepId,
                stepName = stepNameOf(stepId),
                roundId = round?.id,
                stepSessionId = sessionIdFor(stepId, round),
                stepHostId = hostIdFor(stepId, round),
                circuitBreakerNeed = breaker,
                continueAction = action,
            )
        }

        // 2. Stuck step: desktop StuckCard retries with `tasks.retry`.
        val stuck = needs.firstOrNull { it is TaskNeed.Stuck } as? TaskNeed.Stuck
        if (stuck != null) {
            val round = roundFor(stuck.stepId, stuck.roundId)
            val action = if (WorkflowHostCapabilities.supportsRetry(unsupportedMethods)) {
                WorkflowContinueAction.RETRY_STEP
            } else {
                null
            }
            return WorkflowTaskInterruption(
                taskId = summary.id,
                taskTitle = taskTitle,
                kind = WorkflowInterruptionKind.STUCK,
                stepId = stuck.stepId,
                stepName = stepNameOf(stuck.stepId),
                roundId = stuck.roundId,
                stepSessionId = sessionIdFor(stuck.stepId, round),
                stepHostId = hostIdFor(stuck.stepId, round),
                stuckReason = stuck.reason,
                detail = stuck.detail,
                continueAction = action,
            )
        }

        // 3. End-merge conflict: desktop MergeCard retries with `tasks.retry`.
        val merge = needs.firstOrNull { it is TaskNeed.EndMerge } as? TaskNeed.EndMerge
        if (merge != null) {
            val round = roundFor(merge.stepId)
            val action = if (WorkflowHostCapabilities.supportsRetry(unsupportedMethods)) {
                WorkflowContinueAction.RETRY_STEP
            } else {
                null
            }
            return WorkflowTaskInterruption(
                taskId = summary.id,
                taskTitle = taskTitle,
                kind = WorkflowInterruptionKind.END_MERGE,
                stepId = merge.stepId,
                stepName = stepNameOf(merge.stepId),
                roundId = round?.id,
                stepSessionId = sessionIdFor(merge.stepId, round),
                stepHostId = hostIdFor(merge.stepId, round),
                detail = merge.error,
                continueAction = action,
            )
        }

        // 4. Blocked step: desktop BlockedCard offers `tasks.retry` except for picking/no_picker.
        val blocked = needs.firstOrNull { it is TaskNeed.Blocked } as? TaskNeed.Blocked
        if (blocked != null) {
            val round = roundFor(blocked.stepId)
            val retryable = blocked.reason !is BlockedReason.Picking &&
                blocked.reason !is BlockedReason.NoPicker
            val action = if (retryable && WorkflowHostCapabilities.supportsRetry(unsupportedMethods)) {
                WorkflowContinueAction.RETRY_STEP
            } else {
                null
            }
            return WorkflowTaskInterruption(
                taskId = summary.id,
                taskTitle = taskTitle,
                kind = WorkflowInterruptionKind.BLOCKED,
                stepId = blocked.stepId,
                stepName = stepNameOf(blocked.stepId),
                roundId = round?.id,
                stepSessionId = sessionIdFor(blocked.stepId, round),
                stepHostId = hostIdFor(blocked.stepId, round),
                blockedReason = blocked.reason,
                continueAction = action,
            )
        }

        // 5. Fallback when view is loaded without explicit needs, e.g. stuck or stopped round left idle.
        if (view != null) {
            val stuckRound = view.rounds.lastOrNull { it.state == RoundState.STUCK }
            if (stuckRound != null) {
                val action = if (WorkflowHostCapabilities.supportsRetry(unsupportedMethods)) {
                    WorkflowContinueAction.RETRY_STEP
                } else {
                    null
                }
                return WorkflowTaskInterruption(
                    taskId = summary.id,
                    taskTitle = taskTitle,
                    kind = WorkflowInterruptionKind.STUCK,
                    stepId = stuckRound.stepId,
                    stepName = stepNameOf(stuckRound.stepId),
                    roundId = stuckRound.id,
                    stepSessionId = sessionIdFor(stuckRound.stepId, stuckRound),
                    stepHostId = hostIdFor(stuckRound.stepId, stuckRound),
                    stuckReason = stuckRound.stuck?.reason,
                    detail = stuckRound.stuck?.detail,
                    continueAction = action,
                )
            }
            val hasLiveRound = view.rounds.any {
                it.state == RoundState.QUEUED ||
                    it.state == RoundState.STARTING ||
                    it.state == RoundState.WORKING ||
                    it.state == RoundState.PICKING ||
                    it.state == RoundState.REVIEWING ||
                    it.state == RoundState.PERSON
            }
            if (!hasLiveRound && view.waiting.isEmpty()) {
                val stoppedRound = view.rounds.lastOrNull { it.state == RoundState.STOPPED }
                if (stoppedRound != null) {
                    val action = if (WorkflowHostCapabilities.supportsReopenRound(hostVersion, unsupportedMethods)) {
                        WorkflowContinueAction.REOPEN_ROUND
                    } else {
                        null
                    }
                    return WorkflowTaskInterruption(
                        taskId = summary.id,
                        taskTitle = taskTitle,
                        kind = WorkflowInterruptionKind.STOPPED_ROUND,
                        stepId = stoppedRound.stepId,
                        stepName = stepNameOf(stoppedRound.stepId),
                        roundId = stoppedRound.id,
                        stepSessionId = sessionIdFor(stoppedRound.stepId, stoppedRound),
                        stepHostId = hostIdFor(stoppedRound.stepId, stoppedRound),
                        continueAction = action,
                    )
                }
            }
            return null
        }

        // 6. Summary-only fallback while TaskView is still loading.
        if (summary.error) {
            val failedStep = summary.steps.lastOrNull { it.state == StepState.ERROR }
                ?: summary.steps.filter { it.rounds > 0 && it.state != StepState.DONE }
                    .maxByOrNull { it.startedAt ?: 0.0 }
                ?: summary.steps.firstOrNull()
                ?: return null
            val action = if (WorkflowHostCapabilities.supportsRetry(unsupportedMethods)) {
                WorkflowContinueAction.RETRY_STEP
            } else {
                null
            }
            return WorkflowTaskInterruption(
                taskId = summary.id,
                taskTitle = taskTitle,
                kind = WorkflowInterruptionKind.STUCK,
                stepId = failedStep.id,
                stepName = failedStep.name.ifBlank { failedStep.id },
                roundId = null,
                stepSessionId = sessionIdFor(failedStep.id, null),
                stepHostId = failedStep.hostId,
                continueAction = action,
            )
        }
        return null
    }

    // Cancelled / stopped workflow task: identify where it stopped and allow continuing via
    // `tasks.retriggerStep` only when the computer runs a version that implements it.
    if (effectiveStatus == TaskStatus.CANCELLED) {
        val stoppedRound = view?.rounds?.lastOrNull {
            it.state == RoundState.STOPPED || it.state == RoundState.STUCK
        } ?: view?.rounds?.lastOrNull { it.startedAt != null }
            ?: view?.rounds?.lastOrNull()

        val fallbackStep = summary.steps.lastOrNull { it.state == StepState.ERROR }
            ?: summary.steps
                .filter { it.rounds > 0 && it.state != StepState.DONE }
                .maxByOrNull { it.startedAt ?: 0.0 }
            ?: summary.steps
                .filter { it.rounds > 0 }
                .maxByOrNull { it.startedAt ?: 0.0 }
            ?: summary.steps.firstOrNull()

        val stepId = stoppedRound?.stepId
            ?: fallbackStep?.id
            ?: view?.workflow?.steps?.firstOrNull()?.id
            ?: return null

        val action = if (WorkflowHostCapabilities.supportsRetriggerStep(hostVersion, unsupportedMethods)) {
            WorkflowContinueAction.RETRIGGER_STEP
        } else {
            null
        }
        return WorkflowTaskInterruption(
            taskId = summary.id,
            taskTitle = taskTitle,
            kind = WorkflowInterruptionKind.CANCELLED,
            stepId = stepId,
            stepName = stepNameOf(stepId),
            roundId = stoppedRound?.id,
            stepSessionId = sessionIdFor(stepId, stoppedRound),
            stepHostId = hostIdFor(stepId, stoppedRound),
            continueAction = action,
        )
    }

    return null
}

/**
 * Whether a session screen should fetch `tasks.get` for its owning workflow task.
 * Returns false while a workflow runs normally (avoiding unnecessary reads on every update) and
 * when the host is offline or the session is archived.
 */
fun shouldFetchOwningWorkflowTaskView(
    task: TaskSummary?,
    isOnline: Boolean,
    isArchived: Boolean,
): Boolean = task != null &&
    isOnline &&
    !isArchived &&
    (
        task.status == TaskStatus.CANCELLED ||
            task.error ||
            (task.status == TaskStatus.RUNNING && task.needsYou)
        )

/**
 * Tracks the cached [TaskView] for an owning workflow task opened inside a session:
 * - Clears any stale cached view immediately whenever [shouldFetchOwningWorkflowTaskView] turns
 *   false (e.g. a stuck task was resumed elsewhere), so a later failed read can never redraw an
 *   outdated card.
 * - Performs zero `tasks.get` reads while a workflow runs without needing the user.
 */
class OwningWorkflowTaskViewTracker(
    private val fetchTask: suspend (taskId: String) -> TaskView,
) {
    var view: TaskView? = null
        private set

    suspend fun sync(task: TaskSummary?, isOnline: Boolean, isArchived: Boolean): TaskView? {
        if (!shouldFetchOwningWorkflowTaskView(task, isOnline, isArchived)) {
            view = null
            return null
        }
        val targetId = task!!.id
        if (view?.id != targetId) {
            view = null
        }
        val fetched = try {
            fetchTask(targetId)
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }
        if (fetched != null && fetched.id == targetId) {
            view = fetched
        }
        return view
    }

    fun applyFreshView(fresh: TaskView?) {
        view = fresh
    }

    fun clear() {
        view = null
    }
}

/**
 * Whether a standalone session's interrupted-by-restart banner should show (and offer Continue),
 * mirroring Desktop `session-view.tsx` and `src/agent-host/sessions/resume.ts` (`isRecoverable`):
 * workflow step sessions (`origin == TASK`), sub-agents, routines, and bot work sessions are never
 * resumed via `sessions.resumeInterrupted`.
 */
data class SessionInterruptedBannerState(
    val interrupted: SessionInterrupted,
    val canResume: Boolean,
)

fun resolveSessionInterruptedBanner(
    origin: SessionOrigin?,
    interrupted: SessionInterrupted?,
    status: SessionStatus?,
    worktreeState: String?,
    isArchived: Boolean,
    isOnline: Boolean,
    isRunning: Boolean,
    unsupportedMethods: Set<String> = emptySet(),
): SessionInterruptedBannerState? {
    if (interrupted == null || isArchived || !isOnline || isRunning) return null
    if (status == SessionStatus.STARTING || status == SessionStatus.FAILED || status == SessionStatus.AUTH_REQUIRED) {
        return null
    }
    if (origin != SessionOrigin.USER && origin != SessionOrigin.BOT_MAIN) return null
    val canResume = worktreeState != "gone" &&
        worktreeState != "removed" &&
        WorkflowHostCapabilities.METHOD_RESUME_INTERRUPTED !in unsupportedMethods
    return SessionInterruptedBannerState(
        interrupted = interrupted,
        canResume = canResume,
    )
}
