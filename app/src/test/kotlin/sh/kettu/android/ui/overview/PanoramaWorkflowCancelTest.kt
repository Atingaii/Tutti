package cn.sparkon.tutti.ui.overview

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runTest
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.KnownHost

@OptIn(ExperimentalCoroutinesApi::class)
class PanoramaWorkflowCancelTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun workflowCandidate(
        taskId: String = "task-1",
        hostId: String = "host-a",
        title: String = "Ship release",
        state: OverviewLiveJobState = OverviewLiveJobState.Running,
        canStop: Boolean = state == OverviewLiveJobState.Running,
        hasBranch: Boolean = false,
        kind: OverviewLiveJobKind = OverviewLiveJobKind.Workflow,
    ) = PanoramaWorkflowCancelCandidate(
        jobId = "task:$hostId/$taskId",
        hostId = hostId,
        taskId = taskId,
        title = title,
        kind = kind,
        state = state,
        canStop = canStop,
        hasBranch = hasBranch,
    )

    private fun testHost(name: String, keyByte: Byte): HostModel = HostModel(
        knownHost = KnownHost(
            name = name,
            publicKey = ByteArray(32) { keyByte },
        ),
        channel = FixtureChannel(),
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
        nowMs = { 1_765_000_000_000L },
    )

    @Test
    fun `resolvePanoramaLiveJobRowAction assigns CancelWorkflow only to running workflows`() {
        assertEquals(
            PanoramaLiveJobRowAction.CancelWorkflow,
            resolvePanoramaLiveJobRowAction(
                kind = OverviewLiveJobKind.Workflow,
                canResume = false,
                canStop = true,
            ),
        )
        assertEquals(
            PanoramaLiveJobRowAction.None,
            resolvePanoramaLiveJobRowAction(
                kind = OverviewLiveJobKind.Workflow,
                canResume = false,
                canStop = false,
            ),
        )
        for (kind in listOf(OverviewLiveJobKind.Session, OverviewLiveJobKind.Bot, OverviewLiveJobKind.Routine)) {
            assertEquals(
                PanoramaLiveJobRowAction.Stop,
                resolvePanoramaLiveJobRowAction(kind = kind, canResume = false, canStop = true),
            )
        }
        assertEquals(
            PanoramaLiveJobRowAction.Resume,
            resolvePanoramaLiveJobRowAction(
                kind = OverviewLiveJobKind.Session,
                canResume = true,
                canStop = false,
            ),
        )
    }

    @Test
    fun `requesting cancel opens confirmation without invoking cancelTask`() = runTest {
        val cancelCalls = mutableListOf<Pair<String, String>>()
        val wf = workflowCandidate(taskId = "task-1", hostId = "host-a", title = "Release train", hasBranch = true)
        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId -> cancelCalls.add(hostId to taskId) },
        )

        assertTrue(coordinator.requestCancel(wf))
        assertTrue(cancelCalls.isEmpty(), "cancelTask must not be called before confirmation")
        assertEquals(
            PendingWorkflowCancel(
                jobId = wf.jobId,
                hostId = wf.hostId,
                taskId = wf.taskId,
                title = "Release train",
                hasBranch = true,
            ),
            coordinator.state.pending,
        )
        assertNull(coordinator.state.inFlightJobId)
    }

    @Test
    fun `requesting cancel ignores non-workflows, non-running workflows, blank taskId, and busy states`() {
        val session = workflowCandidate(kind = OverviewLiveJobKind.Session)
        val bot = workflowCandidate(kind = OverviewLiveJobKind.Bot)
        val routine = workflowCandidate(kind = OverviewLiveJobKind.Routine)
        val needsYouWf = workflowCandidate(state = OverviewLiveJobState.NeedsYou, canStop = false)
        val pausedWf = workflowCandidate(state = OverviewLiveJobState.Paused, canStop = false)
        val blankTaskIdWf = workflowCandidate(taskId = "  ")
        val runningWf = workflowCandidate()

        var externallyBusy = false
        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { _, _ -> },
            isBusyExternally = { externallyBusy },
        )

        assertFalse(coordinator.requestCancel(session))
        assertFalse(coordinator.requestCancel(bot))
        assertFalse(coordinator.requestCancel(routine))
        assertFalse(coordinator.requestCancel(needsYouWf))
        assertFalse(coordinator.requestCancel(pausedWf))
        assertFalse(coordinator.requestCancel(blankTaskIdWf))
        assertNull(coordinator.state.pending)

        externallyBusy = true
        assertFalse(coordinator.requestCancel(runningWf))
        assertNull(coordinator.state.pending)
    }

    @Test
    fun `dismissing confirmation keeps workflow running and allows requesting again`() = runTest {
        val cancelCalls = mutableListOf<Pair<String, String>>()
        val wf = workflowCandidate(taskId = "task-keep", hostId = "host-a")
        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId -> cancelCalls.add(hostId to taskId) },
        )

        assertTrue(coordinator.requestCancel(wf))
        assertNotNull(coordinator.state.pending)

        coordinator.dismiss()
        assertNull(coordinator.state.pending)
        assertTrue(cancelCalls.isEmpty())

        // Confirming after dismiss is a no-op.
        assertFalse(coordinator.confirm(listOf(wf)))
        assertTrue(cancelCalls.isEmpty())

        // User can re-open confirmation later.
        assertTrue(coordinator.requestCancel(wf))
        assertEquals(wf.taskId, coordinator.state.pending?.taskId)
    }

    @Test
    fun `confirming invokes cancelTask once for the matching workflow and guards against duplicate confirms`() = runTest {
        val gate = CompletableDeferred<Unit>()
        val cancelCalls = mutableListOf<Pair<String, String>>()
        val cancelledTargets = mutableListOf<PendingWorkflowCancel>()
        val wfA = workflowCandidate(taskId = "task-a", hostId = "host-a", title = "Task A")
        val wfB = workflowCandidate(taskId = "task-b", hostId = "host-b", title = "Task B")
        val liveJobs = listOf(wfA, wfB)

        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId ->
                cancelCalls.add(hostId to taskId)
                gate.await()
            },
            onCancelled = { cancelledTargets.add(it) },
        )

        // Open for A, dismiss, open for B, confirm -> must only cancel B.
        assertTrue(coordinator.requestCancel(wfA))
        coordinator.dismiss()
        assertTrue(coordinator.requestCancel(wfB))

        val first = launch { assertTrue(coordinator.confirm(liveJobs)) }
        advanceUntilIdle()

        // Confirmation dialog is closed immediately and job is locked in flight.
        assertNull(coordinator.state.pending)
        assertEquals(wfB.jobId, coordinator.state.inFlightJobId)
        assertEquals(listOf("host-b" to "task-b"), cancelCalls)

        // Duplicate confirm or new request while in flight is ignored.
        assertFalse(coordinator.confirm(liveJobs))
        assertFalse(coordinator.requestCancel(wfA))
        assertEquals(1, cancelCalls.size)

        gate.complete(Unit)
        first.join()

        assertNull(coordinator.state.inFlightJobId)
        assertEquals(1, cancelledTargets.size)
        assertEquals("task-b", cancelledTargets.single().taskId)
        assertEquals("host-b", cancelledTargets.single().hostId)
    }

    @Test
    fun `reconcile auto-clears pending confirmation when workflow finishes, disappears, or leaves Running state`() = runTest {
        val cancelCalls = mutableListOf<Pair<String, String>>()
        val wf1 = workflowCandidate(taskId = "task-1", hostId = "host-a", title = "Initial title", hasBranch = false)
        val wf2 = workflowCandidate(taskId = "task-2", hostId = "host-a", title = "Other workflow")

        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId -> cancelCalls.add(hostId to taskId) },
        )

        // 1. Disappearing unrelated job keeps pending confirmation open.
        assertTrue(coordinator.requestCancel(wf1))
        coordinator.reconcile(listOf(wf1))
        assertEquals(wf1.jobId, coordinator.state.pending?.jobId)

        // 2. Mutable metadata (title, branch) refreshes while task stays Running.
        val wf1Renamed = wf1.copy(title = "Renamed workflow", hasBranch = true)
        coordinator.reconcile(listOf(wf1Renamed, wf2))
        assertEquals("Renamed workflow", coordinator.state.pending?.title)
        assertEquals(true, coordinator.state.pending?.hasBranch)

        // 3. Task transitions to NeedsYou -> auto-clears pending confirmation.
        coordinator.reconcile(listOf(wf1Renamed.copy(state = OverviewLiveJobState.NeedsYou, canStop = false), wf2))
        assertNull(coordinator.state.pending)

        // 4. Task disappears completely (completed/cancelled/archived/filtered out) -> auto-clears.
        assertTrue(coordinator.requestCancel(wf1))
        coordinator.reconcile(listOf(wf2))
        assertNull(coordinator.state.pending)

        // 5. Multi-host guard: same taskId on a DIFFERENT host does not keep host-a pending open.
        assertTrue(coordinator.requestCancel(wf1))
        val sameTaskIdOtherHost = workflowCandidate(taskId = "task-1", hostId = "host-b", title = "Different host")
        coordinator.reconcile(listOf(sameTaskIdOtherHost))
        assertNull(coordinator.state.pending)

        assertTrue(cancelCalls.isEmpty())
    }

    @Test
    fun `confirming after task disappears in a race dismisses cleanly without calling cancelTask`() = runTest {
        val cancelCalls = mutableListOf<Pair<String, String>>()
        val wf1 = workflowCandidate(taskId = "task-1", hostId = "host-a")
        val wf2 = workflowCandidate(taskId = "task-2", hostId = "host-a")

        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId -> cancelCalls.add(hostId to taskId) },
        )

        assertTrue(coordinator.requestCancel(wf1))
        // Task 1 finishes before reconcile runs, and user taps confirm on the stale dialog frame.
        assertFalse(coordinator.confirm(listOf(wf2)))
        assertNull(coordinator.state.pending)
        assertNull(coordinator.state.inFlightJobId)
        assertTrue(cancelCalls.isEmpty())
    }

    @Test
    fun `cancelTask failure reports error and releases inFlight lock while CancellationException is rethrown`() = runTest {
        val errors = mutableListOf<Throwable>()
        var throwCancellation = false
        val wf = workflowCandidate(taskId = "task-fail", hostId = "host-a")

        val coordinator = PanoramaWorkflowCancelCoordinator(
            cancelTask = { _, _ ->
                if (throwCancellation) {
                    throw CancellationException("scope disposed")
                } else {
                    throw IllegalStateException("host offline")
                }
            },
            onError = { errors.add(it) },
        )

        assertTrue(coordinator.requestCancel(wf))
        assertFalse(coordinator.confirm(listOf(wf)))
        assertNull(coordinator.state.inFlightJobId)
        assertEquals(1, errors.size)
        assertEquals("host offline", errors.single().message)

        // Retry after error is allowed; CancellationException must propagate and still clear lock.
        throwCancellation = true
        assertTrue(coordinator.requestCancel(wf))
        assertThrows(CancellationException::class.java) {
            kotlinx.coroutines.runBlocking {
                coordinator.confirm(listOf(wf))
            }
        }
        assertNull(coordinator.state.inFlightJobId)
        assertEquals(1, errors.size, "CancellationException must not be passed to onError")
    }

    @Test
    fun `buildOverviewLiveJobs maps workflow branch metadata and cancel candidates accurately`() {
        val host = testHost("Studio", 31)
        try {
            val branchTask = TaskSummary(
                id = "task-branch",
                projectPath = "/work/app",
                title = "Feature branch flow",
                workflowId = "wf-1",
                workflowName = "Feature",
                status = TaskStatus.RUNNING,
                branch = "feat/cancel-confirm",
                steps = listOf(
                    TaskStepSummary(id = "s1", name = "Code", state = StepState.RUNNING),
                ),
                updatedAt = 1_765_000_000_000.0,
            )
            val plainTask = branchTask.copy(
                id = "task-plain",
                title = "No branch flow",
                branch = null,
            )
            val state = HostUiState(
                id = host.id,
                name = "Studio",
                linkVisual = HostLinkVisual.Online,
                tasks = listOf(branchTask, plainTask),
                loaded = true,
            )

            val jobs = buildOverviewLiveJobs(
                scopedHosts = listOf(host to state),
                routinesByHost = emptyMap(),
            )
            val branchCandidate = jobs.first { it.taskId == "task-branch" }.toWorkflowCancelCandidate()
            val plainCandidate = jobs.first { it.taskId == "task-plain" }.toWorkflowCancelCandidate()

            assertTrue(branchCandidate.isCancellableWorkflow)
            assertTrue(branchCandidate.hasBranch)
            assertTrue(plainCandidate.isCancellableWorkflow)
            assertFalse(plainCandidate.hasBranch)
            assertEquals(PanoramaLiveJobRowAction.CancelWorkflow, resolvePanoramaLiveJobRowAction(jobs.first { it.taskId == "task-branch" }))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `workflow cancel confirmation strings have bilingual English and Simplified Chinese translations`() {
        val keys = listOf(
            "Cancel",
            "Cancel %@",
            "Cancel “%@”?",
            "Cancelling permanently ends this workflow task and can't be resumed.",
            "The steps at work stop. Their sessions stay, so you can read what was done.",
            "The steps at work stop. Their sessions, the task's worktree and its branch stay.",
            "Cancel task",
            "Keep running",
            "Cancelled \"%@\"",
            "Failed to cancel",
        )

        KettuStrings.currentLocale = "en"
        val enValues = keys.associateWith { KettuStrings.t(it) }
        for ((key, value) in enValues) {
            assertTrue(value.isNotBlank(), "English string missing for key=$key")
        }

        KettuStrings.currentLocale = "zh-Hans"
        for (key in keys) {
            val zh = KettuStrings.t(key)
            assertTrue(zh.isNotBlank(), "Simplified Chinese string missing for key=$key")
            assertFalse(zh == enValues[key], "Simplified Chinese translation missing (fell back to English) for key=$key")
        }
        assertEquals("取消 Ship release", KettuStrings.tf("Cancel %@", "Ship release"))
        assertEquals("取消“Ship release”？", KettuStrings.tf("Cancel “%@”?", "Ship release"))
        assertEquals("已取消「Ship release」", KettuStrings.tf("Cancelled \"%@\"", "Ship release"))
    }
}
