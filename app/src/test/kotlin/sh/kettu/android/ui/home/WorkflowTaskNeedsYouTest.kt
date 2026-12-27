package cn.sparkon.tutti.ui.home

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskStepSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.KnownHost

class WorkflowTaskNeedsYouTest {

    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.Unconfined)
    private val hosts = mutableListOf<HostModel>()

    @AfterEach
    fun tearDown() {
        scope.cancel()
        hosts.forEach { it.stop() }
    }

    private fun testHost(): HostModel = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 11 }),
        channel = FixtureChannel(),
        deviceCache = null,
        dispatcher = Dispatchers.Unconfined,
    ).also { hosts += it }

    private fun stepSession(
        id: String,
        waiting: Boolean,
        parentId: String? = null,
        origin: SessionOrigin = SessionOrigin.TASK,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/app",
        title = "Step $id",
        status = if (waiting) SessionStatus.AWAITING_PERMISSION else SessionStatus.READY,
        permissionCount = if (waiting) 1 else 0,
        attention = if (waiting) SessionAttention.PERMISSION else SessionAttention.NONE,
        origin = origin,
        parentId = parentId,
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )

    private fun step(
        id: String,
        state: StepState = StepState.NEEDS_YOU,
        sessionId: String? = "s-$id",
        question: String? = null,
    ): TaskStepSummary = TaskStepSummary(
        id = id,
        name = id.replaceFirstChar { it.uppercase() },
        state = state,
        question = question,
        rounds = 1,
        agentId = "claude-code",
        sessionId = sessionId,
        startedAt = 1_000.0,
    )

    private fun task(
        id: String = "task-1",
        needKinds: List<String>? = listOf("asking"),
        needsYou: Boolean = true,
        steps: List<TaskStepSummary> = listOf(step("build")),
    ): TaskSummary = TaskSummary(
        id = id,
        projectPath = "/work/app",
        title = "Ship feature",
        workflowId = "wf-1",
        workflowName = "Feature flow",
        status = TaskStatus.RUNNING,
        steps = steps,
        at = steps.size,
        needsYou = needsYou,
        needKinds = needKinds,
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )

    private fun hostState(
        host: HostModel,
        task: TaskSummary,
        sessions: List<SessionSummary> = emptyList(),
    ): HostUiState = HostUiState(
        id = host.id,
        name = host.knownHost.name,
        linkVisual = HostLinkVisual.Online,
        sessions = sessions,
        tasks = listOf(task),
        loaded = true,
    )

    private fun aggregateHome(host: HostModel, state: HostUiState): List<HomeNeedsYouItem> =
        HomeNeedsYouAggregator.aggregate(
            hosts = listOf(
                HomeNeedsYouHostData(
                    hostId = host.id,
                    hostName = state.name,
                    sessions = state.sessions,
                    tasks = state.tasks,
                ),
            ),
        )

    @Test
    fun `asking-only task with waiting step session lists and counts once across tree, request store, and home`() {
        val host = testHost()
        val sBuild = stepSession("s-build", waiting = true)
        val t = task(needKinds = listOf("asking"), steps = listOf(step("build", sessionId = "s-build")))
        val state = hostState(host, t, sessions = listOf(sBuild))
        val derived = hostHomeDerivedCache(host, state)
        val node = derived.tree.single()

        assertFalse(node.ownWaits)
        assertTrue(node.needsYou)
        assertEquals(1, node.requestsCount)
        assertEquals(1, derived.needsCount)

        val store = RequestStore(scope)
        val states = mapOf(host.id to state)
        val items = store.collectItems(listOf(host), states, emptyMap(), RequestStore.Snapshot())
        assertEquals(1, items.size)
        assertTrue(items.single().kind is NeedItem.Kind.Session)
        assertEquals("s-build", items.single().sessionId)
        assertTrue(store.collectTaskTargets(listOf(host), states).isEmpty())

        val homeItems = aggregateHome(host, state)
        assertEquals(1, homeItems.size)
        assertTrue(homeItems.single().kind is HomeNeedsYouItem.Kind.Session)
    }

    @Test
    fun `asking-only task with waiting subagent under step session lists and counts once`() {
        val host = testHost()
        val sBuild = stepSession("s-build", waiting = false)
        val sSub = stepSession("s-sub", waiting = true, parentId = "s-build", origin = SessionOrigin.SUBAGENT)
        val t = task(needKinds = listOf("asking"), steps = listOf(step("build", sessionId = "s-build")))
        val state = hostState(host, t, sessions = listOf(sBuild, sSub))
        val derived = hostHomeDerivedCache(host, state)
        val node = derived.tree.single()

        assertFalse(node.ownWaits)
        assertTrue(node.needsYou)
        assertEquals(1, node.requestsCount)
        assertEquals(1, derived.needsCount)

        val store = RequestStore(scope)
        val states = mapOf(host.id to state)
        val items = store.collectItems(listOf(host), states, emptyMap(), RequestStore.Snapshot())
        assertEquals(1, items.size)
        assertEquals("s-sub", items.single().sessionId)
        assertTrue(store.collectTaskTargets(listOf(host), states).isEmpty())

        val homeItems = aggregateHome(host, state)
        assertEquals(1, homeItems.size)
        assertTrue(homeItems.single().kind is HomeNeedsYouItem.Kind.Session)
    }

    @Test
    fun `asking-only task keeps task row when step session is not loaded on phone`() {
        val host = testHost()
        val t = task(needKinds = listOf("asking"), steps = listOf(step("build", sessionId = "s-build")))
        val state = hostState(host, t, sessions = emptyList())
        val derived = hostHomeDerivedCache(host, state)
        val node = derived.tree.single()

        assertTrue(node.ownWaits)
        assertTrue(node.needsYou)
        assertEquals(1, node.requestsCount)
        assertEquals(1, derived.needsCount)

        val store = RequestStore(scope)
        val states = mapOf(host.id to state)
        val items = store.collectItems(listOf(host), states, emptyMap(), RequestStore.Snapshot())
        assertEquals(1, items.size)
        assertTrue(items.single().kind is NeedItem.Kind.Task)
        assertEquals(1, store.collectTaskTargets(listOf(host), states).size)

        val homeItems = aggregateHome(host, state)
        assertEquals(1, homeItems.size)
        assertTrue(homeItems.single().kind is HomeNeedsYouItem.Kind.Task)
    }

    @Test
    fun `asking-only task with loaded idle step session omits stale task row`() {
        val host = testHost()
        val sBuild = stepSession("s-build", waiting = false)
        val t = task(needKinds = listOf("asking"), steps = listOf(step("build", sessionId = "s-build")))
        val state = hostState(host, t, sessions = listOf(sBuild))
        val derived = hostHomeDerivedCache(host, state)
        val node = derived.tree.single()

        assertFalse(node.ownWaits)
        assertEquals(0, node.requestsCount)
        assertEquals(0, derived.needsCount)

        val store = RequestStore(scope)
        val states = mapOf(host.id to state)
        assertTrue(store.collectItems(listOf(host), states, emptyMap(), RequestStore.Snapshot()).isEmpty())
        assertTrue(store.collectTaskTargets(listOf(host), states).isEmpty())
        assertTrue(aggregateHome(host, state).isEmpty())
    }

    @Test
    fun `asking combined with review or question keeps task row alongside waiting step session`() {
        val host = testHost()
        val sDesign = stepSession("s-design", waiting = false)
        val sBuild = stepSession("s-build", waiting = true)
        val t = task(
            needKinds = listOf("asking", "review"),
            steps = listOf(
                step("design", sessionId = "s-design"),
                step("build", sessionId = "s-build"),
            ),
        )
        val state = hostState(host, t, sessions = listOf(sDesign, sBuild))
        val derived = hostHomeDerivedCache(host, state)
        val node = derived.tree.single()

        assertTrue(node.ownWaits)
        assertEquals(2, node.requestsCount)
        assertEquals(2, derived.needsCount)

        val store = RequestStore(scope)
        val states = mapOf(host.id to state)
        val items = store.collectItems(listOf(host), states, emptyMap(), RequestStore.Snapshot())
        assertEquals(2, items.size)
        assertTrue(items.any { it.kind is NeedItem.Kind.Task })
        assertTrue(items.any { it.kind is NeedItem.Kind.Session && it.sessionId == "s-build" })
        assertEquals(1, store.collectTaskTargets(listOf(host), states).size)

        val homeItems = aggregateHome(host, state)
        assertEquals(2, homeItems.size)
        assertTrue(homeItems.any { it.kind is HomeNeedsYouItem.Kind.Task })
        assertTrue(homeItems.any { it.kind is HomeNeedsYouItem.Kind.Session })
    }

    @Test
    fun `question, review, person, blocked, stuck, and unknown needKinds keep task row`() {
        for (kind in listOf("question", "review", "person", "blocked", "stuck", "future_kind")) {
            val host = testHost()
            val sBuild = stepSession("s-build", waiting = false)
            val t = task(needKinds = listOf(kind), steps = listOf(step("build", sessionId = "s-build")))
            val state = hostState(host, t, sessions = listOf(sBuild))
            val derived = hostHomeDerivedCache(host, state)
            val node = derived.tree.single()

            assertTrue(node.ownWaits, "kind=$kind should keep task ownWaits")
            assertEquals(1, node.requestsCount, "kind=$kind should count 1")
            assertEquals(1, aggregateHome(host, state).size, "kind=$kind should keep Home row")
        }
    }

    @Test
    fun `legacy host without needKinds omits task when step session waits and keeps task otherwise`() {
        val host = testHost()
        val waitingSession = stepSession("s-build", waiting = true)
        val legacyTask = task(needKinds = null, steps = listOf(step("build", sessionId = "s-build")))

        val waitingState = hostState(host, legacyTask, sessions = listOf(waitingSession))
        val waitingDerived = hostHomeDerivedCache(host, waitingState)
        assertFalse(waitingDerived.tree.single().ownWaits)
        assertEquals(1, waitingDerived.needsCount)
        assertEquals(1, RequestStore(scope).collectItems(listOf(host), mapOf(host.id to waitingState), emptyMap(), RequestStore.Snapshot()).size)
        assertEquals(1, aggregateHome(host, waitingState).size)

        val unloadedState = hostState(host, legacyTask, sessions = emptyList())
        val unloadedDerived = hostHomeDerivedCache(host, unloadedState)
        assertTrue(unloadedDerived.tree.single().ownWaits)
        assertEquals(1, unloadedDerived.needsCount)
        assertEquals(1, RequestStore(scope).collectItems(listOf(host), mapOf(host.id to unloadedState), emptyMap(), RequestStore.Snapshot()).size)
        assertEquals(1, aggregateHome(host, unloadedState).size)
    }
}
