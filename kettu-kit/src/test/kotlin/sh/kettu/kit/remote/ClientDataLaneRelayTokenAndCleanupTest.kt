package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.UnconfinedTestDispatcher
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong

/**
 * Regression suite for KettuAI/android#332 (`ClientDataLane` relay token ordering,
 * Stage 3 auth refresh retry, `DialStage.DIALING_RELAY`, and direct race socket cleanup).
 */
class ClientDataLaneRelayTokenAndCleanupTest {

    private val testSeed = ByteArray(32) { (0x50 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("k1" to Base64Url.encode(testPublicKey))
    private val testClient = ClientInfo(kind = "android", version = "0.0.36", platform = "android 16", account = "acct_1")

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1763200000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "k1", payload = payload, signature = sig)
    }

    private fun makeRelayToken(suffix: String, groups: List<RelayGroup>, expiresAtMs: Long): RelayToken {
        val groupsJson = groups.joinToString(",") { "\"${it.rawValue}\"" }
        val payload = Base64Url.encode("""{"sub":"u1","g":[$groupsJson]}""".toByteArray(Charsets.UTF_8))
        return RelayToken(
            token = "kr1.$payload.$suffix",
            expiresAtMs = expiresAtMs,
            relayGroups = groups,
        )
    }

    private fun extractConnectToken(connectText: String): String? {
        val obj = Json.parseToJsonElement(connectText).jsonObject
        return obj.str("token")
    }

    private class BridgedRelaySocket(
        private val mem: MemoryTransport,
        private val onConnectText: (String) -> Unit = {},
    ) : RelaySocket {
        private var joinedDelivered = false

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            when (message) {
                is RelaySocketMessage.Text -> onConnectText(message.text)
                is RelaySocketMessage.Data -> mem.send(message.data)
            }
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

    private class RefusingRelaySocket(
        private val closeCode: Int,
        private val onConnectText: (String) -> Unit = {},
    ) : RelaySocket {
        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Text) {
                onConnectText(message.text)
            }
        }

        override suspend fun receive(): RelaySocketMessage {
            throw RelaySocketClosedException(closeCode)
        }

        override suspend fun drained(below: Int) = Unit

        override fun close() = Unit
    }

    private class TrackingTransport(val label: String) : Transport {
        val closed = AtomicBoolean(false)

        override fun send(message: ByteArray) = Unit

        override suspend fun receive(): ByteArray {
            throw TransportException(TransportException.Reason.CLOSED, "$label closed")
        }

        override fun close() {
            closed.set(true)
        }
    }

    private fun launchDataLaneHost(
        scope: CoroutineScope,
        hostKey: NoiseKeyPair,
        hostEnd: MemoryTransport,
    ) = scope.launch {
        try {
            val hs = NoiseHandshake(
                pattern = NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
            )
            hs.readMessage(hostEnd.receive())
            hostEnd.send(hs.writeMessage())
            val ch = NoiseChannel(hs.split())
            while (true) {
                val msg = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                if (msg.value.str("type") == "hello") {
                    assertEquals("data", msg.value.str("role"))
                    val welcome = jsonObj(
                        "type" to "welcome",
                        "protocol" to PROTOCOL_VERSION,
                        "host" to jsonObj("name" to "Test Host", "platform" to "darwin", "version" to "1.0.0"),
                        "features" to JsonArray(listOf(JsonPrimitive(DATA_LANE_FEATURE))),
                        "terminal" to false,
                        "addresses" to JsonArray(emptyList()),
                    )
                    for (frame in ch.seal(NoiseChannel.Message.Json(welcome))) {
                        hostEnd.send(frame)
                    }
                    break
                }
            }
            // Keep transport alive until closed by client.
            while (true) {
                hostEnd.receive()
            }
        } catch (_: Throwable) {
            // Host side ends when test closes the data lane.
        }
    }

    private fun newRegionService(
        dir: java.io.File,
        main: String,
        signed: SignedRegionList,
        nowMs: () -> Long = { System.currentTimeMillis() },
        exchangeRelayToken: suspend () -> RelayToken,
    ): RelayRegionService = RelayRegionService(
        main = main,
        keys = testKeys,
        file = dir.resolve("regions.json"),
        accessToken = { "oauth-access-token" },
        exchangeRelayToken = exchangeRelayToken,
        fetcher = AccountHttpFetcher { req ->
            when {
                req.url.endsWith(Relay.INFO_PATH) ->
                    AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                req.url.endsWith(Relay.REGIONS_PATH) ->
                    AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                else -> AccountHttpResponse(204, ByteArray(0))
            }
        },
        pinger = { 15 },
        nowMs = nowMs,
    )

    @Test
    fun `cold relay token under NO_COMMUNITY fetches token before resolving endpoints and dials official relay`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-cold-token").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val communityUs = "https://us-free.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"},
                    {"id":"us-free","name":"US Free","url":"$communityUs","group":"community","state":"active"}
                ]""",
            )
            val proToken = makeRelayToken("sig1", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val tokenExchanges = AtomicInteger(0)

            val service = newRegionService(dir = dir, main = main, signed = signed) {
                tokenExchanges.incrementAndGet()
                proToken
            }
            try {
                // Keep foreground = false so tickerJob never prefetches the relay token; load regions directly.
                service.setActive(true)
                service.setForeground(true)
                service.measureAll()
                // Force a fresh service instance that loads persisted regions from disk with relay == null (cold token).
                service.close()
            } catch (e: Throwable) {
                service.close()
                throw e
            }

            tokenExchanges.set(0)
            val coldService = newRegionService(dir = dir, main = main, signed = signed) {
                tokenExchanges.incrementAndGet()
                proToken
            }
            try {
                // Active without foreground ticker -> verified regions loaded from disk, but relay token is null!
                coldService.setActive(true)
                assertTrue(coldService.snapshot().regions.isNotEmpty(), "Regions should be loaded from disk")
                assertEquals(0, tokenExchanges.get(), "Cold service must start without fetching relay token")

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val host = KnownHost(
                    name = "ProMac",
                    publicKey = hostKey.publicKey,
                    addresses = emptyList(),
                    relay = HostRelay(
                        id = Relay.hostId(hostKey.publicKey),
                        urls = listOf(officialSg, communityUs, main),
                        groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    ),
                )

                // Confirm precondition: before token fetch, rankedDataLaneEndpoints filters out officialSg.
                val beforeToken = coldService.rankedDataLaneEndpoints(
                    hostId = host.id,
                    hostRelay = host.relay!!,
                    includeOfficial = true,
                    policy = DataLaneRelayPolicy.NO_COMMUNITY,
                )
                assertTrue(beforeToken.endpoints.isEmpty(), "Cold token should filter official relays prior to token fetch")

                val dialedUrls = CopyOnWriteArrayList<String>()
                val sentTokens = CopyOnWriteArrayList<String?>()
                val stages = CopyOnWriteArrayList<ClientDataLane.DialStage>()
                val (clientEnd, hostEnd) = MemoryTransport.pair()
                launchDataLaneHost(hostScope, hostKey, hostEnd)

                val channel = RemoteChannel(
                    host = host,
                    client = testClient,
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> coldService.token(refused) },
                        regions = coldService,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { url, _ ->
                            dialedUrls.add(url)
                            BridgedRelaySocket(clientEnd) { text ->
                                sentTokens.add(extractConnectToken(text))
                            }
                        },
                    ),
                )
                try {
                    val lane = ClientDataLane.dial(
                        via = channel,
                        policy = DataLaneRelayPolicy.NO_COMMUNITY,
                        timeoutMs = 5_000L,
                        onStage = { stages.add(it) },
                    )
                    try {
                        assertEquals(DataLaneRouteKind.OFFICIAL_RELAY, lane.routeKind)
                        assertEquals(1, tokenExchanges.get(), "Stage 3 must fetch relay token before resolving relays")
                        assertEquals(1, dialedUrls.size)
                        assertTrue(dialedUrls.first().startsWith("wss://sg-pro.relay.test/"), "Must dial official relay: $dialedUrls")
                        assertEquals(listOf(proToken.token), sentTokens)
                        assertEquals(listOf(ClientDataLane.DialStage.DIALING_RELAY), stages)
                    } finally {
                        lane.close()
                    }
                } finally {
                    channel.stop()
                }
            } finally {
                coldService.close()
            }
        } finally {
            hostScope.cancel()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `expired relay token under NO_COMMUNITY caps Stage 1 direct timeout and refreshes token before Stage 3`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-expired-token").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val clock = AtomicLong(1_000_000L)
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"}]""",
            )
            val tokenCount = AtomicInteger(0)
            val service = newRegionService(
                dir = dir,
                main = main,
                signed = signed,
                nowMs = { clock.get() },
            ) {
                val n = tokenCount.incrementAndGet()
                makeRelayToken("tok$n", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), clock.get() + 60_000L)
            }
            try {
                service.setActive(true)
                service.setForeground(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(10)
                    }
                }
                // Simulate app going to background and staying past token expiry.
                service.setForeground(false)
                clock.addAndGet(120_000L)
                val beforeExchanges = tokenCount.get()

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val host = KnownHost(
                    name = "ExpiredTokenMac",
                    publicKey = hostKey.publicKey,
                    addresses = listOf(DirectAddress("192.168.1.99", 47821)),
                    relay = HostRelay(
                        id = Relay.hostId(hostKey.publicKey),
                        urls = listOf(officialSg),
                        groups = listOf(RelayGroup.OFFICIAL),
                    ),
                )

                val stages = CopyOnWriteArrayList<ClientDataLane.DialStage>()
                val sentTokens = CopyOnWriteArrayList<String?>()
                val (clientEnd, hostEnd) = MemoryTransport.pair()
                launchDataLaneHost(hostScope, hostKey, hostEnd)

                val channel = RemoteChannel(
                    host = host,
                    client = testClient,
                    deviceKey = { deviceKey },
                    connect = {
                        // Simulate a black-holed LAN IP that hangs past the 1.5s cap.
                        delay(10_000L)
                        throw IOException("unreachable")
                    },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> service.token(refused) },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { _, _ ->
                            BridgedRelaySocket(clientEnd) { text ->
                                sentTokens.add(extractConnectToken(text))
                            }
                        },
                    ),
                )
                try {
                    val startedMs = System.nanoTime() / 1_000_000L
                    val lane = ClientDataLane.dial(
                        via = channel,
                        policy = DataLaneRelayPolicy.NO_COMMUNITY,
                        timeoutMs = 8_000L,
                        onStage = { stages.add(it) },
                    )
                    val elapsedMs = (System.nanoTime() / 1_000_000L) - startedMs
                    try {
                        assertEquals(DataLaneRouteKind.OFFICIAL_RELAY, lane.routeKind)
                        assertTrue(
                            elapsedMs < 5_000L,
                            "Stage 1 direct probe must be capped to OFFICIAL_RELAY_DIRECT_TIMEOUT_MS (1.5s), took ${elapsedMs}ms",
                        )
                        assertEquals(beforeExchanges + 1, tokenCount.get(), "Expired token must be refreshed in Stage 3")
                        assertEquals(
                            listOf(ClientDataLane.DialStage.DIALING_DIRECT, ClientDataLane.DialStage.DIALING_RELAY),
                            stages,
                        )
                        assertEquals(1, sentTokens.size)
                        assertTrue(sentTokens.first()?.endsWith(".tok${beforeExchanges + 1}") == true)
                    } finally {
                        lane.close()
                    }
                } finally {
                    channel.stop()
                }
            } finally {
                service.close()
            }
        } finally {
            hostScope.cancel()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `cold relay token for free account under NO_COMMUNITY fails closed without dialing cloud relays`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-cold-free").toFile()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val communityUs = "https://us-free.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"},
                    {"id":"us-free","name":"US Free","url":"$communityUs","group":"community","state":"active"}
                ]""",
            )
            val freeToken = makeRelayToken("free1", listOf(RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)

            val seedService = newRegionService(dir = dir, main = main, signed = signed) { freeToken }
            seedService.setActive(true)
            seedService.setForeground(true)
            seedService.measureAll()
            seedService.close()

            val coldService = newRegionService(dir = dir, main = main, signed = signed) { freeToken }
            try {
                coldService.setActive(true)
                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val dialedUrls = CopyOnWriteArrayList<String>()
                val channel = RemoteChannel(
                    host = KnownHost(
                        name = "SharedMac",
                        publicKey = hostKey.publicKey,
                        addresses = emptyList(),
                        relay = HostRelay(
                            id = Relay.hostId(hostKey.publicKey),
                            urls = listOf(officialSg, communityUs, main),
                            groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                        ),
                    ),
                    client = testClient,
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> coldService.token(refused) },
                        regions = coldService,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { url, _ ->
                            dialedUrls.add(url)
                            RefusingRelaySocket(RelayRefusal.OFFLINE.closeCode)
                        },
                    ),
                )
                try {
                    val err = try {
                        ClientDataLane.dial(via = channel, policy = DataLaneRelayPolicy.NO_COMMUNITY, timeoutMs = 2_000L)
                        null
                    } catch (e: HostRpcException) {
                        e
                    }
                    assertNotNull(err)
                    assertEquals("restricted", err!!.code)
                    assertTrue(err.isOfficialRelayRestricted)
                    assertTrue(dialedUrls.isEmpty(), "Free account must never dial official/community/main relays for RD")
                } finally {
                    channel.stop()
                }
            } finally {
                coldService.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `Stage 3 refreshes token once on UNAUTHORIZED and succeeds on retry`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-401-retry").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"}]""",
            )
            val staleToken = makeRelayToken("stale", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val freshToken = makeRelayToken("fresh", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val exchangeCalls = AtomicInteger(0)

            val service = newRegionService(dir = dir, main = main, signed = signed) {
                if (exchangeCalls.incrementAndGet() == 1) staleToken else freshToken
            }
            try {
                service.setActive(true)
                service.setForeground(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(10)
                    }
                }

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val refusedArgs = CopyOnWriteArrayList<String?>()
                val sentTokens = CopyOnWriteArrayList<String?>()
                val dialAttempt = AtomicInteger(0)
                val (clientEnd, hostEnd) = MemoryTransport.pair()
                launchDataLaneHost(hostScope, hostKey, hostEnd)

                val channel = RemoteChannel(
                    host = KnownHost(
                        name = "AuthRetryMac",
                        publicKey = hostKey.publicKey,
                        addresses = emptyList(),
                        relay = HostRelay(
                            id = Relay.hostId(hostKey.publicKey),
                            urls = listOf(officialSg),
                            groups = listOf(RelayGroup.OFFICIAL),
                        ),
                    ),
                    client = testClient,
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused ->
                            refusedArgs.add(refused)
                            service.token(refused)
                        },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { _, _ ->
                            if (dialAttempt.incrementAndGet() == 1) {
                                RefusingRelaySocket(RelayRefusal.UNAUTHORIZED.closeCode) { text ->
                                    sentTokens.add(extractConnectToken(text))
                                }
                            } else {
                                BridgedRelaySocket(clientEnd) { text ->
                                    sentTokens.add(extractConnectToken(text))
                                }
                            }
                        },
                    ),
                )
                try {
                    val lane = ClientDataLane.dial(
                        via = channel,
                        policy = DataLaneRelayPolicy.NO_COMMUNITY,
                        timeoutMs = 5_000L,
                    )
                    try {
                        assertEquals(DataLaneRouteKind.OFFICIAL_RELAY, lane.routeKind)
                        assertEquals(2, dialAttempt.get())
                        assertEquals(listOf(null, staleToken.token), refusedArgs)
                        assertEquals(listOf(staleToken.token, freshToken.token), sentTokens)
                    } finally {
                        lane.close()
                    }
                } finally {
                    channel.stop()
                }
            } finally {
                service.close()
            }
        } finally {
            hostScope.cancel()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `Stage 3 refreshes token once on Forbidden and stops after single retry on persistent auth refusal`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-403-retry").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"}]""",
            )
            val tok1 = makeRelayToken("t1", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val tok2 = makeRelayToken("t2", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val tok3 = makeRelayToken("t3", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val tokens = listOf(tok1, tok2, tok3)
            val exchangeIdx = AtomicInteger(0)

            val service = newRegionService(dir = dir, main = main, signed = signed) {
                val idx = exchangeIdx.getAndIncrement().coerceAtMost(tokens.lastIndex)
                tokens[idx]
            }
            try {
                service.setActive(true)
                service.setForeground(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(10)
                    }
                }

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val host = KnownHost(
                    name = "ForbiddenRetryMac",
                    publicKey = hostKey.publicKey,
                    addresses = emptyList(),
                    relay = HostRelay(
                        id = Relay.hostId(hostKey.publicKey),
                        urls = listOf(officialSg),
                        groups = listOf(RelayGroup.OFFICIAL),
                    ),
                )

                // Subcase 1: Forbidden on first attempt, fresh token succeeds on retry.
                run {
                    val dialAttempt = AtomicInteger(0)
                    val (clientEnd, hostEnd) = MemoryTransport.pair()
                    launchDataLaneHost(hostScope, hostKey, hostEnd)
                    val channel = RemoteChannel(
                        host = host,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { refused -> service.token(refused) },
                            regions = service,
                            allowed = { true },
                            isSignedIn = { true },
                            open = { _, _ ->
                                if (dialAttempt.incrementAndGet() == 1) {
                                    RefusingRelaySocket(RelayRefusal.FORBIDDEN.closeCode)
                                } else {
                                    BridgedRelaySocket(clientEnd)
                                }
                            },
                        ),
                    )
                    try {
                        val lane = ClientDataLane.dial(via = channel, policy = DataLaneRelayPolicy.NO_COMMUNITY, timeoutMs = 5_000L)
                        try {
                            assertEquals(DataLaneRouteKind.OFFICIAL_RELAY, lane.routeKind)
                            assertEquals(2, dialAttempt.get())
                        } finally {
                            lane.close()
                        }
                    } finally {
                        channel.stop()
                    }
                }

                // Subcase 2: Persistent UNAUTHORIZED across initial and single refreshed token throws forbidden (bounded to 2 dials).
                run {
                    val dialAttempt = AtomicInteger(0)
                    val channel = RemoteChannel(
                        host = host,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { refused -> service.token(refused) },
                            regions = service,
                            allowed = { true },
                            isSignedIn = { true },
                            open = { _, _ ->
                                dialAttempt.incrementAndGet()
                                RefusingRelaySocket(RelayRefusal.UNAUTHORIZED.closeCode)
                            },
                        ),
                    )
                    try {
                        val err = try {
                            ClientDataLane.dial(via = channel, policy = DataLaneRelayPolicy.NO_COMMUNITY, timeoutMs = 5_000L)
                            null
                        } catch (e: HostRpcException) {
                            e
                        }
                        assertNotNull(err)
                        assertEquals("forbidden", err!!.code)
                        assertEquals(2, dialAttempt.get(), "Must retry auth refresh at most once")
                    } finally {
                        channel.stop()
                    }
                }
            } finally {
                service.close()
            }
        } finally {
            hostScope.cancel()
            dir.deleteRecursively()
        }
    }

    @Test
    fun `Stage 3 re-resolves relays after auth refresh and fails closed when fresh token drops official entitlement`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-401-downgrade").toFile()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val communityUs = "https://us-free.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"},
                    {"id":"us-free","name":"US Free","url":"$communityUs","group":"community","state":"active"}
                ]""",
            )
            val proToken = makeRelayToken("pro1", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val freeToken = makeRelayToken("free2", listOf(RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            val exchangeCalls = AtomicInteger(0)

            val service = newRegionService(dir = dir, main = main, signed = signed) {
                if (exchangeCalls.incrementAndGet() == 1) proToken else freeToken
            }
            try {
                service.setActive(true)
                service.setForeground(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(10)
                    }
                }

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val dialAttempt = AtomicInteger(0)
                val channel = RemoteChannel(
                    host = KnownHost(
                        name = "DowngradedMac",
                        publicKey = hostKey.publicKey,
                        addresses = emptyList(),
                        relay = HostRelay(
                            id = Relay.hostId(hostKey.publicKey),
                            urls = listOf(officialSg, communityUs, main),
                            groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                        ),
                    ),
                    client = testClient,
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> service.token(refused) },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { _, _ ->
                            dialAttempt.incrementAndGet()
                            RefusingRelaySocket(RelayRefusal.UNAUTHORIZED.closeCode)
                        },
                    ),
                )
                try {
                    val err = try {
                        ClientDataLane.dial(via = channel, policy = DataLaneRelayPolicy.NO_COMMUNITY, timeoutMs = 5_000L)
                        null
                    } catch (e: HostRpcException) {
                        e
                    }
                    assertNotNull(err)
                    assertEquals("restricted", err!!.code)
                    assertTrue(err.isOfficialRelayRestricted)
                    assertEquals(1, dialAttempt.get(), "Must not re-dial cloud relays after refreshed token drops official group")
                } finally {
                    channel.stop()
                }
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `NO_OFFICIAL policy never fetches cloud token and dials own relay without token`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-datalane-no-official-own").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val ownRelay = OwnRelayEndpoint(url = "https://own.example.com:7443")
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"SG Pro","url":"$officialSg","group":"official","state":"active"}]""",
            )
            val tokenCalls = AtomicInteger(0)
            val service = newRegionService(dir = dir, main = main, signed = signed) {
                tokenCalls.incrementAndGet()
                makeRelayToken("unused", listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), System.currentTimeMillis() + 3_600_000L)
            }
            try {
                service.setActive(true)
                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val dialedUrls = CopyOnWriteArrayList<String>()
                val sentTokens = CopyOnWriteArrayList<String?>()
                val stages = CopyOnWriteArrayList<ClientDataLane.DialStage>()
                val (clientEnd, hostEnd) = MemoryTransport.pair()
                launchDataLaneHost(hostScope, hostKey, hostEnd)

                val channel = RemoteChannel(
                    host = KnownHost(
                        name = "SelfHostedMac",
                        publicKey = hostKey.publicKey,
                        addresses = emptyList(),
                        relay = HostRelay(
                            id = Relay.hostId(hostKey.publicKey),
                            urls = listOf(officialSg, main),
                            own = ownRelay,
                            owns = listOf(ownRelay),
                            groups = listOf(RelayGroup.OFFICIAL),
                        ),
                    ),
                    client = testClient,
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused ->
                            tokenCalls.incrementAndGet()
                            service.token(refused)
                        },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { true },
                        open = { url, _ ->
                            dialedUrls.add(url)
                            BridgedRelaySocket(clientEnd) { text ->
                                sentTokens.add(extractConnectToken(text))
                            }
                        },
                    ),
                )
                try {
                    val lane = ClientDataLane.dial(
                        via = channel,
                        policy = DataLaneRelayPolicy.NO_OFFICIAL,
                        timeoutMs = 5_000L,
                        onStage = { stages.add(it) },
                    )
                    try {
                        assertEquals(DataLaneRouteKind.OWN_RELAY, lane.routeKind)
                        assertEquals(0, tokenCalls.get(), "NO_OFFICIAL must never fetch a cloud relay token")
                        assertEquals(1, dialedUrls.size)
                        assertTrue(dialedUrls.first().startsWith("wss://own.example.com:7443/"))
                        assertEquals(listOf<String?>(null), sentTokens, "Own relay must never receive a Kettu token")
                        assertEquals(listOf(ClientDataLane.DialStage.DIALING_RELAY), stages)
                    } finally {
                        lane.close()
                    }
                } finally {
                    channel.stop()
                }
            } finally {
                service.close()
            }
        } finally {
            hostScope.cancel()
            dir.deleteRecursively()
        }
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `dialDirectTransport drains and closes late transport buffered after failed attempt`() = runTest {
        val callerDispatcher = StandardTestDispatcher(testScheduler)
        val raceDispatcher = UnconfinedTestDispatcher(testScheduler)

        val addrA = DirectAddress("192.168.1.10", 47821)
        val addrB = DirectAddress("192.168.1.11", 47821)
        val addrC = DirectAddress("192.168.1.12", 47821)

        val gateA = CompletableDeferred<Unit>()
        val gateB = CompletableDeferred<Unit>()
        val gateC = CompletableDeferred<Unit>()

        val trA = TrackingTransport("A")
        val trC = TrackingTransport("C")

        val dialDeferred = async(callerDispatcher) {
            ClientDataLane.dialDirectTransport(
                addresses = listOf(addrA, addrB, addrC),
                connect = { addr ->
                    when (addr) {
                        addrA -> {
                            gateA.await()
                            trA
                        }
                        addrB -> {
                            gateB.await()
                            throw IOException("B failed")
                        }
                        addrC -> {
                            gateC.await()
                            trC
                        }
                        else -> error("unexpected address $addr")
                    }
                },
                timeoutMs = 5_000L,
                raceDispatcher = raceDispatcher,
            )
        }

        // Start dialDirectTransport on callerDispatcher so it launches A, B, C and suspends at results.receive().
        testScheduler.runCurrent()

        // Complete A (winner), then B (failure -> buffered ahead of C), then C (late success)
        // BEFORE callerDispatcher resumes from results.receive().
        // The channel buffer now holds [Failed(B), Connected(trC)] when finally drains it.
        gateA.complete(Unit)
        gateB.complete(Unit)
        gateC.complete(Unit)

        // Now resume callerDispatcher so dialDirectTransport returns trA and runs finally cleanup.
        testScheduler.runCurrent()

        val (winner, kind) = dialDeferred.await()
        assertSame(trA, winner)
        assertEquals(DataLaneRouteKind.LAN_DIRECT, kind)
        assertFalse(trA.closed.get(), "Winning transport must remain open")
        assertTrue(trC.closed.get(), "Late transport buffered after failed attempt must be closed")
    }

    @OptIn(ExperimentalCoroutinesApi::class)
    @Test
    fun `dialDirectTransport closes late transport that finishes after channel closes`() = runTest {
        val callerDispatcher = StandardTestDispatcher(testScheduler)
        val raceDispatcher = UnconfinedTestDispatcher(testScheduler)

        val addrA = DirectAddress("192.168.1.20", 47821)
        val addrLate = DirectAddress("192.168.1.21", 47821)

        val gateA = CompletableDeferred<Unit>()
        val gateLate = CompletableDeferred<Unit>()

        val trA = TrackingTransport("A")
        val trLate = TrackingTransport("Late")

        val dialDeferred = async(callerDispatcher) {
            ClientDataLane.dialDirectTransport(
                addresses = listOf(addrA, addrLate),
                connect = { addr ->
                    when (addr) {
                        addrA -> {
                            gateA.await()
                            trA
                        }
                        addrLate -> {
                            // Ignore cancellation while simulating a blocking socket connect returning late.
                            try {
                                gateLate.await()
                            } catch (_: Throwable) {
                                // Still return socket as if connect() returned just as cancellation raced.
                            }
                            trLate
                        }
                        else -> error("unexpected address $addr")
                    }
                },
                timeoutMs = 5_000L,
                raceDispatcher = raceDispatcher,
            )
        }

        testScheduler.runCurrent()
        gateA.complete(Unit)
        testScheduler.runCurrent()

        val (winner, _) = dialDeferred.await()
        assertSame(trA, winner)
        assertFalse(trA.closed.get(), "Winning transport must remain open")
        assertTrue(trLate.closed.get(), "Transport returning after raceJob cancellation must be closed")
    }
}
