package cn.sparkon.tutti.ui.home

import kotlinx.coroutines.Dispatchers
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.KnownHost

class HomeTreeUnreadTest {

    private fun testHost(keyByte: Byte = 1): HostModel = HostModel(
        knownHost = KnownHost(
            name = "Test Host",
            publicKey = ByteArray(32) { keyByte },
        ),
        channel = FixtureChannel(),
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    )

    private fun hostState(
        host: HostModel,
        sessions: List<SessionSummary> = emptyList(),
        tasks: List<TaskSummary> = emptyList(),
    ): HostUiState = HostUiState(
        id = host.id,
        name = host.knownHost.name,
        linkVisual = HostLinkVisual.Online,
        sessions = sessions,
        tasks = tasks,
        loaded = true,
    )

    private fun session(
        id: String,
        parentId: String? = null,
        status: SessionStatus = SessionStatus.READY,
        attention: SessionAttention = SessionAttention.NONE,
        permissionCount: Int = 0,
        origin: SessionOrigin = SessionOrigin.USER,
        lastTurnReason: LastTurn.Reason? = null,
        createdAt: Double = 1_000.0,
        updatedAt: Double = 2_000.0,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "codex",
        projectPath = "/work/app",
        title = "Session $id",
        status = status,
        attention = attention,
        permissionCount = permissionCount,
        parentId = parentId,
        origin = origin,
        lastTurn = lastTurnReason?.let { LastTurn(reason = it, endedAt = updatedAt) },
        createdAt = createdAt,
        updatedAt = updatedAt,
    )

    @Test
    fun `running parent with finished unread child suppresses parent dot and shows dot on unread child`() {
        val host = testHost(1)
        try {
            val parent = session(
                id = "parent",
                status = SessionStatus.RUNNING,
                attention = SessionAttention.NONE,
            )
            val unreadChild = session(
                id = "child-unread",
                parentId = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
                createdAt = 1_100.0,
            )
            val runningChild = session(
                id = "child-running",
                parentId = "parent",
                status = SessionStatus.RUNNING,
                attention = SessionAttention.NONE,
                createdAt = 1_200.0,
            )
            val state = hostState(host, sessions = listOf(parent, unreadChild, runningChild))
            val node = buildHostHomeTree(host, state).single()

            assertFalse(node.ownUnread)
            assertTrue(node.hasUnreadChild)
            assertTrue(node.isUnread)
            assertTrue(node.running)

            // Expanded parent only checks own unread, and running takes priority in both states.
            assertFalse(node.isUnreadForRow(expanded = true))
            assertTrue(node.isUnreadForRow(expanded = false))
            assertFalse(node.showsUnreadIndicator(expanded = true))
            assertFalse(node.showsUnreadIndicator(expanded = false))

            val childById = node.children.associateBy { it.id }
            assertEquals(2, childById.size)
            val finishedChildRow = childById.getValue("child-unread")
            assertTrue(finishedChildRow.isUnread)
            assertTrue(finishedChildRow.showsUnreadDot)

            val runningChildRow = childById.getValue("child-running")
            assertFalse(runningChildRow.isUnread)
            assertFalse(runningChildRow.showsUnreadDot)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `idle read parent with finished unread child aggregates unread only while collapsed`() {
        val host = testHost(2)
        try {
            val parent = session(
                id = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.NONE,
            )
            val unreadChild = session(
                id = "child-unread",
                parentId = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val state = hostState(host, sessions = listOf(parent, unreadChild))
            val node = buildHostHomeTree(host, state).single()

            assertFalse(node.ownUnread)
            assertTrue(node.hasUnreadChild)
            assertTrue(node.isUnread)

            // Collapsed parent rolls up child unread to prompt the user to expand.
            assertTrue(node.isUnreadForRow(expanded = false))
            assertTrue(node.showsUnreadIndicator(expanded = false))

            // Expanded parent reflects only its own read state; the child row carries the dot.
            assertFalse(node.isUnreadForRow(expanded = true))
            assertFalse(node.showsUnreadIndicator(expanded = true))

            val childRow = node.children.single()
            assertTrue(childRow.isUnread)
            assertTrue(childRow.showsUnreadDot)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `idle parent with own unread keeps unread indicator in both collapsed and expanded states`() {
        val host = testHost(3)
        try {
            val parent = session(
                id = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val readChild = session(
                id = "child-read",
                parentId = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.NONE,
            )
            val state = hostState(host, sessions = listOf(parent, readChild))
            val node = buildHostHomeTree(host, state).single()

            assertTrue(node.ownUnread)
            assertFalse(node.hasUnreadChild)
            assertTrue(node.isUnread)

            assertTrue(node.isUnreadForRow(expanded = false))
            assertTrue(node.isUnreadForRow(expanded = true))
            assertTrue(node.showsUnreadIndicator(expanded = false))
            assertTrue(node.showsUnreadIndicator(expanded = true))

            val childRow = node.children.single()
            assertFalse(childRow.isUnread)
            assertFalse(childRow.showsUnreadDot)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `idle own unread parent with finished unread child shows unread indicator on both rows when expanded`() {
        val host = testHost(4)
        try {
            val parent = session(
                id = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val unreadChild = session(
                id = "child-unread",
                parentId = "parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val state = hostState(host, sessions = listOf(parent, unreadChild))
            val node = buildHostHomeTree(host, state).single()

            assertTrue(node.showsUnreadIndicator(expanded = true))
            assertTrue(node.showsUnreadIndicator(expanded = false))
            assertTrue(node.children.single().showsUnreadDot)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `higher priority parent states suppress unread indicator regardless of expansion`() {
        val host = testHost(5)
        try {
            val waitingParent = session(
                id = "waiting-parent",
                status = SessionStatus.AWAITING_PERMISSION,
                attention = SessionAttention.PERMISSION,
                permissionCount = 1,
            )
            val unreadChildUnderWaiting = session(
                id = "child-under-waiting",
                parentId = "waiting-parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val failedParent = session(
                id = "failed-parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
                lastTurnReason = LastTurn.Reason.FAILED,
            )
            val limitParent = session(
                id = "limit-parent",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
                lastTurnReason = LastTurn.Reason.LIMIT,
            )
            val unreadParentWithRunningChild = session(
                id = "unread-parent-running-child",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val runningChild = session(
                id = "running-child",
                parentId = "unread-parent-running-child",
                status = SessionStatus.RUNNING,
                attention = SessionAttention.NONE,
            )

            val state = hostState(
                host,
                sessions = listOf(
                    waitingParent,
                    unreadChildUnderWaiting,
                    failedParent,
                    limitParent,
                    unreadParentWithRunningChild,
                    runningChild,
                ),
            )
            val byParentId = buildHostHomeTree(host, state).associateBy { it.parentId }

            val waitingNode = byParentId.getValue("waiting-parent")
            assertFalse(waitingNode.showsUnreadIndicator(expanded = false))
            assertFalse(waitingNode.showsUnreadIndicator(expanded = true))
            assertTrue(waitingNode.children.single().showsUnreadDot)

            val failedNode = byParentId.getValue("failed-parent")
            assertFalse(failedNode.showsUnreadIndicator(expanded = false))
            assertFalse(failedNode.showsUnreadIndicator(expanded = true))

            val limitNode = byParentId.getValue("limit-parent")
            assertFalse(limitNode.showsUnreadIndicator(expanded = false))
            assertFalse(limitNode.showsUnreadIndicator(expanded = true))

            val runningChildNode = byParentId.getValue("unread-parent-running-child")
            assertTrue(runningChildNode.ownUnread)
            assertTrue(runningChildNode.running)
            assertFalse(runningChildNode.showsUnreadIndicator(expanded = false))
            assertFalse(runningChildNode.showsUnreadIndicator(expanded = true))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `HomeChild enforces waiting and running priority over unread dot`() {
        val waitingChild = HomeChild(
            session = session(
                id = "c-wait",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
                permissionCount = 1,
            ),
        )
        assertTrue(waitingChild.isUnread)
        assertTrue(waitingChild.waits)
        assertFalse(waitingChild.showsUnreadDot)

        val runningSessionChild = HomeChild(
            session = session(
                id = "c-run",
                status = SessionStatus.RUNNING,
                attention = SessionAttention.UNREAD,
            ),
        )
        assertTrue(runningSessionChild.isUnread)
        assertTrue(runningSessionChild.running)
        assertFalse(runningSessionChild.showsUnreadDot)

        val runningSubagentChild = HomeChild(
            session = session(
                id = "c-subrun",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            ),
            subagents = listOf(
                session(
                    id = "sub-1",
                    parentId = "c-subrun",
                    status = SessionStatus.RUNNING,
                    origin = SessionOrigin.SUBAGENT,
                ),
            ),
        )
        assertTrue(runningSubagentChild.isUnread)
        assertTrue(runningSubagentChild.running)
        assertFalse(runningSubagentChild.showsUnreadDot)

        val runningStepChild = HomeChild(
            session = session(
                id = "c-step",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            ),
            step = TaskStepSummary(
                id = "step-1",
                name = "Build",
                state = StepState.RUNNING,
                rounds = 1,
                sessionId = "c-step",
                startedAt = 1_000.0,
            ),
        )
        assertTrue(runningStepChild.isUnread)
        assertTrue(runningStepChild.running)
        assertFalse(runningStepChild.showsUnreadDot)

        val finishedUnreadChild = HomeChild(
            session = session(
                id = "c-done",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            ),
        )
        assertTrue(finishedUnreadChild.isUnread)
        assertTrue(finishedUnreadChild.showsUnreadDot)
    }

    @Test
    fun `workflow task nodes follow collapsed and expanded unread aggregation rules`() {
        val host = testHost(6)
        try {
            val doneStepSession = session(
                id = "step-session-done",
                status = SessionStatus.READY,
                attention = SessionAttention.UNREAD,
            )
            val runningTask = TaskSummary(
                id = "task-running",
                projectPath = "/work/app",
                title = "Running task",
                workflowId = "wf-1",
                workflowName = "Deploy",
                status = TaskStatus.RUNNING,
                running = true,
                unread = false,
                steps = listOf(
                    TaskStepSummary(
                        id = "s1",
                        name = "Prepare",
                        state = StepState.DONE,
                        rounds = 1,
                        sessionId = "step-session-done",
                        startedAt = 1_000.0,
                    ),
                ),
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val finishedReadTask = TaskSummary(
                id = "task-read",
                projectPath = "/work/app",
                title = "Finished read task",
                workflowId = "wf-1",
                workflowName = "Deploy",
                status = TaskStatus.DONE,
                running = false,
                unread = false,
                steps = listOf(
                    TaskStepSummary(
                        id = "s1",
                        name = "Prepare",
                        state = StepState.DONE,
                        rounds = 1,
                        sessionId = "step-session-done",
                        startedAt = 1_000.0,
                    ),
                ),
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )
            val finishedUnreadTask = TaskSummary(
                id = "task-unread",
                projectPath = "/work/app",
                title = "Finished unread task",
                workflowId = "wf-1",
                workflowName = "Deploy",
                status = TaskStatus.DONE,
                running = false,
                unread = true,
                createdAt = 1_000.0,
                updatedAt = 2_000.0,
            )

            val state = hostState(
                host,
                sessions = listOf(doneStepSession),
                tasks = listOf(runningTask, finishedReadTask, finishedUnreadTask),
            )
            val byTaskId = buildHostHomeTree(host, state)
                .filter { it.isTask }
                .associateBy { it.parentId }

            val runningNode = byTaskId.getValue("task-running")
            assertFalse(runningNode.showsUnreadIndicator(expanded = false))
            assertFalse(runningNode.showsUnreadIndicator(expanded = true))
            assertTrue(runningNode.children.single().showsUnreadDot)

            val readTaskNode = byTaskId.getValue("task-read")
            assertTrue(readTaskNode.showsUnreadIndicator(expanded = false))
            assertFalse(readTaskNode.showsUnreadIndicator(expanded = true))
            assertTrue(readTaskNode.children.single().showsUnreadDot)

            val unreadTaskNode = byTaskId.getValue("task-unread")
            assertTrue(unreadTaskNode.showsUnreadIndicator(expanded = false))
            assertTrue(unreadTaskNode.showsUnreadIndicator(expanded = true))
        } finally {
            host.stop()
        }
    }
}
