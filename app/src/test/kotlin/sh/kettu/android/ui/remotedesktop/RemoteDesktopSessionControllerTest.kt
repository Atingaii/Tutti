package cn.sparkon.tutti.ui.remotedesktop

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.TestScope
import kotlinx.coroutines.test.advanceTimeBy
import kotlinx.coroutines.test.runCurrent
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonArray
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.RemoteDesktopBinaryInbound
import sh.kettu.kit.model.RemoteDesktopBinaryOpenParams
import sh.kettu.kit.model.RemoteDesktopCodec
import sh.kettu.kit.model.RemoteDesktopDisplay
import sh.kettu.kit.model.RemoteDesktopHostToViewerControl
import sh.kettu.kit.model.RemoteDesktopMode
import sh.kettu.kit.model.RemoteDesktopRouteKind
import sh.kettu.kit.model.RemoteDesktopViewerToHostControl
import sh.kettu.kit.remote.ClientDataLane
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.P2pFailureReason
import java.util.ArrayDeque
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicInteger

@OptIn(ExperimentalCoroutinesApi::class)
class RemoteDesktopSessionControllerTest {

    // ==================== Test Doubles ====================

    private class InlineDecoderExecutor : DecoderExecutor {
        private val queue = ArrayDeque<Runnable>()
        private var running = false
        private var quit = false

        override val isCurrentThread: Boolean
            get() = running

        override fun post(task: Runnable): Boolean {
            if (quit) return false
            queue.addLast(task)
            drain()
            return true
        }

        override fun postAtFrontOfQueue(task: Runnable): Boolean {
            if (quit) return false
            queue.addFirst(task)
            drain()
            return true
        }

        override fun removeCallbacks(task: Runnable) {
            queue.remove(task)
        }

        override fun quitSafely() {
            quit = true
            queue.clear()
        }

        private fun drain() {
            if (running) return
            running = true
            try {
                while (queue.isNotEmpty()) {
                    queue.removeFirst().run()
                }
            } finally {
                running = false
            }
        }
    }

    private class FakeBinarySession(
        override val viewerId: String,
        val openParams: RemoteDesktopBinaryOpenParams,
    ) : RemoteDesktopBinarySessionHandle {
        private val eventChannel = Channel<RemoteDesktopBinaryInbound>(Channel.UNLIMITED)
        override val events: ReceiveChannel<RemoteDesktopBinaryInbound> get() = eventChannel

        val sentMessages = CopyOnWriteArrayList<RemoteDesktopViewerToHostControl>()

        @Volatile
        private var closed: Boolean = false
        override val isClosed: Boolean get() = closed

        fun emit(event: RemoteDesktopBinaryInbound) {
            eventChannel.trySend(event)
        }

        override fun send(message: RemoteDesktopViewerToHostControl) {
            if (!closed) {
                sentMessages.add(message)
            }
        }

        override fun close() {
            if (!closed) {
                closed = true
                eventChannel.close()
            }
        }
    }

    private class FakeRemoteTransport(
        var blockedRdRelay: Boolean = false,
    ) : RemoteDesktopRemoteTransport {
        val reachFlow = MutableStateFlow<HostReach?>(null)
        override val reachState: Flow<HostReach?> get() = reachFlow

        val openedSessions = CopyOnWriteArrayList<FakeBinarySession>()
        val closeP2pCount = AtomicInteger(0)
        private val nextSessionIndex = AtomicInteger(1)

        override fun isOnBlockedRdRelay(): Boolean = blockedRdRelay

        override fun closeP2pConnections() {
            closeP2pCount.incrementAndGet()
        }

        override fun openBinarySession(params: RemoteDesktopBinaryOpenParams): RemoteDesktopBinarySessionHandle {
            val idx = nextSessionIndex.getAndIncrement()
            return FakeBinarySession(viewerId = "rd_test_$idx", openParams = params).also {
                openedSessions.add(it)
            }
        }
    }

    private class FakeHostChannel : HostChannel {
        private val _events = MutableSharedFlow<HostEvent>(replay = 0, extraBufferCapacity = 64)
        override val events: Flow<HostEvent> = _events

        private val callCounts = ConcurrentHashMap<String, AtomicInteger>()
        private val handlers = ConcurrentHashMap<String, suspend (Int, JsonObject) -> JsonElement?>()
        val pauseCalls = CopyOnWriteArrayList<Pair<String, Boolean>>()

        fun handle(method: String, handler: suspend (Int, JsonObject) -> JsonElement?): FakeHostChannel {
            handlers[method] = handler
            return this
        }

        fun count(method: String): Int = callCounts[method]?.get() ?: 0

        override suspend fun request(method: String, params: JsonObject): JsonElement? {
            val call = callCounts.computeIfAbsent(method) { AtomicInteger(0) }.incrementAndGet()
            if (method == "remoteDesktop.pause") {
                val vid = params["viewerId"]?.toString()?.trim('"') ?: ""
                val paused = params["paused"]?.toString() == "true"
                pauseCalls.add(vid to paused)
                return buildJsonObject { put("paused", paused) }
            }
            handlers[method]?.let { return it(call, params) }
            return when (method) {
                "sessions.list", "projects.list", "agents.list", "agents.options", "tasks.list", "providers.list" ->
                    buildJsonArray {}
                "projects.noProject", "agentProviders.listAll", "sessions.show" -> buildJsonObject {}
                "bots.list" -> buildJsonObject { put("bots", buildJsonArray {}) }
                else -> JsonNull
            }
        }
    }

    private class ControllerHarness(
        val host: HostModel,
        val transport: FakeRemoteTransport?,
        val channel: FakeHostChannel,
        val controllerScope: CoroutineScope,
        val controller: RemoteDesktopSessionController,
    ) {
        fun tearDown() {
            controller.closeAndRelease()
            controllerScope.cancel()
            host.stop()
        }
    }

    private fun TestScope.createHarness(
        useBinaryTransport: Boolean = true,
        blockedRdRelay: Boolean = false,
        channel: FakeHostChannel = FakeHostChannel(),
    ): ControllerHarness {
        val dispatcher = StandardTestDispatcher(testScheduler)
        val host = HostModel(
            knownHost = KnownHost(name = "Studio", publicKey = ByteArray(32) { 0x11 }),
            channel = channel,
            deviceCache = null,
            dispatcher = dispatcher,
        )
        val transport = if (useBinaryTransport) FakeRemoteTransport(blockedRdRelay = blockedRdRelay) else null
        val controllerScope = CoroutineScope(SupervisorJob() + dispatcher)
        val controller = RemoteDesktopSessionController(
            host = host,
            scope = controllerScope,
            onRemoteCursorUpdate = {},
            onToast = {},
            remoteTransport = transport,
            mainExecutor = { it() },
            elapsedRealtimeMs = { testScheduler.currentTime },
            elapsedRealtimeNanos = { testScheduler.currentTime * 1_000_000L },
            decoderExecutor = InlineDecoderExecutor(),
        )
        return ControllerHarness(
            host = host,
            transport = transport,
            channel = channel,
            controllerScope = controllerScope,
            controller = controller,
        )
    }

    private fun sampleSessionReady(viewerId: String = "rd_ready_1") =
        RemoteDesktopHostToViewerControl.SessionReady(
            viewerId = viewerId,
            mode = RemoteDesktopMode.CONTROL,
            displays = listOf(RemoteDesktopDisplay(id = 1, index = 0, name = "Main", width = 1920, height = 1080, primary = true)),
            activeDisplayIndex = 0,
            codec = RemoteDesktopCodec.H264,
            hardware = true,
            width = 1920,
            height = 1080,
            activeController = null,
            agentOperator = null,
        )

    private fun TestScope.bringToLive(
        session: FakeBinarySession,
        routeKind: RemoteDesktopRouteKind,
        viewerId: String = session.viewerId,
    ) {
        session.emit(RemoteDesktopBinaryInbound.Control(sampleSessionReady(viewerId)))
        session.emit(RemoteDesktopBinaryInbound.PhaseChanged(RemoteDesktopBinaryInbound.Phase.LIVE, routeKind))
        runCurrent()
    }

    // ==================== Defect 1: Background Disconnect Recovery ====================

    @Test
    fun `connecting pause then background Closed then resume triggers reconnect instead of staying stuck`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            assertEquals(1, h.transport!!.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)

            // Pause while still Connecting.
            h.controller.setLifecyclePaused(true)
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)
            assertTrue(h.transport.openedSessions[0].sentMessages.isEmpty())

            // Session disconnects while backgrounded.
            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.DIRECT,
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)
            assertEquals(1, h.transport.openedSessions.size)

            // Resume -> MUST reconnect and open a fresh session.
            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertTrue(h.transport.openedSessions[1].openParams.bypassP2pBackoff)
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)

            bringToLive(h.transport.openedSessions[1], RemoteDesktopRouteKind.DIRECT)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `ConnectingP2p pause then background Closed then resume triggers reconnect`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(true)
            h.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = null,
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `ReconnectingP2p with active openSession pause then background Closed then resume reconnects`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)

            // Drop P2P -> enters ReconnectingP2p and schedules 1.5s backoff.
            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Advance 1.5s so attempt #1 openSession() runs and resets routeKind = null.
            advanceTimeBy(1_500L)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertNull(h.controller.uiState.value.routeKind)
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Pause during attempt #1, then attempt #1 closes in background.
            h.controller.setLifecyclePaused(true)
            h.transport.openedSessions[1].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = null,
                ),
            )
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)

            // Resume -> MUST reconnect instead of staying stuck in ReconnectingP2p.
            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(3, h.transport.openedSessions.size)
            assertTrue(h.transport.openedSessions[2].openParams.bypassP2pBackoff)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `connecting pause then background retryable Error then resume triggers reconnect`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            h.controller.setLifecyclePaused(true)

            // Transient ICE error while backgrounded (e.g. Android suspends background UDP).
            h.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED),
                ),
            )
            runCurrent()
            // Must NOT immediately flip to Restricted while backgrounded.
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `pause during pending p2pReconnectJob cancels background timer and reconnects cleanly on resume`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)

            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)
            assertEquals(1, h.transport.openedSessions.size)

            // Pause while the 1.5s p2pReconnectJob is still pending.
            advanceTimeBy(500L)
            h.controller.setLifecyclePaused(true)

            // Even after waiting well past all backoff windows in background, no dial starts.
            advanceTimeBy(15_000L)
            runCurrent()
            assertEquals(1, h.transport.openedSessions.size)

            // Resume -> immediately reconnects cleanly.
            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertTrue(h.transport.openedSessions[1].openParams.bypassP2pBackoff)

            bringToLive(h.transport.openedSessions[1], RemoteDesktopRouteKind.P2P)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `pause during Live P2P closes P2P connections and reconnects on resume`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            val first = h.transport!!.openedSessions[0]
            bringToLive(first, RemoteDesktopRouteKind.P2P)

            h.controller.setLifecyclePaused(true)
            assertEquals(RemoteDesktopSessionUiState.Phase.Paused, h.controller.uiState.value.phase)
            assertTrue(first.isClosed)
            assertTrue(first.sentMessages.contains(RemoteDesktopViewerToHostControl.VideoPause(true)))
            assertEquals(1, h.transport.closeP2pCount.get())

            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertTrue(h.transport.openedSessions[1].openParams.bypassP2pBackoff)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `background explicit SessionClosed or terminal Error does NOT auto-reconnect on resume`() = runTest {
        // Case A: explicit host SessionClosed while paused.
        val h1 = createHarness()
        try {
            h1.controller.start()
            runCurrent()
            h1.controller.setLifecyclePaused(true)
            h1.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Control(
                    RemoteDesktopHostToViewerControl.SessionClosed(viewerId = "rd_test_1", reason = "disabled"),
                ),
            )
            // Even if a buffered Closed arrives right after, it must be ignored after teardown.
            h1.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(reason = null, transportDropped = true, routeKind = RemoteDesktopRouteKind.DIRECT),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Closed("disabled"), h1.controller.uiState.value.phase)

            h1.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(1, h1.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.Closed("disabled"), h1.controller.uiState.value.phase)
        } finally {
            h1.tearDown()
        }

        // Case B: terminal forbidden Error while paused.
        val h2 = createHarness()
        try {
            h2.controller.start()
            runCurrent()
            h2.controller.setLifecyclePaused(true)
            h2.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Error(HostRpcException("forbidden", "Permission denied")),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Failed("Permission denied"), h2.controller.uiState.value.phase)

            h2.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(1, h2.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.Failed("Permission denied"), h2.controller.uiState.value.phase)
        } finally {
            h2.tearDown()
        }

        // Case C: already Failed before pause does not reconnect on resume.
        val h3 = createHarness()
        try {
            h3.controller.start()
            runCurrent()
            h3.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Error(HostRpcException("unavailable", "Host unreachable")),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Failed("Host unreachable"), h3.controller.uiState.value.phase)

            h3.controller.setLifecyclePaused(true)
            h3.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(1, h3.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.Failed("Host unreachable"), h3.controller.uiState.value.phase)
        } finally {
            h3.tearDown()
        }
    }

    @Test
    fun `LIVE arriving while paused pauses non-P2P stream and tears down P2P stream until resume`() = runTest {
        // Non-P2P: LIVE while paused -> Paused + VideoPause(true); resume -> Live + VideoPause(false).
        val h1 = createHarness()
        try {
            h1.controller.start()
            runCurrent()
            h1.controller.setLifecyclePaused(true)

            val session = h1.transport!!.openedSessions[0]
            bringToLive(session, RemoteDesktopRouteKind.LAN_DIRECT)
            assertEquals(RemoteDesktopSessionUiState.Phase.Paused, h1.controller.uiState.value.phase)
            assertEquals(listOf(RemoteDesktopViewerToHostControl.VideoPause(true)), session.sentMessages.toList())

            h1.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h1.controller.uiState.value.phase)
            assertTrue(session.sentMessages.contains(RemoteDesktopViewerToHostControl.VideoPause(false)))
            assertTrue(session.sentMessages.contains(RemoteDesktopViewerToHostControl.VideoRequestKeyframe))
            assertEquals(1, h1.transport.openedSessions.size)
        } finally {
            h1.tearDown()
        }

        // P2P: LIVE while paused -> tear down P2P + closeP2pConnections; resume -> reconnect().
        val h2 = createHarness(blockedRdRelay = true)
        try {
            h2.controller.start()
            runCurrent()
            h2.controller.setLifecyclePaused(true)

            val session = h2.transport!!.openedSessions[0]
            bringToLive(session, RemoteDesktopRouteKind.P2P)
            assertEquals(RemoteDesktopSessionUiState.Phase.Paused, h2.controller.uiState.value.phase)
            assertTrue(session.isClosed)
            assertEquals(1, h2.transport.closeP2pCount.get())

            h2.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, h2.transport.openedSessions.size)
        } finally {
            h2.tearDown()
        }
    }

    // ==================== Defect 2: No Premature Flip to Phase.Live ====================

    @Test
    fun `connecting pause with still-open binarySession then resume stays Connecting without VideoPause(false)`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            val session = h.transport!!.openedSessions[0]
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(true)
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)
            assertTrue(session.sentMessages.isEmpty())

            h.controller.setLifecyclePaused(false)
            runCurrent()

            // Must stay Connecting, NOT flip to Live, NOT send VideoPause(false), and NOT open a duplicate session.
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)
            assertNull(h.controller.uiState.value.viewerId)
            assertTrue(session.sentMessages.isEmpty())
            assertEquals(1, h.transport.openedSessions.size)

            // Actual server SessionReady + LIVE transitions to Phase.Live.
            bringToLive(session, RemoteDesktopRouteKind.LAN_DIRECT)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
            assertEquals(session.viewerId, h.controller.uiState.value.viewerId)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `ConnectingP2p pause with still-open binarySession then resume stays ConnectingP2p without VideoPause(false)`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            val session = h.transport!!.openedSessions[0]
            session.emit(RemoteDesktopBinaryInbound.PhaseChanged(RemoteDesktopBinaryInbound.Phase.P2P, null))
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(true)
            h.controller.setLifecyclePaused(false)
            runCurrent()

            assertEquals(RemoteDesktopSessionUiState.Phase.ConnectingP2p, h.controller.uiState.value.phase)
            assertTrue(session.sentMessages.isEmpty())
            assertEquals(1, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `Paused with live binarySession then resume transitions to Live with VideoPause(false) and keyframe`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            val session = h.transport!!.openedSessions[0]
            bringToLive(session, RemoteDesktopRouteKind.LAN_DIRECT)
            session.sentMessages.clear()

            h.controller.setLifecyclePaused(true)
            assertEquals(RemoteDesktopSessionUiState.Phase.Paused, h.controller.uiState.value.phase)
            assertEquals(listOf(RemoteDesktopViewerToHostControl.VideoPause(true)), session.sentMessages.toList())
            session.sentMessages.clear()

            h.controller.setLifecyclePaused(false)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
            assertEquals(
                listOf(
                    RemoteDesktopViewerToHostControl.VideoPause(false),
                    RemoteDesktopViewerToHostControl.VideoRequestKeyframe,
                ),
                session.sentMessages.toList(),
            )
            assertEquals(1, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    // ==================== Defect 3: P2P Auto-Reconnect Backoff Across Transient Errors ====================

    @Test
    fun `P2P reconnect transient Errors continue full 1_5s 3s 6s backoff schedule and recover on final attempt`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)
            assertEquals(RemoteDesktopRouteKind.P2P, h.controller.uiState.value.routeKind)

            // Initial P2P drop -> schedules 1.5s delay (attempt #1).
            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            advanceTimeBy(1_499L)
            runCurrent()
            assertEquals(1, h.transport.openedSessions.size)

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)
            // Even though openSession() reset routeKind to null, wasP2p context is preserved.
            assertNull(h.controller.uiState.value.routeKind)

            // Attempt #1 fails with transient non-restricted Error -> schedules 3s delay (attempt #2).
            h.transport.openedSessions[1].emit(
                RemoteDesktopBinaryInbound.Error(HostRpcException("unavailable", "Transient ICE failure")),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            advanceTimeBy(2_999L)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(3, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Attempt #2 fails with transient P2P punch Timeout wrapped as officialRelayRestrictedError -> schedules 6s delay (attempt #3).
            h.transport.openedSessions[2].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.TIMEOUT),
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            advanceTimeBy(5_999L)
            runCurrent()
            assertEquals(3, h.transport.openedSessions.size)

            advanceTimeBy(1L)
            runCurrent()
            assertEquals(4, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Attempt #3 succeeds -> Live!
            bringToLive(h.transport.openedSessions[3], RemoteDesktopRouteKind.P2P)
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
            assertEquals(RemoteDesktopRouteKind.P2P, h.controller.uiState.value.routeKind)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `P2P reconnect exhausting all 3 transient ICE_FAILED attempts enters Restricted with final p2pReason and stops retrying`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)

            // Trigger initial drop -> attempt #1 after 1.5s.
            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()

            // Attempt #1 (1.5s) fails with ICE_FAILED.
            advanceTimeBy(1_500L)
            runCurrent()
            assertEquals(2, h.transport.openedSessions.size)
            h.transport.openedSessions[1].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED),
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Attempt #2 (3.0s) fails with TIMEOUT.
            advanceTimeBy(3_000L)
            runCurrent()
            assertEquals(3, h.transport.openedSessions.size)
            h.transport.openedSessions[2].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.TIMEOUT),
                ),
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Attempt #3 (6.0s) fails with ICE_FAILED -> backoff exhausted -> enters Restricted preserving ICE_FAILED.
            advanceTimeBy(6_000L)
            runCurrent()
            assertEquals(4, h.transport.openedSessions.size)
            h.transport.openedSessions[3].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED),
                ),
            )
            runCurrent()

            val restricted = h.controller.uiState.value.phase as? RemoteDesktopSessionUiState.Phase.Restricted
            assertTrue(restricted != null, "Expected Restricted phase, got ${h.controller.uiState.value.phase}")
            assertEquals(P2pFailureReason.ICE_FAILED, restricted!!.p2pReason)

            // No further retries after exhaustion.
            advanceTimeBy(60_000L)
            runCurrent()
            assertEquals(4, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `P2P reconnect exhausting all 3 transient non-restricted Errors enters Failed and stops retrying`() = runTest {
        val h = createHarness(blockedRdRelay = false)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)

            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()

            for ((attemptIdx, delayMs) in RemoteDesktopSessionController.P2P_RECONNECT_DELAYS_MS.withIndex()) {
                advanceTimeBy(delayMs)
                runCurrent()
                val session = h.transport.openedSessions[attemptIdx + 1]
                session.emit(
                    RemoteDesktopBinaryInbound.Error(HostRpcException("unavailable", "Dial failed #$attemptIdx")),
                )
                runCurrent()
            }

            assertEquals(4, h.transport.openedSessions.size)
            assertEquals(RemoteDesktopSessionUiState.Phase.Failed("Dial failed #2"), h.controller.uiState.value.phase)

            advanceTimeBy(60_000L)
            runCurrent()
            assertEquals(4, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `P2P reconnect immediately stops on terminal permission_denied forbidden or official-relay restriction Errors`() = runTest {
        val terminalErrors = listOf(
            HostRpcException("permission_denied", "Screen Recording permission revoked"),
            HostRpcException("forbidden", "Account removed"),
            ClientDataLane.officialRelayRestrictedError(p2pReason = null),
            ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED),
            ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.SYMMETRIC_NAT),
            ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UDP_BLOCKED),
            ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.RATE_LIMITED, retryAfterMs = 30_000),
        )

        for (terminalError in terminalErrors) {
            val h = createHarness(blockedRdRelay = true)
            try {
                h.controller.start()
                runCurrent()
                bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)

                h.transport.openedSessions[0].emit(
                    RemoteDesktopBinaryInbound.Closed(
                        reason = null,
                        transportDropped = true,
                        routeKind = RemoteDesktopRouteKind.P2P,
                    ),
                )
                runCurrent()

                // First retry attempt (1.5s) receives a terminal error.
                advanceTimeBy(1_500L)
                runCurrent()
                assertEquals(2, h.transport.openedSessions.size)
                h.transport.openedSessions[1].emit(RemoteDesktopBinaryInbound.Error(terminalError))
                runCurrent()

                if (terminalError.isOfficialRelayRestricted) {
                    val phase = h.controller.uiState.value.phase as? RemoteDesktopSessionUiState.Phase.Restricted
                    assertTrue(phase != null, "Expected Restricted for ${terminalError.code}/${terminalError.p2pReason}")
                    assertEquals(terminalError.p2pReason, phase!!.p2pReason)
                } else {
                    assertEquals(
                        RemoteDesktopSessionUiState.Phase.Failed(terminalError.message),
                        h.controller.uiState.value.phase,
                    )
                }

                // Must NOT schedule attempt #2 (3s) or #3 (6s).
                advanceTimeBy(30_000L)
                runCurrent()
                assertEquals(2, h.transport.openedSessions.size)
            } finally {
                h.tearDown()
            }
        }
    }

    @Test
    fun `ReconnectingP2p pause with still-open attempt then resume stays ReconnectingP2p and preserves backoff window`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.P2P)

            h.transport.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = RemoteDesktopRouteKind.P2P,
                ),
            )
            runCurrent()
            advanceTimeBy(1_500L)
            runCurrent()
            val attempt1 = h.transport.openedSessions[1]
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            // Pause & resume while attempt #1 is still open and dialing.
            h.controller.setLifecyclePaused(true)
            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)
            assertTrue(attempt1.sentMessages.isEmpty())
            assertEquals(2, h.transport.openedSessions.size)

            // Attempt #1 now fails transiently -> must still schedule attempt #2 after 3s.
            attempt1.emit(RemoteDesktopBinaryInbound.Error(HostRpcException("timeout", "ICE timed out")))
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.ReconnectingP2p, h.controller.uiState.value.phase)

            advanceTimeBy(3_000L)
            runCurrent()
            assertEquals(3, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `initial connect transient Error fails immediately without P2P backoff`() = runTest {
        val h = createHarness(blockedRdRelay = true)
        try {
            h.controller.start()
            runCurrent()
            h.transport!!.openedSessions[0].emit(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED),
                ),
            )
            runCurrent()
            val restricted = h.controller.uiState.value.phase as? RemoteDesktopSessionUiState.Phase.Restricted
            assertTrue(restricted != null)
            assertEquals(P2pFailureReason.ICE_FAILED, restricted!!.p2pReason)

            advanceTimeBy(30_000L)
            runCurrent()
            assertEquals(1, h.transport.openedSessions.size)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `isRetryableTransientError classifies transient vs terminal errors accurately`() {
        assertTrue(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("unavailable", "dial failed")))
        assertTrue(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("timeout", "lane.ack timeout")))
        assertTrue(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("host_offline", "offline")))
        assertTrue(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("busy", "busy")))
        assertTrue(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.ICE_FAILED),
            ),
        )
        assertTrue(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.TIMEOUT),
            ),
        )
        assertTrue(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.CLOSED),
            ),
        )

        assertFalse(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("forbidden", "forbidden")))
        assertFalse(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("permission_denied", "no perms")))
        assertFalse(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("unauthorized", "bad token")))
        assertFalse(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("unsupported", "unsupported")))
        assertFalse(RemoteDesktopSessionController.isRetryableTransientError(HostRpcException("disabled", "disabled")))
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                HostRpcException("internal", "denied", reason = "permission_lost"),
            ),
        )
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = null),
            ),
        )
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED),
            ),
        )
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.SYMMETRIC_NAT),
            ),
        )
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UDP_BLOCKED),
            ),
        )
        assertFalse(
            RemoteDesktopSessionController.isRetryableTransientError(
                ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.RATE_LIMITED, retryAfterMs = 10_000),
            ),
        )
    }

    // ==================== Host Notices ====================

    private fun TestScope.notify(h: ControllerHarness, code: String, message: String = "") {
        h.transport!!.openedSessions[0].emit(
            RemoteDesktopBinaryInbound.Control(RemoteDesktopHostToViewerControl.Notice(code = code, message = message)),
        )
        runCurrent()
    }

    @Test
    fun `an unknown notice shows none of the sent text and leaves by itself`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.DIRECT)

            notify(h, "from_a_newer_host", "Sent by the program.")
            val shown = h.controller.uiState.value.noticeMessage
            assertFalse(shown.isNullOrBlank())
            assertFalse(shown!!.contains("Sent by the program.") || shown.contains("from_a_newer_host"))

            advanceTimeBy(9_999L)
            runCurrent()
            assertEquals("from_a_newer_host", h.controller.uiState.value.noticeCode)
            advanceTimeBy(1L)
            runCurrent()
            assertNull(h.controller.uiState.value.noticeCode)
            assertNull(h.controller.uiState.value.noticeMessage)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `the end of an unknown notice leaves later notices alone`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.DIRECT)

            // A known one takes its place and stays until it is ended.
            notify(h, "from_a_newer_host", "Sent by the program.")
            notify(h, "display_waiting", "Sent by the program.")
            advanceTimeBy(30_000L)
            runCurrent()
            assertEquals("display_waiting", h.controller.uiState.value.noticeCode)
            notify(h, "from_a_newer_host", "Sent by the program.")
            assertEquals("display_waiting", h.controller.uiState.value.noticeCode)
            notify(h, "display_ready")
            assertNull(h.controller.uiState.value.noticeCode)

            // Closed by hand and sent again, it has its whole time.
            notify(h, "from_a_newer_host", "Sent by the program.")
            advanceTimeBy(6_000L)
            h.controller.dismissNotice()
            notify(h, "from_a_newer_host", "Sent by the program.")
            advanceTimeBy(6_000L)
            runCurrent()
            assertEquals("from_a_newer_host", h.controller.uiState.value.noticeCode)
        } finally {
            h.tearDown()
        }
    }

    @Test
    fun `a picture takes away the wait for it and nothing else`() {
        val live = RemoteDesktopSessionUiState(hasRenderedVideo = true)
        // The computer says no end of the wait, and the picture was there before it.
        val shown = live.copy(noticeCode = "display_waiting", noticeMessage = "Waiting").withPicture()
        assertNull(shown.noticeCode)
        assertNull(shown.noticeMessage)
        val locked = live.copy(noticeCode = "screen_locked", noticeMessage = "Locked")
        assertEquals(locked, locked.withPicture())
        // A computer that sends no notices: a picture changes nothing.
        assertEquals(live, live.withPicture())
        assertEquals(live, RemoteDesktopSessionUiState().withPicture())
    }

    @Test
    fun `a computer that sends no notice of a wait shows none`() = runTest {
        val h = createHarness()
        try {
            h.controller.start()
            runCurrent()
            bringToLive(h.transport!!.openedSessions[0], RemoteDesktopRouteKind.DIRECT)
            advanceTimeBy(30_000L)
            runCurrent()
            assertNull(h.controller.uiState.value.noticeCode)
            assertNull(h.controller.uiState.value.noticeMessage)
        } finally {
            h.tearDown()
        }
    }

    // ==================== Legacy RPC Lifecycle Parity ====================

    @Test
    fun `legacy RPC connecting pause then retryable failure then resume reconnects`() = runTest {
        val open1 = CompletableDeferred<JsonElement>()
        val open2 = CompletableDeferred<JsonElement>()
        val channel = FakeHostChannel().handle("remoteDesktop.open") { call, _ ->
            when (call) {
                1 -> open1.await()
                else -> open2.await()
            }
        }
        val h = createHarness(useBinaryTransport = false, channel = channel)
        try {
            h.controller.start()
            runCurrent()
            assertEquals(1, channel.count("remoteDesktop.open"))
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)

            // Pause and resume while open1 is still in flight -> must stay Connecting.
            h.controller.setLifecyclePaused(true)
            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)
            assertEquals(1, channel.count("remoteDesktop.open"))

            // Pause again, then open1 fails transiently while backgrounded -> resume must trigger open2.
            h.controller.setLifecyclePaused(true)
            open1.completeExceptionally(HostRpcException("unavailable", "Temporary RPC failure"))
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Connecting, h.controller.uiState.value.phase)

            h.controller.setLifecyclePaused(false)
            runCurrent()
            assertEquals(2, channel.count("remoteDesktop.open"))

            open2.complete(
                buildJsonObject {
                    put("viewerId", "legacy_v2")
                    put("mode", "control")
                    put("displays", buildJsonArray {})
                    put("activeDisplayIndex", 0)
                    put("codec", "h264")
                    put("hardwareEncoder", true)
                    put("width", 1920)
                    put("height", 1080)
                },
            )
            runCurrent()
            assertEquals(RemoteDesktopSessionUiState.Phase.Live, h.controller.uiState.value.phase)
            assertEquals("legacy_v2", h.controller.uiState.value.viewerId)
        } finally {
            h.tearDown()
        }
    }
}
