package cn.sparkon.tutti.widget

import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.AgentAccount
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.NoProject
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PlanLimitDisplayMode
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.KnownHost
import java.io.File
import java.nio.file.Path
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class WidgetPlanSnapshotSyncTest {

    private class ControlledHostChannel : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 32)
        override val events: Flow<HostEvent> = _events

        private val callCounts = ConcurrentHashMap<String, AtomicInteger>()
        private val handlers = ConcurrentHashMap<String, suspend (Int, JsonObject) -> JsonElement?>()

        override fun hasFeature(feature: String): Boolean = false

        fun handle(method: String, handler: suspend (callIndex: Int, params: JsonObject) -> JsonElement?): ControlledHostChannel {
            handlers[method] = handler
            return this
        }

        suspend fun emitEvent(name: String, payload: JsonObject) {
            _events.emit(HostEvent(name = name, payload = payload))
        }

        override suspend fun request(method: String, params: JsonObject): JsonElement? {
            val index = callCounts.computeIfAbsent(method) { AtomicInteger(0) }.incrementAndGet()
            handlers[method]?.let { return it(index, params) }
            return when (method) {
                "sessions.list" -> KettuJson.encodeToJsonElement(emptyList<SessionSummary>())
                "projects.list" -> KettuJson.encodeToJsonElement(emptyList<Project>())
                "projects.noProject" -> KettuJson.encodeToJsonElement(NoProject())
                "agents.list" -> KettuJson.encodeToJsonElement(emptyList<AgentStatus>())
                "agents.options" -> KettuJson.encodeToJsonElement(emptyList<AgentOptions>())
                "tasks.list" -> KettuJson.encodeToJsonElement(emptyList<TaskSummary>())
                "bots.list" -> KettuJson.encodeToJsonElement(BotList.EMPTY)
                "providers.list" -> KettuJson.encodeToJsonElement(emptyList<HostModelProvider>())
                "agentProviders.listAll" -> buildJsonObject {}
                "sessions.show",
                "sessions.watch",
                "sessions.unwatch",
                -> buildJsonObject {}
                "workflows.suggestions" -> buildJsonArray {}
                else -> JsonNull
            }
        }
    }

    private fun sampleLimit(
        window: String = "7d",
        label: String = "Weekly",
        usedPercent: Double = 64.0,
    ): PlanLimit = PlanLimit(
        window = window,
        label = label,
        usedPercent = usedPercent,
        state = PlanLimit.State.OK,
        observedAt = 1_000.0,
    )

    private fun sampleAccount(
        hostId: String,
        agentId: String = "claude-code",
        name: String = "Claude Code",
        percent: Int = 64,
    ): WidgetPlanAccount = WidgetPlanAccount(
        name = name,
        plan = "Max",
        windowLabel = "Weekly",
        percent = percent,
        hostId = hostId,
        agentId = agentId,
        limits = listOf(sampleLimit(usedPercent = percent.toDouble())),
    )

    private fun sampleAgent(
        id: String = "claude-code",
        name: String = "Claude Code",
        limits: List<PlanLimit> = listOf(sampleLimit()),
        disabled: Boolean? = null,
        hidden: Boolean? = null,
    ): AgentStatus = AgentStatus(
        id = id,
        name = name,
        state = "ready",
        account = if (limits.isNotEmpty()) AgentAccount(kind = "subscription", label = "Claude Max", tier = "Max") else null,
        limits = limits,
        disabled = disabled,
        hidden = hidden,
    )

    private fun agentStatusEvent(status: AgentStatus): JsonObject = buildJsonObject {
        put("type", "agent.status")
        put("status", KettuJson.encodeToJsonElement(status))
    }

    private fun testKnownHost(seed: Byte = 0x42): KnownHost = KnownHost(
        name = "Studio Mac",
        publicKey = ByteArray(32) { seed },
    )

    @Test
    fun `removing all paired hosts clears persisted plan snapshot and triggers widget refresh`(
        @TempDir tempDir: Path,
    ) = runTest {
        val file = File(tempDir.toFile(), "widget_plan_snapshot.json")
        WidgetSnapshotStore.writePlanFile(
            file,
            WidgetPlanSnapshot(
                updatedAt = "2026-12-20T00:00:00Z",
                accounts = listOf(sampleAccount(hostId = "host-a")),
                displayMode = PlanLimitDisplayMode.USED.rawValue,
            ),
        )

        var refreshCount = 0
        val saved = WidgetSnapshotStore.reconcileAndSavePlanToFile(
            file = file,
            visibleHostsInitialized = true,
            hosts = emptyList(),
            displayMode = PlanLimitDisplayMode.LEFT.rawValue,
            onRefreshWidgets = { refreshCount += 1 },
        )

        assertNotNull(saved)
        assertEquals(emptyList<WidgetPlanAccount>(), saved?.accounts)
        assertEquals(PlanLimitDisplayMode.LEFT.rawValue, saved?.displayMode)
        assertEquals(1, refreshCount)

        val persisted = WidgetSnapshotStore.readPlanFile(file)
        assertTrue(persisted.accounts.isEmpty())
        assertEquals(PlanLimitDisplayMode.LEFT.rawValue, persisted.displayMode)
    }

    @Test
    fun `cold start before visible hosts initialize skips save and keeps cached plan snapshot`(
        @TempDir tempDir: Path,
    ) = runTest {
        val file = File(tempDir.toFile(), "widget_plan_snapshot.json")
        val initial = WidgetPlanSnapshot(
            updatedAt = "2026-12-20T00:00:00Z",
            accounts = listOf(sampleAccount(hostId = "host-a")),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
        )
        WidgetSnapshotStore.writePlanFile(file, initial)

        var refreshCount = 0
        val saved = WidgetSnapshotStore.reconcileAndSavePlanToFile(
            file = file,
            visibleHostsInitialized = false,
            hosts = emptyList(),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            onRefreshWidgets = { refreshCount += 1 },
        )

        assertNull(saved)
        assertEquals(0, refreshCount)
        assertEquals(initial, WidgetSnapshotStore.readPlanFile(file))
    }

    @Test
    fun `transient offline or loading host preserves cached accounts while propagating display mode`(
        @TempDir tempDir: Path,
    ) = runTest {
        val file = File(tempDir.toFile(), "widget_plan_snapshot.json")
        val cachedAccount = sampleAccount(hostId = "host-a", percent = 72)
        WidgetSnapshotStore.writePlanFile(
            file,
            WidgetPlanSnapshot(
                updatedAt = "2026-12-20T00:00:00Z",
                accounts = listOf(cachedAccount),
                displayMode = PlanLimitDisplayMode.USED.rawValue,
            ),
        )

        var refreshCount = 0
        val saved = WidgetSnapshotStore.reconcileAndSavePlanToFile(
            file = file,
            visibleHostsInitialized = true,
            hosts = listOf(
                WidgetPlanHostInput(
                    hostId = "host-a",
                    accounts = emptyList(),
                    authoritative = false,
                ),
            ),
            displayMode = PlanLimitDisplayMode.LEFT.rawValue,
            onRefreshWidgets = { refreshCount += 1 },
        )

        assertNotNull(saved)
        assertEquals(1, refreshCount)
        val persisted = WidgetSnapshotStore.readPlanFile(file)
        assertEquals(listOf(cachedAccount), persisted.accounts)
        assertEquals("2026-12-20T00:00:00Z", persisted.updatedAt)
        assertEquals(PlanLimitDisplayMode.LEFT.rawValue, persisted.displayMode)
    }

    @Test
    fun `removing a host immediately drops its stale accounts even when another paired host is offline`(
        @TempDir tempDir: Path,
    ) = runTest {
        val file = File(tempDir.toFile(), "widget_plan_snapshot.json")
        val hostAAccount = sampleAccount(hostId = "host-a", agentId = "claude-code", name = "Claude Code")
        val hostBAccount = sampleAccount(hostId = "host-b", agentId = "codex", name = "Codex", percent = 41)

        // Case 1: Host B had its own cached account -> host A is scrubbed, host B's cache survives while offline.
        WidgetSnapshotStore.writePlanFile(
            file,
            WidgetPlanSnapshot(accounts = listOf(hostAAccount, hostBAccount)),
        )
        WidgetSnapshotStore.reconcileAndSavePlanToFile(
            file = file,
            visibleHostsInitialized = true,
            hosts = listOf(
                WidgetPlanHostInput(hostId = "host-b", accounts = emptyList(), authoritative = false),
            ),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
        )
        assertEquals(listOf(hostBAccount), WidgetSnapshotStore.readPlanFile(file).accounts)

        // Case 2: Only removed host A had cached accounts and remaining host B is offline with no cache -> cleared.
        WidgetSnapshotStore.writePlanFile(
            file,
            WidgetPlanSnapshot(accounts = listOf(hostAAccount)),
        )
        var refreshCount = 0
        WidgetSnapshotStore.reconcileAndSavePlanToFile(
            file = file,
            visibleHostsInitialized = true,
            hosts = listOf(
                WidgetPlanHostInput(hostId = "host-b", accounts = emptyList(), authoritative = false),
            ),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            onRefreshWidgets = { refreshCount += 1 },
        )
        assertEquals(emptyList<WidgetPlanAccount>(), WidgetSnapshotStore.readPlanFile(file).accounts)
        assertEquals(1, refreshCount)
    }

    @Test
    fun `legacy snapshot entries without hostId survive offline loading and clear when hosts sync empty or are removed`() {
        val legacyAccount = sampleAccount(hostId = "", name = "Legacy Claude", percent = 55)
        val legacySnapshot = WidgetPlanSnapshot(accounts = listOf(legacyAccount))

        // Preserved while a paired host is still loading/offline.
        val whileOffline = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = true,
            hosts = listOf(WidgetPlanHostInput("host-a", emptyList(), authoritative = false)),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            existing = legacySnapshot,
        ) as WidgetPlanSyncDecision.Save
        assertEquals(listOf(legacyAccount), whileOffline.snapshot.accounts)

        // Cleared once all paired hosts authoritatively report empty limits.
        val afterSyncEmpty = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = true,
            hosts = listOf(WidgetPlanHostInput("host-a", emptyList(), authoritative = true)),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            existing = legacySnapshot,
        ) as WidgetPlanSyncDecision.Save
        assertTrue(afterSyncEmpty.snapshot.accounts.isEmpty())

        // Cleared when all paired hosts are removed.
        val afterRemoveAll = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = true,
            hosts = emptyList(),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            existing = legacySnapshot,
        ) as WidgetPlanSyncDecision.Save
        assertTrue(afterRemoveAll.snapshot.accounts.isEmpty())

        // Replaced (not duplicated) once a host reports fresh accounts.
        val freshAccount = sampleAccount(hostId = "host-a", name = "Claude Code", percent = 30)
        val afterFresh = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = true,
            hosts = listOf(WidgetPlanHostInput("host-a", listOf(freshAccount), authoritative = true)),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            existing = legacySnapshot,
        ) as WidgetPlanSyncDecision.Save
        assertEquals(listOf(freshAccount), afterFresh.snapshot.accounts)
    }

    @Test
    fun `HostModel guards transient agents list failure and clears widget snapshot on logout disable or device forget`(
        @TempDir tempDir: Path,
    ) = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val file = File(tempDir.toFile(), "widget_plan_snapshot.json")
        val knownHost = testKnownHost()

        // Seed an existing cached widget plan snapshot for this host before startup.
        val preExisting = sampleAccount(hostId = knownHost.id, percent = 80)
        WidgetSnapshotStore.writePlanFile(file, WidgetPlanSnapshot(accounts = listOf(preExisting)))

        val channel = ControlledHostChannel()
            .handle("agents.list") { call, _ ->
                when (call) {
                    1 -> throw RuntimeException("transient agents.list failure")
                    else -> KettuJson.encodeToJsonElement(listOf(sampleAgent(limits = listOf(sampleLimit(usedPercent = 52.0)))))
                }
            }

        val host = HostModel(
            knownHost = knownHost,
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()

            // Round 1: sessions/projects succeeded so hasLiveListsSnapshot is true,
            // but agents.list failed -> must NOT be authoritative and must preserve cached snapshot.
            assertTrue(host.hasLiveListsSnapshot)
            assertFalse(host.hasAuthoritativeAgents)
            assertFalse(host.isDeviceForgotten)

            suspend fun syncHostPlan(onRefresh: () -> Unit = {}): WidgetPlanSnapshot? =
                WidgetSnapshotStore.reconcileAndSavePlanToFile(
                    file = file,
                    visibleHostsInitialized = true,
                    hosts = listOf(
                        buildWidgetPlanHostInput(
                            hostId = host.id,
                            agents = host.state.value.agents,
                            authoritative = host.hasAuthoritativeAgents || host.isDeviceForgotten,
                            nowMs = 2_000L,
                            formatResetCountdown = { "" },
                        ),
                    ),
                    displayMode = PlanLimitDisplayMode.USED.rawValue,
                    onRefreshWidgets = onRefresh,
                )

            // Preserved while agents.list has not yet succeeded.
            syncHostPlan()
            assertEquals(listOf(preExisting), WidgetSnapshotStore.readPlanFile(file).accounts)

            // Round 2: agents.list succeeds with live plan limits -> replaces cached snapshot.
            host.refreshAll()
            runCurrent()
            assertTrue(host.hasAuthoritativeAgents)
            syncHostPlan()
            assertEquals(1, WidgetSnapshotStore.readPlanFile(file).accounts.size)
            assertEquals(52, WidgetSnapshotStore.readPlanFile(file).accounts.single().percent)

            // User signs out of the quota-bearing account -> agent.status clears limits -> widget snapshot clears.
            channel.emitEvent(
                "agent.status",
                agentStatusEvent(sampleAgent(limits = emptyList())),
            )
            runCurrent()
            assertTrue(host.hasAuthoritativeAgents)
            var logoutRefreshCount = 0
            syncHostPlan { logoutRefreshCount += 1 }
            assertTrue(WidgetSnapshotStore.readPlanFile(file).accounts.isEmpty())
            assertEquals(1, logoutRefreshCount)

            // Restore limits, then disable the agent -> hidden from visible agents -> widget snapshot clears.
            channel.emitEvent(
                "agent.status",
                agentStatusEvent(sampleAgent(limits = listOf(sampleLimit(usedPercent = 65.0)))),
            )
            runCurrent()
            syncHostPlan()
            assertEquals(1, WidgetSnapshotStore.readPlanFile(file).accounts.size)

            channel.emitEvent(
                "agent.status",
                agentStatusEvent(sampleAgent(limits = listOf(sampleLimit(usedPercent = 65.0)), disabled = true)),
            )
            runCurrent()
            syncHostPlan()
            assertTrue(WidgetSnapshotStore.readPlanFile(file).accounts.isEmpty())

            // Restore limits, then computer removes/forgets this device -> local caches cleared -> widget snapshot clears.
            channel.emitEvent(
                "agent.status",
                agentStatusEvent(sampleAgent(limits = listOf(sampleLimit(usedPercent = 77.0)), disabled = false)),
            )
            runCurrent()
            syncHostPlan()
            assertEquals(1, WidgetSnapshotStore.readPlanFile(file).accounts.size)

            host.handleChannelMessage(ChannelMessage.Closing(ClosingReason.REMOVED))
            runCurrent()
            assertFalse(host.hasAuthoritativeAgents)
            assertTrue(host.isDeviceForgotten)
            assertTrue(host.state.value.agents.isEmpty())
            syncHostPlan()
            assertTrue(WidgetSnapshotStore.readPlanFile(file).accounts.isEmpty())
        } finally {
            host.stop()
        }
    }

    @Test
    fun `reconciliation mixes authoritative and offline hosts and caps persisted accounts at four`() {
        val existing = WidgetPlanSnapshot(
            accounts = listOf(
                sampleAccount(hostId = "host-a", agentId = "stale-a", name = "Stale A"),
                sampleAccount(hostId = "host-b", agentId = "cached-b1", name = "Cached B1"),
                sampleAccount(hostId = "host-b", agentId = "cached-b2", name = "Cached B2"),
            ),
        )
        val freshA1 = sampleAccount(hostId = "host-a", agentId = "fresh-a1", name = "Fresh A1")
        val freshA2 = sampleAccount(hostId = "host-a", agentId = "fresh-a2", name = "Fresh A2")
        val freshC1 = sampleAccount(hostId = "host-c", agentId = "fresh-c1", name = "Fresh C1")

        val decision = resolveWidgetPlanSnapshot(
            visibleHostsInitialized = true,
            hosts = listOf(
                WidgetPlanHostInput("host-a", listOf(freshA1, freshA2), authoritative = true),
                WidgetPlanHostInput("host-b", emptyList(), authoritative = false),
                WidgetPlanHostInput("host-c", listOf(freshC1), authoritative = true),
            ),
            displayMode = PlanLimitDisplayMode.USED.rawValue,
            existing = existing,
        ) as WidgetPlanSyncDecision.Save

        assertEquals(
            listOf("fresh-a1", "fresh-a2", "cached-b1", "cached-b2"),
            decision.snapshot.accounts.map { it.agentId },
        )
    }
}
