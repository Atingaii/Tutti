package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.SharedFlow
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.flow.onSubscription
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.File
import java.io.IOException
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

/**
 * Regression suite for Android cold-start relay reachability and reconnect reliability (#330):
 * - Cold-start active region fallback, persisted `lastRelay`, and verified pinned bare-IP nodes
 * - `[OFFICIAL]`-only host routing without `COMMUNITY`/`main` fallback
 * - Single-flight `renewRelayToken()` on `RelayRegionService.scope` + non-blocking `/v1` probe
 * - Decoupled `tokenMs` / `attemptMs` / `welcomeMs` timeout budgets and `TOKEN_REFRESH_FAILED` accuracy
 * - Initial `Connecting` transient failure `Reconnecting` grace period vs immediate definitive verdicts
 * - `regionWatchJob` backoff wakeup on new signed region list / relay token without failure wake storms
 * - `Failed` -> `Reconnecting` transitions on foreground, network switch, and automatic backoff retries + jitter
 * - Clearing stale 90 s / 15 min cooldowns in `PathTimes` and `RelayRegionService` on network change / retry
 * - Non-disruptive `healOfflineRelay()` during active `Connecting` and pending `seedHostRegions()` promotion
 * - Overall deadline cap in `Discovery.accountHosts()` against slow/black-holed relay nodes
 */
class RelayColdStartAndReconnectFixTest {

    private val testSeed = ByteArray(32) { (0x40 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("k1" to Base64Url.encode(testPublicKey))
    private val testClient = ClientInfo(kind = "android", version = "0.0.35", platform = "android 16", account = "acct_1")

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1763200000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "k1", payload = payload, signature = sig)
    }

    private fun makeProToken(expiresAtMs: Long): RelayToken = RelayToken(
        token = "kr1.${Base64Url.encode("""{"sub":"u1","g":["official","community"]}""".toByteArray())}.sig",
        expiresAtMs = expiresAtMs,
        relayGroups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
    )

    private suspend fun withHostScope(
        block: suspend (hostScope: CoroutineScope, pair: () -> Pair<MemoryTransport, MemoryTransport>) -> Unit,
    ) {
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val transports = CopyOnWriteArrayList<MemoryTransport>()
        try {
            block(hostScope) {
                MemoryTransport.pair().also { (a, b) ->
                    transports.add(a)
                    transports.add(b)
                }
            }
        } finally {
            hostScope.cancel()
            for (tr in transports) tr.close()
        }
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
        private val closeCode: Int?,
        private val openError: Throwable? = null,
    ) : RelaySocket {
        override suspend fun open() {
            openError?.let { throw it }
        }

        override fun send(message: RelaySocketMessage) = Unit

        override suspend fun receive(): RelaySocketMessage {
            throw RelaySocketClosedException(closeCode, cause = if (closeCode == null) IOException("unreachable") else null)
        }

        override suspend fun drained(below: Int) = Unit
        override fun close() = Unit
    }

    private fun serveHost(
        hostKey: NoiseKeyPair,
        hostEnd: MemoryTransport,
        relay: HostRelay? = null,
        welcomeDelayMs: Long = 0L,
    ): suspend () -> Unit = {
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
            if (welcomeDelayMs > 0L) delay(welcomeDelayMs)
            val map = LinkedHashMap<String, JsonElement>()
            map["type"] = JsonPrimitive("welcome")
            map["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
            map["host"] = jsonObj("name" to "ColdStartMac", "platform" to "darwin", "version" to "0.1.82")
            map["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive(STANDBY_FEATURE)))
            map["terminal"] = JsonPrimitive(false)
            map["addresses"] = JsonArray(emptyList())
            if (relay != null) {
                val relayMap = LinkedHashMap<String, JsonElement>()
                relayMap["id"] = JsonPrimitive(relay.id)
                relayMap["urls"] = JsonArray(relay.urls.map { JsonPrimitive(it) })
                relay.groups?.let { groups ->
                    relayMap["groups"] = JsonArray(groups.map { JsonPrimitive(it.rawValue) })
                }
                map["relay"] = JsonObject(relayMap)
            }
            map["resume"] = JsonPrimitive("resume_cold_330")
            sendJson(JsonObject(map))
            while (true) {
                val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                if (m.value.str("type") == "ping") sendJson(pongMessage())
            }
        } catch (_: Throwable) {
        }
    }

    // ------------------------------------------------------------------------
    // 1. Cold-start active region fallback, bare-IP pinned nodes, lastRelay, OFFICIAL-only
    // ------------------------------------------------------------------------

    @Test
    fun `cold start rankedEndpoints includes active pinned bare-IP regions, prioritizes lastRelay, and supports OFFICIAL-only hosts`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-cold-start-ranked").toFile()
        try {
            val main = "https://relay.kettu.test"
            val offIp1 = "https://203.0.113.11:24443"
            val offIp2 = "https://203.0.113.12:24443"
            val offPin1 = Base64Url.encode(ByteArray(32) { 0x11 })
            val offPin2 = Base64Url.encode(ByteArray(32) { 0x12 })
            val commIp1 = "https://198.51.100.21:24443"
            val commIp2 = "https://198.51.100.22:24443"
            val commIp3 = "https://198.51.100.23:24443"
            val commIp4 = "https://198.51.100.24:24443"
            val commPin = Base64Url.encode(ByteArray(32) { 0x21 })

            val signed = signRegionList(
                serial = 5,
                regionsJson = """[
                    {"id":"off-1","name":"Official 1","url":"$offIp1","pin":"$offPin1","group":"official","state":"active"},
                    {"id":"off-2","name":"Official 2","url":"$offIp2","pin":"$offPin2","group":"official","state":"active"},
                    {"id":"comm-1","name":"Community 1","url":"$commIp1","pin":"$commPin","group":"community","state":"active"},
                    {"id":"comm-2","name":"Community 2","url":"$commIp2","pin":"$commPin","group":"community","state":"active"},
                    {"id":"comm-3","name":"Community 3","url":"$commIp3","pin":"$commPin","group":"community","state":"active"},
                    {"id":"comm-4","name":"Community 4","url":"$commIp4","pin":"$commPin","group":"community","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = File(dir, "regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = { makeProToken(System.currentTimeMillis() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(404, ByteArray(0))
                    }
                },
                // Do not measure RTTs to simulate a brand-new cold start with empty in-memory times.
                pinger = { null },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                withTimeout(5_000L) {
                    while (service.snapshot().regions.size < 6 || service.token() == null) delay(15L)
                }

                // Case A: OFFICIAL-only host with bare-IP-only urls and persisted lastRelay = offIp2.
                // No hostRegions() or seedHostRegions() has been called yet (cold start!).
                val officialOnlyRelay = HostRelay(
                    id = Relay.hostId(ByteArray(32) { 0x05 }),
                    urls = listOf(offIp1),
                    groups = listOf(RelayGroup.OFFICIAL),
                )
                val officialEndpoints = service.rankedEndpoints(
                    hostId = "cold-official-host",
                    hostRelay = officialOnlyRelay,
                    includeOfficial = true,
                    includeFastestRegions = false,
                    lastRelay = offIp2,
                )
                assertTrue(officialEndpoints.isNotEmpty(), "OFFICIAL-only bare-IP cold start must never return empty endpoints")
                assertEquals(offIp2, officialEndpoints.first().origin, "Persisted bare-IP lastRelay must be tried first on cold start")
                assertEquals(offPin2, officialEndpoints.first().pin)
                assertTrue(officialEndpoints.any { it.origin == offIp1 && it.pin == offPin1 })
                assertTrue(officialEndpoints.none { it.origin == main || it.origin.startsWith("https://198.51.100.") })

                // Case B: Combined OFFICIAL + COMMUNITY cold start caps community cold-start additions to PAIRING_FASTEST_REGIONS (3).
                val mixedRelay = HostRelay(
                    id = Relay.hostId(ByteArray(32) { 0x06 }),
                    urls = listOf(main),
                    groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                )
                val mixedEndpoints = service.rankedEndpoints(
                    hostId = "cold-mixed-host",
                    hostRelay = mixedRelay,
                    includeOfficial = true,
                    includeFastestRegions = false,
                )
                assertTrue(mixedEndpoints.any { it.origin == offIp1 })
                assertTrue(mixedEndpoints.any { it.origin == offIp2 })
                val communityNonMain = mixedEndpoints.filter { it.origin.startsWith("https://198.51.100.") }
                assertEquals(RelayRegionService.PAIRING_FASTEST_REGIONS, communityNonMain.size)
                assertTrue(mixedEndpoints.any { it.origin == main })
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `RemoteChannel cold start connects to OFFICIAL-only host over pinned bare-IP region without prior hostRegions`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val dir = Files.createTempDirectory("kettu-cold-official-ch").toFile()
            try {
                val main = "https://relay.kettu.test"
                val offIp = "https://203.0.113.88:24443"
                val offPin = Base64Url.encode(ByteArray(32) { 0x77 })
                val signed = signRegionList(
                    serial = 8,
                    regionsJson = """[
                        {"id":"off-cn","name":"Official CN","url":"$offIp","pin":"$offPin","group":"official","state":"active"},
                        {"id":"main","name":"Main","url":"$main","state":"active"}
                    ]""",
                )
                val regionsFile = File(dir, "regions.json")
                // Seed persisted signed list to emulate cold restart with cached regions.json.
                regionsFile.writeText(
                    """{"version":1,"signed":${Json.encodeToString(JsonObject.serializer(), signed.toJson())},"serial":8}""",
                    Charsets.UTF_8,
                )
                val service = RelayRegionService(
                    main = main,
                    keys = testKeys,
                    file = regionsFile,
                    accessToken = { "oauth" },
                    exchangeRelayToken = { makeProToken(System.currentTimeMillis() + 3_600_000L) },
                    fetcher = AccountHttpFetcher {
                        AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                    },
                    pinger = { null },
                )
                try {
                    service.setActive(true)
                    val hostKey = NoiseKeyPair.generate()
                    val deviceKey = NoiseKeyPair.generate()
                    val relayId = Relay.hostId(hostKey.publicKey)
                    val hostRelay = HostRelay(
                        id = relayId,
                        urls = listOf(offIp),
                        groups = listOf(RelayGroup.OFFICIAL),
                    )
                    val host = KnownHost(
                        name = "ProBareIpMac",
                        publicKey = hostKey.publicKey,
                        relay = hostRelay,
                        lastRelay = offIp,
                    )
                    val dialed = CopyOnWriteArrayList<Pair<String, String?>>()
                    val channel = RemoteChannel(
                        host = host,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { service.token(it) },
                            regions = service,
                            allowed = { true },
                            isSignedIn = { true },
                            staggerMs = 50L,
                            open = { url, pin ->
                                dialed.add(url to pin)
                                val (devEnd, hostEnd) = makePair()
                                hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay)() }
                                BridgedRelaySocket(devEnd)
                            },
                        ),
                        timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                    )
                    try {
                        channel.start()
                        withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                        assertEquals(offIp, (channel.reachState.value as HostReach.Relay).origin)
                        assertEquals(offPin, dialed.first().second)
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
    }

    // ------------------------------------------------------------------------
    // 2. Single-flight renewRelayToken on service scope + non-blocking /v1 probe
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService token does not block on slow or failing GET v1 and preserves in-flight exchange on caller cancel`() = runBlocking {
        val exchangeCalls = AtomicInteger(0)
        val exchangeStarted = CompletableDeferred<Unit>()
        val allowExchangeFinish = CompletableDeferred<Unit>()
        val exchangeCancelled = AtomicBoolean(false)
        val changeEvents = AtomicInteger(0)

        val service = RelayRegionService(
            main = "https://relay.kettu.test",
            keys = testKeys,
            accessToken = { "oauth_fallback" },
            exchangeRelayToken = {
                exchangeCalls.incrementAndGet()
                exchangeStarted.complete(Unit)
                try {
                    allowExchangeFinish.await()
                } catch (e: CancellationException) {
                    exchangeCancelled.set(true)
                    throw e
                }
                makeProToken(System.currentTimeMillis() + 3_600_000L)
            },
            fetcher = AccountHttpFetcher { req ->
                if (req.url.endsWith(Relay.INFO_PATH)) {
                    // Simulate slow/black-holed GET /v1 that fails after 3 seconds.
                    delay(3_000L)
                    AccountHttpResponse(503, ByteArray(0))
                } else {
                    AccountHttpResponse(503, ByteArray(0))
                }
            },
        )
        val watcher = launch(Dispatchers.Default) {
            service.changes().collect { changeEvents.incrementAndGet() }
        }
        try {
            service.setActive(true)
            val changesBefore = changeEvents.get()

            // Start a caller that gets cancelled mid-way (simulating a channel attempt timeout/interrupt).
            val cancelledCaller = launch {
                service.token(null)
            }
            withTimeout(5_000L) { exchangeStarted.await() }
            cancelledCaller.cancel()
            cancelledCaller.join()

            // Underlying exchange must survive caller cancellation, finish, cache token, and emit change!
            assertFalse(exchangeCancelled.get(), "Caller cancellation must not cancel single-flight renewRelayToken")
            val startedFinishMs = System.currentTimeMillis()
            allowExchangeFinish.complete(Unit)
            withTimeout(5_000L) {
                while (changeEvents.get() <= changesBefore) delay(10L)
            }

            // Next token() returns immediately from cache (without waiting 3s for /v1 and without re-exchanging).
            val tok = withTimeout(1_000L) { service.token(null) }
            val elapsedMs = System.currentTimeMillis() - startedFinishMs
            assertNotNull(tok)
            assertTrue(tok!!.startsWith("kr1."))
            assertEquals(1, exchangeCalls.get(), "Cached single-flight relay token must be reused")
            assertTrue(elapsedMs < 1_500L, "token() must not block on slow failing GET /v1 (took ${elapsedMs}ms)")
        } finally {
            watcher.cancel()
            service.close()
        }
    }

    // ------------------------------------------------------------------------
    // 3. Decoupled tokenMs / attemptMs / welcomeMs + TOKEN_REFRESH_FAILED + Connecting grace
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel decouples tokenMs and welcomeMs from attemptMs and classifies token timeout accurately`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val relayId = Relay.hostId(hostKey.publicKey)
            val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
            val host = KnownHost(name = "DecoupledBudgetMac", publicKey = hostKey.publicKey, relay = hostRelay)

            // Part A: token takes 350ms (> attemptMs=250ms) AND welcome takes 350ms (> attemptMs=250ms).
            // With decoupled budgets (tokenMs=900ms, attemptMs=250ms, welcomeMs=900ms), cold start succeeds!
            val channelA = RemoteChannel(
                host = host,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    token = {
                        delay(350L)
                        "kr1.decoupled"
                    },
                    open = { _, _ ->
                        val (devEnd, hostEnd) = makePair()
                        hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay, welcomeDelayMs = 350L)() }
                        BridgedRelaySocket(devEnd)
                    },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 250L,
                    tokenMs = 1_500L,
                    welcomeMs = 1_500L,
                    backoffMs = 50L,
                ),
            )
            try {
                channelA.start()
                withTimeout(5_000L) { channelA.connectionState.first { it is ConnectionState.Online } }
            } finally {
                channelA.stop()
            }

            // Part B: token hangs beyond tokenMs -> must classify as TOKEN_REFRESH_FAILED (not RELAY_UNREACHABLE).
            val channelB = RemoteChannel(
                host = host,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    token = {
                        delay(5_000L)
                        "never"
                    },
                    isSignedIn = { true },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 500L,
                    tokenMs = 200L,
                    reconnectingMs = 120L,
                    backoffMs = 500L,
                ),
            )
            try {
                channelB.start()
                val failed = withTimeout(5_000L) {
                    channelB.connectionState.first { it is ConnectionState.Failed } as ConnectionState.Failed
                }
                assertEquals(ConnectionFailure.TOKEN_REFRESH_FAILED, failed.failure)
            } finally {
                channelB.stop()
            }
        }
    }

    @Test
    fun `initial Connecting transient failure enters Reconnecting grace period while HOST_OFFLINE transitions immediately`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val relayId = Relay.hostId(hostKey.publicKey)
            val hostRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN))
            val host = KnownHost(name = "GraceMac", publicKey = hostKey.publicKey, relay = hostRelay)

            // Part A: First attempt fails transiently; second attempt succeeds within reconnectingMs.
            // State must go Connecting -> Reconnecting -> Online without ever flashing Failed!
            val attemptNum = AtomicInteger(0)
            val seenStates = CopyOnWriteArrayList<ConnectionState>()
            val channelA = RemoteChannel(
                host = host,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    token = { "kr1.tok" },
                    open = { _, _ ->
                        if (attemptNum.incrementAndGet() == 1) {
                            RefusingRelaySocket(closeCode = null)
                        } else {
                            val (devEnd, hostEnd) = makePair()
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay)() }
                            BridgedRelaySocket(devEnd)
                        }
                    },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 1_500L,
                    reconnectingMs = 2_000L,
                    backoffMs = 40L,
                    maxBackoffMs = 80L,
                ),
            )
            val subscribed = CompletableDeferred<Unit>()
            val sawOnline = CompletableDeferred<Unit>()
            val collector = launch(Dispatchers.Default) {
                (channelA.messages as SharedFlow<ChannelMessage>)
                    .onSubscription { subscribed.complete(Unit) }
                    .collect {
                        if (it is ChannelMessage.State) {
                            seenStates.add(it.state)
                            if (it.state is ConnectionState.Online) sawOnline.complete(Unit)
                        }
                    }
            }
            try {
                withTimeout(5_000L) { subscribed.await() }
                channelA.start()
                withTimeout(5_000L) { channelA.connectionState.first { it is ConnectionState.Online } }
                withTimeout(5_000L) { sawOnline.await() }
                assertTrue(seenStates.any { it is ConnectionState.Reconnecting }, "Expected Reconnecting grace state, got $seenStates")
                assertFalse(seenStates.any { it is ConnectionState.Failed }, "Transient initial failure within grace must not flash Failed: $seenStates")
            } finally {
                collector.cancel()
                channelA.stop()
            }

            // Part B: Definitive 4404 HOST_OFFLINE transitions to Offline immediately without waiting reconnectingMs (5s).
            val channelB = RemoteChannel(
                host = host,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    token = { "kr1.tok" },
                    open = { _, _ -> RefusingRelaySocket(closeCode = RelayRefusal.OFFLINE.closeCode) },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 1_500L,
                    reconnectingMs = 5_000L,
                    backoffMs = 5_000L,
                ),
            )
            try {
                val startMs = System.currentTimeMillis()
                channelB.start()
                withTimeout(2_000L) { channelB.connectionState.first { it is ConnectionState.Offline } }
                val elapsedMs = System.currentTimeMillis() - startMs
                assertTrue(elapsedMs < 1_500L, "Definitive HOST_OFFLINE should transition immediately (took ${elapsedMs}ms)")
            } finally {
                channelB.stop()
            }
        }
    }

    // ------------------------------------------------------------------------
    // 4. regionWatchJob wakes offline channel on new signed list / token without wake storms
    // ------------------------------------------------------------------------

    @Test
    fun `regionWatchJob wakes backing-off channel when signed region list arrives and ignores region failure churn`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val dir = Files.createTempDirectory("kettu-region-watch-wake").toFile()
            try {
                val main = "https://relay.kettu.test"
                val shIp = "https://203.0.113.55:24443"
                val shPin = Base64Url.encode(ByteArray(32) { 0x55 })
                val signed = signRegionList(
                    serial = 20,
                    regionsJson = """[
                        {"id":"sh-1","name":"Shanghai","url":"$shIp","pin":"$shPin","group":"official","state":"active"},
                        {"id":"main","name":"Main","url":"$main","state":"active"}
                    ]""",
                )
                val serveRegions = AtomicBoolean(false)
                val service = RelayRegionService(
                    main = main,
                    keys = testKeys,
                    file = File(dir, "regions.json"),
                    accessToken = { "oauth" },
                    exchangeRelayToken = { makeProToken(System.currentTimeMillis() + 3_600_000L) },
                    fetcher = AccountHttpFetcher { req ->
                        when {
                            req.url.endsWith(Relay.INFO_PATH) ->
                                AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                            req.url.endsWith(Relay.REGIONS_PATH) && serveRegions.get() ->
                                AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                            else -> AccountHttpResponse(503, ByteArray(0))
                        }
                    },
                    timing = RelayRegionService.Timing(retryGapMs = 10L),
                    pinger = { null },
                )
                try {
                    service.setActive(true)
                    assertNotNull(service.token())

                    val hostKey = NoiseKeyPair.generate()
                    val deviceKey = NoiseKeyPair.generate()
                    val relayId = Relay.hostId(hostKey.publicKey)
                    val hostRelay = HostRelay(id = relayId, urls = listOf(main))
                    val host = KnownHost(name = "RegionWakeMac", publicKey = hostKey.publicKey, relay = hostRelay)

                    val dialCount = AtomicInteger(0)
                    val channel = RemoteChannel(
                        host = host,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { service.token(it) },
                            regions = service,
                            staggerMs = 30L,
                            open = { url, _ ->
                                dialCount.incrementAndGet()
                                if (url.startsWith("wss://203.0.113.55:24443")) {
                                    val (devEnd, hostEnd) = makePair()
                                    hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay)() }
                                    BridgedRelaySocket(devEnd)
                                } else {
                                    RefusingRelaySocket(closeCode = null)
                                }
                            },
                        ),
                        // Very long backoff proves regionWatchJob wakes the channel instead of sleeping 30s.
                        timing = RemoteChannel.Timing(
                            attemptMs = 1_500L,
                            reconnectingMs = 80L,
                            backoffMs = 30_000L,
                            maxBackoffMs = 30_000L,
                        ),
                    )
                    try {
                        channel.start()
                        withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Failed } }
                        val dialsWhileSleeping = dialCount.get()

                        // Triggering repeated region failure emits changes() but must NOT cause a wake storm.
                        service.failed(main)
                        service.failed(main)
                        delay(150L)
                        assertEquals(dialsWhileSleeping, dialCount.get(), "Region failure cooldown change must not wake backoff loop")

                        // Now deliver the signed region list with shIp; regionWatchJob must wake immediately!
                        serveRegions.set(true)
                        val wakeStartMs = System.currentTimeMillis()
                        service.failed()
                        withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                        val wakeElapsedMs = System.currentTimeMillis() - wakeStartMs
                        assertEquals(shIp, (channel.reachState.value as HostReach.Relay).origin)
                        assertTrue(wakeElapsedMs < 3_000L, "regionWatchJob must wake out of 30s backoff (took ${wakeElapsedMs}ms)")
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
    }

    // ------------------------------------------------------------------------
    // 5. Failed -> Reconnecting transitions + jittered exponential backoff
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel transitions Failed to Reconnecting on foreground, networkChanged, and automatic retry with jittered backoff`() = runBlocking {
        // Verify jittered backoff helper bounds and spread.
        val minSample = RemoteChannel.computeBackoffMs(failures = 1, backoffMs = 1_000L, maxBackoffMs = 30_000L, randomUnit = 0.0)
        val maxSample = RemoteChannel.computeBackoffMs(failures = 1, backoffMs = 1_000L, maxBackoffMs = 30_000L, randomUnit = 1.0)
        assertEquals(800L, minSample)
        assertEquals(1_200L, maxSample)
        val capMin = RemoteChannel.computeBackoffMs(failures = 10, backoffMs = 1_000L, maxBackoffMs = 30_000L, randomUnit = 0.0)
        val capMax = RemoteChannel.computeBackoffMs(failures = 10, backoffMs = 1_000L, maxBackoffMs = 30_000L, randomUnit = 1.0)
        assertEquals(24_000L, capMin)
        assertEquals(30_000L, capMax)

        // Verify state transitions out of Failed into Reconnecting on automatic retry, setForeground(true), and networkChanged().
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val relayId = Relay.hostId(hostKey.publicKey)
        val host = KnownHost(
            name = "StateTransitionMac",
            publicKey = hostKey.publicKey,
            relay = HostRelay(id = relayId, urls = listOf(Relay.MAIN)),
        )
        val attemptDelayMs = AtomicLong(0L)
        val seenStates = CopyOnWriteArrayList<ConnectionState>()
        val channel = RemoteChannel(
            host = host,
            client = testClient,
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { "kr1.tok" },
                open = { _, _ ->
                    val d = attemptDelayMs.get()
                    object : RelaySocket {
                        override suspend fun open() {
                            if (d > 0L) delay(d)
                        }
                        override fun send(message: RelaySocketMessage) = Unit
                        override suspend fun receive(): RelaySocketMessage {
                            throw RelaySocketClosedException(null, cause = IOException("unreachable"))
                        }
                        override suspend fun drained(below: Int) = Unit
                        override fun close() = Unit
                    }
                },
            ),
            timing = RemoteChannel.Timing(
                attemptMs = 1_000L,
                reconnectingMs = 80L,
                backoffMs = 120L,
                maxBackoffMs = 200L,
            ),
        )
        val subscribed = CompletableDeferred<Unit>()
        val collector = launch(Dispatchers.Default) {
            (channel.messages as SharedFlow<ChannelMessage>)
                .onSubscription { subscribed.complete(Unit) }
                .collect { if (it is ChannelMessage.State) seenStates.add(it.state) }
        }
        try {
            withTimeout(5_000L) { subscribed.await() }
            channel.start()
            withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Failed } }

            // 1. Automatic backoff retry transitions Failed -> Reconnecting while attempt is running, then back to Failed.
            attemptDelayMs.set(120L)
            val beforeAutoCount = seenStates.size
            withTimeout(5_000L) {
                while (seenStates.drop(beforeAutoCount).none { it is ConnectionState.Reconnecting }) {
                    delay(10L)
                }
            }
            withTimeout(5_000L) {
                channel.connectionState.first { it is ConnectionState.Failed }
            }

            // 2. setForeground(true) transitions Failed -> Reconnecting immediately.
            channel.setForeground(false)
            delay(30L)
            val beforeFgCount = seenStates.size
            channel.setForeground(true)
            withTimeout(5_000L) {
                while (seenStates.drop(beforeFgCount).none { it is ConnectionState.Reconnecting }) {
                    delay(10L)
                }
            }
            withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Failed } }

            // 3. networkChanged() transitions Failed -> Reconnecting immediately.
            val beforeNetCount = seenStates.size
            channel.networkChanged()
            withTimeout(5_000L) {
                while (seenStates.drop(beforeNetCount).none { it is ConnectionState.Reconnecting }) {
                    delay(10L)
                }
            }
        } finally {
            collector.cancel()
            channel.stop()
        }
    }

    // ------------------------------------------------------------------------
    // 6. Clearing stale cooldowns on networkChanged() / retry() / onNetworkRecovered()
    // ------------------------------------------------------------------------

    @Test
    fun `networkChanged and retry clear stale 15-minute cooldowns and v1 suppression in PathTimes and RelayRegionService`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-cooldown-clear").toFile()
        try {
            val main = "https://relay.kettu.test"
            val hkOrigin = "https://hk-1.relay.kettu.test"
            val signed = signRegionList(
                serial = 3,
                regionsJson = """[
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","group":"community","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val infoFetchCount = AtomicInteger(0)
            val infoSucceeds = AtomicBoolean(false)
            val regionsFetchCount = AtomicInteger(0)
            val clock = AtomicLong(1_763_200_000_000L)

            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = File(dir, "regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = { makeProToken(clock.get() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) -> {
                            infoFetchCount.incrementAndGet()
                            if (infoSucceeds.get()) {
                                AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                            } else {
                                AccountHttpResponse(503, ByteArray(0))
                            }
                        }
                        req.url.endsWith(Relay.REGIONS_PATH) -> {
                            regionsFetchCount.incrementAndGet()
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        }
                        else -> AccountHttpResponse(404, ByteArray(0))
                    }
                },
                timing = RelayRegionService.Timing(retryGapMs = 30_000L),
                nowMs = { clock.get() },
            )
            try {
                // PathTimes.clearFailures() clears 15-min repeated cooldown while keeping RTT samples.
                val pt = PathTimes(nowMs = { clock.get() })
                pt.sample("relay $hkOrigin", 20.0)
                pt.failed("relay $hkOrigin", clock.get())
                pt.failed("relay $hkOrigin", clock.get())
                assertTrue(pt.isRepeatedFailureCoolingDown("relay $hkOrigin", clock.get()))
                pt.clearFailures()
                assertFalse(pt.isCoolingDown("relay $hkOrigin", clock.get()))
                assertEquals(20.0, pt.rtt("relay $hkOrigin"))

                // RelayRegionService: 2 failures trigger 15-min cooldown + failed /v1 sets suppression.
                service.setActive(true)
                service.token(null)
                withTimeout(5_000L) {
                    while (infoFetchCount.get() < 1) delay(10L)
                }
                service.failed(hkOrigin)
                service.failed(hkOrigin)
                assertTrue(service.isRepeatedFailureCoolingDown(hkOrigin))
                assertTrue(service.isCoolingDown(hkOrigin))

                // onNetworkRecovered() clears cooldowns, clears /v1 suppression, and triggers region refresh immediately.
                infoSucceeds.set(true)
                val infoBefore = infoFetchCount.get()
                val regionsBefore = regionsFetchCount.get()
                service.onNetworkRecovered()
                assertFalse(service.isRepeatedFailureCoolingDown(hkOrigin))
                assertFalse(service.isCoolingDown(hkOrigin))
                withTimeout(5_000L) {
                    while (infoFetchCount.get() <= infoBefore || regionsFetchCount.get() <= regionsBefore) {
                        delay(15L)
                    }
                }
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 7. Non-disruptive healOfflineRelay during Connecting + pending seedHostRegions promotion
    // ------------------------------------------------------------------------

    @Test
    fun `healOfflineRelay does not interrupt active Connecting dial when route is unchanged and seedHostRegions promotes pending origins`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val dir = Files.createTempDirectory("kettu-heal-nondisrupt").toFile()
            try {
                val main = "https://relay.kettu.test"
                val newBareIp = "https://203.0.113.99:24443"
                val newPin = Base64Url.encode(ByteArray(32) { 0x99.toByte() })
                val signed = signRegionList(
                    serial = 15,
                    regionsJson = """[
                        {"id":"new-1","name":"New Node","url":"$newBareIp","pin":"$newPin","group":"official","state":"active"},
                        {"id":"main","name":"Main","url":"$main","state":"active"}
                    ]""",
                )
                val allowList = AtomicBoolean(false)
                val service = RelayRegionService(
                    main = main,
                    keys = testKeys,
                    file = File(dir, "regions.json"),
                    accessToken = { "oauth" },
                    exchangeRelayToken = { makeProToken(System.currentTimeMillis() + 3_600_000L) },
                    fetcher = AccountHttpFetcher { req ->
                        when {
                            req.url.endsWith(Relay.INFO_PATH) ->
                                AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                            req.url.endsWith(Relay.REGIONS_PATH) && allowList.get() ->
                                AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                            else -> AccountHttpResponse(503, ByteArray(0))
                        }
                    },
                    timing = RelayRegionService.Timing(retryGapMs = 10L),
                    pinger = { null },
                )
                try {
                    service.setActive(true)
                    assertNotNull(service.token())

                    // Part A: seedHostRegions before signed list arrives retains unknown bare IP and promotes it once fetched.
                    val hostId = "pending-seed-host"
                    assertFalse(service.seedHostRegions(hostId, listOf(newBareIp)))
                    allowList.set(true)
                    service.failed()
                    withTimeout(5_000L) {
                        while (service.ranked(hostId)?.any { it.origin == newBareIp } != true) delay(15L)
                    }
                    assertEquals(newPin, service.ranked(hostId)?.first { it.origin == newBareIp }?.pin)

                    // Part B: RemoteChannel in Connecting state must NOT be interrupted by healOfflineRelay with identical route.
                    val hostKey = NoiseKeyPair.generate()
                    val deviceKey = NoiseKeyPair.generate()
                    val relayId = Relay.hostId(hostKey.publicKey)
                    val hostRelay = HostRelay(id = relayId, urls = listOf(main))
                    val host = KnownHost(
                        name = "ConnectingMac",
                        publicKey = hostKey.publicKey,
                        relay = hostRelay,
                        lastRelay = main,
                    )
                    val firstDialStarted = CompletableDeferred<Unit>()
                    val releaseFirstDial = CompletableDeferred<Unit>()
                    val dialAttempts = AtomicInteger(0)
                    val firstDialCancelled = AtomicBoolean(false)
                    val channel = RemoteChannel(
                        host = host,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { "kr1.tok" },
                            open = { _, _ ->
                                dialAttempts.incrementAndGet()
                                firstDialStarted.complete(Unit)
                                val (devEnd, hostEnd) = makePair()
                                object : RelaySocket {
                                    override suspend fun open() {
                                        try {
                                            releaseFirstDial.await()
                                        } catch (e: CancellationException) {
                                            firstDialCancelled.set(true)
                                            throw e
                                        }
                                        hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay)() }
                                    }

                                    override fun send(message: RelaySocketMessage) {
                                        if (message is RelaySocketMessage.Data) devEnd.send(message.data)
                                    }

                                    private var joined = false
                                    override suspend fun receive(): RelaySocketMessage {
                                        if (!joined) {
                                            joined = true
                                            return RelaySocketMessage.Text("""{"type":"joined"}""")
                                        }
                                        return try {
                                            RelaySocketMessage.Data(devEnd.receive())
                                        } catch (_: Throwable) {
                                            throw RelaySocketClosedException(1006)
                                        }
                                    }

                                    override suspend fun drained(below: Int) = devEnd.drained(below)
                                    override fun close() = devEnd.close()
                                }
                            },
                        ),
                        timing = RemoteChannel.Timing(attemptMs = 5_000L, backoffMs = 50L),
                    )
                    try {
                        channel.start()
                        withTimeout(5_000L) { firstDialStarted.await() }
                        assertEquals(ConnectionState.Connecting, channel.connectionState.value)

                        // Identical relay + lastRelay + hasNewRegional=false must be a non-disruptive no-op.
                        assertFalse(channel.healOfflineRelay(hostRelay, lastRelay = main, hasNewRegional = false))
                        delay(50L)
                        assertFalse(firstDialCancelled.get(), "Unchanged healOfflineRelay must not interrupt active Connecting dial")
                        assertEquals(1, dialAttempts.get())

                        releaseFirstDial.complete(Unit)
                        withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                        assertEquals(1, dialAttempts.get())
                    } finally {
                        releaseFirstDial.complete(Unit)
                        channel.stop()
                    }
                } finally {
                    service.close()
                }
            } finally {
                dir.deleteRecursively()
            }
        }
    }

    // ------------------------------------------------------------------------
    // 8. Discovery.accountHosts overall timeout cap against hung nodes
    // ------------------------------------------------------------------------

    @Test
    fun `Discovery accountHosts returns fast responses within timeoutMs even when one relay hangs`() = runBlocking {
        val key = NoiseKeyPair.generate().publicKey
        val relayId = Relay.hostId(key)
        val body = """{"hosts":[{"id":"$relayId","key":"${Base64Url.encode(key)}","name":"FastMac","platform":"darwin"}]}"""
        val hungCancelled = CompletableDeferred<Unit>()

        val startMs = System.currentTimeMillis()
        val result = Discovery.accountHosts(
            endpoints = listOf(
                RelayEndpoint("https://fast.relay.test"),
                RelayEndpoint("https://blackhole.relay.test"),
            ),
            token = "kr1.tok",
            pairedPublicKeys = emptySet(),
            timeoutMs = 250L,
            fetch = { ep, _, _ ->
                if (ep.origin == "https://fast.relay.test") {
                    delay(20L)
                    200 to body.toByteArray(Charsets.UTF_8)
                } else {
                    try {
                        delay(15_000L)
                        503 to ByteArray(0)
                    } catch (e: CancellationException) {
                        hungCancelled.complete(Unit)
                        throw e
                    }
                }
            },
        )
        val elapsedMs = System.currentTimeMillis() - startMs

        assertTrue(result is AccountHosts.Listed, "Expected fast relay hosts to survive timeout, got $result")
        val listed = (result as AccountHosts.Listed).hosts
        assertEquals(1, listed.size)
        assertEquals(relayId, listed.single().relayId)
        assertEquals(listOf("https://fast.relay.test"), listed.single().relays)
        assertTrue(elapsedMs < 2_000L, "accountHosts must respect timeoutMs instead of blocking 15s (took ${elapsedMs}ms)")
        withTimeout(2_000L) { hungCancelled.await() }
    }
}
