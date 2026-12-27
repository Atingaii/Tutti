package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.first
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.File
import java.nio.file.Files
import java.time.Instant
import java.time.ZoneOffset
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

/**
 * Regression tests covering bare-IP official regional relay classification, verified forwarded
 * region persistence with latest-serial-wins merge, online HostReach hot refresh, sign-out / toggle
 * disconnection, 4401 signed-out classification, and AccountPairing fallback URL hygiene.
 */
class OfficialBareIpRelayFixTest {

    private val testSeed = ByteArray(32) { (0x20 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("t1" to Base64Url.encode(testPublicKey))

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1700000000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "t1", payload = payload, signature = sig)
    }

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
        private val onConnectText: (String) -> Unit = {},
        private val mem: MemoryTransport,
    ) : RelaySocket {
        private var joinedDelivered = false
        @Volatile
        var closed: Boolean = false
            private set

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

        override fun close() {
            closed = true
            mem.close()
        }
    }

    private fun serveHost(
        hostKey: NoiseKeyPair,
        hostEnd: MemoryTransport,
        relay: HostRelay? = null,
        addresses: List<DirectAddress> = emptyList(),
        resumeToken: String = "resume_tok_fix",
        onStandbyJoined: (() -> Unit)? = null,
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
            if (hello.str("standby") == "join") {
                sendJson(jsonObj("type" to "standby"))
                onStandbyJoined?.invoke()
            } else {
                val map = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                map["type"] = JsonPrimitive("welcome")
                map["protocol"] = JsonPrimitive(4)
                map["host"] = jsonObj("name" to "TestMac", "platform" to "darwin", "version" to "0.3.0")
                map["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby"), JsonPrimitive("relay-regions")))
                map["terminal"] = JsonPrimitive(false)
                map["addresses"] = JsonArray(addresses.map { jsonObj("host" to it.host, "port" to it.port) })
                if (relay != null) {
                    val relayMap = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                    relayMap["id"] = JsonPrimitive(relay.id)
                    relayMap["urls"] = JsonArray(relay.urls.map { JsonPrimitive(it) })
                    if (relay.pin != null) relayMap["pin"] = JsonPrimitive(relay.pin)
                    if (relay.own != null) {
                        val ownMap = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                        ownMap["url"] = JsonPrimitive(relay.own.url)
                        if (relay.own.pin != null) ownMap["pin"] = JsonPrimitive(relay.own.pin)
                        relayMap["own"] = JsonObject(ownMap)
                    }
                    map["relay"] = JsonObject(relayMap)
                }
                map["device"] = jsonObj("id" to "dev-1", "name" to "Pixel")
                map["resume"] = JsonPrimitive(resumeToken)
                if (hello["resume"] != null) {
                    map["resumed"] = jsonObj("request" to 0)
                }
                sendJson(JsonObject(map))
            }

            while (true) {
                val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                when (m.value.str("type")) {
                    "ping" -> sendJson(pongMessage())
                    "standby.promote" -> {
                        val welcomeMap = LinkedHashMap<String, kotlinx.serialization.json.JsonElement>()
                        welcomeMap["type"] = JsonPrimitive("welcome")
                        welcomeMap["protocol"] = JsonPrimitive(4)
                        welcomeMap["host"] = jsonObj("name" to "TestMac", "platform" to "darwin", "version" to "0.3.0")
                        welcomeMap["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby"), JsonPrimitive("relay-regions")))
                        welcomeMap["terminal"] = JsonPrimitive(false)
                        welcomeMap["addresses"] = JsonArray(addresses.map { jsonObj("host" to it.host, "port" to it.port) })
                        welcomeMap["device"] = jsonObj("id" to "dev-1", "name" to "Pixel")
                        welcomeMap["resume"] = JsonPrimitive(resumeToken)
                        welcomeMap["resumed"] = jsonObj("request" to 0)
                        sendJson(JsonObject(welcomeMap))
                    }
                }
            }
        } catch (_: Throwable) {
        }
    }

    // ------------------------------------------------------------------------
    // 1. RelayUse.summarize bare-IP official classification & dual-relay safety
    // ------------------------------------------------------------------------

    @Test
    fun `RelayUse summarize keeps bare-IP official nodes out of ownOrigins and ownRelays`() {
        val bareIpOfficial = "https://203.0.113.80:24443"
        val unknownBareIp = "https://198.51.100.7:24443"
        val configuredOwn = "https://own.example.com:7443"

        // Case A: Explicit own = false with region = null and unknown origin stays official.
        val explicitOfficial = RelayUse.summarize(
            isSignedIn = true,
            kettuRelayOn = true,
            hosts = listOf(
                RelayHostSnapshot(
                    state = ConnectionState.Online,
                    reach = HostReach.Relay(origin = bareIpOfficial, region = null, own = false),
                    ownRelay = null,
                    usesKettuRelay = true,
                ),
            ),
        )
        assertEquals(RelayUse.Summary.Kettu(listOf(bareIpOfficial)), explicitOfficial.summary)
        assertTrue(explicitOfficial.ownOrigins.isEmpty())
        assertTrue(explicitOfficial.ownRelays.isEmpty())

        // Case B: Dual-relay host routed over an unknown bare-IP official node (own == null, region == null)
        // must classify as official and keep configuredOwn in STANDBY without polluting ownRelays.
        val dualOnUnknownBareIp = RelayUse.summarize(
            isSignedIn = true,
            kettuRelayOn = true,
            hosts = listOf(
                RelayHostSnapshot(
                    state = ConnectionState.Online,
                    reach = HostReach.Relay(origin = unknownBareIp, region = null, own = null),
                    ownRelay = configuredOwn,
                    usesKettuRelay = true,
                ),
            ),
        )
        assertEquals(RelayUse.Summary.Kettu(listOf(unknownBareIp)), dualOnUnknownBareIp.summary)
        assertTrue(dualOnUnknownBareIp.ownOrigins.isEmpty())
        assertEquals(
            listOf(OwnRelayStatus(origin = configuredOwn, state = OwnRelayStatus.State.STANDBY)),
            dualOnUnknownBareIp.ownRelays,
        )

        // Case C: Unknown origin recognized via isOfficialOrigin callback is always official.
        val recognizedByCallback = RelayUse.summarize(
            isSignedIn = true,
            kettuRelayOn = true,
            hosts = listOf(
                RelayHostSnapshot(
                    state = ConnectionState.Online,
                    reach = HostReach.Relay(origin = bareIpOfficial, region = null, own = null),
                    ownRelay = null,
                    usesKettuRelay = false,
                ),
            ),
            isOfficialOrigin = { it == bareIpOfficial },
        )
        assertEquals(RelayUse.Summary.Kettu(listOf(bareIpOfficial)), recognizedByCallback.summary)
        assertTrue(recognizedByCallback.ownRelays.isEmpty())

        // Case D: Own-only host without configured ownRelay (legacy) still classifies own reach cleanly.
        val legacyOwnOnly = RelayUse.summarize(
            isSignedIn = false,
            kettuRelayOn = false,
            hosts = listOf(
                RelayHostSnapshot(
                    state = ConnectionState.Online,
                    reach = HostReach.Relay(origin = configuredOwn, region = null, own = null),
                    ownRelay = null,
                    usesKettuRelay = false,
                ),
            ),
        )
        assertEquals(RelayUse.Summary.Own(listOf(configuredOwn)), legacyOwnOnly.summary)
        assertEquals(
            listOf(OwnRelayStatus(origin = configuredOwn, state = OwnRelayStatus.State.IN_USE)),
            legacyOwnOnly.ownRelays,
        )

        // Case E: Unknown bare-IP on a host without hostOwn and usesKettuRelay != false defaults to official.
        val unknownBareIpNoOwn = RelayUse.summarize(
            isSignedIn = true,
            kettuRelayOn = true,
            hosts = listOf(
                RelayHostSnapshot(
                    state = ConnectionState.Online,
                    reach = HostReach.Relay(origin = unknownBareIp, region = null, own = null),
                    ownRelay = null,
                    usesKettuRelay = null,
                ),
            ),
        )
        assertEquals(RelayUse.Summary.Kettu(listOf(unknownBareIp)), unknownBareIpNoOwn.summary)
        assertTrue(unknownBareIpNoOwn.ownOrigins.isEmpty())
        assertTrue(unknownBareIpNoOwn.ownRelays.isEmpty())
    }

    // ------------------------------------------------------------------------
    // 2. HostRelay isOfficial overloads & AccountPairing fallback URL hygiene
    // ------------------------------------------------------------------------

    @Test
    fun `HostRelay respects isOfficial predicate and AccountPairing fallback never puts bare IPs into urls`() = runBlocking {
        val bareIpOfficial = "https://203.0.113.80:24443"
        val ownOrigin = "https://own.example.com:7443"
        val relayId = Relay.hostId(ByteArray(32) { 0x44 })
        val isOfficial: (String) -> Boolean = { it == bareIpOfficial || Relay.isTrusted(it, Relay.MAIN) }

        val bareIpOnlyRelay = HostRelay(id = relayId, urls = listOf(bareIpOfficial))
        assertFalse(bareIpOnlyRelay.isOwn(Relay.MAIN, isOfficial))
        assertNull(bareIpOnlyRelay.ownEndpoint(Relay.MAIN, isOfficial))
        assertEquals(listOf(bareIpOfficial), bareIpOnlyRelay.officialUrls(Relay.MAIN, isOfficial))

        val dualBareIpRelay = HostRelay(
            id = relayId,
            urls = listOf(bareIpOfficial),
            own = OwnRelayEndpoint(url = ownOrigin),
        )
        assertFalse(dualBareIpRelay.isOwn(Relay.MAIN, isOfficial))
        assertEquals(OwnRelayEndpoint(url = ownOrigin), dualBareIpRelay.ownEndpoint(Relay.MAIN, isOfficial))
        assertEquals(listOf(bareIpOfficial), dualBareIpRelay.officialUrls(Relay.MAIN, isOfficial))

        // AccountPairing when welcome omits `relay` must only persist trusted official URLs + main in `urls`.
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val discoveredHost = AccountHost(
                relayId = Relay.hostId(hostKey.publicKey),
                publicKey = hostKey.publicKey,
                name = "BareIpDiscoveryMac",
                platform = "darwin",
                relays = listOf(bareIpOfficial, "https://hk-1.relay.kettu.sh"),
            )
            val pairing = AccountPairing(
                host = discoveredHost,
                device = PairingDevice("Pixel", "Pixel 9"),
                client = ClientInfo(version = "0.2.0", platform = "android"),
                deviceKey = { deviceKey },
                main = Relay.MAIN,
            ) {
                val (devEnd, hostEnd) = makePair()
                hostScope.launch {
                    val hs = NoiseHandshake(
                        pattern = NoisePattern.IK,
                        role = NoiseHandshake.Role.Responder { true },
                        staticKey = hostKey,
                        prologue = Discovery.PROLOGUE,
                    )
                    hs.readMessage(hostEnd.receive())
                    hostEnd.send(hs.writeMessage())
                    val ch = NoiseChannel(hs.split())
                    val commitMsg = ch.open(hostEnd.receive()) as NoiseChannel.Message.Json
                    assertEquals("pair-commit", commitMsg.value.str("type"))
                    val hostNonce = Discovery.nonce()
                    for (f in ch.seal(NoiseChannel.Message.Json(jsonObj("type" to "pair-nonce", "nonce" to Base64Url.encode(hostNonce))))) {
                        hostEnd.send(f)
                    }
                    // Consume pair-reveal, hello, and pair-confirm, then emit welcome without `relay`.
                    var confirmed = false
                    while (!confirmed) {
                        val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                        if (m.value.str("type") == "pair-confirm") confirmed = true
                    }
                    val welcomeNoRelay = JsonObject(
                        mapOf(
                            "type" to JsonPrimitive("welcome"),
                            "protocol" to JsonPrimitive(4),
                            "host" to jsonObj("name" to "BareIpDiscoveryMac", "platform" to "darwin", "version" to "0.3.0"),
                            "features" to JsonArray(listOf(JsonPrimitive("bytes"))),
                            "terminal" to JsonPrimitive(false),
                            "addresses" to JsonArray(emptyList()),
                        ),
                    )
                    for (f in ch.seal(NoiseChannel.Message.Json(welcomeNoRelay))) hostEnd.send(f)
                }
                devEnd to bareIpOfficial
            }

            val addedDeferred = CompletableDeferred<KnownHost>()
            val collector = hostScope.launch {
                pairing.steps().collect { step ->
                    when (step) {
                        is AccountPairing.Step.Compare -> if (!step.matched) pairing.match(true)
                        is AccountPairing.Step.Added -> addedDeferred.complete(step.host)
                        is AccountPairing.Step.Failed -> addedDeferred.completeExceptionally(IllegalStateException(step.failure.rawValue))
                        else -> Unit
                    }
                }
            }
            val saved = withTimeout(10_000L) { addedDeferred.await() }
            collector.cancel()
            val savedRelay = saved.relay!!
            assertEquals(listOf("https://hk-1.relay.kettu.sh", Relay.MAIN), savedRelay.urls)
            assertFalse(bareIpOfficial in savedRelay.urls, "Bare-IP origin must not be stored in fallback HostRelay.urls")
            assertFalse(savedRelay.isOwn(Relay.MAIN))
            assertNull(savedRelay.ownEndpoint(Relay.MAIN))
            assertEquals(bareIpOfficial, saved.lastRelay)
        }
    }

    // ------------------------------------------------------------------------
    // 3. Forwarded list persistence, latest-serial merge, cold restart & downgrade guard
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService persists forwarded lists across cold restart, merges latest serial wins, and blocks low-serial downgrade`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-forwarded-persist").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val shOrigin = "https://203.0.113.80:24443"
            val bjOrigin = "https://198.51.100.88:24443"
            val revokedOrigin = "https://198.51.100.99:24443"
            val pinOld = Base64Url.encode(ByteArray(32) { 0x11 })
            val pinNew = Base64Url.encode(ByteArray(32) { 0x22 })
            val pinBj = Base64Url.encode(ByteArray(32) { 0x33 })
            val pinRevoked = Base64Url.encode(ByteArray(32) { 0x44 })

            val localSerial10 = signRegionList(
                serial = 10,
                regionsJson = """[
                    {"id":"hk-1","name":"Hong Kong","names":{"en":"Hong Kong","zh-CN":"香港"},"url":"$hkOrigin","state":"active"},
                    {"id":"sh-1","name":"Shanghai","names":{"en":"Shanghai","zh-CN":"上海"},"url":"$shOrigin","pin":"$pinOld","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val forwardedSerial12 = signRegionList(
                serial = 12,
                regionsJson = """[
                    {"id":"sh-1","name":"Shanghai East","names":{"en":"Shanghai East","zh-CN":"上海东"},"url":"$shOrigin","pin":"$pinNew","state":"active"},
                    {"id":"bj-1","name":"Beijing","names":{"en":"Beijing","zh-CN":"北京"},"url":"$bjOrigin","pin":"$pinBj","state":"active"}
                ]""",
            )
            val lowSerial9 = signRegionList(
                serial = 9,
                regionsJson = """[
                    {"id":"sh-1","name":"Downgraded","url":"$shOrigin","pin":"$pinOld","state":"active"},
                    {"id":"revoked-1","name":"Revoked","url":"$revokedOrigin","pin":"$pinRevoked","state":"active"}
                ]""",
            )
            val forgedSerial20 = forwardedSerial12.copy(
                signature = Base64Url.encode(ByteArray(64) { 0x5a }),
            )

            // Seed local cache at serial 10 with ETag.
            regionsFile.writeText(
                """{"version":1,"signed":${Json.encodeToString(JsonObject.serializer(), localSerial10.toJson())},"etag":"\"etag-10\"","serial":10}""",
                Charsets.UTF_8,
            )

            var now = Instant.parse("2026-12-07T00:00:00Z").toEpochMilli()
            val listRefreshRequests = CopyOnWriteArrayList<Map<String, String>>()
            val service1 = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", now + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) -> {
                            listRefreshRequests.add(req.headers)
                            // Simulate temporary outage so saved.signed remains at serial 10 for cold restart test.
                            AccountHttpResponse(503, ByteArray(0))
                        }
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { 25 },
                timing = RelayRegionService.Timing(retryGapMs = 100L),
                nowMs = { now },
                zone = ZoneOffset.UTC,
            )

            try {
                service1.setActive(true)
                assertNotNull(service1.token())
                assertEquals("Shanghai", service1.regionMeta(shOrigin)?.name)
                assertEquals(pinOld, service1.pinForOrigin(shOrigin))

                // Seed a host using sh-1 from serial 10 so we can verify its ListedRegion ref upgrades on serial 12.
                val hostId = "host-serial-upgrade"
                service1.seedHostRegions(hostId, listOf(shOrigin))
                assertEquals("Shanghai", service1.ranked(hostId)?.single()?.name)

                // Forward serial 12 containing updated sh-1 and cross-region bj-1.
                val msgSerial12 = JsonObject(
                    mapOf(
                        "type" to JsonPrimitive("relay.regions"),
                        "list" to forwardedSerial12.toJson(),
                        "regions" to JsonArray(listOf(jsonObj("id" to "bj-1", "rtt" to 15))),
                    ),
                )
                service1.hostRegions("host-cross", msgSerial12)

                // Both sh-1 (updated) and bj-1 (cross-region) are merged with latest serial 12 metadata & pins.
                assertEquals("Shanghai East", service1.regionMeta(shOrigin)?.name)
                assertEquals("上海东", service1.regionMeta(shOrigin)?.names?.get("zh-CN"))
                assertEquals(pinNew, service1.pinForOrigin(shOrigin))
                assertEquals("Beijing", service1.regionMeta(bjOrigin)?.name)
                assertEquals("北京", service1.regionMeta(bjOrigin)?.names?.get("zh-CN"))
                assertEquals(pinBj, service1.pinForOrigin(bjOrigin))
                assertTrue(service1.isOfficialOrigin(bjOrigin))

                // Existing host region reference was upgraded in place to serial 12.
                val upgradedLeg = service1.ranked(hostId)?.single()
                assertEquals("Shanghai East", upgradedLeg?.name)
                assertEquals(pinNew, upgradedLeg?.pin)

                // Higher forwarded serial triggered a refresh attempt without the stale ETag.
                withTimeout(5_000L) {
                    while (listRefreshRequests.isEmpty()) delay(10L)
                }
                assertNull(listRefreshRequests.first()["If-None-Match"])

                // Low-serial 9 forwarded list and forged serial 20 list must be rejected completely.
                service1.hostRegions(
                    "host-low",
                    JsonObject(
                        mapOf(
                            "type" to JsonPrimitive("relay.regions"),
                            "list" to lowSerial9.toJson(),
                            "regions" to JsonArray(listOf(jsonObj("id" to "revoked-1", "rtt" to 10))),
                        ),
                    ),
                )
                service1.hostRegions(
                    "host-forged",
                    JsonObject(
                        mapOf(
                            "type" to JsonPrimitive("relay.regions"),
                            "list" to forgedSerial20.toJson(),
                            "regions" to JsonArray(listOf(jsonObj("id" to "bj-1", "rtt" to 10))),
                        ),
                    ),
                )
                assertEquals(pinNew, service1.pinForOrigin(shOrigin))
                assertEquals("Shanghai East", service1.regionMeta(shOrigin)?.name)
                assertFalse(service1.isOfficialOrigin(revokedOrigin))
                assertNull(service1.pinForOrigin(revokedOrigin))
            } finally {
                service1.close()
            }

            // Cold restart: saved.signed is still serial 10 while saved.serial is 12 and saved.forwarded holds serial 12.
            val restartHeaders = CopyOnWriteArrayList<Map<String, String>>()
            val service2 = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok_2", now + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    if (req.url.endsWith(Relay.REGIONS_PATH)) {
                        restartHeaders.add(req.headers)
                    }
                    AccountHttpResponse(503, ByteArray(0))
                },
                nowMs = { now },
                zone = ZoneOffset.UTC,
            )
            try {
                val snap = service2.snapshot()
                // Local list (serial 10) was NOT wiped on restart, and hk-1 stays available as fallback.
                assertEquals(10, snap.serial)
                assertNotNull(snap.findRegionById("hk-1"))
                // Cross-region bj-1 survived cold restart via persisted verified forwarded list.
                assertTrue(service2.isOfficialOrigin(bjOrigin))
                assertEquals(pinBj, service2.pinForOrigin(bjOrigin))
                assertEquals("北京", snap.localizedNameFor(bjOrigin, "zh-CN"))
                // Latest-serial-wins preserved serial 12 sh-1 metadata and pin over serial 10 local list.
                assertEquals("Shanghai East", service2.regionMeta(shOrigin)?.name)
                assertEquals("上海东", snap.localizedNameFor(shOrigin, "zh-CN"))
                assertEquals(pinNew, service2.pinForOrigin(shOrigin))
                assertEquals("Shanghai East", snap.regions.first { it.id == "sh-1" }.name)
                assertEquals(pinNew, snap.regions.first { it.id == "sh-1" }.pin)
            } finally {
                service2.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 4. matchesPreference, drained own vs official, dialed(official=true), hostOwnRelay guard
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService matchesPreference, drained, dialed official flag, and hostOwnRelay guard behave accurately`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-svc-guards").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x61 })
            val unknownOfficialOrigin = "https://198.51.100.77:24443"
            val ownOrigin = "https://own.example.com:7443"

            val signed = signRegionList(
                serial = 4,
                regionsJson = """[
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            var now = Instant.parse("2026-12-07T06:00:00Z").toEpochMilli()
            val refreshCount = AtomicInteger(0)
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", now + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) -> {
                            refreshCount.incrementAndGet()
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        }
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { 20 },
                timing = RelayRegionService.Timing(retryGapMs = 1_000L, checkMs = 600_000L),
                nowMs = { now },
                zone = ZoneOffset.UTC,
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                withTimeout(10_000L) {
                    while (service.snapshot().regions.isEmpty()) delay(10L)
                }
                val baselineRefreshes = refreshCount.get()

                // 1. matchesPreference succeeds for bare-IP official node even when reach.region is null.
                val hostRelay = HostRelay(
                    id = Relay.hostId(ByteArray(32) { 0x12 }),
                    urls = listOf(main),
                    own = OwnRelayEndpoint(url = ownOrigin),
                )
                service.setPreference(RelayPreference.Official("sh-1"))
                assertTrue(
                    service.matchesPreference(
                        HostReach.Relay(origin = shOrigin, region = null, own = false),
                        hostRelay,
                    ),
                )
                assertTrue(
                    service.matchesPreference(
                        HostReach.Relay(origin = "$shOrigin/", region = null, own = null),
                        hostRelay,
                    ),
                )

                // 2. Draining an own relay must NOT refresh the official region list.
                now += 5_000L
                service.drained(ownOrigin)
                delay(120L)
                assertEquals(baselineRefreshes, refreshCount.get())

                // 3. Draining an unnormalized official bare-IP origin MUST refresh the official list.
                service.drained("$shOrigin/")
                withTimeout(5_000L) {
                    while (refreshCount.get() <= baselineRefreshes) delay(10L)
                }
                // Wait briefly for the previous fetchList coroutine's finally block to clear readingJob.
                delay(50L)
                val afterOfficialDrain = refreshCount.get()
                assertTrue(afterOfficialDrain > baselineRefreshes)

                // 4. dialed(origin, UNREACHABLE, official = true) refreshes even for an unknown bare-IP origin.
                now += 5_000L
                service.dialed(unknownOfficialOrigin, RelayAttempt.UNREACHABLE, official = true)
                withTimeout(5_000L) {
                    while (refreshCount.get() <= afterOfficialDrain) delay(10L)
                }
                assertTrue(refreshCount.get() > afterOfficialDrain)

                // 5. hostOwnRelay and registerOwnRelays must reject known official bare-IP origins.
                service.hostOwnRelay("h1", RelayOwnMessage(OwnRelayEndpoint(url = shOrigin, pin = shPin), hostRtt = 5))
                service.registerOwnRelays(listOf(OwnRelayEndpoint(url = shOrigin, pin = shPin)))
                assertNull(service.snapshot().ownRoundTrips[shOrigin])
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 5. Online HostReach hot refresh & promoted standby reach refresh
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel hot-refreshes online reach and promoted standby reach when region metadata updates`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val dir = Files.createTempDirectory("kettu-hot-reach").toFile()
            val regionsFile = File(dir, "regions.json")
            try {
                val main = Relay.MAIN
                val shOrigin = "https://203.0.113.80:24443"
                val shPin = Base64Url.encode(ByteArray(32) { 0x71 })

                val serial1 = signRegionList(
                    serial = 1,
                    regionsJson = """[
                        {"id":"sh-1","name":"Shanghai","names":{"en":"Shanghai","zh-CN":"上海"},"url":"$shOrigin","pin":"$shPin","state":"active"},
                        {"id":"main","name":"Main","url":"$main","state":"active"}
                    ]""",
                )
                val serial2 = signRegionList(
                    serial = 2,
                    regionsJson = """[
                        {"id":"sh-1","name":"Shanghai East","names":{"en":"Shanghai East","zh-CN":"上海东"},"url":"$shOrigin","pin":"$shPin","state":"active"},
                        {"id":"main","name":"Main","url":"$main","state":"active"}
                    ]""",
                )
                val servedList = AtomicReference(serial1)

                val service = RelayRegionService(
                    main = main,
                    keys = testKeys,
                    file = regionsFile,
                    accessToken = { "oauth" },
                    exchangeRelayToken = { RelayToken("relay_tok", System.currentTimeMillis() + 3_600_000L) },
                    fetcher = AccountHttpFetcher { req ->
                        when {
                            req.url.endsWith(Relay.INFO_PATH) ->
                                AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                            req.url.endsWith(Relay.REGIONS_PATH) ->
                                AccountHttpResponse(
                                    200,
                                    Json.encodeToString(JsonObject.serializer(), servedList.get().toJson()).toByteArray(),
                                )
                            else -> AccountHttpResponse(204, ByteArray(0))
                        }
                    },
                    pinger = { ep -> if (ep.origin == shOrigin) 15 else 150 },
                )
                try {
                    service.setForeground(true)
                    service.setActive(true)
                    service.measureAll()
                    withTimeout(10_000L) {
                        while (service.snapshot().regions.isEmpty()) delay(10L)
                    }
                    assertNotNull(service.token())

                    val hostKey = NoiseKeyPair.generate()
                    val deviceKey = NoiseKeyPair.generate()
                    val relayId = Relay.hostId(ByteArray(32) { 0x73 })
                    val hostRelay = HostRelay(id = relayId, urls = listOf(main))
                    val knownHost = KnownHost(name = "HotRefreshMac", publicKey = hostKey.publicKey, relay = hostRelay)
                    service.seedHostRegions(knownHost.id, listOf(shOrigin))

                    val openCount = AtomicInteger(0)
                    val channel = RemoteChannel(
                        host = knownHost,
                        client = ClientInfo(version = "0.2.0", platform = "android"),
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { service.token(it) },
                            regions = service,
                            allowed = { true },
                            isSignedIn = { true },
                            staggerMs = 2_000L,
                            open = { _, _ ->
                                openCount.incrementAndGet()
                                val (devEnd, hostEnd) = makePair()
                                hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay)() }
                                BridgedRelaySocket(mem = devEnd)
                            },
                        ),
                        timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                    )
                    try {
                        channel.start()
                        withTimeout(10_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                        val initialReach = channel.reachState.value as HostReach.Relay
                        assertEquals(shOrigin, initialReach.origin)
                        assertEquals("Shanghai", initialReach.region)
                        assertEquals(mapOf("en" to "Shanghai", "zh-CN" to "上海"), initialReach.regionNames)
                        assertEquals(false, initialReach.own)
                        val opensBeforeUpdate = openCount.get()

                        // Publish serial 2 with updated localized names; active session must hot-refresh reach without reconnecting.
                        servedList.set(serial2)
                        service.measureAll()

                        val refreshedReach = withTimeout(10_000L) {
                            channel.reachState.first { r ->
                                r is HostReach.Relay && r.region == "Shanghai East"
                            } as HostReach.Relay
                        }
                        assertEquals(shOrigin, refreshedReach.origin)
                        assertEquals(mapOf("en" to "Shanghai East", "zh-CN" to "上海东"), refreshedReach.regionNames)
                        assertEquals(false, refreshedReach.own)
                        assertEquals(opensBeforeUpdate, openCount.get(), "Hot reach update must not reconnect the session")
                    } finally {
                        channel.stop()
                    }

                    // Part B: Direct session with bare-IP official standby upgrades standby reach metadata on promoteAside.
                    val serial3 = signRegionList(
                        serial = 3,
                        regionsJson = """[
                            {"id":"sh-1","name":"Shanghai Pudong","names":{"en":"Shanghai Pudong","zh-CN":"上海浦东"},"url":"$shOrigin","pin":"$shPin","state":"active"},
                            {"id":"main","name":"Main","url":"$main","state":"active"}
                        ]""",
                    )
                    val directAddr = DirectAddress("127.0.0.1", 47899)
                    val directHost = KnownHost(
                        name = "StandbyRefreshMac",
                        publicKey = hostKey.publicKey,
                        addresses = listOf(directAddr),
                        relay = hostRelay,
                    )
                    service.seedHostRegions(directHost.id, listOf(shOrigin))
                    val directOnline = CompletableDeferred<Unit>()
                    val standbyJoined = CompletableDeferred<Unit>()
                    val directHostEndRef = AtomicReference<MemoryTransport?>(null)
                    val allowDirect = AtomicBoolean(true)
                    val directReady = CompletableDeferred<Unit>()
                    val channelStandby = RemoteChannel(
                        host = directHost,
                        client = ClientInfo(version = "0.2.0", platform = "android"),
                        deviceKey = { deviceKey },
                        relay = RemoteChannel.RelayAccess(
                            main = main,
                            token = { service.token(it) },
                            regions = service,
                            allowed = { true },
                            isSignedIn = { true },
                            // Stagger only orders competing relays. Hold the fake relay until the
                            // direct session is online so this tests standby promotion, not a race.
                            open = { _, _ ->
                                val (devEnd, hostEnd) = makePair()
                                hostScope.launch {
                                    directReady.await()
                                    // The first relay races the direct handshake regardless of relay stagger.
                                    directOnline.await()
                                    serveHost(
                                        hostKey = hostKey,
                                        hostEnd = hostEnd,
                                        relay = hostRelay,
                                        addresses = listOf(directAddr),
                                        onStandbyJoined = { standbyJoined.complete(Unit) },
                                    )()
                                }
                                BridgedRelaySocket(mem = devEnd)
                            },
                        ),
                        timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 50L, rejoinMs = 50L, compareAfterMs = 60_000L),
                        connect = { addr ->
                            if (!allowDirect.get() || addr != directAddr) {
                                throw TransportException(TransportException.Reason.CLOSED)
                            }
                            val (devEnd, hostEnd) = makePair()
                            directHostEndRef.set(hostEnd)
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay, addresses = listOf(directAddr))() }
                            devEnd
                        },
                    )
                    try {
                        channelStandby.start()
                        withTimeout(10_000L) { channelStandby.connectionState.first { it is ConnectionState.Online } }
                        directReady.complete(Unit)
                        assertTrue(channelStandby.reachState.value is HostReach.Direct)
                        directOnline.complete(Unit)
                        withTimeout(10_000L) { standbyJoined.await() }

                        // Upgrade region metadata to serial 3 while standby is idle, then drop direct transport to promote standby.
                        servedList.set(serial3)
                        service.measureAll()
                        withTimeout(10_000L) {
                            while (service.regionMeta(shOrigin)?.name != "Shanghai Pudong") delay(10L)
                        }
                        // Allow the standby reader loop to settle the `standby` frame and refreshed reach before drop.
                        delay(150L)

                        allowDirect.set(false)
                        directHostEndRef.get()?.close()
                        val promotedReach = withTimeout(10_000L) {
                            channelStandby.reachState.first { it is HostReach.Relay } as HostReach.Relay
                        }
                        assertEquals(shOrigin, promotedReach.origin)
                        assertEquals("Shanghai Pudong", promotedReach.region)
                        assertEquals(mapOf("en" to "Shanghai Pudong", "zh-CN" to "上海浦东"), promotedReach.regionNames)
                        assertEquals(false, promotedReach.own)
                    } finally {
                        channelStandby.stop()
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
    // 6. Sign-out disconnects bare-IP official relay while preserving own relay,
    //    and 4401 + null refresh while signed out reports RelayProblem.SIGNED_OUT
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel disconnects bare-IP official relay on sign-out, preserves own relay, and maps 4401 signed-out`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val main = Relay.MAIN
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x81.toByte() })
            val ownOrigin = "https://own.example.com:7443"

            val signed = signRegionList(
                serial = 5,
                regionsJson = """[
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", System.currentTimeMillis() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { ep -> if (ep.origin == shOrigin) 10 else 100 },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                withTimeout(10_000L) {
                    while (service.snapshot().regions.isEmpty()) delay(10L)
                }
                assertNotNull(service.token())

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val relayId = Relay.hostId(ByteArray(32) { 0x83.toByte() })

                // Part A: Official bare-IP session disconnects when isSignedIn() flips false even while allowed() stays true.
                val signedInA = AtomicBoolean(true)
                val bareIpSockets = CopyOnWriteArrayList<BridgedRelaySocket>()
                val officialHost = KnownHost(
                    name = "OfficialBareIp",
                    publicKey = hostKey.publicKey,
                    relay = HostRelay(id = relayId, urls = listOf(main)),
                )
                service.seedHostRegions(officialHost.id, listOf(shOrigin))
                val channelA = RemoteChannel(
                    host = officialHost,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { if (signedInA.get()) service.token(it) else null },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { signedInA.get() },
                        staggerMs = 20L,
                        open = { url, _ ->
                            val (devEnd, hostEnd) = makePair()
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = officialHost.relay)() }
                            BridgedRelaySocket(mem = devEnd).also {
                                if (url.startsWith("wss://203.0.113.80:24443")) bareIpSockets.add(it)
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                )
                try {
                    channelA.start()
                    withTimeout(10_000L) { channelA.connectionState.first { it is ConnectionState.Online } }
                    assertEquals(false, (channelA.reachState.value as HostReach.Relay).own)
                    assertTrue(bareIpSockets.isNotEmpty())

                    signedInA.set(false)
                    channelA.relayChanged()
                    withTimeout(10_000L) {
                        while (!bareIpSockets.first().closed) delay(10L)
                    }
                    assertTrue(bareIpSockets.first().closed, "Sign-out must disconnect active bare-IP official relay")
                } finally {
                    channelA.stop()
                }

                // Part A2: Dual-relay host connected via own relay stays connected on sign-out.
                val signedInOwn = AtomicBoolean(true)
                val ownSockets = CopyOnWriteArrayList<BridgedRelaySocket>()
                val dualRelay = HostRelay(
                    id = relayId,
                    urls = listOf(main),
                    own = OwnRelayEndpoint(url = ownOrigin),
                )
                val dualHost = KnownHost(
                    name = "DualOwnStay",
                    publicKey = hostKey.publicKey,
                    relay = dualRelay,
                    relayRoutePreference = HostRelayPreference.OWN,
                )
                val channelOwn = RemoteChannel(
                    host = dualHost,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { if (signedInOwn.get()) service.token(it) else null },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { signedInOwn.get() },
                        staggerMs = 20L,
                        open = { _, _ ->
                            val (devEnd, hostEnd) = makePair()
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = dualRelay)() }
                            BridgedRelaySocket(mem = devEnd).also { ownSockets.add(it) }
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                )
                try {
                    channelOwn.start()
                    withTimeout(10_000L) { channelOwn.connectionState.first { it is ConnectionState.Online } }
                    val ownReach = channelOwn.reachState.value as HostReach.Relay
                    assertEquals(ownOrigin, ownReach.origin)
                    assertEquals(true, ownReach.own)

                    signedInOwn.set(false)
                    channelOwn.relayChanged()
                    delay(150L)
                    assertEquals(ConnectionState.Online, channelOwn.connectionState.value)
                    assertFalse(ownSockets.first().closed, "Sign-out must preserve active own-relay session")
                } finally {
                    channelOwn.stop()
                }

                // Part B: 4401 UNAUTHORIZED where token refresh returns null and !isSignedIn() yields RelayProblem.SIGNED_OUT.
                val signedInB = AtomicBoolean(true)
                val tokenCallsB = AtomicInteger(0)
                val channelB = RemoteChannel(
                    host = KnownHost(
                        name = "AuthExpiredHost",
                        publicKey = hostKey.publicKey,
                        relay = HostRelay(id = relayId, urls = listOf(main)),
                    ),
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused ->
                            tokenCallsB.incrementAndGet()
                            if (refused == null) {
                                "stale_tok"
                            } else {
                                // Simulate OAuth refresh signing the user out.
                                signedInB.set(false)
                                null
                            }
                        },
                        allowed = { true },
                        isSignedIn = { signedInB.get() },
                        staggerMs = 20L,
                        open = { _, _ ->
                            object : RelaySocket {
                                override suspend fun open() = Unit
                                override fun send(message: RelaySocketMessage) = Unit
                                override suspend fun receive(): RelaySocketMessage =
                                    throw RelaySocketClosedException(RelayRefusal.UNAUTHORIZED.closeCode)
                                override suspend fun drained(below: Int) = Unit
                                override fun close() = Unit
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 500L),
                )
                try {
                    channelB.start()
                    val missed = withTimeout(10_000L) {
                        channelB.reachState.first { it is HostReach.Missed } as HostReach.Missed
                    }
                    assertEquals(RelayProblem.SIGNED_OUT, missed.relay)
                    assertTrue(tokenCallsB.get() >= 2)
                } finally {
                    channelB.stop()
                }
            } finally {
                service.close()
            }
        }
    }
}
