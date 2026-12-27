package cn.sparkon.tutti.ui.routines

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineTrigger
import sh.kettu.kit.model.Schedule
import sh.kettu.kit.remote.KnownHost

@OptIn(ExperimentalCoroutinesApi::class)
class RoutineDetailAutoSaveTest {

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

    private data class RecordedUpdate(
        val routineId: String,
        val changes: JsonObject,
    )

    private class FakeRoutineChannel(
        initialRoutine: Routine,
        private val onUpdate: suspend (index: Int, routineId: String, changes: JsonObject, current: Routine) -> Routine,
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 16)
        override val events: Flow<HostEvent> = _events

        var persisted: Routine = initialRoutine
            private set
        val recordedUpdates = mutableListOf<RecordedUpdate>()

        override suspend fun request(method: String, params: JsonObject): JsonElement {
            check(method == "routines.update") { "Unexpected RPC method: $method" }
            val routineId = params["routineId"]?.jsonPrimitive?.content.orEmpty()
            val changes = params["changes"]?.jsonObject ?: JsonObject(emptyMap())
            recordedUpdates += RecordedUpdate(routineId, changes)
            val next = onUpdate(recordedUpdates.size, routineId, changes, persisted)
            persisted = next
            return KettuJson.encodeToJsonElement(next)
        }
    }

    private fun sampleRoutine(
        id: String = "rt-1",
        name: String = "Morning triage",
        prompt: String = "Check open issues",
        enabled: Boolean = true,
    ): Routine = Routine(
        id = id,
        name = name,
        prompt = prompt,
        agentId = "claude-code",
        trigger = RoutineTrigger(schedule = Schedule.STANDARD),
        enabled = enabled,
    )

    private fun applyJsonChanges(base: Routine, changes: JsonObject): Routine = base.copy(
        name = changes["name"]?.jsonPrimitive?.content ?: base.name,
        prompt = changes["prompt"]?.jsonPrimitive?.content ?: base.prompt,
        enabled = changes["enabled"]?.jsonPrimitive?.content?.toBooleanStrictOrNull() ?: base.enabled,
    )

    private fun testHost(
        channel: HostChannel,
        dispatcher: kotlinx.coroutines.CoroutineDispatcher,
        toasts: MutableList<String> = mutableListOf(),
    ): HostModel = HostModel(
        knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 0x11 }),
        channel = channel,
        deviceCache = null,
        dispatcher = dispatcher,
        onToast = { toasts += it },
    )

    @Test
    fun `exit within 700ms flushes name and prompt on HostModel scope after page scope cancels`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val rpcGate = CompletableDeferred<Unit>()
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, changes, current ->
            rpcGate.await()
            applyJsonChanges(current, changes)
        }
        val toasts = mutableListOf<String>()
        val host = testHost(channel, dispatcher, toasts)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)

            coordinator.onNameChanged("  Evening sweep  ")
            coordinator.onPromptChanged("  Summarize PRs and failures  ")
            // Leave before the 700ms debounce expires.
            advanceTimeBy(250L)
            runCurrent()
            assertTrue(channel.recordedUpdates.isEmpty())

            assertTrue(coordinator.flushOnDispose())
            pageScope.cancel()
            runCurrent()

            // RPC is dispatched on HostModel's persistent scope even though pageScope is cancelled.
            assertEquals(1, channel.recordedUpdates.size)
            assertEquals("rt-1", channel.recordedUpdates[0].routineId)
            assertEquals("Evening sweep", channel.recordedUpdates[0].changes["name"]?.jsonPrimitive?.content)
            assertEquals("Summarize PRs and failures", channel.recordedUpdates[0].changes["prompt"]?.jsonPrimitive?.content)
            assertEquals(0, coordinator.activeObserverCount())
            assertEquals(1, host.activeRoutineUpdateCount())

            rpcGate.complete(Unit)
            advanceUntilIdle()

            assertEquals("Evening sweep", channel.persisted.name)
            assertEquals("Summarize PRs and failures", channel.persisted.prompt)
            assertEquals(0, host.activeRoutineUpdateCount())
            assertTrue(toasts.isEmpty())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `flushOnDispose still persists edits when page scope was already cancelled first`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, changes, current ->
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            coordinator.onNameChanged("Renamed before dispose")
            coordinator.onPromptChanged("Updated prompt before dispose")

            // Cancel page scope BEFORE onDispose runs (independent of Compose disposal order).
            pageScope.cancel()
            assertTrue(coordinator.flushOnDispose())
            advanceUntilIdle()

            assertEquals(1, channel.recordedUpdates.size)
            assertEquals("Renamed before dispose", channel.persisted.name)
            assertEquals("Updated prompt before dispose", channel.persisted.prompt)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            host.stop()
        }
    }

    @Test
    fun `in-flight debounced save survives exit without duplicate RPC or UI state leak`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val rpcGate = CompletableDeferred<Unit>()
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, changes, current ->
            rpcGate.await()
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            coordinator.onNameChanged("Debounced Name")
            coordinator.onPromptChanged("Debounced Prompt")

            // Trigger the 700ms debounce so the RPC is already in flight.
            advanceTimeBy(700L)
            runCurrent()
            assertEquals(1, channel.recordedUpdates.size)
            assertTrue(coordinator.state.value.saving)
            assertEquals(1, coordinator.activeObserverCount())

            // Leave while the debounced RPC has not returned yet.
            assertFalse(coordinator.flushOnDispose())
            pageScope.cancel()
            runCurrent()

            // UI observer detached immediately; no duplicate RPC issued.
            assertEquals(0, coordinator.activeObserverCount())
            assertEquals(1, channel.recordedUpdates.size)

            val stateBeforeSettle = coordinator.state.value
            rpcGate.complete(Unit)
            advanceUntilIdle()

            // Original RPC succeeded on HostModel scope, disposed coordinator state untouched, tail evicted.
            assertEquals(1, channel.recordedUpdates.size)
            assertEquals("Debounced Name", channel.persisted.name)
            assertEquals("Debounced Prompt", channel.persisted.prompt)
            assertEquals(stateBeforeSettle, coordinator.state.value)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `newer edit typed during in-flight debounce flushes on exit in strict submission order`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val gate1 = CompletableDeferred<Unit>()
        val gate2 = CompletableDeferred<Unit>()
        val startedOrder = mutableListOf<Int>()
        val channel = FakeRoutineChannel(sampleRoutine()) { idx, _, changes, current ->
            startedOrder += idx
            when (idx) {
                1 -> gate1.await()
                2 -> gate2.await()
            }
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            coordinator.onNameChanged("Draft V1")

            advanceTimeBy(700L)
            runCurrent()
            assertEquals(listOf(1), startedOrder)

            // Type V2 while V1 is still in flight, then immediately leave.
            coordinator.onNameChanged("Draft V2")
            assertTrue(coordinator.flushOnDispose())
            pageScope.cancel()
            runCurrent()

            // Second save must wait for the first save to finish so V1 can never overwrite V2.
            assertEquals(listOf(1), startedOrder)

            gate1.complete(Unit)
            runCurrent()
            assertEquals(listOf(1, 2), startedOrder)
            assertEquals("Draft V2", channel.recordedUpdates[1].changes["name"]?.jsonPrimitive?.content)

            gate2.complete(Unit)
            advanceUntilIdle()

            assertEquals(2, channel.recordedUpdates.size)
            assertEquals("Draft V1", channel.recordedUpdates[0].changes["name"]?.jsonPrimitive?.content)
            assertEquals("Draft V2", channel.recordedUpdates[1].changes["name"]?.jsonPrimitive?.content)
            assertEquals("Draft V2", channel.persisted.name)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `reverting name back to original while debounced save is in flight still flushes revert on exit`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val gate1 = CompletableDeferred<Unit>()
        val channel = FakeRoutineChannel(sampleRoutine(name = "Original")) { idx, _, changes, current ->
            if (idx == 1) gate1.await()
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(name = "Original"), forceSyncForm = true)
            coordinator.onNameChanged("Temporary")

            advanceTimeBy(700L)
            runCurrent()
            assertEquals(1, channel.recordedUpdates.size)

            // Revert back to "Original" before RPC #1 finishes, then exit.
            coordinator.onNameChanged("Original")
            assertTrue(coordinator.flushOnDispose())
            pageScope.cancel()
            gate1.complete(Unit)
            advanceUntilIdle()

            assertEquals(2, channel.recordedUpdates.size)
            assertEquals("Temporary", channel.recordedUpdates[0].changes["name"]?.jsonPrimitive?.content)
            assertEquals("Original", channel.recordedUpdates[1].changes["name"]?.jsonPrimitive?.content)
            assertEquals("Original", channel.persisted.name)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `failed exit save surfaces global toast with error message or localized fallback`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val failGate = CompletableDeferred<Unit>()
        var failCount = 0
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, _, _ ->
            failGate.await()
            failCount += 1
            if (failCount == 1) {
                throw HostRpcException("save_failed", "Routine storage unavailable")
            } else {
                throw IllegalStateException("")
            }
        }
        val toasts = mutableListOf<String>()
        val host = testHost(channel, dispatcher, toasts)
        val pageScope1 = CoroutineScope(SupervisorJob() + dispatcher)
        val pageScope2 = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val first = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope1,
            )
            first.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            first.onNameChanged("Unsaved Name")
            assertTrue(first.flushOnDispose())
            pageScope1.cancel()

            KettuStrings.currentLocale = "zh-CN"
            val second = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-2",
                uiScope = pageScope2,
            )
            second.onRoutineSnapshot(sampleRoutine(id = "rt-2"), forceSyncForm = true)
            second.onPromptChanged("Unsaved Prompt")
            assertTrue(second.flushOnDispose())
            pageScope2.cancel()

            failGate.complete(Unit)
            advanceUntilIdle()

            assertEquals(
                listOf("Routine storage unavailable", "保存修改失败"),
                toasts,
            )
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope1.cancel()
            pageScope2.cancel()
            host.stop()
        }
    }

    @Test
    fun `failed save while screen stays open rolls back unchanged field once and preserves newer typing`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val firstFailGate = CompletableDeferred<Unit>()
        val channel = FakeRoutineChannel(sampleRoutine(name = "Initial", prompt = "Initial Prompt")) { idx, _, changes, current ->
            when (idx) {
                1 -> throw HostRpcException("bad_name", "Name rejected")
                2 -> {
                    firstFailGate.await()
                    throw HostRpcException("transient", "Temporary failure")
                }
                else -> applyJsonChanges(current, changes)
            }
        }
        val toasts = mutableListOf<String>()
        val host = testHost(channel, dispatcher, toasts)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(name = "Initial", prompt = "Initial Prompt"), forceSyncForm = true)

            // 1. Failed save with no newer local typing rolls back editName and shows toast exactly once.
            coordinator.onNameChanged("Rejected")
            advanceTimeBy(700L)
            advanceUntilIdle()

            assertEquals("Initial", coordinator.state.value.editName)
            assertFalse(coordinator.state.value.saving)
            assertEquals(listOf("Name rejected"), toasts)

            // 2. If user types V2 while V1 is in flight and V1 fails, V2 is preserved and saved next.
            coordinator.onNameChanged("V1")
            advanceTimeBy(700L)
            runCurrent()
            coordinator.onNameChanged("V2")
            firstFailGate.complete(Unit)
            runCurrent()

            assertEquals("V2", coordinator.state.value.editName)
            assertEquals(listOf("Name rejected", "Temporary failure"), toasts)

            advanceTimeBy(700L)
            advanceUntilIdle()
            assertEquals("V2", channel.persisted.name)
            assertEquals("V2", coordinator.state.value.routine?.name)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `markDeleted suppresses exit flush and repeated flushOnDispose is idempotent`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, changes, current ->
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            // Deleted routine must not flush on exit.
            val deletedCoordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            deletedCoordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            deletedCoordinator.onNameChanged("Edited before delete")
            deletedCoordinator.markDeleted()
            assertFalse(deletedCoordinator.flushOnDispose())
            advanceUntilIdle()
            assertTrue(channel.recordedUpdates.isEmpty())

            // Blank name skipped while valid prompt flushes once even if flushOnDispose is invoked twice.
            val secondCoordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            secondCoordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            secondCoordinator.onNameChanged("   ")
            secondCoordinator.onPromptChanged("Only valid prompt")
            assertTrue(secondCoordinator.flushOnDispose())
            assertFalse(secondCoordinator.flushOnDispose())
            advanceUntilIdle()

            assertEquals(1, channel.recordedUpdates.size)
            assertFalse("name" in channel.recordedUpdates[0].changes)
            assertEquals("Only valid prompt", channel.recordedUpdates[0].changes["prompt"]?.jsonPrimitive?.content)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            pageScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `switching routine detaches UI observers immediately while HostModel completes update and stop cleans up`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val gate1 = CompletableDeferred<Unit>()
        val gate2 = CompletableDeferred<Unit>()
        val channel = FakeRoutineChannel(sampleRoutine()) { idx, _, changes, current ->
            if (idx == 1) gate1.await() else gate2.await()
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val sharedScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            // Simulate switching routineId while sharedScope stays alive.
            val coordinator1 = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = sharedScope,
            )
            coordinator1.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)
            coordinator1.updateEnabled(false)
            runCurrent()
            assertEquals(1, coordinator1.activeObserverCount())

            assertFalse(coordinator1.flushOnDispose())
            runCurrent()
            // Observer cancelled immediately even though sharedScope is still active.
            assertEquals(0, coordinator1.activeObserverCount())

            gate1.complete(Unit)
            advanceUntilIdle()
            assertFalse(channel.persisted.enabled)
            assertEquals(0, host.activeRoutineUpdateCount())

            // Stopping the host cancels queued persistent updates and leaves no retained tail entries.
            val coordinator2 = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-2",
                uiScope = sharedScope,
            )
            coordinator2.onRoutineSnapshot(sampleRoutine(id = "rt-2"), forceSyncForm = true)
            coordinator2.onNameChanged("In-flight during stop")
            assertTrue(coordinator2.flushOnDispose())
            runCurrent()
            assertEquals(1, host.activeRoutineUpdateCount())

            host.stop()
            runCurrent()
            assertEquals(0, host.activeRoutineUpdateCount())

            // Submitting on a stopped host cancels immediately without leaking tail entries.
            val stoppedDeferred = host.updateRoutine("rt-3", listOf(sh.kettu.kit.model.RoutineChange.Name("Late")))
            assertTrue(stoppedDeferred.isCancelled)
            assertEquals(0, host.activeRoutineUpdateCount())
        } finally {
            sharedScope.cancel()
            host.stop()
        }
    }

    @Test
    fun `updateSchedule validates Once expiry in host time zone rather than phone system time zone`() = runTest {
        val prevTz = java.util.TimeZone.getDefault()
        java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("Asia/Shanghai"))
        val dispatcher = StandardTestDispatcher(testScheduler)
        val channel = FakeRoutineChannel(sampleRoutine()) { _, _, changes, current ->
            applyJsonChanges(current, changes)
        }
        val host = testHost(channel, dispatcher)
        val pageScope = CoroutineScope(SupervisorJob() + dispatcher)
        try {
            val coordinator = RoutineDetailAutoSaveCoordinator(
                host = host,
                routineId = "rt-1",
                uiScope = pageScope,
            )
            coordinator.onRoutineSnapshot(sampleRoutine(), forceSyncForm = true)

            // 2026-12-26T02:00:00Z == 10:00 Shanghai (phone) == 03:00 Berlin (host).
            // 09:00 is past in Shanghai but 6 hours in the future in Berlin, so it must save.
            val nowMs = java.time.Instant.parse("2026-12-26T02:00:00Z").toEpochMilli().toDouble()
            coordinator.updateSchedule(
                schedule = Schedule.Once("2026-12-26T09:00"),
                nowMs = nowMs,
                zoneId = java.time.ZoneId.of("Europe/Berlin"),
            )
            advanceUntilIdle()
            assertEquals(1, channel.recordedUpdates.size, "Valid host-timezone Once schedule must auto-save")

            // 02:30 is past in Berlin (03:00) even though it would be future in America/New_York (21:00 prev day).
            java.util.TimeZone.setDefault(java.util.TimeZone.getTimeZone("America/New_York"))
            coordinator.updateSchedule(
                schedule = Schedule.Once("2026-12-26T02:30"),
                nowMs = nowMs,
                zoneId = java.time.ZoneId.of("Europe/Berlin"),
            )
            advanceUntilIdle()
            assertEquals(1, channel.recordedUpdates.size, "Past host-timezone Once schedule must be rejected")
        } finally {
            pageScope.cancel()
            host.stop()
            java.util.TimeZone.setDefault(prevTz)
        }
    }

    @Test
    fun `scheduleZoneFootnote honestly distinguishes schedule, host, and phone fallback zones in EN and ZH`() {
        val scheduleZone = sh.kettu.kit.model.ResolvedScheduleZone(
            zoneId = java.time.ZoneId.of("America/New_York"),
            source = sh.kettu.kit.model.ScheduleZoneSource.SCHEDULE,
        )
        val hostZone = sh.kettu.kit.model.ResolvedScheduleZone(
            zoneId = java.time.ZoneId.of("Europe/Berlin"),
            source = sh.kettu.kit.model.ScheduleZoneSource.HOST,
        )
        val fallbackZone = sh.kettu.kit.model.ResolvedScheduleZone(
            zoneId = java.time.ZoneId.of("Asia/Tokyo"),
            source = sh.kettu.kit.model.ScheduleZoneSource.PHONE_FALLBACK,
        )

        KettuStrings.currentLocale = "en"
        assertEquals("In America/New_York time zone.", scheduleZoneFootnote("Studio", scheduleZone))
        assertEquals("In Studio’s time zone (Europe/Berlin).", scheduleZoneFootnote("Studio", hostZone))
        assertEquals(
            "Preview uses this phone's time zone (Asia/Tokyo); Studio didn't report its time zone.",
            scheduleZoneFootnote("Studio", fallbackZone),
        )
        assertEquals(
            "Preview uses this phone's time zone (Asia/Tokyo).",
            scheduleZoneFootnote(null, fallbackZone),
        )

        KettuStrings.currentLocale = "zh-Hans"
        assertEquals("按 America/New_York 时区。", scheduleZoneFootnote("Studio", scheduleZone))
        assertEquals("按 Studio 的时区（Europe/Berlin）。", scheduleZoneFootnote("Studio", hostZone))
        assertEquals(
            "预览与校验按此手机时区（Asia/Tokyo）计算；Studio 未上报时区。",
            scheduleZoneFootnote("Studio", fallbackZone),
        )
        assertEquals(
            "预览与校验按此手机时区（Asia/Tokyo）计算。",
            scheduleZoneFootnote(null, fallbackZone),
        )
    }
}
