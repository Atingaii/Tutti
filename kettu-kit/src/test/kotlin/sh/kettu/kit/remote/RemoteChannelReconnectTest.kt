package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.onSubscription
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.OkHttpClient
import okhttp3.Protocol
import okhttp3.Request
import okhttp3.Response
import okhttp3.WebSocket
import okhttp3.WebSocketListener
import okio.ByteString
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.io.IOException
import java.net.InetAddress
import java.net.ServerSocket
import java.util.Collections
import java.util.concurrent.TimeUnit
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import javax.net.ssl.SSLHandshakeException

/**
 * Regression suite covering Android reconnect bugs and failure diagnostics:
 * - Standby promotion transport handoff (must not close promoted socket)
 * - Foreground/background wakeup race (must not lose wakeup and hang runLoop)
 * - Doze monotonic clock advance (closes stale socket or probes half-open socket on resume)
 * - Route comparison/move cancellation safety (must not deadlock serveLoop)
 * - OkHttpRelaySocket unopened cancellation and I/O error classification
 * - Token refresh failure vs signed-out classification and 4401 retry
 * - Preserving fast relay verdict when a black-hole direct IP times out
 * - Interrupting stalled pre-handshake attempts on networkChanged()/retry()
 * - Recoverable manual retry after OTHER_ACCOUNT vs permanent block after REMOVED
 * - Cancellable OkHttp calls and RelayRegionService concurrent refused token tracking
 */
class RemoteChannelReconnectTest {

    private val testClient = ClientInfo(kind = "android", version = "0.0.4", platform = "android 15", account = "acct_1")

    private fun testHost(
        hostKey: NoiseKeyPair,
        addresses: List<DirectAddress> = emptyList(),
        relay: HostRelay? = null,
    ): KnownHost = KnownHost(
        name = "Test Mac",
        publicKey = hostKey.publicKey,
        addresses = addresses,
        platform = "darwin",
        version = "0.1.25",
        relay = relay,
    )

    private fun welcomeJson(
        resumeToken: String? = "resume_tok_1",
        resumedRequest: Int? = null,
        features: List<String> = listOf(STANDBY_FEATURE),
        account: String? = "acct_1",
        relay: HostRelay? = null,
    ): JsonObject {
        val map = LinkedHashMap<String, JsonElement>()
        map["type"] = JsonPrimitive("welcome")
        map["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
        map["host"] = jsonObj("name" to "Test Mac", "platform" to "darwin", "version" to "0.1.25")
        map["features"] = JsonArray(features.map { JsonPrimitive(it) })
        map["terminal"] = JsonPrimitive(true)
        map["addresses"] = JsonArray(emptyList())
        if (relay != null) {
            map["relay"] = jsonObj(
                "id" to relay.id,
                "urls" to JsonArray(relay.urls.map { JsonPrimitive(it) }),
            )
        }
        if (account != null) map["account"] = JsonPrimitive(account)
        if (resumeToken != null) map["resume"] = JsonPrimitive(resumeToken)
        if (resumedRequest != null) map["resumed"] = jsonObj("request" to resumedRequest)
        return JsonObject(map)
    }

    private suspend fun acceptHostHandshake(
        serverTransport: Transport,
        hostKey: NoiseKeyPair,
    ): NoiseChannel {
        val hs = NoiseHandshake(
            pattern = NoisePattern.IK,
            role = NoiseHandshake.Role.Responder { true },
            staticKey = hostKey,
        )
        hs.readMessage(serverTransport.receive())
        serverTransport.send(hs.writeMessage())
        return NoiseChannel(hs.split())
    }

    private fun sendJson(transport: Transport, channel: NoiseChannel, payload: JsonObject) {
        for (frame in channel.seal(NoiseChannel.Message.Json(payload))) {
            transport.send(frame)
        }
    }

    private class MemoryRelaySocket(
        private val mem: MemoryTransport,
        private val closeOnReceive: RelaySocketClosedException? = null,
        private val openError: Throwable? = null,
        private val openDelayMs: Long = 0L,
    ) : RelaySocket {
        private var joinedSent = false
        val closed = AtomicBoolean(false)

        override suspend fun open() {
            if (openDelayMs > 0L) delay(openDelayMs)
            openError?.let { throw it }
        }

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Data) {
                mem.send(message.data)
            }
        }

        override suspend fun receive(): RelaySocketMessage {
            closeOnReceive?.let { throw it }
            if (!joinedSent) {
                joinedSent = true
                return RelaySocketMessage.Text("""{"type":"joined"}""")
            }
            return try {
                RelaySocketMessage.Data(mem.receive())
            } catch (_: Throwable) {
                throw RelaySocketClosedException(1000)
            }
        }

        override suspend fun drained(below: Int) = mem.drained(below)

        override fun close() {
            closed.set(true)
            mem.close()
        }
    }

    @Test
    fun `AsideConnection promote keeps HandoffTransport open and preserves frame order`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val (clientMem, serverMem) = MemoryTransport.pair()
        val handoff = HandoffTransport(clientMem)

        val serverDeferred = async(Dispatchers.Default) {
            acceptHostHandshake(serverMem, hostKey)
        }
        val hs = NoiseHandshake(
            pattern = NoisePattern.IK,
            role = NoiseHandshake.Role.Initiator(hostKey.publicKey),
            staticKey = deviceKey,
        )
        handoff.send(hs.writeMessage())
        hs.readMessage(handoff.receive())
        val clientChannel = NoiseChannel(hs.split())
        val serverChannel = serverDeferred.await()

        val standing = CompletableDeferred<Unit>()
        val aside = AsideConnection(
            transport = handoff,
            channel = clientChannel,
            reach = HostReach.Relay(Relay.MAIN, null),
            quietMs = 10_000L,
            answerMs = 5_000L,
        ) { _, event ->
            if (event is AsideConnection.Event.StandingBy) {
                standing.complete(Unit)
            }
        }

        sendJson(serverMem, serverChannel, jsonObj("type" to "standby"))
        withTimeout(15_000L) { standing.await() }
        assertTrue(aside.isStanding)

        val promoted = aside.promote(received = 3)
        assertNotNull(promoted, "promote() must return the live HandoffTransport and NoiseChannel")
        val (promotedTransport, promotedChannel) = promoted!!
        assertFalse(clientMem.isClosed, "Promoting standby must never close the underlying transport")

        // Server receives standby.promote and responds with pong + welcome on the same connection.
        val promoteFrame = withTimeout(15_000L) { serverMem.receive() }
        val promoteMsg = serverChannel.open(promoteFrame) as NoiseChannel.Message.Json
        assertEquals("standby.promote", promoteMsg.value.str("type"))
        assertEquals(3, promoteMsg.value.int("received"))

        sendJson(serverMem, serverChannel, pongMessage())
        sendJson(serverMem, serverChannel, welcomeJson(resumeToken = "resume_tok_2", resumedRequest = 0))

        val firstMsg = promotedChannel.open(withTimeout(15_000L) { promotedTransport.receive() }) as NoiseChannel.Message.Json
        val secondMsg = promotedChannel.open(withTimeout(15_000L) { promotedTransport.receive() }) as NoiseChannel.Message.Json
        assertEquals("pong", firstMsg.value.str("type"))
        assertEquals("welcome", secondMsg.value.str("type"))
        assertEquals("resume_tok_2", Welcome.fromJson(secondMsg.value)?.resume)

        promotedTransport.close()
        serverMem.close()
    }

    @Test
    fun `RemoteChannel seamlessly promotes standby relay after brief direct disconnect and serves RPC`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
        val directAddr = DirectAddress("192.168.1.50", 42420)
        val host = testHost(
            hostKey = hostKey,
            addresses = listOf(directAddr),
            relay = hostRelay,
        )

        val directServerRef = CompletableDeferred<Pair<MemoryTransport, NoiseChannel>>()
        val directOnline = AtomicBoolean(false)
        val standbyReady = CompletableDeferred<Unit>()
        val directAllow = AtomicBoolean(true)

        val serverJob = launch(Dispatchers.Default) {
            val (directServer, directCh) = directServerRef.await()
            val helloMsg = directCh.open(directServer.receive()) as NoiseChannel.Message.Json
            assertEquals("hello", helloMsg.value.str("type"))
            sendJson(directServer, directCh, welcomeJson(resumeToken = "tok_initial", relay = hostRelay))
        }

        val relaySocketsOpened = AtomicInteger(0)
        val relayServerJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { "relay_tok" },
                open = { _, _ ->
                    relaySocketsOpened.incrementAndGet()
                    val (cMem, sMem) = MemoryTransport.pair()
                    val job = launch(Dispatchers.Default) {
                        try {
                            val ch = acceptHostHandshake(sMem, hostKey)
                            val first = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            if (first.value.str("standby") == "join") {
                                sendJson(sMem, ch, jsonObj("type" to "standby"))
                                standbyReady.complete(Unit)
                                while (true) {
                                    val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                    when (msg.value.str("type")) {
                                        "standby.promote" -> {
                                            sendJson(
                                                sMem,
                                                ch,
                                                welcomeJson(
                                                    resumeToken = "tok_promoted",
                                                    resumedRequest = 0,
                                                    relay = hostRelay,
                                                ),
                                            )
                                        }
                                        "request" -> {
                                            val id = msg.value.int("id")!!
                                            sendJson(
                                                sMem,
                                                ch,
                                                jsonObj("type" to "response", "id" to id, "result" to jsonObj("ok" to true)),
                                            )
                                        }
                                        "ping" -> sendJson(sMem, ch, pongMessage())
                                    }
                                }
                            }
                        } catch (_: Throwable) {
                        }
                    }
                    relayServerJobs.add(job)
                    // Delay initial relay race slightly so direct LAN deterministically wins first,
                    // then subsequent standby join opens immediately.
                    MemoryRelaySocket(cMem, openDelayMs = if (directOnline.get()) 0L else 120L)
                },
            ),
            timing = RemoteChannel.Timing(
                attemptMs = 2_000L,
                reconnectingMs = 1_500L,
                backoffMs = 50L,
                maxBackoffMs = 200L,
            ),
            connect = {
                if (!directAllow.get()) throw IOException("direct down")
                val (cMem, sMem) = MemoryTransport.pair()
                launch(Dispatchers.Default) {
                    val ch = acceptHostHandshake(sMem, hostKey)
                    directServerRef.complete(sMem to ch)
                }
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(15_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            directOnline.set(true)
            assertTrue(channel.reachState.value is HostReach.Direct)
            serverJob.join()
            withTimeout(15_000L) { standbyReady.await() }
            // Wait until RemoteChannel has registered the standby connection.
            withTimeout(15_000L) {
                while (!channel.hasStandby) delay(10L)
            }

            // Simulate a brief direct-LAN drop while direct is unavailable; standby must take over.
            directAllow.set(false)
            directServerRef.await().first.close()

            withTimeout(15_000L) { channel.reachState.first { it is HostReach.Relay } }
            assertEquals(ConnectionState.Online, channel.connectionState.value)

            val rpcResp = withTimeout(15_000L) { channel.request("test.ping", jsonObj()) }
            assertEquals(true, (rpcResp as? JsonObject)?.get("ok")?.let { it.toString() == "true" })
        } finally {
            channel.stop()
            relayServerJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `rapid foreground-background transitions never lose wakeup and reconnect cleanly`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.51", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))

        val allowConnect = AtomicBoolean(false)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 400L,
                backoffMs = 30L,
                maxBackoffMs = 60L,
            ),
            connect = {
                if (!allowConnect.get()) throw IOException("offline")
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        sendJson(sMem, ch, welcomeJson(resumeToken = "tok_fg"))
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            if (msg.value.str("type") == "ping") sendJson(sMem, ch, pongMessage())
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )

        try {
            channel.start()
            // Rapidly toggle background/foreground across many cycles while disconnected to stress
            // the sleepInterruptible wakeGeneration check against lost wakeups.
            repeat(25) {
                channel.setForeground(false)
                delay(2L)
                channel.setForeground(true)
            }
            allowConnect.set(true)
            channel.setForeground(false)
            channel.setForeground(true)

            withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `short foreground drops keep the session and stalled resumes become visible`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val first = CompletableDeferred<MemoryTransport>()
        val waiting = CompletableDeferred<Unit>()
        val allowResume = CompletableDeferred<Unit>()
        val resumed = CompletableDeferred<MemoryTransport>()
        val attempts = AtomicInteger()
        val channel = RemoteChannel(
            host = testHost(hostKey = hostKey, addresses = listOf(DirectAddress("192.168.1.52", 42420))),
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(returningMs = 1_000L, attemptMs = 5_000L),
            connect = {
                val (client, server) = MemoryTransport.pair()
                val attempt = attempts.incrementAndGet()
                launch(Dispatchers.Default) {
                    val ch = acceptHostHandshake(server, hostKey)
                    val hello = ch.open(server.receive()) as NoiseChannel.Message.Json
                    if (attempt == 1) {
                        sendJson(server, ch, welcomeJson())
                        first.complete(server)
                    } else {
                        assertNotNull(hello.value.obj("resume"))
                        if (attempt == 2) {
                            waiting.complete(Unit)
                            allowResume.await()
                            sendJson(server, ch, welcomeJson(resumedRequest = 0))
                            ch.open(server.receive())
                            resumed.complete(server)
                        }
                    }
                }
                client
            },
        )
        try {
            withTimeout(15_000L) {
                channel.start()
                channel.connectionState.first { it is ConnectionState.Online }
                first.await().close()
                waiting.await()
                assertEquals(ConnectionState.Online, channel.connectionState.value)
                allowResume.complete(Unit)
                val server = resumed.await()
                assertEquals(ConnectionState.Online, channel.connectionState.value)
                server.close()
                channel.connectionState.first { it is ConnectionState.Reconnecting }
            }
        } finally {
            allowResume.cancel()
            channel.stop()
        }
    }

    @Test
    fun `Doze clock advance probes live socket without teardown and replaces half-open sockets on foreground`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.52", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))
        val monoClock = AtomicLong(1_000L)
        val connectionCount = AtomicInteger(0)
        val answerPings = AtomicBoolean(true)
        val secondSessionReady = CompletableDeferred<Unit>()
        val healthyProbeAnswered = CompletableDeferred<Unit>()
        val staleDozePingReceived = CompletableDeferred<Unit>()
        val briefPingReceived = CompletableDeferred<Unit>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 1_500L,
                backoffMs = 30L,
                maxBackoffMs = 60L,
                hostSilenceMs = 20_000L,
                waitingQuietMs = 2_000L,
                quietMs = 10_000L,
                answerMs = 150L,
                waitingAnswerMs = 150L,
            ),
            nowMonotonicMs = { monoClock.get() },
            connect = {
                val idx = connectionCount.incrementAndGet()
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        val resumed = if (hello.value.obj("resume") != null) 0 else null
                        sendJson(sMem, ch, welcomeJson(resumeToken = "tok_$idx", resumedRequest = resumed))
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            if (idx == 2 && msg.value.str("type") == "pace") secondSessionReady.complete(Unit)
                            when (msg.value.str("type")) {
                                "ping" -> {
                                    if (idx == 1 && answerPings.get()) {
                                        sendJson(sMem, ch, pongMessage())
                                        healthyProbeAnswered.complete(Unit)
                                    } else if (idx == 1 && !answerPings.get()) {
                                        staleDozePingReceived.complete(Unit)
                                    } else {
                                        if (idx == 2) briefPingReceived.complete(Unit)
                                        if (answerPings.get()) sendJson(sMem, ch, pongMessage())
                                    }
                                }
                                "request" -> {
                                    val wireId = msg.value.int("id")!!
                                    sendJson(
                                        sMem,
                                        ch,
                                        jsonObj(
                                            "type" to "response",
                                            "id" to wireId,
                                            "result" to jsonObj("conn" to idx),
                                        ),
                                    )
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

        try {
            channel.start()
            withTimeout(15_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            assertEquals(1, withTimeout(5_000L) { channel.request("probe", jsonObj()).int("conn") })
            assertEquals(1, connectionCount.get())

            // Case A1: Silence exceeds hostSilenceMs (20s), but the peer is healthy and answers
            // the fast foreground ping -> returning to foreground must NOT tear down connection #1.
            channel.setForeground(false)
            monoClock.addAndGet(25_000L)
            channel.setForeground(true)

            withTimeout(15_000L) { healthyProbeAnswered.await() }
            // Round-trip an RPC to guarantee serveLoop() processed the pong on connection #1.
            assertEquals(1, withTimeout(5_000L) { channel.request("probe", jsonObj()).int("conn") })
            assertEquals(1, connectionCount.get())
            assertEquals(ConnectionState.Online, channel.connectionState.value)

            // Case A2: Silence exceeds hostSilenceMs (20s) on a silent/half-open peer -> fast ping
            // probe times out in waitingAnswerMs (150ms) and opens connection #2.
            answerPings.set(false)
            channel.setForeground(false)
            monoClock.addAndGet(25_000L)
            channel.setForeground(true)

            withTimeout(15_000L) { staleDozePingReceived.await() }
            monoClock.addAndGet(200L)
            answerPings.set(true)
            withTimeout(15_000L) {
                // A quiet resume can stay Online until the new handshake finishes.
                secondSessionReady.await()
                while (connectionCount.get() < 2) delay(15L)
                // Verify connection #2 completed welcome & installed session (not quiet-Online from #1).
                assertEquals(2, channel.request("probe", jsonObj()).int("conn"))
                channel.connectionState.first { it is ConnectionState.Online }
            }

            // Case B: Brief background (5s >= waitingQuietMs, < hostSilenceMs) with a half-open
            // peer that stops answering pings -> foreground immediately pings, times out in
            // answerMs (150ms), and opens fresh connection #3.
            answerPings.set(false)
            channel.setForeground(false)
            monoClock.addAndGet(5_000L)
            channel.setForeground(true)

            withTimeout(15_000L) { briefPingReceived.await() }
            monoClock.addAndGet(200L)
            answerPings.set(true)
            withTimeout(15_000L) {
                while (connectionCount.get() < 3) delay(15L)
                assertEquals(3, channel.request("probe", jsonObj()).int("conn"))
                channel.connectionState.first { it is ConnectionState.Online }
            }
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `cancelling comparePaths leaves moving and comparing clean so requests and reconnects work`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val primaryAddr = DirectAddress("192.168.1.53", 42420)
        val altAddr = DirectAddress("192.168.1.54", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(primaryAddr, altAddr))
        val altProbeStarted = CompletableDeferred<Unit>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 1_500L,
                probeMs = 5_000L,
                backoffMs = 30L,
            ),
            connect = { addr ->
                if (addr == altAddr) {
                    altProbeStarted.complete(Unit)
                    delay(10_000L)
                    throw IOException("never")
                }
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        sendJson(sMem, ch, welcomeJson(resumeToken = "tok_cmp", features = emptyList()))
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            if (msg.value.str("type") == "request") {
                                val id = msg.value.int("id")!!
                                sendJson(sMem, ch, jsonObj("type" to "response", "id" to id, "result" to jsonObj("alive" to true)))
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(15_000L) { channel.connectionState.first { it is ConnectionState.Online } }

            val compareJob = launch { channel.comparePaths() }
            withTimeout(15_000L) { altProbeStarted.await() }
            compareJob.cancel()
            compareJob.join()

            // After cancellation, channel must not be stuck holding requests or deadlocking serveLoop.
            val resp = withTimeout(15_000L) { channel.request("health.check", jsonObj()) }
            assertEquals("true", (resp as? JsonObject)?.get("alive")?.toString())
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `OkHttpRelaySocket cancels unopened upgrade and RelayDial classifies IO failure as Unreachable`(): Unit = runBlocking {
        val cancelCalls = AtomicInteger(0)
        val closeCalls = AtomicInteger(0)
        val capturedListener = CompletableDeferred<Pair<WebSocket, WebSocketListener>>()
        val fakeClient = object : OkHttpClient() {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val ws = object : WebSocket {
                    override fun request(): Request = request
                    override fun queueSize(): Long = 0L
                    override fun send(text: String): Boolean = true
                    override fun send(bytes: ByteString): Boolean = true
                    override fun close(code: Int, reason: String?): Boolean {
                        closeCalls.incrementAndGet()
                        return true
                    }

                    override fun cancel() {
                        cancelCalls.incrementAndGet()
                    }
                }
                capturedListener.complete(ws to listener)
                return ws
            }
        }

        // 1. Closing before onOpen must invoke ws.cancel(), not only ws.close(1000, null).
        val socket = OkHttpRelaySocket("wss://relay.kettu.sh/v1/hosts/test/connect", null, fakeClient)
        val openJob = launch(Dispatchers.IO) { runCatching { socket.open() } }
        withTimeout(15_000L) { capturedListener.await() }
        socket.close()
        openJob.join()
        assertTrue(cancelCalls.get() >= 1, "Unopened WebSocket close() must call ws.cancel()")
        assertEquals(0, closeCalls.get(), "Unopened WebSocket close() should not only queue graceful close")

        // 2. onFailure with IOException must preserve cause and classify as Unreachable (NOT Offline).
        val listener2 = CompletableDeferred<Pair<WebSocket, WebSocketListener>>()
        val client2 = object : OkHttpClient() {
            override fun newWebSocket(request: Request, listener: WebSocketListener): WebSocket {
                val ws = object : WebSocket {
                    override fun request(): Request = request
                    override fun queueSize(): Long = 0L
                    override fun send(text: String): Boolean = true
                    override fun send(bytes: ByteString): Boolean = true
                    override fun close(code: Int, reason: String?): Boolean = true
                    override fun cancel() = Unit
                }
                val resp = Response.Builder()
                    .request(request)
                    .protocol(Protocol.HTTP_1_1)
                    .code(101)
                    .message("Switching Protocols")
                    .build()
                listener.onOpen(ws, resp)
                listener2.complete(ws to listener)
                return ws
            }
        }
        val relaySocket2 = OkHttpRelaySocket("wss://relay.kettu.sh/v1/hosts/test/connect", null, client2)
        val dialDeferred = async {
            RelayDial.dial(
                relays = listOf(RelayEndpoint(Relay.MAIN)),
                id = Relay.hostId(ByteArray(32) { 7 }),
                token = "tok",
                timeoutMs = 2_000L,
                open = { _, _ -> relaySocket2 },
            )
        }
        val (ws2, cb2) = withTimeout(15_000L) { listener2.await() }
        cb2.onFailure(ws2, IOException("Connection reset by peer"), null)
        assertEquals(RelayDialResult.Unreachable, withTimeout(15_000L) { dialDeferred.await() })

        // 3. Pinned relay TLS failure maps to PinMismatch rather than generic Unreachable.
        val pinMismatch = RelayDial.dial(
            relays = listOf(RelayEndpoint("https://relay.example.com", pin = "AAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAAA")),
            id = Relay.hostId(ByteArray(32) { 8 }),
            token = null,
            timeoutMs = 2_000L,
            open = { _, _ ->
                MemoryRelaySocket(
                    mem = MemoryTransport.pair().first,
                    openError = SSLHandshakeException("Relay certificate SPKI fingerprint mismatch"),
                )
            },
        )
        assertEquals(RelayDialResult.PinMismatch, pinMismatch)
    }

    @Test
    fun `signed-in token failure reports TOKEN_REFRESH_FAILED and 4401 triggers token refresh retry`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val host = testHost(
            hostKey = hostKey,
            relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
        )

        // Part A: Signed in, but token() returns null due to transient network error.
        val channelA = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { null },
                isSignedIn = { true },
            ),
            timing = RemoteChannel.Timing(attemptMs = 1_000L, backoffMs = 500L),
        )
        try {
            channelA.start()
            val failed = withTimeout(15_000L) {
                channelA.connectionState.first { it is ConnectionState.Failed } as ConnectionState.Failed
            }
            assertEquals(RelayProblem.UNREACHABLE, failed.problem)
            assertEquals(ConnectionFailure.TOKEN_REFRESH_FAILED, failed.failure)
        } finally {
            channelA.stop()
        }

        // Part B: 4401 UNAUTHORIZED causes RemoteChannel to refresh token once and succeed.
        val refusedSeen = Collections.synchronizedList(mutableListOf<String?>())
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val dialCount = AtomicInteger(0)
        val channelB = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { refused ->
                    refusedSeen.add(refused)
                    if (refused == null) "stale_token" else "fresh_token"
                },
                isSignedIn = { true },
                open = { _, _ ->
                    if (dialCount.incrementAndGet() == 1) {
                        MemoryRelaySocket(
                            mem = MemoryTransport.pair().first,
                            closeOnReceive = RelaySocketClosedException(RelayRefusal.UNAUTHORIZED.closeCode),
                        )
                    } else {
                        val (cMem, sMem) = MemoryTransport.pair()
                        val job = launch(Dispatchers.Default) {
                            try {
                                val ch = acceptHostHandshake(sMem, hostKey)
                                ch.open(sMem.receive())
                                sendJson(sMem, ch, welcomeJson(resumeToken = "tok_refreshed"))
                                while (true) {
                                    ch.open(sMem.receive())
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        serverJobs.add(job)
                        MemoryRelaySocket(cMem)
                    }
                },
            ),
            timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L),
        )
        try {
            channelB.start()
            withTimeout(15_000L) { channelB.connectionState.first { it is ConnectionState.Online } }
            assertEquals(listOf(null, "stale_token"), refusedSeen)
        } finally {
            channelB.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `slow black-hole direct IP timeout preserves fast relay verdict instead of UNREACHABLE`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val host = testHost(
            hostKey = hostKey,
            addresses = listOf(DirectAddress("10.255.255.1", 42420)),
            relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
        )

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { "relay_tok" },
                open = { _, _ ->
                    // Relay immediately tells us the computer is offline (4404).
                    MemoryRelaySocket(
                        mem = MemoryTransport.pair().first,
                        closeOnReceive = RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode),
                    )
                },
            ),
            timing = RemoteChannel.Timing(
                attemptMs = 300L,
                backoffMs = 500L,
            ),
            connect = {
                // Direct IP hangs longer than attemptMs, triggering attempt timeout cancellation.
                delay(5_000L)
                throw IOException("timed out")
            },
        )
        try {
            channel.start()
            val state = withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Offline || it is ConnectionState.Failed }
            }
            assertTrue(
                state is ConnectionState.Offline,
                "Expected ConnectionState.Offline from fast 4404 relay verdict, got $state",
            )
        } finally {
            channel.stop()
        }
    }

    @Test
    fun `foreground interrupts a stale dial but leaves a fresh one alone`(): Unit = runBlocking {
        val clock = AtomicLong(1_000L)
        val attempts = AtomicInteger()
        val first = CompletableDeferred<Unit>()
        val next = CompletableDeferred<Unit>()
        val deviceKey = NoiseKeyPair.generate()
        val channel = RemoteChannel(
            host = testHost(
                hostKey = NoiseKeyPair.generate(),
                addresses = listOf(DirectAddress("192.168.1.60", 42420)),
            ),
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(attemptMs = 15_000L, waitingQuietMs = 2_000L),
            nowMonotonicMs = clock::get,
            connect = {
                if (attempts.incrementAndGet() == 1) first.complete(Unit) else next.complete(Unit)
                kotlinx.coroutines.awaitCancellation()
            },
        )
        try {
            channel.start()
            withTimeout(5_000L) { first.await() }
            channel.setForeground(false)
            clock.addAndGet(250L)
            channel.setForeground(true)
            delay(100L)
            assertEquals(1, attempts.get())

            channel.setForeground(false)
            clock.addAndGet(10_000L)
            channel.setForeground(true)
            withTimeout(2_500L) { next.await() }
            assertEquals(2, attempts.get())
        } finally {
            channel.stop()
        }
    }

    @Test
    fun `manual retry and networkChanged interrupt stalled dial and recover after OTHER_ACCOUNT`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.60", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))

        val stalledStarted = CompletableDeferred<Unit>()
        val round = AtomicInteger(0)
        val sendOtherAccount = AtomicBoolean(false)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 10_000L,
                backoffMs = 5_000L,
            ),
            connect = {
                val r = round.incrementAndGet()
                if (r == 1) {
                    // Simulate a stalled connection on a dead network that would otherwise hang 10s.
                    stalledStarted.complete(Unit)
                    delay(10_000L)
                    throw IOException("dead network")
                }
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        assertEquals("acct_1", hello.value.str("account"))
                        if (sendOtherAccount.get()) {
                            sendJson(sMem, ch, jsonObj("type" to "closing", "reason" to "other_account"))
                            sMem.close()
                        } else {
                            sendJson(sMem, ch, welcomeJson(resumeToken = "tok_recovered_$r"))
                            while (true) {
                                ch.open(sMem.receive())
                            }
                        }
                    } catch (_: Throwable) {
                    }
                }
                serverJobs.add(job)
                cMem
            },
        )

        try {
            channel.start()
            withTimeout(15_000L) { stalledStarted.await() }

            // 1. networkChanged() must cancel the 10s stalled attempt and connect immediately.
            sendOtherAccount.set(true)
            val startMs = System.currentTimeMillis()
            channel.networkChanged()
            val failedOtherAccount = withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Failed } as ConnectionState.Failed
            }
            assertEquals(ClosingReason.OTHER_ACCOUNT, failedOtherAccount.reason)
            assertTrue(
                System.currentTimeMillis() - startMs < 2_500L,
                "networkChanged() must interrupt the stalled 10s dial immediately",
            )

            // 2. Manual retry() must restart the loop after OTHER_ACCOUNT once fixed on the host.
            sendOtherAccount.set(false)
            channel.retry()
            withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `executeCancellable aborts hung HTTP request immediately on coroutine cancellation`(): Unit = runBlocking {
        ServerSocket(0, 1, InetAddress.getLoopbackAddress()).use { server ->
            val accepted = CompletableDeferred<Unit>()
            val acceptJob = launch(Dispatchers.IO) {
                runCatching {
                    val sock = server.accept()
                    accepted.complete(Unit)
                    // Hold the socket open without sending any HTTP response bytes.
                    delay(15_000L)
                    sock.close()
                }
            }
            val client = OkHttpClient.Builder()
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .build()
            val request = Request.Builder().url("http://127.0.0.1:${server.localPort}/v1").get().build()

            val callJob = launch(Dispatchers.Default) {
                try {
                    client.executeCancellable(request) { it.code }
                } catch (_: CancellationException) {
                }
            }
            withTimeout(15_000L) { accepted.await() }
            val startMs = System.currentTimeMillis()
            callJob.cancel()
            withTimeout(15_000L) { callJob.join() }
            assertTrue(
                System.currentTimeMillis() - startMs < 1_000L,
                "executeCancellable must cancel the OkHttp call promptly instead of waiting 15s",
            )
            acceptJob.cancel()
        }
    }

    @Test
    fun `RelayRegionService tracks recently refused relay tokens without polluting account accessToken`(): Unit = runBlocking {
        val accessTokenRefusedArgs = Collections.synchronizedList(mutableListOf<String?>())
        val exchangeCount = AtomicInteger(0)
        val service = RelayRegionService(
            accessToken = { refused ->
                accessTokenRefusedArgs.add(refused)
                "oauth_access_token"
            },
            exchangeRelayToken = {
                val n = exchangeCount.incrementAndGet()
                if (n == 1) {
                    RelayToken(token = "relay_jwt_1", expiresAtMs = System.currentTimeMillis() + 3_600_000L)
                } else {
                    throw IOException("temporary relay token exchange failure")
                }
            },
            fetcher = sh.kettu.kit.account.AccountHttpFetcher { req ->
                if (req.url.endsWith(Relay.INFO_PATH)) {
                    sh.kettu.kit.account.AccountHttpResponse(
                        statusCode = 200,
                        body = """{"relay":"kettu","features":["relay-tokens"]}""".toByteArray(),
                    )
                } else {
                    sh.kettu.kit.account.AccountHttpResponse(statusCode = 404, body = ByteArray(0))
                }
            },
        )
        try {
            service.setActive(true)
            val first = service.token(null)
            assertEquals("relay_jwt_1", first)

            // First rejection clears relay_jwt_1 and falls back to accessToken(null).
            val fallback1 = service.token(refused = "relay_jwt_1")
            assertEquals("oauth_access_token", fallback1)

            // A second concurrent rejection of the same already-cleared relay_jwt_1 must ALSO
            // recognize it as a relay token and pass refused = null to accessToken().
            val fallback2 = service.token(refused = "relay_jwt_1")
            assertEquals("oauth_access_token", fallback2)
            assertEquals(listOf(null, null), accessTokenRefusedArgs)
        } finally {
            service.close()
        }
    }

    @Test
    fun `protocol 4 welcome without account clears stale host accountId`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val signedInHost = testHost(
            hostKey = hostKey,
            addresses = listOf(DirectAddress("127.0.0.1", 42420)),
        ).copy(accountId = "acct_stale")

        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val channel = RemoteChannel(
            host = signedInHost,
            client = testClient,
            deviceKey = { deviceKey },
            connect = {
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        sendJson(sMem, ch, welcomeJson(account = null, resumeToken = null))
                        delay(5_000L)
                    } catch (_: Throwable) {
                    } finally {
                        sMem.close()
                    }
                }
                serverJobs += job
                cMem
            },
        )
        try {
            channel.start()
            withTimeout(15_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
            assertNull(
                channel.host.accountId,
                "Protocol 4 welcome omitting account must clear a previously stored accountId",
            )
            assertNull(channel.hostState.value.accountId)
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `background keepalive keeps heartbeat active, reconnects on transient drop, and avoids foreground teardown`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.58", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))
        val connectionCount = AtomicInteger(0)
        val resumedCount = AtomicInteger(0)
        val backgroundPingsOnFirst = AtomicInteger(0)
        val backgroundPingsOnSecond = AtomicInteger(0)
        val firstBgPingSeen = CompletableDeferred<Unit>()
        val secondBgPingSeen = CompletableDeferred<Unit>()
        val firstServerTransport = java.util.concurrent.atomic.AtomicReference<MemoryTransport?>(null)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val statesSeen = Collections.synchronizedList(mutableListOf<ConnectionState>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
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
                        val ch = acceptHostHandshake(sMem, hostKey)
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        val isResume = hello.value.obj("resume") != null
                        if (isResume) resumedCount.incrementAndGet()
                        sendJson(
                            sMem,
                            ch,
                            welcomeJson(
                                resumeToken = "tok_bg_$idx",
                                resumedRequest = if (isResume) 0 else null,
                            ),
                        )
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            when (msg.value.str("type")) {
                                "ping" -> {
                                    sendJson(sMem, ch, pongMessage())
                                    if (idx == 1 && backgroundPingsOnFirst.incrementAndGet() >= 1) {
                                        firstBgPingSeen.complete(Unit)
                                    } else if (idx == 2 && backgroundPingsOnSecond.incrementAndGet() >= 1) {
                                        secondBgPingSeen.complete(Unit)
                                    }
                                }
                                "request" -> {
                                    val wireId = msg.value.int("id")!!
                                    sendJson(
                                        sMem,
                                        ch,
                                        jsonObj(
                                            "type" to "response",
                                            "id" to wireId,
                                            "result" to jsonObj("conn" to idx),
                                        ),
                                    )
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
        val subscribed = CompletableDeferred<Unit>()
        val stateCollector = launch(Dispatchers.Default) {
            (channel.messages as SharedFlow<ChannelMessage>)
                .onSubscription { subscribed.complete(Unit) }
                .collect { msg ->
                    if (msg is ChannelMessage.State) statesSeen.add(msg.state)
                }
        }

        try {
            withTimeout(5_000L) { subscribed.await() }
            channel.start()
            withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            assertEquals(1, connectionCount.get())

            // Enable background keepalive before entering background.
            channel.setBackgroundKeepAlive(true)
            channel.setForeground(false)

            // 1. Background heartbeat keeps firing while backgrounded.
            withTimeout(5_000L) { firstBgPingSeen.await() }
            assertEquals(1, connectionCount.get())

            // 2. Simulate a transient drop in background -> channel reconnects and resumes in the
            // background without waiting for setForeground(true).
            statesSeen.clear()
            firstServerTransport.get()?.close()

            withTimeout(10_000L) {
                while (connectionCount.get() < 2) delay(15L)
                secondBgPingSeen.await()
            }
            assertEquals(1, resumedCount.get())
            assertEquals(ConnectionState.Online, channel.connectionState.value)
            assertFalse(
                statesSeen.any { it is ConnectionState.Reconnecting || it is ConnectionState.Failed || it is ConnectionState.Offline },
                "Quiet background resume must not surface Reconnecting/Failed states: $statesSeen",
            )

            // 3. Returning to foreground reuses the already-live socket without reconnecting.
            channel.setForeground(true)
            val reply = withTimeout(5_000L) { channel.request("ping.check", jsonObj()) }
            assertEquals(2, reply.int("conn"))
            assertEquals(2, connectionCount.get())
            assertEquals(ConnectionState.Online, channel.connectionState.value)
        } finally {
            stateCollector.cancel()
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `background without keepalive parks after drop until keepalive or foreground wakes it`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.59", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))
        val connectionCount = AtomicInteger(0)
        val allowConnect = AtomicBoolean(true)
        val firstServerTransport = java.util.concurrent.atomic.AtomicReference<MemoryTransport?>(null)
        val secondServerTransport = java.util.concurrent.atomic.AtomicReference<MemoryTransport?>(null)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 1_500L,
                backoffMs = 30L,
                maxBackoffMs = 60L,
                quietMs = 10_000L,
                answerMs = 2_000L,
            ),
            connect = {
                val idx = connectionCount.incrementAndGet()
                if (!allowConnect.get()) throw IOException("offline")
                val (cMem, sMem) = MemoryTransport.pair()
                if (idx == 1) firstServerTransport.set(sMem)
                if (idx == 2) secondServerTransport.set(sMem)
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                        val resumed = if (hello.value.obj("resume") != null) 0 else null
                        sendJson(sMem, ch, welcomeJson(resumeToken = "tok_park_$idx", resumedRequest = resumed))
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            when (msg.value.str("type")) {
                                "ping" -> sendJson(sMem, ch, pongMessage())
                                "request" -> {
                                    val wireId = msg.value.int("id")!!
                                    sendJson(
                                        sMem,
                                        ch,
                                        jsonObj(
                                            "type" to "response",
                                            "id" to wireId,
                                            "result" to jsonObj("conn" to idx),
                                        ),
                                    )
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

        try {
            channel.start()
            withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            assertEquals(1, withTimeout(5_000L) { channel.request("probe", jsonObj()).int("conn") })
            assertEquals(1, connectionCount.get())

            // Background WITHOUT keepalive: dropping the socket must park runLoop cleanly.
            channel.setBackgroundKeepAlive(false)
            channel.setForeground(false)
            firstServerTransport.get()?.close()
            delay(250L)
            assertEquals(1, connectionCount.get(), "Channel must stay parked in background when keepalive is disabled")

            // Enabling background keepalive while already parked immediately wakes and reconnects.
            channel.setBackgroundKeepAlive(true)
            withTimeout(10_000L) {
                while (connectionCount.get() < 2) delay(15L)
                assertEquals(2, channel.request("probe", jsonObj()).int("conn"))
                channel.connectionState.first { it is ConnectionState.Online }
            }

            // Disabling keepalive while offline/retrying in background stops further dials.
            allowConnect.set(false)
            secondServerTransport.get()?.close()
            withTimeout(5_000L) {
                while (connectionCount.get() < 3) delay(15L)
            }
            channel.setBackgroundKeepAlive(false)
            delay(150L)
            val parkedCount = connectionCount.get()
            delay(250L)
            assertEquals(parkedCount, connectionCount.get(), "Disabling background keepalive must stop background retries")

            // Returning to foreground resumes dialing and reconnects.
            allowConnect.set(true)
            channel.setForeground(true)
            withTimeout(10_000L) {
                channel.connectionState.first { it is ConnectionState.Online }
            }
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `foreground resume past hostSilenceMs preserves healthy socket when prior ping timestamp elapsed during sleep`(): Unit = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val directAddr = DirectAddress("192.168.1.60", 42420)
        val host = testHost(hostKey = hostKey, addresses = listOf(directAddr))
        val monoClock = AtomicLong(1_000L)
        val connectionCount = AtomicInteger(0)
        val pingCount = AtomicInteger(0)
        val firstPingSeen = CompletableDeferred<Unit>()
        val secondPingAnswered = CompletableDeferred<Unit>()
        val answerPings = AtomicBoolean(false)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            timing = RemoteChannel.Timing(
                attemptMs = 1_500L,
                backoffMs = 30L,
                maxBackoffMs = 60L,
                hostSilenceMs = 20_000L,
                waitingQuietMs = 2_000L,
                quietMs = 80L,
                answerMs = 5_000L,
                waitingAnswerMs = 1_000L,
            ),
            nowMonotonicMs = { monoClock.get() },
            connect = {
                val idx = connectionCount.incrementAndGet()
                val (cMem, sMem) = MemoryTransport.pair()
                val job = launch(Dispatchers.Default) {
                    try {
                        val ch = acceptHostHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        sendJson(sMem, ch, welcomeJson(resumeToken = "tok_stale_ping_$idx"))
                        while (true) {
                            val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            when (msg.value.str("type")) {
                                "ping" -> {
                                    val n = pingCount.incrementAndGet()
                                    if (n == 1) {
                                        firstPingSeen.complete(Unit)
                                    }
                                    if (answerPings.get()) {
                                        sendJson(sMem, ch, pongMessage())
                                        if (n >= 2) secondPingAnswered.complete(Unit)
                                    }
                                }
                                "request" -> {
                                    val wireId = msg.value.int("id")!!
                                    sendJson(
                                        sMem,
                                        ch,
                                        jsonObj(
                                            "type" to "response",
                                            "id" to wireId,
                                            "result" to jsonObj("conn" to idx),
                                        ),
                                    )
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

        try {
            channel.start()
            withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            assertEquals(1, withTimeout(5_000L) { channel.request("probe", jsonObj()).int("conn") })
            channel.setForeground(false)

            // Wait for keepAliveJob to send ping #1 without answering yet (simulating suspend right after ping).
            monoClock.addAndGet(100L)
            withTimeout(5_000L) { firstPingSeen.await() }

            // Simulate 25s Doze advance (> hostSilenceMs and >> waitingAnswerMs), then peer responds on wake.
            answerPings.set(true)
            monoClock.addAndGet(25_000L)
            channel.setForeground(true)

            withTimeout(5_000L) { secondPingAnswered.await() }
            assertEquals(1, withTimeout(5_000L) { channel.request("probe", jsonObj()).int("conn") })
            assertEquals(1, connectionCount.get(), "Fresh foreground probe must preserve healthy live socket")
            assertEquals(ConnectionState.Online, channel.connectionState.value)
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }
}
