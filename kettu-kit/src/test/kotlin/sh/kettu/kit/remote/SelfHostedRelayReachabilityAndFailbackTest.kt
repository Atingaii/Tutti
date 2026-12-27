package sh.kettu.kit.remote

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.BufferedReader
import java.io.ByteArrayOutputStream
import java.io.IOException
import java.io.InputStreamReader
import java.net.InetAddress
import java.net.ServerSocket
import java.nio.file.Files
import java.security.MessageDigest
import java.util.Base64
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

/**
 * Regression tests for self-hosted relay reachability and priority-mode failback:
 * 1. OkHttp 4.12 WebSocket upgrade compatibility with reverse-proxy multi-token/repeated
 *    `Connection` and `Upgrade` headers (RFC 6455) and omitted `Sec-WebSocket-Extensions`;
 * 2. `RelayRegionService.preferredOrigin()` yielding to host `PRIORITY` policy so global
 *    official region preferences never lock a channel onto `#2` and block failback;
 * 3. `RemoteChannel` priority-mode failback isolating higher tiers from sibling cloud relays,
 *    not probing `#1` prematurely during the dwell window, surviving the 90s single-drop
 *    cooldown (< 60s failback), skipping cloud token fetches for own-only failback, and
 *    rescheduling periodic failback checks after failed probes until `#1` recovers.
 */
class SelfHostedRelayReachabilityAndFailbackTest {

    private val testSeed = ByteArray(32) { (0x40 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("t1" to Base64Url.encode(testPublicKey))

    // ------------------------------------------------------------------------
    // 1. OkHttpRelaySocket reverse-proxy WebSocket upgrade header compatibility
    // ------------------------------------------------------------------------

    @Test
    fun `OkHttpRelaySocket accepts multi-token and repeated Connection Upgrade headers and omits extensions`() = runBlocking {
        // Case A: Proxy emits comma-separated `Connection: keep-alive, Upgrade`
        runLoopbackUpgradeCase(
            extraResponseHeaders = listOf(
                "Connection: keep-alive, Upgrade",
                "Upgrade: websocket",
            ),
        ) { reqHeaders, socket ->
            assertFalse(
                reqHeaders.any { it.startsWith("sec-websocket-extensions:", ignoreCase = true) },
                "Relay upgrade request should omit Sec-WebSocket-Extensions, saw $reqHeaders",
            )
            socket.send(RelaySocketMessage.Text(Relay.connectMessage(null)))
            val msg = withTimeout(5_000L) { socket.receive() }
            assertEquals(RelaySocketMessage.Text("""{"type":"joined"}"""), msg)
        }

        // Case B: Proxy emits repeated `Connection` headers where the last one is `keep-alive`
        // and multi-token `Upgrade: WebSocket, h2c`
        runLoopbackUpgradeCase(
            extraResponseHeaders = listOf(
                "Connection: Upgrade",
                "Connection: keep-alive",
                "Upgrade: WebSocket, h2c",
            ),
        ) { _, socket ->
            socket.send(RelaySocketMessage.Text(Relay.connectMessage(null)))
            val msg = withTimeout(5_000L) { socket.receive() }
            assertEquals(RelaySocketMessage.Text("""{"type":"joined"}"""), msg)
        }

        // Case C: Invalid 101 missing the `upgrade` token must still fail!
        val invalidServer = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
        val serverThread = Thread {
            runCatching {
                invalidServer.accept().use { client ->
                    val reader = BufferedReader(InputStreamReader(client.getInputStream(), Charsets.ISO_8859_1))
                    var wsKey: String? = null
                    while (true) {
                        val line = reader.readLine() ?: break
                        if (line.isEmpty()) break
                        if (line.startsWith("Sec-WebSocket-Key:", ignoreCase = true)) {
                            wsKey = line.substringAfter(':').trim()
                        }
                    }
                    val accept = wsAccept(wsKey ?: "")
                    val resp = buildString {
                        append("HTTP/1.1 101 Switching Protocols\r\n")
                        append("Connection: keep-alive\r\n")
                        append("Upgrade: websocket\r\n")
                        append("Sec-WebSocket-Accept: $accept\r\n")
                        append("\r\n")
                    }
                    client.getOutputStream().write(resp.toByteArray(Charsets.ISO_8859_1))
                    client.getOutputStream().flush()
                }
            }
        }.apply { start() }
        try {
            val badSocket = OkHttpRelaySocket("ws://127.0.0.1:${invalidServer.localPort}/v1/hosts/test/connect")
            assertThrows(RelaySocketClosedException::class.java) {
                runBlocking { withTimeout(5_000L) { badSocket.open() } }
            }
            badSocket.close()
        } finally {
            invalidServer.close()
            serverThread.join(2_000L)
        }
    }

    // ------------------------------------------------------------------------
    // 2. RelayRegionService.preferredOrigin() yields to host PRIORITY policy
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService preferredOrigin returns null when following host PRIORITY policy despite global official preference`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-pref-priority-test").toFile()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val officialHk = "https://hk-pro.relay.test"
            val ownOrigin = "https://relay.example.com:8443"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sg-pro","name":"Singapore","url":"$officialSg","group":"official","state":"active"},
                    {"id":"hk-pro","name":"Hong Kong","url":"$officialHk","group":"official","state":"active"}
                ]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = dir.resolve("regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = {
                    RelayToken(
                        token = "kr1.${Base64Url.encode("""{"g":["official","community"]}""".toByteArray())}.sig",
                        expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                        relayGroups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    )
                },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { 25 },
                initialPreference = RelayPreference.Official("sg-pro"),
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                withTimeout(5_000L) {
                    while (service.snapshot().regions.size < 2 || service.token() == null) delay(15)
                }

                val ownEp = OwnRelayEndpoint(url = ownOrigin, id = "own_1", name = "Self-hosted")
                val priorityRelay = HostRelay(
                    id = Relay.hostId(ByteArray(32) { 0x12 }),
                    urls = listOf(officialSg, officialHk, main),
                    own = ownEp,
                    owns = listOf(ownEp),
                    groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    policy = RelayPolicy(
                        mode = RelayRoutingMode.PRIORITY,
                        order = listOf("own:$ownOrigin", "official", "community"),
                    ),
                )
                val hostId = "host-priority"
                service.seedHostRegions(hostId, listOf(officialSg, officialHk))

                // Following host PRIORITY policy: global Official("sg-pro") must NOT lock onto #2.
                assertNull(
                    service.preferredOrigin(
                        hostId = hostId,
                        hostRelay = priorityRelay,
                        includeOfficial = true,
                        routePreference = HostRelayPreference.FOLLOW,
                    ),
                )

                // Explicit AUTO override or legacy host without policy still honors global Official("sg-pro").
                assertEquals(
                    officialSg,
                    service.preferredOrigin(
                        hostId = hostId,
                        hostRelay = priorityRelay,
                        includeOfficial = true,
                        routePreference = HostRelayPreference.AUTO,
                    ),
                )
                val legacyRelay = priorityRelay.copy(policy = null)
                assertEquals(
                    officialSg,
                    service.preferredOrigin(
                        hostId = hostId,
                        hostRelay = legacyRelay,
                        includeOfficial = true,
                        routePreference = HostRelayPreference.FOLLOW,
                    ),
                )
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 3. RemoteChannel priority failback after UNREACHABLE with sibling cloud relays
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel priority failback probes self-hosted primary after UNREACHABLE cooldown, reschedules on failure, and skips cloud token`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-selfhosted-failback-test").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val transports = CopyOnWriteArrayList<MemoryTransport>()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val officialHk = "https://hk-pro.relay.test"
            val ownOrigin = "https://relay.example.com:8443"
            val ownEp = OwnRelayEndpoint(url = ownOrigin, id = "own_1", name = "Self-hosted")
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sg-pro","name":"Singapore","url":"$officialSg","group":"official","state":"active"},
                    {"id":"hk-pro","name":"Hong Kong","url":"$officialHk","group":"official","state":"active"}
                ]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = dir.resolve("regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = {
                    RelayToken(
                        token = "kr1.${Base64Url.encode("""{"g":["official","community"]}""".toByteArray())}.sig",
                        expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                        relayGroups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    )
                },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { ep ->
                    when (ep.origin) {
                        officialSg -> 240
                        officialHk -> 250
                        else -> 40
                    }
                },
                // Even with an explicit global Official region preference, host PRIORITY must fail back to #1!
                initialPreference = RelayPreference.Official("sg-pro"),
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.registerOwnRelays(listOf(ownEp))
                withTimeout(5_000L) {
                    while (service.snapshot().regions.size < 2 || service.token() == null) delay(15)
                }

                val deviceKey = NoiseKeyPair.generate()
                val hostKey = NoiseKeyPair.generate()
                val hostRelay = HostRelay(
                    id = Relay.hostId(hostKey.publicKey),
                    urls = listOf(officialSg, officialHk, main),
                    own = ownEp,
                    owns = listOf(ownEp),
                    groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    policy = RelayPolicy(
                        mode = RelayRoutingMode.PRIORITY,
                        order = listOf("own:$ownOrigin", "official", "community"),
                    ),
                )
                val host = KnownHost(
                    name = "SelfHostedMac",
                    publicKey = hostKey.publicKey,
                    addresses = emptyList(),
                    relay = hostRelay,
                )
                service.seedHostRegions(host.id, listOf(officialSg, officialHk))

                val ownOnline = AtomicBoolean(false)
                val ownDialAttempts = AtomicInteger(0)
                val tokenCalls = AtomicInteger(0)
                val channel = RemoteChannel(
                    host = host,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused ->
                            tokenCalls.incrementAndGet()
                            service.token(refused)
                        },
                        allowed = { true },
                        isSignedIn = { true },
                        regions = service,
                        staggerMs = 30L,
                        open = { url, _ ->
                            val isOwn = url.startsWith("wss://relay.example.com:8443")
                            if (isOwn) {
                                ownDialAttempts.incrementAndGet()
                                if (!ownOnline.get()) {
                                    UnreachableRelaySocket()
                                } else {
                                    val (clientEnd, hostEnd) = MemoryTransport.pair()
                                    transports.add(clientEnd)
                                    transports.add(hostEnd)
                                    hostScope.launch { serveNoiseHost(hostKey, hostEnd, hostRelay) }
                                    BridgedRelaySocket(clientEnd)
                                }
                            } else {
                                val (clientEnd, hostEnd) = MemoryTransport.pair()
                                transports.add(clientEnd)
                                transports.add(hostEnd)
                                hostScope.launch { serveNoiseHost(hostKey, hostEnd, hostRelay) }
                                BridgedRelaySocket(clientEnd)
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(
                        backoffMs = 50L,
                        maxBackoffMs = 200L,
                        compareAfterMs = 100L,
                        priorityTierStaggerMs = 100L,
                        // Intentionally far shorter than the 90s single-drop cooldown to reproduce 60s < 90s!
                        failbackCooldownMs = 350L,
                        probeMs = 1_500L,
                    ),
                )
                try {
                    channel.start()
                    // 1. Primary self-hosted relay fails as UNREACHABLE (90s cooldown) -> connects on #2 official tier.
                    withTimeout(8_000L) {
                        while (channel.connectionState.value != ConnectionState.Online) delay(20)
                    }
                    val fallbackOrigin = (channel.reachState.value as? HostReach.Relay)?.origin
                    assertTrue(
                        fallbackOrigin in setOf(officialSg, officialHk),
                        "Expected tier-1 official fallback, got $fallbackOrigin",
                    )
                    val dialsAfterFailover = ownDialAttempts.get()
                    assertEquals(1, dialsAfterFailover, "Primary self-hosted relay should have failed once on initial connect")
                    assertTrue(service.isCoolingDown(ownOrigin), "UNREACHABLE failover must put primary in 90s cooldown")

                    // 2. During the dwell window (past compareAfterMs=100ms, before failbackCooldownMs=350ms),
                    // #1 must NOT be dialed prematurely (preventing escalation to 15-min repeated cooldown).
                    delay(180L)
                    assertEquals(
                        dialsAfterFailover,
                        ownDialAttempts.get(),
                        "Primary must NOT be probed prematurely during the failback dwell window",
                    )

                    // 3. First failback check fires (~350ms < 90s cooldown) while #1 is STILL unreachable:
                    // must actually dial #1 (not be hijacked by healthy sibling cloud relays!), then reschedule!
                    withTimeout(5_000L) {
                        while (ownDialAttempts.get() <= dialsAfterFailover) delay(20)
                    }
                    assertTrue(
                        (channel.reachState.value as? HostReach.Relay)?.origin in setOf(officialSg, officialHk),
                        "Should remain on tier-1 official relay while primary is still unreachable",
                    )

                    // 4. Now #1 recovers: the rescheduled failback check must fire again, dial #1,
                    // and seamlessly promote back to https://relay.example.com:8443!
                    ownOnline.set(true)
                    withTimeout(5_000L) {
                        while ((channel.reachState.value as? HostReach.Relay)?.origin != ownOrigin) delay(25)
                    }
                    assertEquals(ownOrigin, (channel.reachState.value as? HostReach.Relay)?.origin)
                } finally {
                    channel.stop()
                }
            } finally {
                service.close()
            }
        } finally {
            hostScope.cancel()
            for (tr in transports) tr.close()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteChannel own-only higher-tier failback does not call cloud token provider`() = runBlocking {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val transports = CopyOnWriteArrayList<MemoryTransport>()
        try {
            val main = "https://main.relay.test"
            val ownOrigin = "https://relay.example.com:8443"
            val ownEp = OwnRelayEndpoint(url = ownOrigin, id = "own_1", name = "Self-hosted")
            val deviceKey = NoiseKeyPair.generate()
            val hostKey = NoiseKeyPair.generate()
            val hostRelay = HostRelay(
                id = Relay.hostId(hostKey.publicKey),
                urls = listOf(main),
                own = ownEp,
                owns = listOf(ownEp),
                groups = listOf(RelayGroup.COMMUNITY),
                policy = RelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = listOf("own:$ownOrigin", "community"),
                ),
            )
            val host = KnownHost(
                name = "TokenFreeFailbackMac",
                publicKey = hostKey.publicKey,
                addresses = emptyList(),
                relay = hostRelay,
            )

            val ownOnline = AtomicBoolean(false)
            val failbackTokenCalls = AtomicInteger(0)
            val onFallback = AtomicBoolean(false)
            val channel = RemoteChannel(
                host = host,
                client = ClientInfo(version = "0.2.0", platform = "android"),
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    main = main,
                    token = {
                        if (onFallback.get()) {
                            failbackTokenCalls.incrementAndGet()
                        }
                        "kr1.tok"
                    },
                    allowed = { true },
                    isSignedIn = { true },
                    staggerMs = 30L,
                    open = { url, _ ->
                        val isOwn = url.startsWith("wss://relay.example.com:8443")
                        if (isOwn && !ownOnline.get()) {
                            UnreachableRelaySocket()
                        } else {
                            val (clientEnd, hostEnd) = MemoryTransport.pair()
                            transports.add(clientEnd)
                            transports.add(hostEnd)
                            hostScope.launch { serveNoiseHost(hostKey, hostEnd, hostRelay) }
                            BridgedRelaySocket(clientEnd)
                        }
                    },
                ),
                timing = RemoteChannel.Timing(
                    backoffMs = 50L,
                    maxBackoffMs = 200L,
                    compareAfterMs = 120L,
                    priorityTierStaggerMs = 100L,
                    failbackCooldownMs = 350L,
                    probeMs = 1_500L,
                ),
            )
            try {
                channel.start()
                withTimeout(8_000L) {
                    while (channel.connectionState.value != ConnectionState.Online) delay(20)
                }
                assertEquals(main, (channel.reachState.value as? HostReach.Relay)?.origin)

                onFallback.set(true)
                ownOnline.set(true)
                withTimeout(5_000L) {
                    while ((channel.reachState.value as? HostReach.Relay)?.origin != ownOrigin) delay(20)
                }
                assertEquals(ownOrigin, (channel.reachState.value as? HostReach.Relay)?.origin)
                assertEquals(
                    0,
                    failbackTokenCalls.get(),
                    "Pure own-relay tier-0 failback must not call cloud token provider",
                )
            } finally {
                channel.stop()
            }
        } finally {
            hostScope.cancel()
            for (tr in transports) tr.close()
        }
    }

    // ------------------------------------------------------------------------
    // Helpers
    // ------------------------------------------------------------------------

    private suspend fun runLoopbackUpgradeCase(
        extraResponseHeaders: List<String>,
        verify: suspend (requestHeaders: List<String>, socket: OkHttpRelaySocket) -> Unit,
    ) {
        val server = ServerSocket(0, 4, InetAddress.getByName("127.0.0.1"))
        val capturedHeaders = CopyOnWriteArrayList<String>()
        val serverThread = Thread {
            runCatching {
                server.accept().use { client ->
                    val input = client.getInputStream()
                    val output = client.getOutputStream()
                    val headerLines = readHttpHeaders(input)
                    capturedHeaders.addAll(headerLines)
                    val wsKey = headerLines
                        .firstOrNull { it.startsWith("Sec-WebSocket-Key:", ignoreCase = true) }
                        ?.substringAfter(':')
                        ?.trim()
                        .orEmpty()
                    val accept = wsAccept(wsKey)
                    val resp = buildString {
                        append("HTTP/1.1 101 Switching Protocols\r\n")
                        for (h in extraResponseHeaders) {
                            append(h).append("\r\n")
                        }
                        append("Sec-WebSocket-Accept: $accept\r\n")
                        append("\r\n")
                    }
                    output.write(resp.toByteArray(Charsets.ISO_8859_1))
                    output.flush()

                    // Read client masked text frame (`connect`) and reply with unmasked `joined` text frame.
                    val firstByte = input.read()
                    if (firstByte >= 0) {
                        val secondByte = input.read()
                        val masked = (secondByte and 0x80) != 0
                        var len = secondByte and 0x7f
                        if (len == 126) {
                            len = ((input.read() and 0xff) shl 8) or (input.read() and 0xff)
                        }
                        val mask = if (masked) ByteArray(4) { input.read().toByte() } else null
                        val payload = ByteArray(len)
                        var read = 0
                        while (read < len) {
                            val n = input.read(payload, read, len - read)
                            if (n < 0) break
                            read += n
                        }
                        if (mask != null) {
                            for (i in payload.indices) {
                                payload[i] = (payload[i].toInt() xor mask[i % 4].toInt()).toByte()
                            }
                        }
                        val reply = """{"type":"joined"}""".toByteArray(Charsets.UTF_8)
                        val frame = ByteArrayOutputStream()
                        frame.write(0x81) // FIN + text frame
                        frame.write(reply.size)
                        frame.write(reply)
                        output.write(frame.toByteArray())
                        output.flush()
                        // Hold socket briefly until client closes gracefully.
                        input.read()
                    }
                }
            }
        }.apply { start() }

        val socket = OkHttpRelaySocket("ws://127.0.0.1:${server.localPort}/v1/hosts/test/connect")
        try {
            withTimeout(5_000L) { socket.open() }
            verify(capturedHeaders, socket)
        } finally {
            socket.close()
            server.close()
            serverThread.join(2_000L)
        }
    }

    private fun readHttpHeaders(input: java.io.InputStream): List<String> {
        val out = ArrayList<String>()
        val line = ByteArrayOutputStream()
        while (true) {
            val b = input.read()
            if (b < 0) break
            if (b == '\n'.code) {
                val str = line.toString(Charsets.ISO_8859_1.name()).trimEnd('\r')
                line.reset()
                if (str.isEmpty()) break
                out.add(str)
            } else {
                line.write(b)
            }
        }
        return out
    }

    private fun wsAccept(key: String): String {
        val digest = MessageDigest.getInstance("SHA-1")
            .digest((key + "258EAFA5-E914-47DA-95CA-C5AB0DC85B11").toByteArray(Charsets.ISO_8859_1))
        return Base64.getEncoder().encodeToString(digest)
    }

    private class UnreachableRelaySocket : RelaySocket {
        override suspend fun open() {
            throw RelaySocketClosedException(code = null, cause = IOException("Connection refused"))
        }

        override fun send(message: RelaySocketMessage) = Unit

        override suspend fun receive(): RelaySocketMessage {
            throw RelaySocketClosedException(code = null, cause = IOException("Connection refused"))
        }

        override suspend fun drained(below: Int) = Unit
        override fun close() = Unit
    }

    private class BridgedRelaySocket(private val mem: MemoryTransport) : RelaySocket {
        private var joinedDelivered = false

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Data) mem.send(message.data)
        }

        override suspend fun receive(): RelaySocketMessage {
            if (!joinedDelivered) {
                joinedDelivered = true
                return RelaySocketMessage.Text("""{"type":"joined"}""")
            }
            return try {
                RelaySocketMessage.Data(mem.receive())
            } catch (_: Throwable) {
                throw RelaySocketClosedException(1006)
            }
        }

        override suspend fun drained(below: Int) = mem.drained(below)
        override fun close() = mem.close()
    }

    private suspend fun serveNoiseHost(
        hostKey: NoiseKeyPair,
        hostEnd: MemoryTransport,
        relay: HostRelay,
    ) {
        try {
            val hs = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
            )
            hs.readMessage(hostEnd.receive())
            hostEnd.send(hs.writeMessage())
            val ch = NoiseChannel(hs.split())
            fun sendJson(obj: JsonObject) {
                for (f in ch.seal(NoiseChannel.Message.Json(obj))) hostEnd.send(f)
            }

            var hello: JsonObject? = null
            while (hello == null) {
                val m = ch.open(hostEnd.receive())
                if (m is NoiseChannel.Message.Json) hello = m.value.jsonObject
            }
            val map = LinkedHashMap<String, JsonElement>()
            map["type"] = JsonPrimitive("welcome")
            map["protocol"] = JsonPrimitive(4)
            map["host"] = jsonObj("name" to "SelfHostedMac", "platform" to "darwin", "version" to "0.1.85")
            map["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby"), JsonPrimitive("relay-regions")))
            map["terminal"] = JsonPrimitive(false)
            map["addresses"] = JsonArray(emptyList())
            map["relay"] = buildJsonObject {
                put("id", relay.id)
                put("urls", JsonArray(relay.urls.map { JsonPrimitive(it) }))
                relay.own?.let { o ->
                    put("own", buildJsonObject {
                        put("url", o.url)
                        o.pin?.let { put("pin", it) }
                        o.id?.let { put("id", it) }
                        o.name?.let { put("name", it) }
                    })
                }
                relay.owns?.let { list ->
                    put("owns", JsonArray(list.map { o ->
                        buildJsonObject {
                            put("url", o.url)
                            o.pin?.let { put("pin", it) }
                            o.id?.let { put("id", it) }
                            o.name?.let { put("name", it) }
                        }
                    }))
                }
                relay.groups?.let { g ->
                    put("groups", JsonArray(g.map { JsonPrimitive(it.rawValue) }))
                }
                relay.policy?.let { p ->
                    put("policy", buildJsonObject {
                        put("mode", p.mode.rawValue)
                        put("order", JsonArray(p.order.map { JsonPrimitive(it) }))
                    })
                }
            }
            map["device"] = jsonObj("id" to "dev-1", "name" to "Redmi K70")
            map["resume"] = JsonPrimitive("resume_tok_420")
            if (hello["resume"] != null) {
                map["resumed"] = jsonObj("request" to 0)
            }
            sendJson(JsonObject(map))

            while (true) {
                val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                if (m.value.str("type") == "ping") sendJson(pongMessage())
            }
        } catch (_: Throwable) {
        }
    }

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1700000000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "t1", payload = payload, signature = sig)
    }
}
