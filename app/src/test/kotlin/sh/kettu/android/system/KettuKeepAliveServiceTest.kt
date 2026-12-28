package cn.sparkon.tutti.system

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.ClientInfo
import sh.kettu.kit.remote.ConnectionState
import sh.kettu.kit.remote.DirectAddress
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.MemoryTransport
import sh.kettu.kit.remote.NoiseChannel
import sh.kettu.kit.remote.NoiseHandshake
import sh.kettu.kit.remote.NoiseKeyPair
import sh.kettu.kit.remote.NoisePattern
import sh.kettu.kit.remote.PROTOCOL_VERSION
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.pongMessage
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Unit tests for background keep-alive policy, state machine foreground-service contract safety,
 * and HostModel -> RemoteChannel background keep-alive lifecycle bridging.
 */
class KettuKeepAliveServiceTest {

    @Test
    fun `KeepAlivePolicy shouldRun enforces notifications, feature toggle, background, active work, and manual stop`() {
        assertTrue(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = true,
                hasNotificationPermission = true,
                inBackground = true,
                runningSessions = 1,
                waitingRequests = 0,
            ),
        )
        assertTrue(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = true,
                hasNotificationPermission = true,
                inBackground = true,
                runningSessions = 0,
                waitingRequests = 2,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = true,
                hasNotificationPermission = true,
                inBackground = true,
                runningSessions = 1,
                waitingRequests = 0,
                manuallyStopped = true,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = false,
                hasNotificationPermission = true,
                inBackground = true,
                runningSessions = 1,
                waitingRequests = 0,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = true,
                hasNotificationPermission = true,
                inBackground = false,
                runningSessions = 1,
                waitingRequests = 0,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldRun(
                notificationsEnabled = true,
                featureEnabled = true,
                hasNotificationPermission = true,
                inBackground = true,
                runningSessions = 0,
                waitingRequests = 0,
            ),
        )
    }

    @Test
    fun `KeepAlivePolicy per-host eligibility respects offline grace window and isolates idle hosts`() {
        val now = 200_000L
        assertFalse(
            KeepAlivePolicy.isHostEligibleForBackgroundKeepAlive(
                hasLiveListsSnapshot = false,
                isOnline = true,
                disconnectedAtMs = null,
                nowMs = now,
            ),
        )
        assertTrue(
            KeepAlivePolicy.isHostEligibleForBackgroundKeepAlive(
                hasLiveListsSnapshot = true,
                isOnline = true,
                disconnectedAtMs = null,
                nowMs = now,
            ),
        )
        assertTrue(
            KeepAlivePolicy.isHostEligibleForBackgroundKeepAlive(
                hasLiveListsSnapshot = true,
                isOnline = false,
                disconnectedAtMs = now - 30_000L,
                nowMs = now,
                offlineGraceMs = 120_000L,
            ),
        )
        assertFalse(
            KeepAlivePolicy.isHostEligibleForBackgroundKeepAlive(
                hasLiveListsSnapshot = true,
                isOnline = false,
                disconnectedAtMs = now - 120_000L,
                nowMs = now,
                offlineGraceMs = 120_000L,
            ),
        )

        // Running host keeps background channel active; idle sibling host does not.
        assertTrue(
            KeepAlivePolicy.shouldKeepHostConnectedInBackground(
                featureEnabled = true,
                hostRunningSessions = 1,
                hostWaitingRequests = 0,
                hostEligible = true,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldKeepHostConnectedInBackground(
                featureEnabled = true,
                hostRunningSessions = 0,
                hostWaitingRequests = 0,
                hostEligible = true,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldKeepHostConnectedInBackground(
                featureEnabled = true,
                hostRunningSessions = 1,
                hostWaitingRequests = 0,
                hostEligible = true,
                manuallyStopped = true,
            ),
        )
        assertFalse(
            KeepAlivePolicy.shouldKeepHostConnectedInBackground(
                featureEnabled = false,
                hostRunningSessions = 1,
                hostWaitingRequests = 0,
                hostEligible = true,
            ),
        )
    }

    @Test
    fun `KeepAlivePolicy nextOfflineGraceExpiryDelayMs picks earliest active background deadline`() {
        val now = 500_000L
        assertNull(
            KeepAlivePolicy.nextOfflineGraceExpiryDelayMs(
                featureEnabled = true,
                manuallyStopped = false,
                inBackground = false,
                offlineDisconnectedAtMs = listOf(now - 10_000L),
                nowMs = now,
                offlineGraceMs = 120_000L,
            ),
        )
        assertNull(
            KeepAlivePolicy.nextOfflineGraceExpiryDelayMs(
                featureEnabled = true,
                manuallyStopped = true,
                inBackground = true,
                offlineDisconnectedAtMs = listOf(now - 10_000L),
                nowMs = now,
                offlineGraceMs = 120_000L,
            ),
        )
        assertEquals(
            40_000L,
            KeepAlivePolicy.nextOfflineGraceExpiryDelayMs(
                featureEnabled = true,
                manuallyStopped = false,
                inBackground = true,
                offlineDisconnectedAtMs = listOf(now - 150_000L, now - 80_000L, now - 20_000L),
                nowMs = now,
                offlineGraceMs = 120_000L,
            ),
        )
    }

    @Test
    fun `KeepAliveStateMachine satisfies foreground-service contract on cancel-before-startCommand`() {
        val sm = KeepAliveStateMachine()
        val start = sm.sync(shouldRun = true, allowStart = true, runningCount = 1, waitingCount = 0)
        assertEquals(KeepAliveSyncAction.StartService(runningCount = 1, waitingCount = 0), start)

        // User returns to foreground before onStartCommand runs.
        val cancel = sm.sync(shouldRun = false, allowStart = false, runningCount = 0, waitingCount = 0)
        assertEquals(KeepAliveSyncAction.NoOp, cancel)

        // When dispatched via startForegroundService() fallback, StopSelf must satisfy the FGS contract first.
        val cmdFg = sm.onServiceStartCommand(
            isStopAction = false,
            fallbackRunning = 1,
            fallbackWaiting = 0,
            startedAsForeground = true,
        )
        assertEquals(
            KeepAliveCommandAction.StopSelf(wasForeground = false, mustSatisfyForegroundContract = true),
            cmdFg,
        )
        assertEquals(KeepAliveState.Idle, sm.state)

        // When dispatched via plain startService(), StopSelf does not require startForeground().
        sm.sync(shouldRun = true, allowStart = true, runningCount = 1, waitingCount = 0)
        sm.sync(shouldRun = false, allowStart = false, runningCount = 0, waitingCount = 0)
        val cmdPlain = sm.onServiceStartCommand(
            isStopAction = false,
            fallbackRunning = 1,
            fallbackWaiting = 0,
            startedAsForeground = false,
        )
        assertEquals(
            KeepAliveCommandAction.StopSelf(wasForeground = false, mustSatisfyForegroundContract = false),
            cmdPlain,
        )
    }

    @Test
    fun `KeepAliveStateMachine handles promotion success, updates, failure, and stop cleanly`() {
        val sm = KeepAliveStateMachine()
        assertEquals(
            KeepAliveSyncAction.StartService(runningCount = 1, waitingCount = 0),
            sm.sync(shouldRun = true, allowStart = true, runningCount = 1, waitingCount = 0),
        )
        assertEquals(
            KeepAliveCommandAction.PromoteToForeground(runningCount = 1, waitingCount = 0),
            sm.onServiceStartCommand(isStopAction = false, fallbackRunning = 1, fallbackWaiting = 0),
        )
        assertEquals(KeepAlivePromoteAction.KeepRunning, sm.onPromoteResult(succeeded = true))
        assertEquals(
            KeepAliveSyncAction.UpdateNotification(runningCount = 2, waitingCount = 1),
            sm.sync(shouldRun = true, allowStart = false, runningCount = 2, waitingCount = 1),
        )
        assertEquals(
            KeepAliveSyncAction.StopService,
            sm.sync(shouldRun = false, allowStart = false, runningCount = 0, waitingCount = 0),
        )
        assertEquals(KeepAliveState.Idle, sm.state)

        // Promotion failure resets state to Idle cleanly.
        sm.sync(shouldRun = true, allowStart = true, runningCount = 1, waitingCount = 0)
        sm.onServiceStartCommand(isStopAction = false, fallbackRunning = 1, fallbackWaiting = 0)
        assertEquals(
            KeepAlivePromoteAction.StopSelf(wasForeground = false),
            sm.onPromoteResult(succeeded = false),
        )
        assertEquals(KeepAliveState.Idle, sm.state)
    }

    @Test
    fun `HostModel bridges background keepalive to RemoteChannel and resumes foreground without reconnecting`() = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.77", 42420)
        val knownHost = KnownHost(
            name = "KeepAliveHost",
            publicKey = hostKey.publicKey,
            addresses = listOf(directAddr),
        )
        val connectionCount = AtomicInteger(0)
        val firstServerTransport = AtomicReference<MemoryTransport?>(null)
        val secondConnectionPinged = CompletableDeferred<Unit>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val remote = RemoteChannel(
            host = knownHost,
            client = ClientInfo(version = "0.0.37"),
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 1_500L,
                backoffMs = 20L,
                maxBackoffMs = 60L,
                quietMs = 80L,
                answerMs = 2_000L,
                waitingQuietMs = 60L,
                waitingAnswerMs = 1_000L,
                hostSilenceMs = 500L,
            ),
            connect = {
                val idx = connectionCount.incrementAndGet()
                val (cMem, sMem) = MemoryTransport.pair()
                if (idx == 1) firstServerTransport.set(sMem)
                val job = launch(Dispatchers.Default) {
                    try {
                        val hs = NoiseHandshake(
                            pattern = NoisePattern.IK,
                            role = NoiseHandshake.Role.Responder { true },
                            staticKey = hostKey,
                        )
                        hs.readMessage(sMem.receive())
                        sMem.send(hs.writeMessage())
                        val ch = NoiseChannel(hs.split())
                        fun sendJson(obj: JsonObject) {
                            for (frame in ch.seal(NoiseChannel.Message.Json(obj))) sMem.send(frame)
                        }
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        val isResume = hello.value.obj("resume") != null
                        val welcome = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                        welcome["type"] = JsonPrimitive("welcome")
                        welcome["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
                        welcome["host"] = jsonObj("name" to "KeepAliveHost", "platform" to "win32", "version" to "0.1.77")
                        welcome["features"] = JsonArray(emptyList())
                        welcome["terminal"] = JsonPrimitive(false)
                        welcome["addresses"] = JsonArray(listOf(jsonObj("host" to directAddr.host, "port" to directAddr.port)))
                        welcome["resume"] = JsonPrimitive("tok_hm_$idx")
                        if (isResume) welcome["resumed"] = jsonObj("request" to 0)
                        sendJson(JsonObject(welcome))

                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            when (msg.value.str("type")) {
                                "ping" -> {
                                    sendJson(pongMessage())
                                    if (idx == 2) secondConnectionPinged.complete(Unit)
                                }
                                "request" -> {
                                    val wireId = msg.value.int("id")!!
                                    val method = msg.value.str("method")
                                    val result = when (method) {
                                        "sessions.list" -> jsonObj("sessions" to JsonArray(emptyList()))
                                        "projects.list" -> jsonObj("projects" to JsonArray(emptyList()))
                                        "agents.list" -> jsonObj("agents" to JsonArray(emptyList()))
                                        "tasks.list" -> jsonObj("tasks" to JsonArray(emptyList()))
                                        else -> jsonObj("ok" to true)
                                    }
                                    sendJson(jsonObj("type" to "response", "id" to wireId, "result" to result))
                                }
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )
        val hostModel = HostModel(
            knownHost = knownHost,
            channel = remote,
            deviceCache = null,
            dispatcher = Dispatchers.Unconfined,
        )

        try {
            remote.start()
            withTimeout(10_000L) {
                remote.connectionState.first { it is ConnectionState.Online }
                // HostModel handles the channel message independently of the transport StateFlow.
                hostModel.state.first { it.linkVisual == HostLinkVisual.Online }
            }
            assertEquals(HostLinkVisual.Online, hostModel.state.value.linkVisual)
            assertEquals(1, connectionCount.get())

            // Active running session enables background keepalive on HostModel -> RemoteChannel.
            hostModel.setBackgroundKeepAlive(true)
            hostModel.onEnterBackground()

            // Drop the underlying transport while backgrounded; RemoteChannel must reconnect in background.
            firstServerTransport.get()?.close()
            withTimeout(10_000L) {
                while (connectionCount.get() < 2) delay(15L)
                secondConnectionPinged.await()
                hostModel.state.first { it.linkVisual == HostLinkVisual.Online }
            }
            assertEquals(ConnectionState.Online, remote.connectionState.value)
            assertEquals(HostLinkVisual.Online, hostModel.state.value.linkVisual)

            // Returning to foreground keeps connection #2 alive without tearing it down.
            hostModel.onEnterForeground(forceRefresh = false)
            delay(200L)
            assertEquals(2, connectionCount.get())
            assertEquals(ConnectionState.Online, remote.connectionState.value)
            assertEquals(HostLinkVisual.Online, hostModel.state.value.linkVisual)
        } finally {
            hostModel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }
}
