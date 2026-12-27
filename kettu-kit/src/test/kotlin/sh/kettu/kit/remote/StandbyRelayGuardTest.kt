package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.util.Collections
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

class StandbyRelayGuardTest {

    private class TrackedRelaySocket(
        private val mem: MemoryTransport,
        private val openDelayMs: Long = 0L,
    ) : RelaySocket {
        private var joinedSent = false
        val closed = AtomicBoolean(false)

        override suspend fun open() {
            if (openDelayMs > 0L) delay(openDelayMs)
        }

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Data) mem.send(message.data)
        }

        override suspend fun receive(): RelaySocketMessage {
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

    private fun welcomeJson(
        relay: HostRelay?,
        account: String? = "acct_1",
        resumeToken: String = "tok_standby_guard",
    ): JsonObject {
        val map = LinkedHashMap<String, JsonElement>()
        map["type"] = JsonPrimitive("welcome")
        map["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
        map["host"] = jsonObj("name" to "GuardMac", "platform" to "darwin", "version" to "0.1.108")
        map["features"] = JsonArray(listOf(JsonPrimitive(STANDBY_FEATURE)))
        map["terminal"] = JsonPrimitive(false)
        map["addresses"] = JsonArray(emptyList())
        if (relay != null) {
            map["relay"] = jsonObj(
                "id" to relay.id,
                "urls" to JsonArray(relay.urls.map { JsonPrimitive(it) }),
            )
        }
        if (account != null) map["account"] = JsonPrimitive(account)
        map["resume"] = JsonPrimitive(resumeToken)
        return JsonObject(map)
    }

    private suspend fun acceptHandshake(server: Transport, hostKey: NoiseKeyPair): NoiseChannel {
        val hs = NoiseHandshake(
            pattern = NoisePattern.IK,
            role = NoiseHandshake.Role.Responder { true },
            staticKey = hostKey,
        )
        hs.readMessage(server.receive())
        server.send(hs.writeMessage())
        return NoiseChannel(hs.split())
    }

    private fun sendJson(transport: Transport, channel: NoiseChannel, payload: JsonObject) {
        for (frame in channel.seal(NoiseChannel.Message.Json(payload))) {
            transport.send(frame)
        }
    }

    private data class InFlightHarness(
        val channel: RemoteChannel,
        val directServer: MemoryTransport,
        val directChannel: NoiseChannel,
        val standbySocket: TrackedRelaySocket,
        val handshakeGate: CompletableDeferred<Unit>,
        val officialAllowed: AtomicBoolean,
        val signedIn: AtomicBoolean,
        val accountRef: AtomicReference<String?>,
        val cleanup: () -> Unit,
    )

    private suspend fun startWithInFlightStandby(hostAccountId: String? = "acct_1"): InFlightHarness {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
        val directAddr = DirectAddress("192.168.1.99", 42420)
        val host = KnownHost(
            name = "GuardMac",
            publicKey = hostKey.publicKey,
            addresses = listOf(directAddr),
            platform = "darwin",
            version = "0.1.108",
            relay = hostRelay,
            accountId = hostAccountId,
        )

        val officialAllowed = AtomicBoolean(true)
        val signedIn = AtomicBoolean(true)
        val accountRef = AtomicReference<String?>("acct_1")
        val directReady = CompletableDeferred<Pair<MemoryTransport, NoiseChannel>>()
        val standbyHandshakeStarted = CompletableDeferred<TrackedRelaySocket>()
        val handshakeGate = CompletableDeferred<Unit>()
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())

        val channel = RemoteChannel(
            host = host,
            clientProvider = {
                ClientInfo(
                    kind = "android",
                    version = "0.0.42",
                    platform = "android 15",
                    account = accountRef.get(),
                )
            },
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { if (signedIn.get()) "relay_tok" else null },
                allowed = { officialAllowed.get() },
                isSignedIn = { signedIn.get() },
                open = { _, _ ->
                    val (cMem, sMem) = MemoryTransport.pair()
                    val isStandbyAttempt = directReady.isCompleted
                    val socket = TrackedRelaySocket(cMem, openDelayMs = if (isStandbyAttempt) 0L else 150L)
                    val job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
                        try {
                            val hs = NoiseHandshake(
                                pattern = NoisePattern.IK,
                                role = NoiseHandshake.Role.Responder { true },
                                staticKey = hostKey,
                            )
                            hs.readMessage(sMem.receive())
                            if (isStandbyAttempt) {
                                standbyHandshakeStarted.complete(socket)
                                handshakeGate.await()
                            }
                            sMem.send(hs.writeMessage())
                            val ch = NoiseChannel(hs.split())
                            val hello = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                            if (hello.value.str("standby") == "join") {
                                sendJson(sMem, ch, jsonObj("type" to "standby"))
                                while (true) {
                                    val msg = ch.open(sMem.receive()) as NoiseChannel.Message.Json
                                    if (msg.value.str("type") == "ping") sendJson(sMem, ch, pongMessage())
                                }
                            }
                        } catch (_: Throwable) {
                        }
                    }
                    serverJobs.add(job)
                    socket
                },
            ),
            timing = RemoteChannel.Timing(
                attemptMs = 3_000L,
                reconnectingMs = 1_500L,
                backoffMs = 50L,
                maxBackoffMs = 200L,
            ),
            connect = {
                val (cMem, sMem) = MemoryTransport.pair()
                val job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
                    try {
                        val ch = acceptHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        directReady.complete(sMem to ch)
                        sendJson(sMem, ch, welcomeJson(relay = hostRelay, account = hostAccountId))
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

        channel.start()
        withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
        assertTrue(channel.reachState.value is HostReach.Direct)
        val (directServer, directCh) = withTimeout(10_000L) { directReady.await() }
        val standbySocket = withTimeout(10_000L) { standbyHandshakeStarted.await() }

        return InFlightHarness(
            channel = channel,
            directServer = directServer,
            directChannel = directCh,
            standbySocket = standbySocket,
            handshakeGate = handshakeGate,
            officialAllowed = officialAllowed,
            signedIn = signedIn,
            accountRef = accountRef,
            cleanup = {
                handshakeGate.complete(Unit)
                channel.stop()
                directServer.close()
                serverJobs.forEach { it.cancel() }
            },
        )
    }

    @Test
    fun `in-flight standby relay is closed and not installed when official relay is turned off`() = runBlocking {
        val h = startWithInFlightStandby()
        try {
            h.officialAllowed.set(false)
            h.channel.relayChanged()
            h.handshakeGate.complete(Unit)

            withTimeout(5_000L) {
                while (!h.standbySocket.closed.get()) delay(10L)
            }
            delay(80L)
            assertFalse(h.channel.hasStandby, "Standby must not be installed after official relay was turned off")
            assertEquals(ConnectionState.Online, h.channel.connectionState.value)
            assertTrue(h.channel.reachState.value is HostReach.Direct)
        } finally {
            h.cleanup()
        }
    }

    @Test
    fun `in-flight standby relay is closed and not installed when account signs out while direct stays online`() = runBlocking {
        // Unbound hostAccountId keeps the direct LAN session online across sign-out so this tests
        // the standby guard itself rather than full session teardown.
        val h = startWithInFlightStandby(hostAccountId = null)
        try {
            h.signedIn.set(false)
            h.accountRef.set(null)
            h.channel.accountChanged()
            h.handshakeGate.complete(Unit)

            withTimeout(5_000L) {
                while (!h.standbySocket.closed.get()) delay(10L)
            }
            delay(80L)
            assertFalse(h.channel.hasStandby, "Standby must not be installed after sign-out")
            assertEquals(ConnectionState.Online, h.channel.connectionState.value)
            assertTrue(h.channel.reachState.value is HostReach.Direct)
        } finally {
            h.cleanup()
        }
    }

    @Test
    fun `in-flight standby relay is closed and not installed when host clears relays`() = runBlocking {
        val h = startWithInFlightStandby()
        try {
            sendJson(h.directServer, h.directChannel, JsonObject(mapOf("type" to JsonPrimitive("relay"), "relay" to JsonNull)))
            withTimeout(5_000L) {
                while (h.channel.host.relay != null) delay(10L)
            }
            h.handshakeGate.complete(Unit)

            withTimeout(5_000L) {
                while (!h.standbySocket.closed.get()) delay(10L)
            }
            delay(80L)
            assertFalse(h.channel.hasStandby, "Standby must not be installed after host clears relays")
            assertEquals(ConnectionState.Online, h.channel.connectionState.value)
        } finally {
            h.cleanup()
        }
    }

    @Test
    fun `standby join is not dialed when already signed out with no own relay`() = runBlocking {
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
        val directAddr = DirectAddress("192.168.1.98", 42420)
        val host = KnownHost(
            name = "SignedOutMac",
            publicKey = hostKey.publicKey,
            addresses = listOf(directAddr),
            platform = "darwin",
            version = "0.1.108",
            relay = hostRelay,
        )

        val relayOpens = AtomicInteger(0)
        val serverJobs = Collections.synchronizedList(mutableListOf<kotlinx.coroutines.Job>())
        val channel = RemoteChannel(
            host = host,
            clientProvider = { ClientInfo(kind = "android", version = "0.0.42", platform = "android 15", account = null) },
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { null },
                allowed = { true },
                isSignedIn = { false },
                open = { _, _ ->
                    relayOpens.incrementAndGet()
                    TrackedRelaySocket(MemoryTransport.pair().first)
                },
            ),
            timing = RemoteChannel.Timing(attemptMs = 1_500L, backoffMs = 50L, maxBackoffMs = 200L),
            connect = {
                val (cMem, sMem) = MemoryTransport.pair()
                val job = kotlinx.coroutines.CoroutineScope(Dispatchers.Default).launch {
                    try {
                        val ch = acceptHandshake(sMem, hostKey)
                        ch.open(sMem.receive())
                        sendJson(sMem, ch, welcomeJson(relay = hostRelay, account = null))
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
            withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
            delay(150L)
            assertEquals(0, relayOpens.get(), "Signed-out channel must not dial official standby relay")
            assertFalse(channel.hasStandby)
        } finally {
            channel.stop()
            serverJobs.forEach { it.cancel() }
        }
    }

    @Test
    fun `allowed standby relay still installs when official relay stays enabled`() = runBlocking {
        val h = startWithInFlightStandby()
        try {
            h.handshakeGate.complete(Unit)
            withTimeout(5_000L) {
                while (!h.channel.hasStandby) delay(10L)
            }
            assertFalse(h.standbySocket.closed.get())
            assertTrue(h.channel.hasStandby)
        } finally {
            h.cleanup()
        }
    }
}
