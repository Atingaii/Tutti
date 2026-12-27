package cn.sparkon.tutti.app

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonPrimitive
import kotlinx.serialization.json.longOrNull
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.AgentOptions
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BotList
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.HostModelProvider
import sh.kettu.kit.model.NoProject
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.remote.ChannelMessage
import sh.kettu.kit.remote.ClosingReason
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.SESSION_LIST_DELTA_FEATURE
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class HostModelRefreshConflictTest {

    private class ControlledHostChannel(
        private val features: Set<String> = emptySet(),
    ) : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 64)
        override val events: Flow<HostEvent> = _events

        val callCounts = ConcurrentHashMap<String, AtomicInteger>()
        private val handlers = ConcurrentHashMap<String, suspend (Int, JsonObject) -> JsonElement?>()

        override fun hasFeature(feature: String): Boolean = feature in features

        fun handle(method: String, handler: suspend (callIndex: Int, params: JsonObject) -> JsonElement?): ControlledHostChannel {
            handlers[method] = handler
            return this
        }

        fun count(method: String): Int = callCounts[method]?.get() ?: 0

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

    private fun testKnownHost() = KnownHost(
        name = "Studio",
        publicKey = ByteArray(32) { 0x34 },
    )

    private fun sampleSession(
        id: String,
        title: String = "Session $id",
        status: SessionStatus = SessionStatus.READY,
        updatedAt: Double = 1_000.0,
        turnStartedAt: Double? = null,
    ): SessionSummary = SessionSummary(
        id = id,
        agentId = "claude-code",
        projectPath = "/work/app",
        title = title,
        status = status,
        origin = SessionOrigin.USER,
        createdAt = 1_000.0,
        updatedAt = updatedAt,
        turnStartedAt = turnStartedAt,
    )

    private fun sampleProject(path: String = "/work/app", name: String = "app"): Project =
        Project(path = path, name = name, lastOpenedAt = 1_000.0)

    private fun sampleAgent(id: String = "claude-code", name: String = "Claude Code"): AgentStatus =
        AgentStatus(id = id, name = name, state = "ready")

    private fun sampleTask(
        id: String = "task-1",
        title: String = "Ship Fix",
        updatedAt: Double = 2_000.0,
    ): TaskSummary = TaskSummary(
        id = id,
        projectPath = "/work/app",
        title = title,
        workflowId = "wf-1",
        workflowName = "Ship Fix",
        status = TaskStatus.RUNNING,
        running = true,
        createdAt = 1_000.0,
        updatedAt = updatedAt,
    )

    private fun sampleBot(id: String = "bot-1", name: String = "Helper"): BotView =
        BotView(id = id, name = name, createdAt = 1_000.0, updatedAt = 1_000.0)

    private fun sampleProvider(id: String, name: String): HostModelProvider = HostModelProvider(
        id = id,
        name = name,
    )

    private fun sessionSummaryEvent(summary: SessionSummary, rev: Long? = null): JsonObject = buildJsonObject {
        put("type", "session.summary")
        put("summary", KettuJson.encodeToJsonElement(summary))
        if (rev != null) put("rev", rev)
    }

    private fun sessionRemovedEvent(sessionId: String, rev: Long? = null): JsonObject = buildJsonObject {
        put("type", "session.removed")
        put("sessionId", sessionId)
        if (rev != null) put("rev", rev)
    }

    private fun taskChangedEvent(task: TaskSummary): JsonObject = buildJsonObject {
        put("type", "task.changed")
        put("task", KettuJson.encodeToJsonElement(task))
    }

    private fun taskRemovedEvent(taskId: String): JsonObject = buildJsonObject {
        put("type", "task.removed")
        put("taskId", taskId)
    }

    private fun deltaPayload(
        revision: Long,
        full: Boolean,
        changed: List<SessionSummary>,
        removed: List<String> = emptyList(),
    ): JsonObject = buildJsonObject {
        put("revision", revision)
        put("full", full)
        put("changed", KettuJson.encodeToJsonElement(changed))
        put("removed", KettuJson.encodeToJsonElement(removed))
    }

    private fun storedSnapshotJson(
        sessionId: String,
        status: SessionStatus,
        updatedAt: Double,
        turnStartedAt: Double? = null,
        seq: Int = 1,
    ): JsonObject {
        val view = SessionView(
            id = sessionId,
            agentId = "claude-code",
            projectPath = "/work/app",
            status = status,
            title = "Session $sessionId",
            createdAt = 1_000.0,
            updatedAt = updatedAt,
            turnStartedAt = turnStartedAt,
        )
        return buildJsonObject {
            put("session", KettuJson.encodeToJsonElement(view))
            put("entries", buildJsonArray {})
            put("seq", seq)
        }
    }

    @Test
    fun `continuous active session summary updates during reconnect refresh still update closed session on round 1`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val reconnectGate = CompletableDeferred<List<SessionSummary>>()

        val channel = ControlledHostChannel()
            .handle("sessions.list") { call, _ ->
                val list = when (call) {
                    1 -> listOf(
                        sampleSession("s-a", title = "Session A", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                        sampleSession("s-b", title = "Session B", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                    )
                    2 -> reconnectGate.await()
                    else -> emptyList()
                }
                KettuJson.encodeToJsonElement(list)
            }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(1, channel.count("sessions.list"))
            assertEquals(SessionStatus.RUNNING, host.state.value.session("s-a")?.status)
            assertEquals(1_000.0, host.state.value.session("s-a")?.turnStartedAt)

            // Disconnect (host closes session A while offline) then reconnect.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Offline()))
            runCurrent()
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            runCurrent()
            assertEquals(2, channel.count("sessions.list"))

            // Active session B continuously streams session.summary events while sessions.list is in flight.
            for (step in 1..4) {
                channel.emitEvent(
                    "session.summary",
                    sessionSummaryEvent(
                        sampleSession(
                            id = "s-b",
                            title = "Session B live $step",
                            status = SessionStatus.RUNNING,
                            updatedAt = 3_000.0 + step * 100.0,
                            turnStartedAt = 1_000.0,
                        ),
                    ),
                )
                runCurrent()
            }

            // Reconnect baseline returns session A as closed and an older snapshot of session B.
            reconnectGate.complete(
                listOf(
                    sampleSession("s-a", title = "Session A", status = SessionStatus.CLOSED, updatedAt = 2_000.0, turnStartedAt = null),
                    sampleSession("s-b", title = "Session B stale", status = SessionStatus.RUNNING, updatedAt = 2_500.0, turnStartedAt = 1_000.0),
                ),
            )
            runCurrent()

            // Converges immediately on round 1 with zero retries: A leaves running and B keeps its latest live state.
            assertEquals(2, channel.count("sessions.list"))
            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(SessionStatus.CLOSED, host.state.value.session("s-a")?.status)
            assertNull(host.state.value.session("s-a")?.turnStartedAt)
            assertEquals("Session B live 4", host.state.value.session("s-b")?.title)
            assertEquals(SessionStatus.RUNNING, host.state.value.session("s-b")?.status)
            assertEquals(3_400.0, host.state.value.session("s-b")?.updatedAt)

            advanceTimeBy(10_000L)
            runCurrent()
            assertEquals(2, channel.count("sessions.list"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `delta reconnect pins sessionsRevision until catch-up completes and replays only events newer than delta revision`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val reconnectGate = CompletableDeferred<JsonObject>()
        val requestedSinces = CopyOnWriteArrayList<Long?>()

        val channel = ControlledHostChannel(features = setOf(SESSION_LIST_DELTA_FEATURE))
            .handle("sessions.list") { call, params ->
                requestedSinces.add(params["since"]?.jsonPrimitive?.longOrNull)
                when (call) {
                    1 -> deltaPayload(
                        revision = 10L,
                        full = true,
                        changed = listOf(
                            sampleSession("s-a", title = "Session A", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                            sampleSession("s-b", title = "Session B", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                        ),
                    )
                    2 -> reconnectGate.await()
                    else -> deltaPayload(revision = 18L, full = false, changed = emptyList())
                }
            }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(10L, host.sessionsRevision)
            assertEquals(listOf<Long?>(0L), requestedSinces)

            // Disconnect; while disconnected, session A closed at rev 11 while active session B advanced to rev 17.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Offline()))
            runCurrent()

            // Even if a live event arrives before the reconnect refresh starts, sessionsRevision must stay pinned at 10.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-b", title = "Session B rev 16", status = SessionStatus.RUNNING, updatedAt = 3_500.0, turnStartedAt = 1_000.0),
                    rev = 16L,
                ),
            )
            runCurrent()

            assertEquals(2, channel.count("sessions.list"))
            // Reconnect delta MUST ask since=10 (NOT leapfrogged to 16), so session A's rev=11 closure is included.
            assertEquals(listOf<Long?>(0L, 10L), requestedSinces)

            // Emit an older-than-delta event (rev=14 <= 15) and a newer-than-delta live update (rev=17 > 15) mid-fetch.
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-a", title = "Stale A rev 14", status = SessionStatus.RUNNING, updatedAt = 9_000.0, turnStartedAt = 1_000.0),
                    rev = 14L,
                ),
            )
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-b", title = "Session B rev 17", status = SessionStatus.RUNNING, updatedAt = 4_000.0, turnStartedAt = 1_000.0),
                    rev = 17L,
                ),
            )
            runCurrent()

            reconnectGate.complete(
                deltaPayload(
                    revision = 15L,
                    full = false,
                    changed = listOf(
                        sampleSession("s-a", title = "Session A closed", status = SessionStatus.CLOSED, updatedAt = 2_000.0, turnStartedAt = null),
                        sampleSession("s-b", title = "Session B rev 15", status = SessionStatus.RUNNING, updatedAt = 3_000.0, turnStartedAt = 1_000.0),
                    ),
                ),
            )
            runCurrent()

            assertEquals(2, channel.count("sessions.list"))
            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(17L, host.sessionsRevision)
            assertEquals(SessionStatus.CLOSED, host.state.value.session("s-a")?.status)
            assertEquals("Session A closed", host.state.value.session("s-a")?.title)
            assertNull(host.state.value.session("s-a")?.turnStartedAt)
            assertEquals("Session B rev 17", host.state.value.session("s-b")?.title)

            // Once caught up, subsequent live events advance sessionsRevision normally.
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-b", title = "Session B rev 18", status = SessionStatus.RUNNING, updatedAt = 4_500.0, turnStartedAt = 1_000.0),
                    rev = 18L,
                ),
            )
            runCurrent()
            assertEquals(18L, host.sessionsRevision)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `resync mid-fetch caps sessionsRevision at delta revision so follow-up refresh recovers dropped transitions`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val round2Gate = CompletableDeferred<JsonObject>()
        val round3Gate = CompletableDeferred<JsonObject>()
        val requestedSinces = CopyOnWriteArrayList<Long?>()

        val channel = ControlledHostChannel(features = setOf(SESSION_LIST_DELTA_FEATURE))
            .handle("sessions.list") { call, params ->
                requestedSinces.add(params["since"]?.jsonPrimitive?.longOrNull)
                when (call) {
                    1 -> deltaPayload(
                        revision = 10L,
                        full = true,
                        changed = listOf(
                            sampleSession("s-a", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                            sampleSession("s-b", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                        ),
                    )
                    2 -> round2Gate.await()
                    3 -> round3Gate.await()
                    else -> deltaPayload(revision = 20L, full = false, changed = emptyList())
                }
            }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(10L, host.sessionsRevision)

            // Start a foreground refresh (round 2).
            host.scheduleRefresh()
            runCurrent()
            assertEquals(2, channel.count("sessions.list"))

            // While round 2 is in flight, Resync arrives (events 13..19 dropped on outbox) followed by live B rev 20.
            host.handleChannelMessage(ChannelMessage.Resync)
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-b", title = "B rev 20", status = SessionStatus.RUNNING, updatedAt = 5_000.0),
                    rev = 20L,
                ),
            )
            runCurrent()

            // Pre-Resync round 2 completes at revision 12. It MUST NOT advance sessionsRevision to 20.
            round2Gate.complete(deltaPayload(revision = 12L, full = false, changed = emptyList()))
            runCurrent()

            assertEquals(3, channel.count("sessions.list"))
            assertEquals(listOf<Long?>(0L, 10L, 12L), requestedSinces)

            // Follow-up Resync refresh (round 3) fetches from since=12 and recovers A's rev=15 closure.
            round3Gate.complete(
                deltaPayload(
                    revision = 20L,
                    full = false,
                    changed = listOf(
                        sampleSession("s-a", status = SessionStatus.CLOSED, updatedAt = 3_000.0, turnStartedAt = null),
                        sampleSession("s-b", title = "B rev 20", status = SessionStatus.RUNNING, updatedAt = 5_000.0),
                    ),
                ),
            )
            runCurrent()

            assertEquals(20L, host.sessionsRevision)
            assertEquals(SessionStatus.CLOSED, host.state.value.session("s-a")?.status)
            assertEquals("B rev 20", host.state.value.session("s-b")?.title)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `session removed during refresh is not resurrected by stale snapshot on legacy or delta hosts`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)

        // Legacy host: SessionSummaryUpdated followed by SessionRemoved during in-flight sessions.list.
        val legacyGate = CompletableDeferred<List<SessionSummary>>()
        val legacyChannel = ControlledHostChannel()
            .handle("sessions.list") { _, _ -> KettuJson.encodeToJsonElement(legacyGate.await()) }
        val legacyHost = HostModel(
            knownHost = testKnownHost(),
            channel = legacyChannel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            legacyChannel.emitEvent(
                "session.summary",
                sessionSummaryEvent(sampleSession("s-deleted", title = "Updated before delete", updatedAt = 2_000.0)),
            )
            legacyChannel.emitEvent("session.removed", sessionRemovedEvent("s-deleted"))
            runCurrent()

            legacyGate.complete(
                listOf(
                    sampleSession("s-deleted", title = "Stale in snapshot", updatedAt = 1_000.0),
                    sampleSession("s-keep", title = "Kept", updatedAt = 1_000.0),
                ),
            )
            runCurrent()

            assertEquals(1, legacyChannel.count("sessions.list"))
            assertTrue(legacyHost.hasLiveListsSnapshot)
            assertNull(legacyHost.state.value.session("s-deleted"))
            assertEquals(listOf("s-keep"), legacyHost.state.value.sessions.map { it.id })
        } finally {
            legacyHost.stop()
        }

        // Delta host: both SessionRemoved(rev > deltaRev) and delta.removed stay deleted without resurrection.
        val deltaGate = CompletableDeferred<JsonObject>()
        val deltaChannel = ControlledHostChannel(features = setOf(SESSION_LIST_DELTA_FEATURE))
            .handle("sessions.list") { call, _ ->
                when (call) {
                    1 -> deltaPayload(
                        revision = 5L,
                        full = true,
                        changed = listOf(
                            sampleSession("s-delta-removed"),
                            sampleSession("s-live-removed"),
                            sampleSession("s-keep"),
                        ),
                    )
                    else -> deltaGate.await()
                }
            }
        val deltaHost = HostModel(
            knownHost = testKnownHost(),
            channel = deltaChannel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            deltaHost.scheduleRefresh()
            runCurrent()

            // A rev-less summary for s-delta-removed and a newer SessionRemoved(rev=13) for s-live-removed arrive mid-fetch.
            deltaChannel.emitEvent(
                "session.summary",
                sessionSummaryEvent(sampleSession("s-delta-removed", title = "Stale rev-less", updatedAt = 9_000.0)),
            )
            deltaChannel.emitEvent("session.removed", sessionRemovedEvent("s-live-removed", rev = 13L))
            runCurrent()

            deltaGate.complete(
                deltaPayload(
                    revision = 11L,
                    full = false,
                    changed = listOf(
                        sampleSession("s-live-removed", title = "Stale before rev 13", updatedAt = 2_000.0),
                    ),
                    removed = listOf("s-delta-removed"),
                ),
            )
            runCurrent()

            assertEquals(13L, deltaHost.sessionsRevision)
            assertNull(deltaHost.state.value.session("s-delta-removed"))
            assertNull(deltaHost.state.value.session("s-live-removed"))
            assertEquals(listOf("s-keep"), deltaHost.state.value.sessions.map { it.id })
        } finally {
            deltaHost.stop()
        }
    }

    @Test
    fun `disconnect and reset clear buffered session events and discard stale in-flight refresh results`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)

        // Case 1: Offline during in-flight refresh clears buffered events and discards stale response;
        // subsequent reconnect runs with a clean buffer.
        val offlineGate1 = CompletableDeferred<List<SessionSummary>>()
        val reconnectGate2 = CompletableDeferred<List<SessionSummary>>()
        val offlineChannel = ControlledHostChannel()
            .handle("sessions.list") { call, _ ->
                val list = when (call) {
                    1 -> offlineGate1.await()
                    2 -> reconnectGate2.await()
                    else -> emptyList()
                }
                KettuJson.encodeToJsonElement(list)
            }
        val offlineHost = HostModel(
            knownHost = testKnownHost(),
            channel = offlineChannel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(1, offlineChannel.count("sessions.list"))

            // Buffer a removal event during round 1, then disconnect before round 1 completes.
            offlineChannel.emitEvent("session.removed", sessionRemovedEvent("s-recreated"))
            offlineChannel.emitEvent(
                "session.summary",
                sessionSummaryEvent(sampleSession("s-pre-disconnect", title = "Pre-disconnect", updatedAt = 5_000.0)),
            )
            runCurrent()

            offlineHost.handleChannelMessage(ChannelMessage.State(ConnectionState.Offline()))
            runCurrent()

            // Late completion of stale round 1 while offline must be discarded cleanly.
            offlineGate1.complete(
                listOf(sampleSession("s-stale-from-old-conn", title = "Stale", updatedAt = 1_000.0)),
            )
            runCurrent()
            assertFalse(offlineHost.hasLiveListsSnapshot)
            assertNull(offlineHost.state.value.session("s-stale-from-old-conn"))

            // Fresh reconnect must NOT replay pre-disconnect buffered events (s-pre-disconnect / s-recreated removal).
            offlineHost.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            runCurrent()
            assertEquals(2, offlineChannel.count("sessions.list"))

            reconnectGate2.complete(
                listOf(sampleSession("s-recreated", title = "Fresh baseline", updatedAt = 1_000.0)),
            )
            runCurrent()
            assertTrue(offlineHost.hasLiveListsSnapshot)
            assertEquals(listOf("s-recreated"), offlineHost.state.value.sessions.map { it.id })
            assertNull(offlineHost.state.value.session("s-pre-disconnect"))
        } finally {
            offlineHost.stop()
        }

        // Case 2: Closing(REMOVED) during in-flight refresh clears buffered events and rejects late responses.
        val closingGate = CompletableDeferred<List<SessionSummary>>()
        val closingChannel = ControlledHostChannel()
            .handle("sessions.list") { _, _ -> KettuJson.encodeToJsonElement(closingGate.await()) }
        val closingHost = HostModel(
            knownHost = testKnownHost(),
            channel = closingChannel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            closingChannel.emitEvent(
                "session.summary",
                sessionSummaryEvent(sampleSession("s-buffered", title = "Buffered before removal")),
            )
            runCurrent()

            closingHost.handleChannelMessage(ChannelMessage.Closing(ClosingReason.REMOVED))
            runCurrent()
            assertTrue(closingHost.state.value.sessions.isEmpty())

            closingGate.complete(listOf(sampleSession("s-late", title = "Late after removal")))
            runCurrent()
            assertFalse(closingHost.hasLiveListsSnapshot)
            assertTrue(closingHost.state.value.sessions.isEmpty())
            assertNull(closingHost.sessionsRevision)
        } finally {
            closingHost.stop()
        }
    }

    @Test
    fun `opening closed session reconciles stale cached running summary without clobbering newer live events`() = runTest {
        val openCGate = CompletableDeferred<JsonObject>()
        val channel = ControlledHostChannel()
            .handle("sessions.list") { _, _ ->
                KettuJson.encodeToJsonElement(
                    listOf(
                        sampleSession("s-a", title = "Session A", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                        sampleSession("s-b", title = "Session B", status = SessionStatus.RUNNING, updatedAt = 1_000.0, turnStartedAt = 1_000.0),
                        sampleSession("s-c", title = "Session C", status = SessionStatus.CLOSED, updatedAt = 1_000.0, turnStartedAt = null),
                    ),
                )
            }
            .handle("sessions.open") { _, params ->
                when (params["sessionId"]?.jsonPrimitive?.content) {
                    "s-a" -> storedSnapshotJson(
                        sessionId = "s-a",
                        status = SessionStatus.CLOSED,
                        updatedAt = 2_000.0,
                        turnStartedAt = null,
                    )
                    "s-c" -> openCGate.await()
                    else -> storedSnapshotJson("unknown", SessionStatus.READY, updatedAt = 1_000.0)
                }
            }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )
        try {
            assertEquals(SessionStatus.RUNNING, host.state.value.session("s-a")?.status)
            assertEquals(1_000.0, host.state.value.session("s-a")?.turnStartedAt)

            // Unrelated active session B emits live summaries; this must NOT block reconciling session A.
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-b", title = "Session B noisy", status = SessionStatus.RUNNING, updatedAt = 3_000.0, turnStartedAt = 1_000.0),
                ),
            )

            // Opening closed session A (storedSnapshot) reconciles its stale cached summary out of RUNNING.
            val modelA = host.sessionModel("s-a")
            modelA.open()

            assertEquals(SessionStatus.CLOSED, host.state.value.session("s-a")?.status)
            assertNull(host.state.value.session("s-a")?.turnStartedAt)
            assertEquals(2_000.0, host.state.value.session("s-a")?.updatedAt)
            assertEquals(SessionStatus.CLOSED, modelA.state.value.summary?.status)
            assertFalse(modelA.state.value.isRunning)

            // Race guard: if a live SessionSummaryUpdated arrives for session C while sessions.open("s-c")
            // is in flight, the older storedSnapshot MUST NOT clobber the newer live RUNNING status.
            val modelC = host.sessionModel("s-c")
            modelC.open()
            channel.emitEvent(
                "session.summary",
                sessionSummaryEvent(
                    sampleSession("s-c", title = "Session C restarted", status = SessionStatus.RUNNING, updatedAt = 5_000.0, turnStartedAt = 5_000.0),
                ),
            )
            openCGate.complete(
                storedSnapshotJson(
                    sessionId = "s-c",
                    status = SessionStatus.CLOSED,
                    updatedAt = 2_000.0,
                    turnStartedAt = null,
                ),
            )

            assertEquals(SessionStatus.RUNNING, host.state.value.session("s-c")?.status)
            assertEquals(5_000.0, host.state.value.session("s-c")?.turnStartedAt)
        } finally {
            host.stop()
        }
    }

    @Test
    fun `non-conflicting domains apply immediately and immediate retry only refetches conflicted domain`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val round1Gate = CompletableDeferred<List<TaskSummary>>()
        val round2Gate = CompletableDeferred<List<TaskSummary>>()

        val channel = ControlledHostChannel()
            .handle("sessions.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleSession("s-1"))) }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }
            .handle("agents.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleAgent())) }
            .handle("agents.options") { _, _ -> KettuJson.encodeToJsonElement(listOf(AgentOptions(agentId = "claude-code"))) }
            .handle("tasks.list") { call, _ ->
                val list = when (call) {
                    1 -> round1Gate.await()
                    2 -> round2Gate.await()
                    else -> emptyList()
                }
                KettuJson.encodeToJsonElement(list)
            }
            .handle("bots.list") { _, _ -> KettuJson.encodeToJsonElement(BotList(bots = listOf(sampleBot()))) }
            .handle("providers.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProvider("p1", "Primary"))) }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(1, channel.count("tasks.list"))

            // Concurrent task event arrives while round 1 is in flight.
            val liveTask = sampleTask("t-live", title = "Live task", updatedAt = 3_000.0)
            channel.emitEvent("task.changed", taskChangedEvent(liveTask))
            runCurrent()

            // Round 1 returns stale tasks; non-task domains apply right away and round 2 only refetches tasks.
            round1Gate.complete(listOf(sampleTask("t-live", title = "Stale round 1", updatedAt = 1_000.0)))
            runCurrent()

            assertEquals(1, channel.count("sessions.list"))
            assertEquals(1, channel.count("projects.list"))
            assertEquals(1, channel.count("projects.noProject"))
            assertEquals(1, channel.count("agents.list"))
            assertEquals(1, channel.count("agents.options"))
            assertEquals(2, channel.count("tasks.list"))
            assertEquals(1, channel.count("bots.list"))
            assertEquals(1, channel.count("providers.list"))
            assertEquals(1, channel.count("agentProviders.listAll"))

            assertEquals(listOf("s-1"), host.state.value.sessions.map { it.id })
            assertEquals(listOf("/work/app"), host.state.value.projects.map { it.path })
            assertEquals(listOf("claude-code"), host.state.value.agents.map { it.id })
            assertEquals(listOf("bot-1"), host.state.value.bots.map { it.id })
            assertEquals(listOf("p1"), host.state.value.providers.map { it.id })
            // Live task event was not overwritten by stale round 1 snapshot, and hasLiveLists waits for tasks to settle.
            assertEquals("Live task", host.state.value.tasks.single { it.id == "t-live" }.title)
            assertFalse(host.hasLiveListsSnapshot)

            // Round 2 completes cleanly without concurrent events.
            round2Gate.complete(listOf(liveTask, sampleTask("t-other", title = "Other")))
            runCurrent()

            assertTrue(host.hasLiveListsSnapshot)
            assertTrue(host.hasAuthoritativeTasks)
            assertEquals(setOf("t-live", "t-other"), host.state.value.tasks.map { it.id }.toSet())
            assertEquals(1, channel.count("projects.list"))
            assertEquals(1, channel.count("sessions.list"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `consecutive concurrent non-session list events schedule bounded backoff retries and converge hasLiveLists to true`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val gates = List(4) { CompletableDeferred<List<TaskSummary>>() }

        val channel = ControlledHostChannel()
            .handle("tasks.list") { call, _ ->
                val list = gates.getOrNull(call - 1)?.await() ?: emptyList()
                KettuJson.encodeToJsonElement(list)
            }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            assertEquals(1, channel.count("tasks.list"))

            // Round 1 conflicts with live event #1.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-busy", title = "Event 1", updatedAt = 2_000.0)))
            runCurrent()
            gates[0].complete(listOf(sampleTask("t-busy", title = "Stale 1", updatedAt = 1_000.0)))
            runCurrent()
            assertEquals(2, channel.count("tasks.list"))
            assertFalse(host.hasLiveListsSnapshot)

            // Round 2 (immediate retry) ALSO conflicts with live event #2.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-busy", title = "Event 2", updatedAt = 3_000.0)))
            runCurrent()
            gates[1].complete(listOf(sampleTask("t-busy", title = "Stale 2", updatedAt = 1_500.0)))
            runCurrent()

            assertEquals(2, channel.count("tasks.list"))
            assertEquals("Event 2", host.state.value.tasks.single { it.id == "t-busy" }.title)
            assertFalse(host.hasLiveListsSnapshot)

            // Backoff #1 fires at exactly 500ms and only refetches tasks.
            advanceTimeBy(499L)
            runCurrent()
            assertEquals(2, channel.count("tasks.list"))

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(3, channel.count("tasks.list"))
            assertEquals(1, channel.count("projects.list"))

            // Backoff #1 conflicts with event #3 -> schedules backoff #2 at 1_000ms.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-busy", title = "Event 3", updatedAt = 4_000.0)))
            runCurrent()
            gates[2].complete(listOf(sampleTask("t-busy", title = "Stale 3", updatedAt = 2_500.0)))
            runCurrent()
            assertFalse(host.hasLiveListsSnapshot)

            advanceTimeBy(999L)
            runCurrent()
            assertEquals(3, channel.count("tasks.list"))

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(4, channel.count("tasks.list"))

            // Backoff #2 finishes cleanly -> converges and sets hasLiveLists = true.
            gates[3].complete(
                listOf(
                    sampleTask("t-busy", title = "Event 3", updatedAt = 4_000.0),
                    sampleTask("t-quiet", title = "Quiet task", updatedAt = 1_000.0),
                ),
            )
            runCurrent()

            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(setOf("t-busy", "t-quiet"), host.state.value.tasks.map { it.id }.toSet())
            assertEquals("Event 3", host.state.value.tasks.single { it.id == "t-busy" }.title)
            assertEquals(1, channel.count("projects.list"))

            // No further retries after convergence.
            advanceTimeBy(10_000L)
            runCurrent()
            assertEquals(4, channel.count("tasks.list"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `continuous non-session event storm converges on final backoff via snapshot plus replay without clobbering or resurrecting`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        // 5 total attempts: round 1 + immediate round 2 + 500ms + 1_000ms + 2_000ms (final fallback merge).
        val gates = List(5) { CompletableDeferred<List<TaskSummary>>() }

        val channel = ControlledHostChannel()
            .handle("tasks.list") { call, _ ->
                val list = gates.getOrNull(call - 1)?.await() ?: emptyList()
                KettuJson.encodeToJsonElement(list)
            }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()

            val delaysBeforeCall = listOf(0L, 0L, 500L, 1_000L)
            for (idx in 0 until 4) {
                if (delaysBeforeCall[idx] > 0L) {
                    advanceTimeBy(delaysBeforeCall[idx])
                    runCurrent()
                }
                assertEquals(idx + 1, channel.count("tasks.list"))
                channel.emitEvent(
                    "task.changed",
                    taskChangedEvent(sampleTask("t-live", title = "Live v${idx + 1}", updatedAt = 2_000.0 + idx * 100.0)),
                )
                runCurrent()
                gates[idx].complete(listOf(sampleTask("t-live", title = "Stale v${idx + 1}", updatedAt = 1_000.0)))
                runCurrent()
                assertFalse(host.hasLiveListsSnapshot)
            }

            // Final backoff attempt fires at 2_000ms.
            advanceTimeBy(1_999L)
            runCurrent()
            assertEquals(4, channel.count("tasks.list"))

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(5, channel.count("tasks.list"))

            // Even during the final attempt, live events keep arriving: an update and a deletion.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-live", title = "Newest live", updatedAt = 5_000.0)))
            channel.emitEvent("task.removed", taskRemovedEvent("t-deleted"))
            runCurrent()

            gates[4].complete(
                listOf(
                    sampleTask("t-live", title = "Stale final", updatedAt = 4_000.0),
                    sampleTask("t-deleted", title = "Should stay deleted", updatedAt = 1_000.0),
                    sampleTask("t-baseline", title = "Baseline", updatedAt = 1_000.0),
                ),
            )
            runCurrent()

            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(setOf("t-live", "t-baseline"), host.state.value.tasks.map { it.id }.toSet())
            assertEquals("Newest live", host.state.value.tasks.single { it.id == "t-live" }.title)
            assertTrue(host.state.value.tasks.none { it.id == "t-deleted" })

            // Bounded: no further retries scheduled after fallback convergence.
            advanceTimeBy(10_000L)
            runCurrent()
            assertEquals(5, channel.count("tasks.list"))
        } finally {
            host.stop()
        }
    }

    @Test
    fun `explicit refreshAll cancels pending backoff retry and Closing REMOVED aborts scheduled retries`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val round1Gate = CompletableDeferred<List<TaskSummary>>()
        val round2Gate = CompletableDeferred<List<TaskSummary>>()

        val channel = ControlledHostChannel()
            .handle("tasks.list") { call, _ ->
                val list = when (call) {
                    1 -> round1Gate.await()
                    2 -> round2Gate.await()
                    else -> listOf(sampleTask("t-manual"))
                }
                KettuJson.encodeToJsonElement(list)
            }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1", title = "E1")))
            runCurrent()
            round1Gate.complete(emptyList())
            runCurrent()

            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1", title = "E2")))
            runCurrent()
            round2Gate.complete(emptyList())
            runCurrent()

            // Backoff timer (500ms) is pending; manual refreshAll at +100ms supersedes it.
            assertFalse(host.hasLiveListsSnapshot)
            advanceTimeBy(100L)
            val manualJob = launch(dispatcher) { host.refreshAll() }
            runCurrent()
            manualJob.join()

            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(3, channel.count("tasks.list"))
            assertEquals(listOf("t-manual"), host.state.value.tasks.map { it.id })

            // Advancing past the old 500ms window does not trigger any phantom retry.
            advanceTimeBy(5_000L)
            runCurrent()
            assertEquals(3, channel.count("tasks.list"))
        } finally {
            host.stop()
        }

        // Second host: verify Closing(REMOVED) aborts pending conflict retry.
        val closeGate1 = CompletableDeferred<List<TaskSummary>>()
        val closeGate2 = CompletableDeferred<List<TaskSummary>>()
        val closingChannel = ControlledHostChannel()
            .handle("tasks.list") { call, _ ->
                val list = when (call) {
                    1 -> closeGate1.await()
                    2 -> closeGate2.await()
                    else -> listOf(sampleTask("t-should-never-run"))
                }
                KettuJson.encodeToJsonElement(list)
            }
        val closingHost = HostModel(
            knownHost = testKnownHost(),
            channel = closingChannel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            closingChannel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1")))
            runCurrent()
            closeGate1.complete(emptyList())
            runCurrent()

            closingChannel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1", title = "v2")))
            runCurrent()
            closeGate2.complete(emptyList())
            runCurrent()
            assertEquals(2, closingChannel.count("tasks.list"))

            closingHost.handleChannelMessage(ChannelMessage.Closing(ClosingReason.REMOVED))
            advanceTimeBy(5_000L)
            runCurrent()

            assertEquals(2, closingChannel.count("tasks.list"))
            assertFalse(closingHost.hasLiveListsSnapshot)
            assertTrue(closingHost.state.value.tasks.isEmpty())
        } finally {
            closingHost.stop()
        }
    }

    @Test
    fun `resumed connection continues pending conflict retry and stale refreshOnce does not clobber ProvidersChanged`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val round1TasksGate = CompletableDeferred<List<TaskSummary>>()
        val round2TasksGate = CompletableDeferred<List<TaskSummary>>()
        val staleProvidersGate = CompletableDeferred<List<HostModelProvider>>()

        val channel = ControlledHostChannel()
            .handle("tasks.list") { call, _ ->
                val list = when (call) {
                    1 -> round1TasksGate.await()
                    2 -> round2TasksGate.await()
                    else -> listOf(sampleTask("t-resumed"))
                }
                KettuJson.encodeToJsonElement(list)
            }
            .handle("providers.list") { call, _ ->
                val list = when (call) {
                    // Initial refreshAll providers call finishes AFTER ProvidersChanged refresh.
                    1 -> staleProvidersGate.await()
                    else -> listOf(sampleProvider("p-fresh", "Fresh Provider"))
                }
                KettuJson.encodeToJsonElement(list)
            }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()

            // ProvidersChanged arrives while initial refreshAll is still waiting on staleProvidersGate.
            channel.emitEvent("providers.changed", buildJsonObject { put("type", "providers.changed") })
            runCurrent()
            assertEquals(listOf("p-fresh"), host.state.value.providers.map { it.id })

            // Now round 1's stale providers.list completes with older data; it must not overwrite p-fresh.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1", title = "E1")))
            runCurrent()
            staleProvidersGate.complete(listOf(sampleProvider("p-stale", "Stale Provider")))
            round1TasksGate.complete(emptyList())
            runCurrent()
            assertEquals(listOf("p-fresh"), host.state.value.providers.map { it.id })

            // Round 2 also conflicts -> schedules 500ms backoff retry.
            channel.emitEvent("task.changed", taskChangedEvent(sampleTask("t-1", title = "E2")))
            runCurrent()
            round2TasksGate.complete(emptyList())
            runCurrent()
            assertEquals(2, channel.count("tasks.list"))
            assertFalse(host.hasLiveListsSnapshot)

            // Brief disconnect followed by Resumed -> Online (shouldRefreshIfOnline = false) preserves & resumes retry.
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Reconnecting))
            advanceTimeBy(2_000L)
            runCurrent()
            // While disconnected, the retry timer was cancelled and must not fire.
            assertEquals(2, channel.count("tasks.list"))

            host.handleChannelMessage(ChannelMessage.Resumed)
            host.handleChannelMessage(ChannelMessage.State(ConnectionState.Online))
            runCurrent()

            advanceTimeBy(500L)
            runCurrent()

            assertEquals(3, channel.count("tasks.list"))
            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(listOf("t-resumed"), host.state.value.tasks.map { it.id })
        } finally {
            host.stop()
        }
    }

    @Test
    fun `agent removed invalidates agents and options only while preserving clean sessions projects tasks and bots`() = runTest {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val round1AgentsGate = CompletableDeferred<List<AgentStatus>>()
        val round2AgentsGate = CompletableDeferred<List<AgentStatus>>()
        val round2OptionsGate = CompletableDeferred<List<AgentOptions>>()

        val channel = ControlledHostChannel()
            .handle("sessions.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleSession("s-1"))) }
            .handle("projects.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleProject())) }
            .handle("tasks.list") { _, _ -> KettuJson.encodeToJsonElement(listOf(sampleTask())) }
            .handle("bots.list") { _, _ -> KettuJson.encodeToJsonElement(BotList(bots = listOf(sampleBot()))) }
            .handle("agents.list") { call, _ ->
                val list = when (call) {
                    1 -> round1AgentsGate.await()
                    2 -> round2AgentsGate.await()
                    else -> emptyList()
                }
                KettuJson.encodeToJsonElement(list)
            }
            .handle("agents.options") { call, _ ->
                val list = when (call) {
                    1 -> listOf(AgentOptions(agentId = "removed-agent"))
                    2 -> round2OptionsGate.await()
                    else -> emptyList()
                }
                KettuJson.encodeToJsonElement(list)
            }

        val host = HostModel(
            knownHost = testKnownHost(),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        try {
            runCurrent()
            // Emit agent.removed during round 1; both AGENTS and OPTIONS must retry, while other domains apply immediately.
            channel.emitEvent(
                "agent.removed",
                buildJsonObject {
                    put("type", "agent.removed")
                    put("agentId", "removed-agent")
                },
            )
            runCurrent()
            round1AgentsGate.complete(listOf(sampleAgent(id = "removed-agent", name = "Removed")))
            runCurrent()

            assertEquals(1, channel.count("sessions.list"))
            assertEquals(1, channel.count("projects.list"))
            assertEquals(1, channel.count("tasks.list"))
            assertEquals(1, channel.count("bots.list"))
            assertEquals(2, channel.count("agents.list"))
            assertEquals(2, channel.count("agents.options"))
            assertEquals(listOf("s-1"), host.state.value.sessions.map { it.id })
            assertTrue(host.state.value.agents.isEmpty())
            assertTrue(host.state.value.agentOptions.isEmpty())
            assertFalse(host.hasLiveListsSnapshot)

            round2AgentsGate.complete(listOf(sampleAgent(id = "claude-code", name = "Claude Code")))
            round2OptionsGate.complete(listOf(AgentOptions(agentId = "claude-code")))
            runCurrent()

            assertTrue(host.hasLiveListsSnapshot)
            assertEquals(listOf("claude-code"), host.state.value.agents.map { it.id })
            assertEquals(listOf("claude-code"), host.state.value.agentOptions.map { it.agentId })
        } finally {
            host.stop()
        }
    }
}
