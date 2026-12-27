package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.WorkflowContinueOutcome
import sh.kettu.kit.client.continueInterruptedWorkflow
import sh.kettu.kit.client.dismissInterrupted
import sh.kettu.kit.client.extendCircuitBreaker
import sh.kettu.kit.client.hostDetails
import sh.kettu.kit.client.reopenRound
import sh.kettu.kit.client.retriggerStep
import sh.kettu.kit.client.retryStep
import sh.kettu.kit.client.task
import sh.kettu.kit.client.taskSessions
import sh.kettu.kit.client.tasks
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str

class WorkflowTaskRecoveryTest {
    private fun sampleWorkflow(): Workflow = Workflow(
        name = "Parallel Flow",
        steps = listOf(
            WorkflowStep(id = "design", name = "Design"),
            WorkflowStep(id = "backend", name = "Backend API"),
            WorkflowStep(id = "mobile", name = "Mobile UI"),
        ),
    )

    private fun sampleSummary(
        status: TaskStatus = TaskStatus.RUNNING,
        error: Boolean = false,
        needsYou: Boolean = false,
        archivedAt: Double? = null,
        fromSessionId: String? = "sess-origin",
        steps: List<TaskStepSummary> = listOf(
            TaskStepSummary(
                id = "design",
                name = "Design",
                state = StepState.DONE,
                rounds = 1,
                agentId = "claude-code",
                sessionId = "sess-design",
                startedAt = 1_000.0,
                endedAt = 2_000.0,
            ),
            TaskStepSummary(
                id = "backend",
                name = "Backend API",
                state = StepState.ERROR,
                rounds = 2,
                agentId = "codex",
                sessionId = "sess-backend-r2",
                roundSessions = listOf(
                    StepRoundSessionRef(roundId = "r1", n = 1, sessionId = "sess-backend-r1", agentId = "codex"),
                    StepRoundSessionRef(roundId = "r2", n = 2, sessionId = "sess-backend-r2", agentId = "codex"),
                ),
                startedAt = 2_100.0,
            ),
        ),
    ): TaskSummary = TaskSummary(
        id = "task-1",
        projectPath = "/work/app",
        title = "Ship feature",
        workflowId = "wf-1",
        workflowName = "Parallel Flow",
        status = status,
        steps = steps,
        needsYou = needsYou,
        error = error,
        archivedAt = archivedAt,
        createdAt = 1_000.0,
        updatedAt = 3_000.0,
        from = fromSessionId?.let { TaskFrom(it) },
    )

    private fun sampleView(
        summary: TaskSummary,
        rounds: List<RoundView> = emptyList(),
        needs: List<TaskNeed> = emptyList(),
        waiting: List<WaitingView> = emptyList(),
    ): TaskView = TaskView(
        summary = summary,
        text = "Implement workflow recovery",
        pace = Pace.BALANCED,
        workflow = sampleWorkflow(),
        workflowHash = "hash-1",
        rounds = rounds,
        waiting = waiting,
        needs = needs,
        from = summary.from,
    )

    @Test
    fun `buildWorkflowStepRows preserves distinct historical round sessions and single-session steps`() {
        val task = sampleSummary(
            steps = listOf(
                TaskStepSummary(
                    id = "design",
                    name = "Design",
                    state = StepState.DONE,
                    rounds = 1,
                    agentId = "claude-code",
                    sessionId = "sess-design",
                    startedAt = 1_000.0,
                ),
                TaskStepSummary(
                    id = "backend",
                    name = "Backend API",
                    state = StepState.ERROR,
                    rounds = 2,
                    agentId = "codex",
                    sessionId = "sess-backend-r2",
                    roundSessions = listOf(
                        StepRoundSessionRef(roundId = "r1", n = 1, sessionId = "sess-backend-r1", agentId = "codex"),
                        StepRoundSessionRef(roundId = "r2", n = 2, sessionId = "sess-backend-r2", agentId = "codex"),
                    ),
                    startedAt = 2_000.0,
                ),
                TaskStepSummary(
                    id = "approval",
                    name = "Person gate",
                    state = StepState.NEEDS_YOU,
                    rounds = 1,
                    agentId = null,
                    sessionId = null,
                    startedAt = 2_500.0,
                ),
                TaskStepSummary(
                    id = "unstarted",
                    name = "Deploy",
                    state = StepState.NOT_REACHED,
                    rounds = 0,
                ),
            ),
        )

        val rows = buildWorkflowStepRows(task)
        assertEquals(4, rows.size)
        assertEquals("sess-design", rows[0].sessionId)
        assertNull(rows[0].roundNumber)
        assertTrue(rows[0].isLatestRound)

        assertEquals("sess-backend-r1", rows[1].sessionId)
        assertEquals(1, rows[1].roundNumber)
        assertFalse(rows[1].isLatestRound)

        assertEquals("sess-backend-r2", rows[2].sessionId)
        assertEquals(2, rows[2].roundNumber)
        assertTrue(rows[2].isLatestRound)

        assertEquals("task-1/approval", rows[3].id)
        assertNull(rows[3].sessionId)
        assertTrue(rows[3].isLatestRound)

        assertEquals(
            listOf("sess-design", "sess-backend-r1", "sess-backend-r2"),
            allTaskStepSessionIds(task),
        )
    }

    @Test
    fun `stuck running task identifies stopped step, session, and uses tasks retry`() {
        val summary = sampleSummary(status = TaskStatus.RUNNING, error = true, needsYou = true)
        val view = sampleView(
            summary = summary,
            rounds = listOf(
                RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STUCK, sessionId = "sess-backend-r2"),
            ),
            needs = listOf(
                TaskNeed.Stuck(stepId = "backend", roundId = "r2", reason = StuckReason.NO_REPORT, detail = "Exited early"),
            ),
        )

        val result = resolveWorkflowTaskInterruption(summary, view, hostVersion = "0.1.40")
        assertNotNull(result)
        assertEquals(WorkflowInterruptionKind.STUCK, result!!.kind)
        assertEquals("backend", result.stepId)
        assertEquals("Backend API", result.stepName)
        assertEquals("sess-backend-r2", result.stepSessionId)
        assertEquals(WorkflowContinueAction.RETRY_STEP, result.continueAction)
    }

    @Test
    fun `cancelled task gates continue on tasks retriggerStep host version and runtime support`() {
        val summary = sampleSummary(status = TaskStatus.CANCELLED)
        val view = sampleView(
            summary = summary,
            rounds = listOf(
                RoundView(id = "r1", stepId = "design", n = 1, state = RoundState.DONE, sessionId = "sess-design", startedAt = 1_000.0),
                RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STOPPED, sessionId = "sess-backend-r2", startedAt = 2_100.0),
            ),
        )

        // Older computer (< 0.1.77): shows stopped step + session, hides Continue.
        val oldHost = resolveWorkflowTaskInterruption(summary, view, hostVersion = "0.1.76")
        assertNotNull(oldHost)
        assertEquals(WorkflowInterruptionKind.CANCELLED, oldHost!!.kind)
        assertEquals("Backend API", oldHost.stepName)
        assertEquals("sess-backend-r2", oldHost.stepSessionId)
        assertNull(oldHost.continueAction)

        // Unknown host version: conservatively hides Continue.
        val unknownHost = resolveWorkflowTaskInterruption(summary, view, hostVersion = null)
        assertNull(unknownHost?.continueAction)

        // Supported host (>= 0.1.77, e.g. 0.1.104): offers Continue via tasks.retriggerStep.
        val supportedHost = resolveWorkflowTaskInterruption(summary, view, hostVersion = "0.1.104")
        assertEquals(WorkflowContinueAction.RETRIGGER_STEP, supportedHost?.continueAction)

        // Dev build (0.0.0): supported unless explicitly recorded unsupported.
        val devHost = resolveWorkflowTaskInterruption(summary, view, hostVersion = "0.0.0")
        assertEquals(WorkflowContinueAction.RETRIGGER_STEP, devHost?.continueAction)

        // Runtime unknown_method rejection hides Continue immediately.
        val rejected = resolveWorkflowTaskInterruption(
            summary,
            view,
            hostVersion = "0.1.104",
            unsupportedMethods = setOf(WorkflowHostCapabilities.METHOD_RETRIGGER_STEP),
        )
        assertNull(rejected?.continueAction)
    }

    @Test
    fun `circuit breaker pause and stopped running round respect host version thresholds`() {
        val summary = sampleSummary(status = TaskStatus.RUNNING, needsYou = true)
        val breakerView = sampleView(
            summary = summary,
            rounds = listOf(
                RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.WORKING, sessionId = "sess-backend-r2", pausedByCircuitBreaker = true),
            ),
            needs = listOf(
                TaskNeed.CircuitBreaker(
                    stepId = "backend",
                    reason = CircuitBreakerKind.MAX_ROUNDS,
                    rounds = 10,
                    elapsedMs = 60_000.0,
                    limit = 10,
                    maxRounds = 10,
                ),
            ),
        )
        assertNull(resolveWorkflowTaskInterruption(summary, breakerView, hostVersion = "0.1.69")?.continueAction)
        assertEquals(
            WorkflowContinueAction.EXTEND_CIRCUIT_BREAKER,
            resolveWorkflowTaskInterruption(summary, breakerView, hostVersion = "0.1.70")?.continueAction,
        )

        val stoppedRoundView = sampleView(
            summary = summary,
            rounds = listOf(
                RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STOPPED, sessionId = "sess-backend-r2"),
            ),
        )
        assertNull(resolveWorkflowTaskInterruption(summary, stoppedRoundView, hostVersion = "0.1.52")?.continueAction)
        assertEquals(
            WorkflowContinueAction.REOPEN_ROUND,
            resolveWorkflowTaskInterruption(summary, stoppedRoundView, hostVersion = "0.1.53")?.continueAction,
        )
    }

    @Test
    fun `done dropped and archived tasks are never marked interrupted`() {
        assertNull(resolveWorkflowTaskInterruption(sampleSummary(status = TaskStatus.DONE), hostVersion = "0.1.104"))
        assertNull(resolveWorkflowTaskInterruption(sampleSummary(status = TaskStatus.DROPPED), hostVersion = "0.1.104"))
        assertNull(
            resolveWorkflowTaskInterruption(
                sampleSummary(status = TaskStatus.CANCELLED, archivedAt = 5_000.0),
                hostVersion = "0.1.104",
            ),
        )
    }

    @Test
    fun `findOwningWorkflowTask matches step session ref or latest non-archived origin task`() {
        val older = sampleSummary(fromSessionId = "sess-origin").copy(id = "task-old", createdAt = 1_000.0)
        val newer = sampleSummary(fromSessionId = "sess-origin").copy(id = "task-new", createdAt = 2_000.0)
        val archived = sampleSummary(fromSessionId = "sess-origin", archivedAt = 3_000.0).copy(id = "task-arch", createdAt = 4_000.0)
        val tasks = listOf(older, newer, archived)

        assertEquals("task-new", findOwningWorkflowTask(tasks, "sess-origin", null)?.id)
        assertEquals(
            "task-old",
            findOwningWorkflowTask(tasks, "sess-step", SessionTaskRef(taskId = "task-old", stepId = "backend", roundId = "r2"))?.id,
        )
        assertNull(findOwningWorkflowTask(tasks, "sess-other", null))
    }

    @Test
    fun `resolveSessionInterruptedBanner mirrors desktop isRecoverable and worktree guard`() {
        val interrupted = SessionInterrupted(at = 1_000L, reason = "restart")

        // User and Bot main sessions can resume.
        val userBanner = resolveSessionInterruptedBanner(
            origin = SessionOrigin.USER,
            interrupted = interrupted,
            status = SessionStatus.READY,
            worktreeState = "ready",
            isArchived = false,
            isOnline = true,
            isRunning = false,
        )
        assertNotNull(userBanner)
        assertTrue(userBanner!!.canResume)

        // Gone worktree keeps banner visible for dismissal but disables Continue.
        val goneWorktree = resolveSessionInterruptedBanner(
            origin = SessionOrigin.USER,
            interrupted = interrupted,
            status = SessionStatus.READY,
            worktreeState = "gone",
            isArchived = false,
            isOnline = true,
            isRunning = false,
        )
        assertNotNull(goneWorktree)
        assertFalse(goneWorktree!!.canResume)

        // Workflow step, subagent, routine, and bot_work sessions never use sessions.resumeInterrupted.
        for (nonRecoverable in listOf(SessionOrigin.TASK, SessionOrigin.SUBAGENT, SessionOrigin.ROUTINE, SessionOrigin.BOT_WORK)) {
            assertNull(
                resolveSessionInterruptedBanner(
                    origin = nonRecoverable,
                    interrupted = interrupted,
                    status = SessionStatus.READY,
                    worktreeState = "ready",
                    isArchived = false,
                    isOnline = true,
                    isRunning = false,
                ),
            )
        }
    }

    @Test
    fun `wire decoding supports roundSessions, circuit_breaker need, paths_outside, and recovery RPCs`() = runTest {
        val stepJson = """
            {
              "id": "backend",
              "name": "Backend API",
              "state": "error",
              "rounds": 2,
              "agentId": "codex",
              "sessionId": "s2",
              "roundSessions": [
                { "roundId": "r1", "n": 1, "sessionId": "s1", "agentId": "codex" },
                { "roundId": "r2", "n": 2, "sessionId": "s2", "agentId": "codex", "hostId": "h-remote", "hostName": "Linux" }
              ],
              "startedAt": 1000.0
            }
        """.trimIndent()
        val decodedStep = ModelJson.decodeFromString<TaskStepSummary>(stepJson)
        assertEquals(2, decodedStep.roundSessions?.size)
        assertEquals("h-remote", decodedStep.roundSessions?.last()?.hostId)

        val needJson = """
            {
              "kind": "circuit_breaker",
              "stepId": "backend",
              "reason": "max_rounds",
              "rounds": 12,
              "elapsedMs": 120000.0,
              "limit": 12,
              "maxRounds": 12,
              "maxDurationMinutes": null
            }
        """.trimIndent()
        val decodedNeed = ModelJson.decodeFromString<TaskNeed>(needJson)
        assertTrue(decodedNeed is TaskNeed.CircuitBreaker)
        assertEquals(CircuitBreakerKind.MAX_ROUNDS, (decodedNeed as TaskNeed.CircuitBreaker).reason)

        assertEquals(StuckReason.PATHS_OUTSIDE, ModelJson.decodeFromString<StuckReason>("\"paths_outside\""))

        val taskViewJson = """
            {
              "id": "task-1",
              "projectPath": "/work/app",
              "title": "Ship feature",
              "workflowId": "wf-1",
              "workflowName": "Parallel Flow",
              "status": "running",
              "steps": [],
              "text": "Do work",
              "pace": "balanced",
              "workflow": { "id": "wf-1", "name": "Parallel Flow", "start": "design", "steps": [{ "id": "design", "name": "Design" }] },
              "workflowHash": "h1"
            }
        """.trimIndent()
        val channel = FixtureChannel()
            .respondJson("tasks.retriggerStep", taskViewJson)
            .respondJson("tasks.reopenRound", taskViewJson)
            .respondJson("tasks.extendCircuitBreaker", taskViewJson)
            .respondOk("sessions.dismissInterrupted")
        val client = HostClient(channel)

        client.retriggerStep("task-1", "backend", requestId = "req-1")
        assertEquals("tasks.retriggerStep", channel.lastRequest?.method)
        assertEquals("backend", channel.lastRequest?.params?.str("stepId"))

        client.reopenRound("task-1", "r2")
        assertEquals("tasks.reopenRound", channel.lastRequest?.method)
        assertEquals("r2", channel.lastRequest?.params?.str("roundId"))

        client.extendCircuitBreaker("task-1", addRounds = 10)
        assertEquals("tasks.extendCircuitBreaker", channel.lastRequest?.method)

        assertTrue(client.dismissInterrupted("s1"))
        assertEquals("sessions.dismissInterrupted", channel.lastRequest?.method)

        val oldClient = HostClient(FixtureChannel())
        assertFalse(oldClient.dismissInterrupted("s1"))
    }

    @Test
    fun `offline demo workflow fixture decodes tasks, step sessions, and resumes via retry`() = runTest {
        val client = HostClient(FixtureChannel.demo(includeInboxSamples = true))
        val details = client.hostDetails()
        assertEquals("0.1.104", details.version)

        val tasks = client.tasks()
        val demoTask = tasks.firstOrNull { it.id == "task-demo-workflow-interrupted" }
        assertNotNull(demoTask)
        assertTrue(demoTask!!.error)

        val stepSessions = client.taskSessions(demoTask.id)
        assertEquals(4, stepSessions.size)
        assertTrue(stepSessions.all { it.task?.taskId == demoTask.id })

        val beforeView = client.task(demoTask.id)
        val interruption = resolveWorkflowTaskInterruption(
            summary = demoTask,
            view = beforeView,
            hostVersion = details.version,
        )
        assertNotNull(interruption)
        assertEquals("Backend API", interruption!!.stepName)
        assertEquals("sess-wf-api-r2", interruption.stepSessionId)
        assertEquals(WorkflowContinueAction.RETRY_STEP, interruption.continueAction)

        // Both origin and step sessions open cleanly and decode as SessionView.
        assertEquals("sess-wf-origin", KettuJson.decodeFromJsonElement<SessionView>(client.open("sess-wf-origin").session).id)
        assertEquals("sess-wf-api-r2", KettuJson.decodeFromJsonElement<SessionView>(client.open("sess-wf-api-r2").session).id)

        // Continuing clears the interrupted state.
        val afterView = client.retryStep(demoTask.id, interruption.stepId, null)
        assertFalse(afterView.summary.error)
        assertNull(resolveWorkflowTaskInterruption(afterView.summary, afterView, details.version))
    }

    @Test
    fun `owning task tracker skips tasks_get for healthy running workflows and clears stale stuck views`() = runTest {
        var reads = 0
        var nextFetch: suspend (String) -> TaskView = { error("unexpected read") }
        val tracker = OwningWorkflowTaskViewTracker(
            fetchTask = { id ->
                reads++
                nextFetch(id)
            },
        )

        // Healthy running workflow -> zero tasks.get calls.
        val healthyRunning = sampleSummary(status = TaskStatus.RUNNING, error = false, needsYou = false)
        assertFalse(shouldFetchOwningWorkflowTaskView(healthyRunning, isOnline = true, isArchived = false))
        assertNull(tracker.sync(healthyRunning, isOnline = true, isArchived = false))
        assertEquals(0, reads)

        // Transition to stuck -> loads the stuck TaskView.
        val stuckSummary = sampleSummary(status = TaskStatus.RUNNING, error = true, needsYou = true)
        val stuckView = sampleView(
            summary = stuckSummary,
            rounds = listOf(RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STUCK, sessionId = "sess-backend-r2")),
            needs = listOf(TaskNeed.Stuck(stepId = "backend", roundId = "r2", reason = StuckReason.NO_REPORT)),
        )
        nextFetch = { stuckView }
        assertEquals(stuckView, tracker.sync(stuckSummary, isOnline = true, isArchived = false))
        assertEquals(1, reads)

        // Task resumes running on computer -> tracker clears stale stuck view without calling tasks.get.
        assertNull(tracker.sync(healthyRunning, isOnline = true, isArchived = false))
        assertNull(tracker.view)
        assertEquals(1, reads)

        // Even if needsYou becomes true later (e.g. review) and tasks.get fails, the old stuck view is gone so no stuck card renders.
        val reviewWaiting = sampleSummary(status = TaskStatus.RUNNING, error = false, needsYou = true)
        nextFetch = { throw HostRpcException("offline", "temporary network error") }
        assertNull(tracker.sync(reviewWaiting, isOnline = true, isArchived = false))
        assertNull(resolveWorkflowTaskInterruption(reviewWaiting, tracker.view, hostVersion = "0.1.104"))
        assertEquals(2, reads)
    }

    private fun taskViewJson(
        status: String,
        roundState: String,
        needsJson: String = "[]",
        error: Boolean = false,
        needsYou: Boolean = false,
    ): String = """
        {
          "id": "task-1",
          "projectPath": "/work/app",
          "title": "Ship feature",
          "workflowId": "wf-1",
          "workflowName": "Parallel Flow",
          "status": "$status",
          "error": $error,
          "needsYou": $needsYou,
          "steps": [
            { "id": "backend", "name": "Backend API", "state": "${if (roundState == "working") "running" else "error"}", "rounds": 2, "agentId": "codex", "sessionId": "sess-backend-r2", "startedAt": 2000.0 }
          ],
          "text": "Do work",
          "pace": "balanced",
          "workflow": { "name": "Parallel Flow", "steps": [{ "id": "backend", "name": "Backend API" }] },
          "workflowHash": "h1",
          "rounds": [
            { "id": "r2", "stepId": "backend", "n": 2, "state": "$roundState", "sessionId": "sess-backend-r2" }
          ],
          "needs": $needsJson
        }
    """.trimIndent()

    @Test
    fun `continueInterruptedWorkflow re-reads before retriggerStep and skips if continued elsewhere`() = runTest {
        val cancelledSummary = sampleSummary(status = TaskStatus.CANCELLED)
        val cancelledView = sampleView(
            summary = cancelledSummary,
            rounds = listOf(RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STOPPED, sessionId = "sess-backend-r2")),
        )
        val interruption = resolveWorkflowTaskInterruption(cancelledSummary, cancelledView, hostVersion = "0.1.104")!!
        assertEquals(WorkflowContinueAction.RETRIGGER_STEP, interruption.continueAction)

        // 1. Continued elsewhere (now running) -> retriggerStep is NOT sent, returns AlreadyContinued and card clears.
        val alreadyRunningChannel = FixtureChannel()
            .respondJson("tasks.get", taskViewJson(status = "running", roundState = "working"))
            .respondJson("tasks.retriggerStep", taskViewJson(status = "running", roundState = "working"))
        val res1 = HostClient(alreadyRunningChannel).continueInterruptedWorkflow(interruption, hostVersion = "0.1.104")
        assertTrue(res1 is WorkflowContinueOutcome.AlreadyContinued)
        assertFalse(alreadyRunningChannel.recorded.any { it.method == "tasks.retriggerStep" })
        val fresh1 = (res1 as WorkflowContinueOutcome.AlreadyContinued).view!!
        assertNull(resolveWorkflowTaskInterruption(fresh1.summary, fresh1, hostVersion = "0.1.104"))

        // 2. Unchanged -> retriggerStep is sent once.
        val unchangedChannel = FixtureChannel()
            .respondJson("tasks.get", taskViewJson(status = "cancelled", roundState = "stopped"))
            .respondJson("tasks.retriggerStep", taskViewJson(status = "running", roundState = "working"))
        val res2 = HostClient(unchangedChannel).continueInterruptedWorkflow(interruption, hostVersion = "0.1.104")
        assertTrue(res2 is WorkflowContinueOutcome.Continued)
        assertEquals(1, unchangedChannel.recorded.count { it.method == "tasks.retriggerStep" })

        // 3. Fresh tasks.get read fails -> nothing is sent, returns Failed.
        val failingReadChannel = FixtureChannel()
            .fail("tasks.get", "offline", "Computer disconnected")
            .respondJson("tasks.retriggerStep", taskViewJson(status = "running", roundState = "working"))
        val res3 = HostClient(failingReadChannel).continueInterruptedWorkflow(interruption, hostVersion = "0.1.104")
        assertTrue(res3 is WorkflowContinueOutcome.Failed)
        assertFalse(failingReadChannel.recorded.any { it.method == "tasks.retriggerStep" })
    }

    @Test
    fun `continueInterruptedWorkflow re-reads before reopenRound and treats retry conflict as already continued`() = runTest {
        val runningSummary = sampleSummary(status = TaskStatus.RUNNING)
        val stoppedRoundView = sampleView(
            summary = runningSummary,
            rounds = listOf(RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STOPPED, sessionId = "sess-backend-r2")),
        )
        val reopenInterruption = resolveWorkflowTaskInterruption(runningSummary, stoppedRoundView, hostVersion = "0.1.104")!!
        assertEquals(WorkflowContinueAction.REOPEN_ROUND, reopenInterruption.continueAction)

        // 1. Continued elsewhere -> reopenRound is NOT sent.
        val alreadyRunningChannel = FixtureChannel()
            .respondJson("tasks.get", taskViewJson(status = "running", roundState = "working"))
            .respondJson("tasks.reopenRound", taskViewJson(status = "running", roundState = "working"))
        val reopenAlready = HostClient(alreadyRunningChannel).continueInterruptedWorkflow(reopenInterruption, hostVersion = "0.1.104")
        assertTrue(reopenAlready is WorkflowContinueOutcome.AlreadyContinued)
        assertFalse(alreadyRunningChannel.recorded.any { it.method == "tasks.reopenRound" })

        // 2. Unchanged -> reopenRound sent once.
        val unchangedReopen = FixtureChannel()
            .respondJson("tasks.get", taskViewJson(status = "running", roundState = "stopped"))
            .respondJson("tasks.reopenRound", taskViewJson(status = "running", roundState = "working"))
        val reopenSent = HostClient(unchangedReopen).continueInterruptedWorkflow(reopenInterruption, hostVersion = "0.1.104")
        assertTrue(reopenSent is WorkflowContinueOutcome.Continued)
        assertEquals(1, unchangedReopen.recorded.count { it.method == "tasks.reopenRound" })

        // 3. Read fails -> reopenRound NOT sent.
        val failedReadReopen = FixtureChannel()
            .fail("tasks.get", "offline", "Lost connection")
            .respondJson("tasks.reopenRound", taskViewJson(status = "running", roundState = "working"))
        val reopenFailed = HostClient(failedReadReopen).continueInterruptedWorkflow(reopenInterruption, hostVersion = "0.1.104")
        assertTrue(reopenFailed is WorkflowContinueOutcome.Failed)
        assertFalse(failedReadReopen.recorded.any { it.method == "tasks.reopenRound" })

        // 4. RETRY_STEP receiving conflict -> treated as AlreadyContinued (not red error).
        val stuckSummary = sampleSummary(status = TaskStatus.RUNNING, error = true, needsYou = true)
        val stuckView = sampleView(
            summary = stuckSummary,
            rounds = listOf(RoundView(id = "r2", stepId = "backend", n = 2, state = RoundState.STUCK, sessionId = "sess-backend-r2")),
            needs = listOf(TaskNeed.Stuck(stepId = "backend", roundId = "r2", reason = StuckReason.NO_REPORT)),
        )
        val retryInterruption = resolveWorkflowTaskInterruption(stuckSummary, stuckView, hostVersion = "0.1.104")!!
        assertEquals(WorkflowContinueAction.RETRY_STEP, retryInterruption.continueAction)

        val conflictChannel = FixtureChannel()
            .fail("tasks.retry", "conflict", "Step is no longer stuck")
            .respondJson("tasks.get", taskViewJson(status = "running", roundState = "working"))
        val retryConflict = HostClient(conflictChannel).continueInterruptedWorkflow(retryInterruption, hostVersion = "0.1.104")
        assertTrue(retryConflict is WorkflowContinueOutcome.AlreadyContinued)
        val freshAfterConflict = (retryConflict as WorkflowContinueOutcome.AlreadyContinued).view!!
        assertNull(resolveWorkflowTaskInterruption(freshAfterConflict.summary, freshAfterConflict, hostVersion = "0.1.104"))
    }
}
