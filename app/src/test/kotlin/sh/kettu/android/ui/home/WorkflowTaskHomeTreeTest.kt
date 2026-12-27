package cn.sparkon.tutti.ui.home

import kotlinx.coroutines.Dispatchers
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepRoundSessionRef
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskFrom
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.KnownHost

class WorkflowTaskHomeTreeTest {
    private fun testHost(): HostModel = HostModel(
        knownHost = KnownHost(name = "Test Host", publicKey = ByteArray(32) { 7 }),
        channel = FixtureChannel(),
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    @Test
    fun `step row with NEEDS_YOU state marks child as waiting even before step session summary loads`() {
        val host = testHost()
        try {
            val task = TaskSummary(
                id = "task-1",
                projectPath = "/work/app",
                title = "Interrupted workflow",
                workflowId = "wf-1",
                workflowName = "Feature flow",
                status = TaskStatus.RUNNING,
                needsYou = true,
                steps = listOf(
                    TaskStepSummary(
                        id = "design",
                        name = "Design",
                        state = StepState.NEEDS_YOU,
                        rounds = 1,
                        agentId = "claude-code",
                        sessionId = "sess-step-design",
                        startedAt = 1_500.0,
                    ),
                ),
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val state = HostUiState(
                id = host.id,
                name = host.knownHost.name,
                linkVisual = HostLinkVisual.Online,
                tasks = listOf(task),
                loaded = true,
            )
            val node = buildHostHomeTree(host, state).single()
            val stepChild = node.children.single()
            assertTrue(stepChild.waits, "Step in NEEDS_YOU state should report waits = true")
            assertEquals(1, node.requestsCount, "Task waiting count must not be double counted")
        } finally {
            host.stop()
        }
    }

    @Test
    fun `interrupted workflow expands origin Started here and multi-round step sessions from taskSessionsById`() {
        val host = testHost()
        try {
            val origin = SessionSummary(
                id = "sess-origin",
                agentId = "claude-code",
                projectPath = "/work/app",
                title = "Ship feature",
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val r1Session = SessionSummary(
                id = "sess-api-r1",
                agentId = "codex",
                projectPath = "/work/app",
                title = "Backend API (Round 1)",
                status = SessionStatus.READY,
                origin = SessionOrigin.TASK,
                createdAt = 1_100.0,
                updatedAt = 1_500.0,
            )
            val r2Session = SessionSummary(
                id = "sess-api-r2",
                agentId = "codex",
                projectPath = "/work/app",
                title = "Backend API (Round 2)",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
                origin = SessionOrigin.TASK,
                createdAt = 1_600.0,
                updatedAt = 1_900.0,
            )
            val task = TaskSummary(
                id = "task-interrupted",
                projectPath = "/work/app",
                title = "Ship feature",
                workflowId = "wf-1",
                workflowName = "Feature flow",
                status = TaskStatus.CANCELLED,
                error = true,
                from = TaskFrom(sessionId = "sess-origin"),
                steps = listOf(
                    TaskStepSummary(
                        id = "api",
                        name = "Backend API",
                        state = StepState.ERROR,
                        rounds = 2,
                        agentId = "codex",
                        sessionId = "sess-api-r2",
                        startedAt = 1_100.0,
                        roundSessions = listOf(
                            StepRoundSessionRef(roundId = "r1", n = 1, sessionId = "sess-api-r1", agentId = "codex"),
                            StepRoundSessionRef(roundId = "r2", n = 2, sessionId = "sess-api-r2", agentId = "codex"),
                        ),
                    ),
                ),
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val state = HostUiState(
                id = host.id,
                name = host.knownHost.name,
                linkVisual = HostLinkVisual.Online,
                sessions = listOf(origin),
                tasks = listOf(task),
                taskSessionsById = mapOf(
                    r1Session.id to r1Session,
                    r2Session.id to r2Session,
                ),
                loaded = true,
            )

            val nodes = buildHostHomeTree(host, state)
            assertEquals(1, nodes.size, "Origin session is folded under its workflow task")
            val node = nodes.single()
            assertTrue(node.isTask)
            assertTrue(node.isInterrupted)
            assertEquals(3, node.children.size)

            val startedHere = node.children[0]
            assertTrue(startedHere.startedHere)
            assertEquals("sess-origin", startedHere.sessionId)

            val round1 = node.children[1]
            assertEquals("sess-api-r1", round1.sessionId)
            assertEquals(1, round1.roundNumber)
            assertFalse(round1.isLatestRound)
            assertFalse(round1.failed)
            assertEquals(r1Session, round1.session)

            val round2 = node.children[2]
            assertEquals("sess-api-r2", round2.sessionId)
            assertEquals(2, round2.roundNumber)
            assertTrue(round2.isLatestRound)
            assertTrue(round2.failed)
            assertEquals(r2Session, round2.session)
            assertTrue(round2.isUnread)
            assertFalse(round2.showsUnreadDot, "Failed indicator takes priority over unread dot")

            // Expand/collapse toggle respects defaultOpen and foldedParents
            assertFalse(isHomeNodeExpanded(node, emptySet()))
            assertTrue(isHomeNodeExpanded(node, setOf(node.id)))
            assertNull(startedHere.roundNumber)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `workflow task started from scratch session appears under No project without double counting`() {
        val host = testHost()
        try {
            val scratchPath = "C:\\Users\\demo\\AppData\\Roaming\\Kettu\\scratch\\scratch-2026-12-25-abcdef"
            val regularProject = Project(path = "C:\\work\\plugin", name = "plugin")
            val origin = SessionSummary(
                id = "sess-scratch-origin",
                agentId = "codex",
                projectPath = scratchPath,
                scratch = true,
                title = "Investigate Pi on Windows",
                status = SessionStatus.READY,
                origin = SessionOrigin.USER,
                createdAt = 1_000.0,
                updatedAt = 1_500.0,
            )
            val stepSession = SessionSummary(
                id = "sess-scratch-step-1",
                agentId = "codex",
                projectPath = scratchPath,
                scratch = true,
                title = "Analyze requirements",
                status = SessionStatus.RUNNING,
                origin = SessionOrigin.TASK,
                createdAt = 1_600.0,
                updatedAt = 2_000.0,
            )
            val scratchTask = TaskSummary(
                id = "task-scratch",
                projectPath = scratchPath,
                title = "Investigate Pi on Windows",
                workflowId = "wf-1",
                workflowName = "Feature flow",
                status = TaskStatus.RUNNING,
                running = true,
                from = TaskFrom(sessionId = origin.id),
                steps = listOf(
                    TaskStepSummary(
                        id = "analyze",
                        name = "Analyze requirements",
                        state = StepState.RUNNING,
                        rounds = 1,
                        agentId = "codex",
                        sessionId = stepSession.id,
                        startedAt = 1_600.0,
                    ),
                ),
                createdAt = 1_550.0,
                updatedAt = 2_000.0,
            )
            val state = HostUiState(
                id = host.id,
                name = host.knownHost.name,
                linkVisual = HostLinkVisual.Online,
                projects = listOf(regularProject),
                sessions = listOf(origin, stepSession),
                tasks = listOf(scratchTask),
                loaded = true,
            )

            val tree = buildHostHomeTree(host, state)
            assertEquals(1, tree.size, "Origin scratch session is folded under the workflow task")
            val taskNode = tree.single()
            assertTrue(taskNode.isTask)
            assertTrue(taskNode.scratch, "Workflow task started from scratch session must be marked scratch")

            val rows = HomeProject.rowsForHost(host, state)
            val noProjectRow = rows.firstOrNull { it.project == null }
            assertEquals(listOf("task-scratch"), noProjectRow?.nodes?.map { it.parentId })
            assertEquals(
                listOf(null, regularProject.path),
                rows.map { it.project?.path },
                "Scratch workflow task must not create a synthetic fallback project row",
            )

            val groups = buildHomeProjectGroups(state, tree, projectFilter = null)
            assertEquals(
                listOf("task-scratch"),
                groups.firstOrNull { it.scratch }?.nodes?.map { it.parentId },
            )

            val cache = hostHomeDerivedCache(host, state)
            assertEquals(1, cache.runningCount, "Running scratch workflow task must count once")
            assertEquals(0, cache.needsCount)
            assertEquals(1, noProjectRow?.runningCount)
            assertEquals(0, noProjectRow?.waitingCount)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `scratch workflow task falls under No project even when origin is missing and respects registered projects`() {
        val host = testHost()
        try {
            val scratchDir = "/home/demo/.config/Kettu/scratch/scratch-2026-12-25-12ab34"
            val registeredScratchNamed = Project(
                path = "/work/scratch-2026-12-25-99ff00",
                name = "scratch-demo",
            )
            val orphanScratchTask = TaskSummary(
                id = "task-orphan-scratch",
                projectPath = scratchDir,
                title = "Orphan scratch task",
                workflowId = "wf-1",
                workflowName = "Feature flow",
                status = TaskStatus.RUNNING,
                needsYou = true,
                steps = listOf(
                    TaskStepSummary(
                        id = "s1",
                        name = "Review",
                        state = StepState.NEEDS_YOU,
                        rounds = 1,
                        agentId = "claude-code",
                        sessionId = "sess-orphan-step",
                        startedAt = 2_000.0,
                    ),
                ),
                createdAt = 1_900.0,
                updatedAt = 2_500.0,
            )
            val registeredTask = TaskSummary(
                id = "task-registered",
                projectPath = registeredScratchNamed.path,
                title = "Registered project task",
                workflowId = "wf-1",
                workflowName = "Feature flow",
                status = TaskStatus.DONE,
                createdAt = 1_000.0,
                updatedAt = 1_200.0,
            )
            val state = HostUiState(
                id = host.id,
                name = host.knownHost.name,
                linkVisual = HostLinkVisual.Online,
                projects = listOf(registeredScratchNamed),
                tasks = listOf(orphanScratchTask, registeredTask),
                loaded = true,
            )

            val rows = HomeProject.rowsForHost(host, state)
            val noProjectRow = rows.firstOrNull { it.project == null }
            val registeredRow = rows.firstOrNull { it.project?.path == registeredScratchNamed.path }
            assertEquals(listOf("task-orphan-scratch"), noProjectRow?.nodes?.map { it.parentId })
            assertEquals(listOf("task-registered"), registeredRow?.nodes?.map { it.parentId })
            assertEquals(2, rows.size)

            val cache = hostHomeDerivedCache(host, state)
            assertEquals(1, cache.needsCount, "Waiting scratch task must not be double counted")
            assertEquals(0, cache.runningCount)
        } finally {
            host.stop()
        }
    }
}
