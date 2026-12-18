package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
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
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.ByteArrayOutputStream
import java.io.File
import java.nio.file.Files
import java.time.Instant
import java.time.ZoneOffset
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger

class ConnectionRelayP0Test {
    @Test
    fun workspaceRelayUsesOnlyCanonicalPublicIpv4OnHttps() {
        fun grants(address: String) = sh.kettu.kit.account.WorkspaceGrant.parse(
            kotlinx.serialization.json.Json.parseToJsonElement(
                """[{"url":"https://$address","token":"kr1.X.Y","priority":40,"hosts":{}}]"""
            )
        )
        for (invalid in listOf("127.0.0.1", "10.0.1.1", "100.64.0.1", "169.254.169.254",
            "172.16.1.2", "192.168.1.2", "192.0.2.1", "198.18.1.2", "224.1.2.3", "A.B",
            "008.8.8.8", "8.8.8.8:81", "8.8.8.8/", "8.8.8.8@127.0.0.1", "8.8.8.888")) {
            assertTrue(grants(invalid).isEmpty(), invalid)
        }
        val grant = grants("8.8.8.8").single()
        assertEquals("kr1.X.Y", RelayEndpoint(grant.url, workspaceGrant = grant).credential("primary"))
    }

    @Test
    fun workspaceRelayGrantsAreBoundToHostAndDomain() {
        val host = "a".repeat(26)
        val row = """{"url":"https://east.relay.sparkon.cn","token":"kr1.A.B","priority":30,"hosts":{"$host":14}}"""
        val routes = sh.kettu.kit.account.WorkspaceGrant.parse(
            kotlinx.serialization.json.Json.parseToJsonElement("[$row,$row," +
                row.replace("east.", "evil.east.") + "," + row.replace("kr1.", "kwa.") + "]")
        )
        assertEquals(1, routes.size)
        assertEquals(14, routes.single().hosts[host])
        assertNull(routes.single().hosts["b".repeat(26)])
        assertFalse(routes.toString().contains("kr1.A.B"))
        val ep = RelayEndpoint(routes.single().url, workspaceGrant = routes.single())
        assertEquals("kr1.A.B", ep.credential("primary"))
        assertNull(ep.copy(origin = "https://other.relay.sparkon.cn").credential("primary"))
        assertEquals("primary", RelayEndpoint("https://tutti.sparkon.cn").credential("primary"))
    }

    @Test
    fun `workspace shares short grants until renewal refusal or logout`() = runBlocking {
        var now = 1000L
        var issued = 0
        val service = RelayRegionService(
            main = sh.kettu.kit.account.TuttiWorkspace.ORIGIN,
            nowMs = { now },
            accessToken = { error("No account token on the workspace relay") },
            exchangeRelayToken = { RelayToken("grant-${++issued}", now + 90_000L) },
        )
        try {
            service.setForeground(false)
            service.setActive(true)
            assertEquals("grant-1", service.token())
            now += 65_000L
            assertEquals("grant-1", service.token())
            assertEquals("grant-2", service.token("grant-1"))
            now += 71_000L
            assertEquals("grant-3", service.token())
            service.setActive(false)
            assertEquals(null, service.token())
            service.setActive(true)
            assertEquals("grant-4", service.token())
        } finally {
            service.close()
        }
    }


    @Test
    fun workspaceRoutingPrefersTheAdminTierAndPinsOnlyAuthorizedHosts() = runBlocking {
        val host = "a".repeat(26)
        val primary = sh.kettu.kit.account.TuttiWorkspace.ORIGIN
        val edge = "https://east.relay.sparkon.cn"
        val grants = sh.kettu.kit.account.WorkspaceGrant.parse(Json.parseToJsonElement(
            """[{"url":"$edge","token":"kr1.A.B","priority":10,"hosts":{"$host":800}}]"""
        ))
        val service = RelayRegionService(
            main = primary, accessToken = { null },
            exchangeRelayToken = { RelayToken("main", Long.MAX_VALUE, grants) },
        )
        try {
            service.setActive(true)
            val token = service.token()!!
            val initial = service.workspaceEndpoints(host, token, null, primary)
            assertEquals(listOf(edge, primary), initial.map { it.origin })
            assertEquals(listOf(0, 0), initial.map { it.tier })
            service.setWorkspaceChoice("order:$primary,$edge",host)
            assertEquals(listOf(primary,edge),service.workspaceEndpoints(host,token,null,null).map { it.origin })
            service.setWorkspaceChoice("",host)
            service.setWorkspaceChoice(primary)
            assertEquals(primary, service.workspaceEndpoints(host, token, null, null).first().origin)
            service.setWorkspaceChoice("fixed:$edge")
            assertEquals("kr1.A.B", service.workspaceEndpoints(host, token, null, null).single().credential(token))
            assertTrue(service.workspaceEndpoints("b".repeat(26), token, null, null).isEmpty())
            assertTrue(service.workspaceEndpoints(host, "old", null, null).isEmpty())
            assertTrue(service.workspaceEndpoints(host, token, edge, null).isEmpty())
            service.setActive(false)
            assertTrue(service.workspaceNodes.value.isEmpty())
        } finally {
            service.close()
        }
    }

    private val testSeed = ByteArray(32) { (0x10 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("t1" to Base64Url.encode(testPublicKey))

    private suspend fun awaitOfficialMeasured(service: RelayRegionService, vararg origins: String) {
        withTimeout(15_000L) {
            while (true) {
                val snap = service.snapshot()
                if (origins.all { snap.roundTrips[it] != null }) break
                delay(10L)
            }
        }
    }

    private suspend fun awaitOwnMeasured(service: RelayRegionService, vararg origins: String) {
        withTimeout(15_000L) {
            while (true) {
                val snap = service.snapshot()
                if (origins.all { snap.ownRoundTrips[it] != null }) break
                delay(10L)
            }
        }
    }

    /** Runs a test body with an isolated host coroutine scope that is always cancelled and drained on exit. */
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
            for (tr in transports) {
                tr.close()
            }
        }
    }

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1700000000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "t1", payload = payload, signature = sig)
    }

    /** Memory-backed RelaySocket that delivers `joined` after receiving a `connect` control message. */
    private class BridgedRelaySocket(
        private val onConnectText: (String) -> Unit,
        private val mem: MemoryTransport,
    ) : RelaySocket {
        private var joinedDelivered = false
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
        psk: ByteArray? = null,
        relay: HostRelay? = null,
        addresses: List<DirectAddress> = emptyList(),
        resumeToken: String = "resume_tok_p0",
        handshakeDelayMs: Long = 0L,
        onStandbyJoined: (() -> Unit)? = null,
    ): suspend () -> Unit = {
        try {
            val hs = NoiseHandshake(
                pattern = if (psk != null) NoisePattern.IKpsk1 else NoisePattern.IK,
                role = NoiseHandshake.Role.Responder { true },
                staticKey = hostKey,
                psk = psk,
            )
            hs.readMessage(hostEnd.receive())
            if (handshakeDelayMs > 0L) delay(handshakeDelayMs)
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
            val standbyMode = hello.str("standby")
            if (standbyMode == "join") {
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
                        welcomeMap["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby")))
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
    // 1. Pairing Code v4 canonical Desktop vectors + edge-case rejections
    // ------------------------------------------------------------------------

    @Test
    fun `pairing code v4 matches all 3 canonical desktop test vectors byte-for-byte`() {
        val hostKey = ByteArray(32) { (it + 1).toByte() }
        val secret = ByteArray(32) { (0x80 + it).toByte() }
        val relayId = "aaaaaaaaaaaaaaaaaaaaaaaaaa"
        val ownPin = "oKGio6SlpqeoqaqrrK2ur7CxsrO0tba3uLm6u7y9vr8"
        assertEquals(ownPin, Base64Url.encode(ByteArray(32) { (0xa0 + it).toByte() }))
        assertArrayEquals(ByteArray(16), Relay.idBytes(relayId))

        // Vector 1: v4_dual_unpinned
        val vec1 = "BAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8ggIGCg4SFhoeIiYqLjI2Oj5CRkpOUlZaXmJmam5ydnp8AAAAAAAAAAAAAAAAAAAAAARZodHRwczovL3JlbGF5LmtldHR1LnNoGWh0dHBzOi8vcmVsYXkuZXhhbXBsZS5jb20ADDE5Mi4xNjguMS4xMKjK"
        val code1 = PairingCode.create(
            hostKey = hostKey,
            secret = secret,
            addresses = listOf(DirectAddress("192.168.1.10", 43210)),
            relay = HostRelay(
                id = relayId,
                urls = listOf("https://relay.kettu.sh"),
                own = OwnRelayEndpoint(url = "https://relay.example.com"),
            ),
        )
        assertEquals(PairingCode.DUAL_RELAY_PAIRING_VERSION, code1.version)
        assertEquals(vec1, code1.encode())
        val parsed1 = PairingCode.parseFragment(vec1)
        assertEquals(code1, parsed1)
        assertEquals(code1, PairingCode.parseLink("${PairingCode.PAGE}#$vec1"))

        // Vector 2: v4_dual_pinned
        val vec2 = "BAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8ggIGCg4SFhoeIiYqLjI2Oj5CRkpOUlZaXmJmam5ydnp8AAAAAAAAAAAAAAAAAAAAAAhZodHRwczovL3JlbGF5LmtldHR1LnNoG2h0dHBzOi8vaGstMS5yZWxheS5rZXR0dS5zaBhodHRwczovLzIwMy4wLjExMy43Ojc0NDMBoKGio6SlpqeoqaqrrK2ur7CxsrO0tba3uLm6u7y9vr8MMTkyLjE2OC4xLjEwqMo"
        val code2 = PairingCode.create(
            hostKey = hostKey,
            secret = secret,
            addresses = listOf(DirectAddress("192.168.1.10", 43210)),
            relay = HostRelay(
                id = relayId,
                urls = listOf("https://relay.kettu.sh", "https://hk-1.relay.kettu.sh"),
                own = OwnRelayEndpoint(url = "https://203.0.113.7:7443", pin = ownPin),
            ),
        )
        assertEquals(PairingCode.DUAL_RELAY_PAIRING_VERSION, code2.version)
        assertEquals(vec2, code2.encode())
        assertEquals(code2, PairingCode.parseFragment(vec2))

        // Vector 3: v4_zero_official_unpinned
        val vec3 = "BAECAwQFBgcICQoLDA0ODxAREhMUFRYXGBkaGxwdHh8ggIGCg4SFhoeIiYqLjI2Oj5CRkpOUlZaXmJmam5ydnp8AAAAAAAAAAAAAAAAAAAAAABlodHRwczovL3JlbGF5LmV4YW1wbGUuY29tAA"
        val code3 = PairingCode.create(
            hostKey = hostKey,
            secret = secret,
            addresses = emptyList(),
            relay = HostRelay(
                id = relayId,
                urls = emptyList(),
                own = OwnRelayEndpoint(url = "https://relay.example.com"),
            ),
        )
        assertEquals(PairingCode.DUAL_RELAY_PAIRING_VERSION, code3.version)
        assertEquals(vec3, code3.encode())
        assertEquals(code3, PairingCode.parseFragment(vec3))

        // Dual-relay v4 without LAN addresses does not require signing in because own relay works offline.
        val dualNoLan = PairingCode.create(
            hostKey = hostKey,
            secret = secret,
            addresses = emptyList(),
            relay = HostRelay(
                id = relayId,
                urls = listOf("https://relay.kettu.sh"),
                own = OwnRelayEndpoint(url = "https://relay.example.com"),
            ),
        )
        assertFalse(dualNoLan.needsAccount())
        assertFalse(code3.needsAccount())

        // Official-only v2 without LAN addresses still requires an account.
        val officialOnlyNoLan = PairingCode.create(
            hostKey = hostKey,
            secret = secret,
            addresses = emptyList(),
            relay = HostRelay(id = relayId, urls = listOf("https://relay.kettu.sh")),
        )
        assertTrue(officialOnlyNoLan.needsAccount())
    }

    @Test
    fun `pairing code v4 rejects malformed edge cases`() {
        val hostKey = ByteArray(32) { 1 }
        val secret = ByteArray(32) { 2 }
        val relayIdBytes = ByteArray(16) { 3 }
        val pinBytes = ByteArray(32) { 4 }

        fun buildRaw(
            version: Int = 4,
            urlCount: Int = 0,
            urls: List<String> = emptyList(),
            ownUrl: String? = "https://relay.example.com",
            ownLenOverride: Int? = null,
            hasOwnPin: Int? = 0,
            pin: ByteArray? = null,
            extra: ByteArray = ByteArray(0),
        ): String {
            val out = ByteArrayOutputStream()
            out.write(version)
            out.write(hostKey)
            out.write(secret)
            out.write(relayIdBytes)
            out.write(urlCount)
            for (u in urls) {
                val b = u.toByteArray(Charsets.ISO_8859_1)
                out.write(b.size)
                out.write(b)
            }
            if (ownLenOverride != null) {
                out.write(ownLenOverride)
                if (ownUrl != null) out.write(ownUrl.toByteArray(Charsets.ISO_8859_1))
            } else if (ownUrl != null) {
                val b = ownUrl.toByteArray(Charsets.ISO_8859_1)
                out.write(b.size)
                out.write(b)
            }
            if (hasOwnPin != null) out.write(hasOwnPin)
            if (pin != null) out.write(pin)
            out.write(extra)
            return Base64Url.encode(out.toByteArray())
        }

        // Unknown version 5
        assertNull(PairingCode.parseFragment(buildRaw(version = 5)))
        // urlCount > MAX_RELAYS (5)
        assertNull(PairingCode.parseFragment(buildRaw(urlCount = 5)))
        // Missing ownUrlLen
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = null, hasOwnPin = null)))
        // ownUrlLen == 0
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = "", ownLenOverride = 0)))
        // Truncated ownUrl
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = "https://a", ownLenOverride = 20, hasOwnPin = null)))
        // Invalid ownUrl (contains path)
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = "https://relay.example.com/v1")))
        // Invalid ownUrl (default port)
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = "https://relay.example.com:443")))
        // Missing hasOwnPin byte
        assertNull(PairingCode.parseFragment(buildRaw(hasOwnPin = null)))
        // Invalid hasOwnPin value (2)
        assertNull(PairingCode.parseFragment(buildRaw(hasOwnPin = 2)))
        // hasOwnPin = 1 on http:// ownUrl
        assertNull(PairingCode.parseFragment(buildRaw(ownUrl = "http://127.0.0.1:7443", hasOwnPin = 1, pin = pinBytes)))
        // hasOwnPin = 1 with truncated 31-byte pin
        assertNull(PairingCode.parseFragment(buildRaw(hasOwnPin = 1, pin = ByteArray(31))))
        // Valid baseline parses cleanly
        assertNotNull(PairingCode.parseFragment(buildRaw(hasOwnPin = 1, pin = pinBytes)))
    }

    // ------------------------------------------------------------------------
    // 2. Pairing dial: own relay offline/signed-out + fastest cached regions race
    // ------------------------------------------------------------------------

    @Test
    fun `v4 pairing dials own relay with pin and no token when signed out or in local mode`() = runBlocking {
        withHostScope { hostScope, makePair ->
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val secret = ByteArray(32) { (it + 7).toByte() }
        val relayId = Relay.hostId(ByteArray(32) { 0x19 })
        val ownOrigin = "https://203.0.113.7:7443"
        val ownPin = Base64Url.encode(ByteArray(32) { 0x55 })
        val dualRelay = HostRelay(
            id = relayId,
            urls = listOf(Relay.MAIN),
            own = OwnRelayEndpoint(url = ownOrigin, pin = ownPin),
        )
        val code = PairingCode.create(hostKey.publicKey, secret, emptyList(), dualRelay)

        val dialed = CopyOnWriteArrayList<Triple<String, String?, String>>()
        val hostJob = CompletableDeferred<Unit>()
        val channel = RemoteChannel(
            pairingCode = code,
            device = PairingDevice("Pixel", "Pixel 9"),
            client = ClientInfo(version = "0.2.0", platform = "android"),
            deviceKey = { deviceKey },
            relay = RemoteChannel.RelayAccess(
                token = { null },
                allowed = { false }, // local mode / official relay off
                isSignedIn = { false },
                staggerMs = 20L,
                open = { url, pin ->
                    val (devEnd, hostEnd) = makePair()
                    hostScope.launch {
                        serveHost(hostKey, hostEnd, psk = secret, relay = dualRelay)()
                        hostJob.complete(Unit)
                    }
                    BridgedRelaySocket(
                        onConnectText = { text -> dialed.add(Triple(url, pin, text)) },
                        mem = devEnd,
                    )
                },
            ),
            timing = RemoteChannel.Timing(attemptMs = 3_000L, pairingMs = 5_000L, backoffMs = 50L),
        )
        try {
            val paired = withTimeout(15_000L) { channel.pair() }
            assertEquals("TestMac", paired.name)
            assertEquals(1, dialed.size)
            val (url, pin, connectMsg) = dialed.first()
            assertTrue(url.startsWith("wss://203.0.113.7:7443/v1/hosts/$relayId/connect"))
            assertEquals(ownPin, pin)
            assertFalse(connectMsg.contains("token"), "Own relay must never receive a Kettu token")
        } finally {
            channel.stop()
        }
        }
    }

    @Test
    fun `pairing races fastest active verified official regions including pinned bare-IP nodes`() = runBlocking {
        withHostScope { hostScope, makePair ->
        val dir = Files.createTempDirectory("kettu-pair-regions").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x31 })
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val probeOrigin = "https://tyo-2.relay.kettu.sh"
            val ownOrigin = "https://198.51.100.9:7443"
            val ownPin = Base64Url.encode(ByteArray(32) { 0x62 })

            val signed = signRegionList(
                serial = 10,
                regionsJson = """[
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active"},
                    {"id":"tyo-2","name":"Tokyo","url":"$probeOrigin","state":"probe"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth_acc" },
                exchangeRelayToken = { RelayToken("relay_tok_v4", System.currentTimeMillis() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(404, ByteArray(0))
                    }
                },
                pinger = { ep ->
                    when (ep.origin) {
                        shOrigin -> 18
                        hkOrigin -> 45
                        main -> 180
                        else -> 300
                    }
                },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                awaitOfficialMeasured(service, shOrigin, hkOrigin, main)
                assertNotNull(service.token())

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val secret = ByteArray(32) { (it + 3).toByte() }
                val relayId = Relay.hostId(ByteArray(32) { 0x22 })
                val dualRelay = HostRelay(
                    id = relayId,
                    urls = listOf(main),
                    own = OwnRelayEndpoint(url = ownOrigin, pin = ownPin),
                )
                val code = PairingCode.create(hostKey.publicKey, secret, emptyList(), dualRelay)

                val openedCalls = CopyOnWriteArrayList<Triple<String, String?, String>>()
                val channel = RemoteChannel(
                    pairingCode = code,
                    device = PairingDevice("Pixel", "Pixel 9"),
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> service.token(refused) },
                        regions = service,
                        allowed = { true },
                        isSignedIn = { true },
                        staggerMs = 30L,
                        open = { url, pin ->
                            if (url.startsWith("wss://203.0.113.80:24443")) {
                                val (devEnd, hostEnd) = makePair()
                                hostScope.launch { serveHost(hostKey, hostEnd, psk = secret, relay = dualRelay)() }
                                BridgedRelaySocket(
                                    onConnectText = { text -> openedCalls.add(Triple(url, pin, text)) },
                                    mem = devEnd,
                                )
                            } else {
                                object : RelaySocket {
                                    override suspend fun open() {
                                        openedCalls.add(Triple(url, pin, ""))
                                        throw RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode)
                                    }
                                    override fun send(message: RelaySocketMessage) = Unit
                                    override suspend fun receive(): RelaySocketMessage = throw RelaySocketClosedException(4404)
                                    override suspend fun drained(below: Int) = Unit
                                    override fun close() = Unit
                                }
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 3_000L, pairingMs = 5_000L, backoffMs = 50L),
                )
                try {
                    val paired = withTimeout(15_000L) { channel.pair() }
                    assertEquals("TestMac", paired.name)
                    // Fastest active bare-IP region sh-1 was dialed first with its verified SPKI pin and relay token.
                    val first = openedCalls.first()
                    assertTrue(first.first.startsWith("wss://203.0.113.80:24443/v1/hosts/$relayId/connect"))
                    assertEquals(shPin, first.second)
                    assertTrue(first.third.contains("relay_tok_v4"))
                    assertTrue(openedCalls.none { it.first.contains("tyo-2") }, "PROBE regions must never be dialed")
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
    // 3. onKettuRelay toggle bug on dual-relay & bare-IP official regions
    // ------------------------------------------------------------------------

    @Test
    fun `turning off official Kettu relay preserves own-relay session on dual-relay host and disconnects bare-IP official region`() = runBlocking {
        withHostScope { hostScope, makePair ->
        val dir = Files.createTempDirectory("kettu-toggle-p0").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x41 })
            val ownOrigin = "https://own.example.com:7443"
            val ownPin = Base64Url.encode(ByteArray(32) { 0x42 })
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
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", System.currentTimeMillis() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(404, ByteArray(0))
                    }
                },
                pinger = { ep -> if (ep.origin == ownOrigin) 15 else 80 },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                awaitOfficialMeasured(service, shOrigin, main)
                assertNotNull(service.token())

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val relayId = Relay.hostId(ByteArray(32) { 0x77 })
                val dualRelay = HostRelay(
                    id = relayId,
                    urls = listOf(main),
                    own = OwnRelayEndpoint(url = ownOrigin, pin = ownPin),
                )

                // Part A: Dual-relay host connected via own relay -> toggling official OFF must NOT disconnect.
                val officialAllowedA = AtomicBoolean(true)
                val openCountA = AtomicInteger(0)
                val ownHost = KnownHost(name = "DualOwn", publicKey = hostKey.publicKey, relay = dualRelay)
                service.registerOwnRelays(listOf(dualRelay.own!!))
                service.hostOwnRelay(ownHost.id, RelayOwnMessage(dualRelay.own, hostRtt = 5))
                service.measureAll()
                awaitOwnMeasured(service, ownOrigin)

                val channelA = RemoteChannel(
                    host = ownHost,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { service.token(it) },
                        regions = service,
                        allowed = { officialAllowedA.get() },
                        staggerMs = 20L,
                        open = { url, _ ->
                            openCountA.incrementAndGet()
                            val (devEnd, hostEnd) = makePair()
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = dualRelay)() }
                            BridgedRelaySocket(onConnectText = {}, mem = devEnd)
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                )
                try {
                    channelA.start()
                    withTimeout(15_000L) { channelA.connectionState.first { it is ConnectionState.Online } }
                    val reachBefore = channelA.reachState.value as HostReach.Relay
                    assertEquals(ownOrigin, reachBefore.origin)
                    val opensBefore = openCountA.get()

                    officialAllowedA.set(false)
                    channelA.relayChanged()
                    delay(150L)

                    assertEquals(ConnectionState.Online, channelA.connectionState.value)
                    assertEquals(opensBefore, openCountA.get(), "Own-relay session must not be disconnected when official relay turns off")
                } finally {
                    channelA.stop()
                }

                // Part B: Host connected via bare-IP pinned official region -> toggling official OFF MUST disconnect.
                val officialAllowedB = AtomicBoolean(true)
                val bareIpSockets = CopyOnWriteArrayList<BridgedRelaySocket>()
                val officialHost = KnownHost(
                    name = "BareIpHost",
                    publicKey = hostKey.publicKey,
                    relay = HostRelay(id = relayId, urls = listOf(main)),
                )
                service.seedHostRegions(officialHost.id, listOf(shOrigin))
                val channelB = RemoteChannel(
                    host = officialHost,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { service.token(it) },
                        regions = service,
                        allowed = { officialAllowedB.get() },
                        staggerMs = 20L,
                        open = { url, _ ->
                            val (devEnd, hostEnd) = makePair()
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = officialHost.relay)() }
                            BridgedRelaySocket(onConnectText = {}, mem = devEnd).also {
                                if (url.startsWith("wss://203.0.113.80:24443")) bareIpSockets.add(it)
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 50L, compareAfterMs = 60_000L),
                )
                try {
                    channelB.start()
                    withTimeout(15_000L) { channelB.connectionState.first { it is ConnectionState.Online } }
                    val reachB = channelB.reachState.value as HostReach.Relay
                    assertEquals(shOrigin, reachB.origin)
                    assertTrue(bareIpSockets.isNotEmpty())

                    officialAllowedB.set(false)
                    channelB.relayChanged()
                    withTimeout(15_000L) {
                        while (!bareIpSockets.first().closed) delay(10L)
                    }
                    assertTrue(bareIpSockets.first().closed, "Bare-IP official region socket must disconnect when official toggle is turned off")
                } finally {
                    channelB.stop()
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
    // 4. Bare-IP official regions in dialed() stats & stale-list refresh
    // ------------------------------------------------------------------------

    @Test
    fun `bare-IP official region dialed outcomes update daily stats and trigger stale-list refresh while own relays do not`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-bareip-stats").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x11 })
            val ownOrigin = "https://198.51.100.77:7443"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            var now = Instant.parse("2026-11-14T12:00:00Z").toEpochMilli()
            val regionsFetchCount = AtomicInteger(0)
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
                            regionsFetchCount.incrementAndGet()
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        }
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { 30 },
                timing = RelayRegionService.Timing(retryGapMs = 1_000L, checkMs = 600_000L),
                nowMs = { now },
                zone = ZoneOffset.UTC,
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                withTimeout(15_000L) {
                    while (service.snapshot().regions.isEmpty()) delay(10L)
                }
                val initialFetches = regionsFetchCount.get()

                // Own relay dial outcomes must be ignored (no stats, no list refresh).
                now += 5_000L
                service.dialed(ownOrigin, RelayAttempt.JOINED)
                service.dialed(ownOrigin, RelayAttempt.UNREACHABLE)
                delay(100L)
                assertEquals(initialFetches, regionsFetchCount.get())

                // Bare-IP official region JOINED and UNREACHABLE must count stats and trigger refresh on UNREACHABLE.
                service.dialed(shOrigin, RelayAttempt.JOINED)
                service.dialed(shOrigin, RelayAttempt.UNREACHABLE)
                withTimeout(15_000L) {
                    while (regionsFetchCount.get() <= initialFetches) delay(10L)
                }
                assertTrue(regionsFetchCount.get() > initialFetches)

                // Verify persisted stats include connects=1 and failures=1 for sh-1.
                val persistedText = regionsFile.readText(Charsets.UTF_8)
                assertTrue(persistedText.contains("\"sh-1\""), "Expected sh-1 stats in $persistedText")
                assertTrue(persistedText.contains("\"connects\":1"), "Expected connects=1 in $persistedText")
                assertTrue(persistedText.contains("\"failures\":1"), "Expected failures=1 in $persistedText")
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    @Test
    fun `background RTT probe misses do not record connection failures while dialed unreachable does`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-probe-fail-stats").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x11 })
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active"},
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            var now = Instant.parse("2026-11-14T12:00:00Z").toEpochMilli()
            val postedReports = mutableListOf<String>()
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", now + 200_000_000L) },
                fetcher = AccountHttpFetcher { req ->
                    when {
                        req.url.endsWith(Relay.INFO_PATH) ->
                            AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions","reports"]}""".toByteArray())
                        req.url.endsWith(Relay.REGIONS_PATH) ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        req.url.endsWith(Relay.REPORTS_PATH) -> {
                            postedReports.add(req.body?.toString(Charsets.UTF_8) ?: "")
                            AccountHttpResponse(204, ByteArray(0))
                        }
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                // Only main responds to background RTT pings; hk-1 and sh-1 time out.
                pinger = { ep -> if (ep.origin == main) 80 else null },
                timing = RelayRegionService.Timing(firstReportMs = 0L, retryGapMs = 1_000L, checkMs = 600_000L),
                nowMs = { now },
                zone = ZoneOffset.UTC,
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                withTimeout(15_000L) {
                    while (service.snapshot().roundTrips[main] != 80) delay(10L)
                }
                delay(100L)

                // Only explicit dial attempts should affect connects/failures.
                service.dialed(shOrigin, RelayAttempt.UNREACHABLE)
                service.dialed(main, RelayAttempt.JOINED)

                service.setForeground(false)
                now += 86_400_000L
                service.setForeground(true)
                withTimeout(15_000L) {
                    while (postedReports.isEmpty()) delay(10L)
                }
                val report = postedReports.first()
                assertFalse(report.contains("\"id\":\"hk-1\""), "Failed RTT probe should not add hk-1 to $report")
                assertTrue(
                    report.contains("\"id\":\"sh-1\",\"rttMedian\":null,\"rttP90\":null,\"connects\":0,\"failures\":1"),
                    "Expected real dial failure for sh-1 in $report",
                )
                assertTrue(
                    report.contains("\"id\":\"main\",\"rttMedian\":80,\"rttP90\":80,\"connects\":1,\"failures\":0"),
                    "Expected clean connect and RTT for main in $report",
                )
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 5. Global preference scoped per host (no freeze + no standby churn)
    // ------------------------------------------------------------------------

    @Test
    fun `global relayPreference for unrelated host does not freeze optimization or churn direct standby`() = runBlocking {
        withHostScope { hostScope, makePair ->
        val dir = Files.createTempDirectory("kettu-pref-scope").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x22 })
            val unrelatedOwn = "https://unrelated-own.example.com:7443"
            val signed = signRegionList(
                serial = 3,
                regionsJson = """[
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active"},
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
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
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { ep ->
                    when (ep.origin) {
                        hkOrigin -> 20
                        shOrigin -> 50
                        main -> 220
                        else -> 300
                    }
                },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                awaitOfficialMeasured(service, hkOrigin, shOrigin, main)
                assertNotNull(service.token())

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val relayId = Relay.hostId(ByteArray(32) { 0x66 })
                val hostRelay = HostRelay(id = relayId, urls = listOf(main))
                val hostB = KnownHost(name = "OfficialHostB", publicKey = hostKey.publicKey, relay = hostRelay)

                // Preference for unrelated own relay scopes to null on Host B.
                service.setPreference(RelayPreference.Own(unrelatedOwn))
                assertNull(service.preferredOrigin(hostB.id, hostRelay, includeOfficial = true))

                // Part A: Host B starts on slow main (200ms) while hk-1 is fast (5ms).
                // Global preference for unrelatedOwn must NOT freeze Host B on main!
                val allowHk = AtomicBoolean(false)
                val channelB = RemoteChannel(
                    host = hostB,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { service.token(it) },
                        regions = service,
                        allowed = { true },
                        staggerMs = 20L,
                        open = { url, _ ->
                            if ((url.contains("hk-1") || url.contains("203.0.113.80")) && !allowHk.get()) {
                                // Host B is initially only reachable on main before regional relays come up.
                                object : RelaySocket {
                                    override suspend fun open() = Unit
                                    override fun send(message: RelaySocketMessage) = Unit
                                    override suspend fun receive(): RelaySocketMessage =
                                        throw RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode)
                                    override suspend fun drained(below: Int) = Unit
                                    override fun close() = Unit
                                }
                            } else {
                                val (devEnd, hostEnd) = makePair()
                                val hsDelay = if (url.contains("hk-1")) 0L else 500L
                                hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay, handshakeDelayMs = hsDelay)() }
                                BridgedRelaySocket(onConnectText = {}, mem = devEnd)
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(
                        attemptMs = 5_000L,
                        backoffMs = 50L,
                        compareAfterMs = 60_000L,
                        probeMs = 5_000L,
                    ),
                )
                try {
                    channelB.start()
                    withTimeout(15_000L) { channelB.connectionState.first { it is ConnectionState.Online } }
                    assertEquals(main, (channelB.reachState.value as HostReach.Relay).origin)

                    // Seed hk-1 and enable it, then run comparePaths -> must move from slow main to fast hk-1!
                    service.seedHostRegions(hostB.id, listOf(hkOrigin, shOrigin))
                    allowHk.set(true)
                    channelB.comparePaths()
                    withTimeout(15_000L) {
                        while ((channelB.reachState.value as? HostReach.Relay)?.origin != hkOrigin) {
                            delay(15L)
                        }
                    }
                    assertEquals(hkOrigin, (channelB.reachState.value as HostReach.Relay).origin)
                } finally {
                    channelB.stop()
                }

                // Part B: Direct connection standby must not churn on Automatic or unrelated preference,
                // and MUST rotate only when per-host preferredOrigin is non-null and differs from standby.
                val directAddr = DirectAddress("127.0.0.1", 47821)
                val directHost = KnownHost(
                    name = "DirectHost",
                    publicKey = hostKey.publicKey,
                    addresses = listOf(directAddr),
                    relay = hostRelay,
                )
                service.setPreference(RelayPreference.Automatic)
                service.seedHostRegions(directHost.id, listOf(hkOrigin, shOrigin))
                val standbyDials = CopyOnWriteArrayList<String>()
                val joinedStandbySockets = CopyOnWriteArrayList<Pair<String, BridgedRelaySocket>>()
                val firstStandbyReady = CompletableDeferred<Unit>()
                val channelDirect = RemoteChannel(
                    host = directHost,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { service.token(it) },
                        regions = service,
                        allowed = { true },
                        staggerMs = 20L,
                        open = { url, _ ->
                            standbyDials.add(url)
                            val (devEnd, hostEnd) = makePair()
                            val sock = BridgedRelaySocket(onConnectText = {}, mem = devEnd)
                            hostScope.launch {
                                serveHost(
                                    hostKey = hostKey,
                                    hostEnd = hostEnd,
                                    relay = hostRelay,
                                    addresses = listOf(directAddr),
                                    handshakeDelayMs = 80L,
                                    onStandbyJoined = {
                                        joinedStandbySockets.add(url to sock)
                                        firstStandbyReady.complete(Unit)
                                    },
                                )()
                            }
                            sock
                        },
                    ),
                    timing = RemoteChannel.Timing(attemptMs = 5_000L, backoffMs = 50L, rejoinMs = 50L),
                    connect = { addr ->
                        if (addr != directAddr) throw TransportException(TransportException.Reason.CLOSED)
                        val (devEnd, hostEnd) = makePair()
                        hostScope.launch { serveHost(hostKey, hostEnd, relay = hostRelay, addresses = listOf(directAddr))() }
                        devEnd
                    },
                )
                try {
                    channelDirect.start()
                    withTimeout(15_000L) { channelDirect.connectionState.first { it is ConnectionState.Online } }
                    withTimeout(15_000L) { firstStandbyReady.await() }
                    delay(30L)
                    assertTrue(channelDirect.reachState.value is HostReach.Direct)
                    val initialStandbyCount = standbyDials.size
                    val (firstStandbyUrl, firstStandbySocket) = joinedStandbySockets.first()
                    assertTrue(firstStandbyUrl.contains("hk-1"))
                    assertFalse(firstStandbySocket.closed, "Initial standby socket must be open")

                    // Unrelated Own preference -> preferredOrigin is null -> standby must NOT churn!
                    service.setPreference(RelayPreference.Own(unrelatedOwn))
                    delay(150L)
                    assertFalse(firstStandbySocket.closed, "Standby must not close for unrelated preference")
                    assertEquals(initialStandbyCount, standbyDials.size)

                    // Switching back to Automatic -> preferredOrigin is null -> standby must NOT churn!
                    service.setPreference(RelayPreference.Automatic)
                    delay(150L)
                    assertFalse(firstStandbySocket.closed, "Standby must not close when returning to Automatic")
                    assertEquals(initialStandbyCount, standbyDials.size)

                    // Selecting Official("hk-1") which matches current standby -> must NOT churn!
                    service.setPreference(RelayPreference.Official("hk-1"))
                    delay(150L)
                    assertFalse(firstStandbySocket.closed, "Standby already on hk-1 must not churn")
                    assertEquals(initialStandbyCount, standbyDials.size)

                    // Selecting Official("sh-1") which IS available and differs from hk-1 -> MUST rotate!
                    service.setPreference(RelayPreference.Official("sh-1"))
                    withTimeout(15_000L) {
                        while (!firstStandbySocket.closed || standbyDials.none { it.contains("203.0.113.80:24443") }) {
                            delay(15L)
                        }
                    }
                    assertTrue(firstStandbySocket.closed)
                    assertTrue(standbyDials.any { it.contains("203.0.113.80:24443") })
                } finally {
                    channelDirect.stop()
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
    // 6. Per-host HostRelayPreference foundation + relay.prefer omits "main"
    // ------------------------------------------------------------------------

    @Test
    fun `KnownHost persists HostRelayPreference and preferMessage never wastes a slot on main`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-route-pref").toFile()
        val hostsFile = File(dir, "known_hosts.json")
        val regionsFile = File(dir, "regions.json")
        try {
            val hostKey = NoiseKeyPair.generate().publicKey
            val relayId = Relay.hostId(ByteArray(32) { 0x15 })
            val own = OwnRelayEndpoint(url = "https://own.example.com:7443")
            val dualRelay = HostRelay(id = relayId, urls = listOf(Relay.MAIN), own = own)

            // Persist and reload KnownHost with non-default relayRoutePreference.
            val store = KnownHostStore(hostsFile)
            val saved = KnownHost(
                name = "WorkMac",
                publicKey = hostKey,
                relay = dualRelay,
                relayRoutePreference = HostRelayPreference.OWN,
            )
            store.save(saved)
            val reloaded = KnownHostStore(hostsFile).hosts.single()
            assertEquals(HostRelayPreference.OWN, reloaded.relayRoutePreference)

            // Verify rankedEndpoints honors OWN, OFFICIAL, and AUTO on a dual-relay host,
            // and verify preferMessage() omits "main" even when preference is official:main or main is fastest.
            val main = Relay.MAIN
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val shOrigin = "https://203.0.113.80:24443"
            val shPin = Base64Url.encode(ByteArray(32) { 0x33 })
            val signed = signRegionList(
                serial = 9,
                regionsJson = """[
                    {"id":"main","name":"Main","url":"$main","state":"active"},
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active"},
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","pin":"$shPin","state":"active"}
                ]""",
            )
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
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), signed.toJson()).toByteArray())
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { ep ->
                    when (ep.origin) {
                        main -> 5 // main is fastest in RTT, yet must never occupy a regional slot in relay.prefer
                        hkOrigin -> 30
                        shOrigin -> 45
                        own.url -> 25
                        else -> 100
                    }
                },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.registerOwnRelays(listOf(own))
                service.measureAll()
                awaitOfficialMeasured(service, main, hkOrigin, shOrigin)
                awaitOwnMeasured(service, own.url)
                assertNotNull(service.token())
                service.seedHostRegions(saved.id, listOf(hkOrigin, shOrigin))

                // Per-host OWN prioritizes own endpoint at tier 0 while retaining cloud fallback at higher tier.
                val ownFirst = service.rankedEndpoints(saved.id, dualRelay, includeOfficial = true, routePreference = HostRelayPreference.OWN)
                assertTrue(ownFirst.isNotEmpty())
                assertEquals(own.url, ownFirst.first().origin)
                assertFalse(ownFirst.first().sendsToken)
                assertEquals(0, ownFirst.first().tier)
                assertTrue(ownFirst.drop(1).all { it.sendsToken && (it.tier ?: 0) >= 1 })

                // Per-host OFFICIAL prioritizes cloud endpoints ahead of own fallback.
                val officialFirst = service.rankedEndpoints(saved.id, dualRelay, includeOfficial = true, routePreference = HostRelayPreference.OFFICIAL)
                assertTrue(officialFirst.isNotEmpty())
                assertTrue(officialFirst.first().sendsToken)
                val ownFallback = officialFirst.last()
                assertEquals(own.url, ownFallback.origin)
                assertFalse(ownFallback.sendsToken)
                assertTrue((officialFirst.first().tier ?: 0) < (ownFallback.tier ?: 0))

                // Per-host AUTO includes both official and own endpoints without tier preference.
                val autoAll = service.rankedEndpoints(saved.id, dualRelay, includeOfficial = true, routePreference = HostRelayPreference.AUTO)
                assertTrue(autoAll.any { it.origin == own.url && !it.sendsToken })
                assertTrue(autoAll.any { it.sendsToken })

                // Preference official:main MUST NOT include "main" in relay.prefer.
                service.setPreference(RelayPreference.Official("main"))
                val preferRegions = service.preferMessage()!!.arr("regions")!!.map { (it as JsonPrimitive).content }
                assertFalse("main" in preferRegions, "relay.prefer must not waste a slot on main: $preferRegions")
                assertEquals(listOf("hk-1", "sh-1"), preferRegions)
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 7. Removed host cleanup stops probing own relays
    // ------------------------------------------------------------------------

    @Test
    fun `removeHost clears hostOwn and stops probing removed host own relays`() = runBlocking {
        val ownA = OwnRelayEndpoint(url = "https://removed-host.example.com:7443")
        val ownB = OwnRelayEndpoint(url = "https://kept-host.example.com:7443")
        val probed = Collections.synchronizedList(mutableListOf<String>())
        val service = RelayRegionService(
            accessToken = { null },
            exchangeRelayToken = { error("unused") },
            pinger = { ep ->
                probed.add(ep.origin)
                22
            },
        )
        try {
            service.setForeground(true)
            service.hostOwnRelay("host-a", RelayOwnMessage(ownA, hostRtt = 8))
            service.hostOwnRelay("host-b", RelayOwnMessage(ownB, hostRtt = 12))
            service.registerOwnRelays(listOf(ownA, ownB))
            service.measureAll()
            awaitOwnMeasured(service, ownA.url, ownB.url)
            assertEquals(22, service.snapshot().ownRoundTrips[ownA.url])
            assertEquals(22, service.snapshot().ownRoundTrips[ownB.url])

            // Remove host-a and sync remaining own relays (only ownB).
            probed.clear()
            service.removeHost("host-a")
            service.registerOwnRelays(listOf(ownB))
            service.measureAll()

            assertNull(service.snapshot().ownRoundTrips[ownA.url], "Removed host own relay RTT must be cleared")
            assertEquals(22, service.snapshot().ownRoundTrips[ownB.url])
            assertFalse(ownA.url in probed, "Removed host own relay must not be probed again")
            assertTrue(ownB.url in probed)
        } finally {
            service.close()
        }
    }

    // ------------------------------------------------------------------------
    // 8. Discovery SPKI pinning, AccountPairing SPKI pinning, other_account
    // ------------------------------------------------------------------------

    @Test
    fun `Discovery and AccountPairing pass verified SPKI pins and map other_account properly`() = runBlocking {
        val shOrigin = "https://203.0.113.80:24443"
        val shPin = Base64Url.encode(ByteArray(32) { 0x51 })
        val customMain = "https://relay.dev.kettu.sh"
        val hostKey = NoiseKeyPair.generate()
        val deviceKey = NoiseKeyPair.generate()
        val hostRelayId = Relay.hostId(hostKey.publicKey)

        // 1. Discovery.accountHosts passes per-endpoint SPKI pin and preserves relayPins on AccountHost.
        val fetched = CopyOnWriteArrayList<Pair<String, String?>>()
        val body = """{"hosts":[{"id":"$hostRelayId","key":"${Base64Url.encode(hostKey.publicKey)}","name":"PinnedMac","platform":"darwin"}]}"""
        val listed = Discovery.accountHosts(
            endpoints = listOf(
                RelayEndpoint(origin = customMain, pin = null),
                RelayEndpoint(origin = shOrigin, pin = shPin),
            ),
            token = "relay_tok",
            pairedPublicKeys = emptySet(),
            fetch = { ep, url, _ ->
                fetched.add(url to ep.pin)
                if (ep.origin == shOrigin) 200 to body.toByteArray() else 503 to ByteArray(0)
            },
        ) as AccountHosts.Listed

        assertTrue((shOrigin + Discovery.HOSTS_PATH to shPin) in fetched)
        assertTrue((customMain + Discovery.HOSTS_PATH to null) in fetched)
        val discovered = listed.hosts.single()
        assertEquals(listOf(shOrigin), discovered.relays)
        assertEquals(mapOf(shOrigin to shPin), discovered.relayPins)

        // 2. AccountPairing.viaRelay passes the verified SPKI pin when opening the WebSocket.
        val openedPins = CopyOnWriteArrayList<Pair<String, String?>>()
        val pairing = AccountPairing.viaRelay(
            host = discovered,
            device = PairingDevice("Pixel", "Pixel 9"),
            client = ClientInfo(version = "0.2.0", platform = "android"),
            deviceKey = { deviceKey },
            relayAccess = RemoteChannel.RelayAccess(
                main = customMain,
                token = { "relay_tok" },
                open = { url, pin ->
                    openedPins.add(url to pin)
                    object : RelaySocket {
                        override suspend fun open() = Unit
                        override fun send(message: RelaySocketMessage) = Unit
                        override suspend fun receive(): RelaySocketMessage =
                            throw RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode)
                        override suspend fun drained(below: Int) = Unit
                        override fun close() = Unit
                    }
                },
            ),
            timeoutMs = 2_000L,
        )
        val terminal = withTimeout(15_000L) {
            pairing.steps().first { it is AccountPairing.Step.Failed }
        }
        assertEquals(AccountPairing.Step.Failed(AccountPairingFailure.HOST_OFFLINE), terminal)
        assertEquals(1, openedPins.size)
        assertTrue(openedPins.first().first.startsWith("wss://203.0.113.80:24443/v1/hosts/$hostRelayId/connect"))
        assertEquals(shPin, openedPins.first().second)

        // 3. other_account closing reason maps to WRONG_ACCOUNT (not VOID).
        assertEquals(AccountPairingFailure.WRONG_ACCOUNT, AccountPairingFailure.fromClosingReason("other_account"))
    }

    // ------------------------------------------------------------------------
    // 9. Regional /v1/regions mirror fallback with SPKI pin & Ed25519 verify
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService falls back to pinned regional mirrors on main failure and rejects forged responses`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-regions-mirror").toFile()
        val regionsFile = File(dir, "regions.json")
        try {
            val main = Relay.MAIN
            val badMirrorOrigin = "https://203.0.113.10:24443"
            val badMirrorPin = Base64Url.encode(ByteArray(32) { 0x61 })
            val goodMirrorOrigin = "https://203.0.113.20:24443"
            val goodMirrorPin = Base64Url.encode(ByteArray(32) { 0x62 })
            val newRegionOrigin = "https://sg-1.relay.kettu.sh"

            val serial1 = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"bad-1","name":"BadMirror","url":"$badMirrorOrigin","pin":"$badMirrorPin","state":"active"},
                    {"id":"good-1","name":"GoodMirror","url":"$goodMirrorOrigin","pin":"$goodMirrorPin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val serial2 = signRegionList(
                serial = 2,
                regionsJson = """[
                    {"id":"bad-1","name":"BadMirror","url":"$badMirrorOrigin","pin":"$badMirrorPin","state":"active"},
                    {"id":"good-1","name":"GoodMirror","url":"$goodMirrorOrigin","pin":"$goodMirrorPin","state":"active"},
                    {"id":"sg-1","name":"Singapore","url":"$newRegionOrigin","state":"active"},
                    {"id":"main","name":"Main","url":"$main","state":"active"}
                ]""",
            )
            val forgedSerial3 = serial2.copy(
                signature = Base64Url.encode(ByteArray(64) { 0x7f }),
            )

            // Seed cached serial=1 file on disk before main goes down.
            regionsFile.writeText(
                """{"version":1,"signed":${Json.encodeToString(JsonObject.serializer(), serial1.toJson())},"serial":1}""",
                Charsets.UTF_8,
            )

            val requests = CopyOnWriteArrayList<Pair<String, String?>>()
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = regionsFile,
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("relay_tok", System.currentTimeMillis() + 3_600_000L) },
                fetcher = AccountHttpFetcher { req ->
                    requests.add(req.url to req.pin)
                    when {
                        req.url.startsWith(main) -> throw RuntimeException("main relay unreachable")
                        req.url == badMirrorOrigin + Relay.REGIONS_PATH ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), forgedSerial3.toJson()).toByteArray())
                        req.url == goodMirrorOrigin + Relay.REGIONS_PATH ->
                            AccountHttpResponse(200, Json.encodeToString(JsonObject.serializer(), serial2.toJson()).toByteArray())
                        else -> AccountHttpResponse(404, ByteArray(0))
                    }
                },
                pinger = { ep -> if (ep.origin == badMirrorOrigin) 15 else 25 },
            )
            try {
                assertEquals(1, service.snapshot().serial)
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()

                // Must have tried main, then badMirror (with pin, rejected signature), then goodMirror (with pin, accepted serial 2).
                assertEquals(2, service.snapshot().serial)
                assertNotNull(service.snapshot().findRegionById("sg-1"))
                assertTrue((badMirrorOrigin + Relay.REGIONS_PATH to badMirrorPin) in requests)
                assertTrue((goodMirrorOrigin + Relay.REGIONS_PATH to goodMirrorPin) in requests)
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 10. RemoteChannel.healOfflineRelay updates relay and wakes backoff
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel healOfflineRelay updates relay URLs, persists store, and reconnects immediately`() = runBlocking {
        withHostScope { hostScope, makePair ->
        val dir = Files.createTempDirectory("kettu-heal-ch").toFile()
        val storeFile = File(dir, "known_hosts.json")
        try {
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val oldId = Relay.hostId(ByteArray(32) { 0x01 })
            val newId = Relay.hostId(ByteArray(32) { 0x02 })
            val store = KnownHostStore(storeFile)
            val initialHost = KnownHost(
                name = "OfflineMac",
                publicKey = hostKey.publicKey,
                relay = HostRelay(id = oldId, urls = listOf(Relay.MAIN)),
            )
            store.save(initialHost)

            val dialedUrls = CopyOnWriteArrayList<String>()
            val channel = RemoteChannel(
                host = initialHost,
                client = ClientInfo(version = "0.2.0", platform = "android"),
                deviceKey = { deviceKey },
                store = store,
                relay = RemoteChannel.RelayAccess(
                    token = { "relay_tok" },
                    allowed = { true },
                    staggerMs = 20L,
                    open = { url, _ ->
                        dialedUrls.add(url)
                        if (url.contains(newId)) {
                            val (devEnd, hostEnd) = makePair()
                            val healedRelay = HostRelay(id = newId, urls = listOf("https://hk-1.relay.kettu.sh", Relay.MAIN))
                            hostScope.launch { serveHost(hostKey, hostEnd, relay = healedRelay)() }
                            BridgedRelaySocket(onConnectText = {}, mem = devEnd)
                        } else {
                            object : RelaySocket {
                                override suspend fun open() = Unit
                                override fun send(message: RelaySocketMessage) = Unit
                                override suspend fun receive(): RelaySocketMessage =
                                    throw RelaySocketClosedException(RelayRefusal.OFFLINE.closeCode)
                                override suspend fun drained(below: Int) = Unit
                                override fun close() = Unit
                            }
                        }
                    },
                ),
                // Long backoff proves healOfflineRelay wakes the loop immediately rather than waiting.
                timing = RemoteChannel.Timing(attemptMs = 2_000L, backoffMs = 30_000L, maxBackoffMs = 30_000L),
            )
            try {
                channel.start()
                withTimeout(15_000L) {
                    channel.connectionState.first { it is ConnectionState.Offline }
                }
                val healedRelay = HostRelay(id = newId, urls = listOf("https://hk-1.relay.kettu.sh", Relay.MAIN))
                assertTrue(channel.healOfflineRelay(healedRelay, lastRelay = "https://hk-1.relay.kettu.sh"))

                withTimeout(15_000L) {
                    channel.connectionState.first { it is ConnectionState.Online }
                }
                assertEquals(newId, store.hosts.single().relay?.id)
                assertTrue(dialedUrls.any { it.contains("hk-1.relay.kettu.sh/v1/hosts/$newId/connect") })

                // Already-online channel must ignore healOfflineRelay.
                assertFalse(channel.healOfflineRelay(HostRelay(id = oldId, urls = listOf(Relay.MAIN))))
            } finally {
                channel.stop()
            }
        } finally {
            dir.deleteRecursively()
        }
        }
    }
}
