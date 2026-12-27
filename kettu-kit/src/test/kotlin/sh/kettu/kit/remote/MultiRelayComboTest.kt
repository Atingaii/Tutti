package sh.kettu.kit.remote

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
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
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.AccountService
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.addOwnRelay
import sh.kettu.kit.client.removeOwnRelay
import sh.kettu.kit.client.reorderRelays
import sh.kettu.kit.client.setRelayMode
import sh.kettu.kit.client.updateOwnRelay
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.HostDetails
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostSettingsPatch
import sh.kettu.kit.model.OwnRelayCheck
import sh.kettu.kit.model.RelayReport
import sh.kettu.kit.model.RemoteAccessStatus
import sh.kettu.kit.model.RemoteDesktopRouteKind
import java.io.ByteArrayOutputStream
import java.nio.file.Files
import java.util.Collections
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean

/**
 * Core protocol, Pairing v5, routing, failover, failback, QoS Remote Desktop Data Lane,
 * and multi-own-relay security tests for three-tier relay combinations.
 */
class MultiRelayComboTest {

    private val testSeed = ByteArray(32) { (0x20 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("t1" to Base64Url.encode(testPublicKey))

    // ------------------------------------------------------------------------
    // 1. Pairing v5 byte layout round-trip, clamping, validation, and v1–v4 compat
    // ------------------------------------------------------------------------

    @Test
    fun `Pairing v5 round-trips flags, official URLs, pinned and unpinned own relays, order, and direct addresses`() {
        val pubKey = ByteArray(32) { (it + 7).toByte() }
        val secret = ByteArray(32) { (it + 33).toByte() }
        val relayId = Relay.hostId(pubKey)
        val pinA = Base64Url.encode(ByteArray(32) { (it * 3 + 1).toByte() })
        val pinB = Base64Url.encode(ByteArray(32) { (it * 5 + 9).toByte() })
        val ownA = OwnRelayEndpoint(url = "https://nas.example.com:7443", pin = pinA)
        val ownB = OwnRelayEndpoint(url = "https://vps.example.com:8443", pin = null)
        val ownC = OwnRelayEndpoint(url = "https://edge.example.com:9443", pin = pinB)

        val code = PairingCode.create(
            hostKey = pubKey,
            secret = secret,
            addresses = listOf(DirectAddress("192.168.1.42", 47821), DirectAddress("10.0.0.5", 47821)),
            relay = HostRelay(
                id = relayId,
                urls = listOf("https://sg.relay.kettu.sh", "https://us.relay.kettu.sh"),
                own = ownA,
                owns = listOf(ownA, ownB, ownC),
                groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                policy = RelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = listOf("own:${ownA.url}", "official", "own:${ownB.url}", "community", "own:${ownC.url}"),
                ),
            ),
        )
        assertEquals(PairingCode.MULTI_RELAY_PAIRING_VERSION, code.version)

        val fragment = code.encode()
        val parsed = PairingCode.parseLink("https://kettu.sh/pair#$fragment")
        assertNotNull(parsed)
        assertEquals(PairingCode.MULTI_RELAY_PAIRING_VERSION, parsed!!.version)
        assertTrue(pubKey.contentEquals(parsed.hostKey))
        assertTrue(secret.contentEquals(parsed.secret))
        assertEquals(code.addresses, parsed.addresses)

        val parsedRelay = parsed.relay!!
        assertEquals(relayId, parsedRelay.id)
        assertEquals(listOf("https://sg.relay.kettu.sh", "https://us.relay.kettu.sh"), parsedRelay.urls)
        assertEquals(listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), parsedRelay.groups)
        assertEquals(3, parsedRelay.owns?.size)
        assertEquals(ownA.url, parsedRelay.owns!![0].url)
        assertEquals(pinA, parsedRelay.owns!![0].pin)
        assertEquals(ownB.url, parsedRelay.owns!![1].url)
        assertNull(parsedRelay.owns!![1].pin)
        assertEquals(ownC.url, parsedRelay.owns!![2].url)
        assertEquals(pinB, parsedRelay.owns!![2].pin)
        assertEquals(RelayRoutingMode.PRIORITY, parsedRelay.policy?.mode)
        assertEquals(
            listOf("own:${ownA.url}", "official", "own:${ownB.url}", "community", "own:${ownC.url}"),
            parsedRelay.policy?.order,
        )
        assertFalse(parsed.needsAccount())
    }

    @Test
    fun `Pairing v5 handles auto mode, cloud-only needsAccount, and clamps more than 4 own relays`() {
        val pubKey = ByteArray(32) { 0x2A }
        val secret = ByteArray(32) { 0x55 }
        val relayId = Relay.hostId(pubKey)

        val cloudOnly = PairingCode.create(
            hostKey = pubKey,
            secret = secret,
            addresses = emptyList(),
            relay = HostRelay(
                id = relayId,
                urls = listOf("https://jp.relay.kettu.sh"),
                groups = listOf(RelayGroup.COMMUNITY),
                policy = RelayPolicy(mode = RelayRoutingMode.AUTO, order = listOf("community")),
            ),
        )
        val parsedCloud = PairingCode.parseFragment(cloudOnly.encode())!!
        assertEquals(listOf(RelayGroup.COMMUNITY), parsedCloud.relay?.groups)
        assertEquals(RelayRoutingMode.AUTO, parsedCloud.relay?.policy?.mode)
        assertTrue(parsedCloud.needsAccount())

        // 5 own relays get clamped to 4 in compact v5 binary encoding.
        val fiveOwns = (1..5).map { OwnRelayEndpoint(url = "https://own$it.example.com:7443") }
        val manyOwnCode = PairingCode.create(
            hostKey = pubKey,
            secret = secret,
            addresses = emptyList(),
            relay = HostRelay(
                id = relayId,
                urls = emptyList(),
                own = fiveOwns.first(),
                owns = fiveOwns,
                groups = emptyList(),
                policy = RelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = fiveOwns.map { "own:${it.url}" },
                ),
            ),
        )
        val parsedMany = PairingCode.parseFragment(manyOwnCode.encode())!!
        assertEquals(4, parsedMany.relay?.owns?.size)
        assertEquals(fiveOwns.take(4).map { "own:${it.url}" }, parsedMany.relay?.policy?.order)
        assertFalse(parsedMany.needsAccount())
    }

    @Test
    fun `Pairing v5 rejects unknown flags, duplicate order slots, and out-of-range own indices`() {
        fun buildRawV5(flags: Int, ownCount: Int, orderBytes: ByteArray): String {
            val out = ByteArrayOutputStream()
            out.write(5) // MULTI_RELAY_PAIRING_VERSION
            out.write(ByteArray(32) { 1 }) // hostKey
            out.write(ByteArray(32) { 2 }) // secret
            out.write(ByteArray(16) { 3 }) // relayId
            out.write(flags)
            out.write(0) // officialCount
            out.write(ownCount)
            for (i in 0 until ownCount) {
                val urlBytes = "https://r$i.example.com".toByteArray(Charsets.ISO_8859_1)
                out.write(urlBytes.size)
                out.write(urlBytes)
                out.write(0) // pinFlag = 0
            }
            out.write(orderBytes.size)
            out.write(orderBytes)
            return Base64Url.encode(out.toByteArray())
        }

        // Unknown flag bit (0x08) must be rejected.
        assertNull(PairingCode.parseFragment(buildRawV5(flags = 0x08, ownCount = 1, orderBytes = byteArrayOf(0x10))))
        // Duplicate order slot (0x10 twice) must be rejected.
        assertNull(PairingCode.parseFragment(buildRawV5(flags = 0x04, ownCount = 1, orderBytes = byteArrayOf(0x10, 0x10))))
        // Out-of-range own slot (0x11 when ownCount == 1) must be rejected.
        assertNull(PairingCode.parseFragment(buildRawV5(flags = 0x04, ownCount = 1, orderBytes = byteArrayOf(0x11))))
        // Unknown slot token (0x02) must be rejected.
        assertNull(PairingCode.parseFragment(buildRawV5(flags = 0x04, ownCount = 1, orderBytes = byteArrayOf(0x02))))
        // Valid minimal v5 decodes cleanly.
        val valid = PairingCode.parseFragment(buildRawV5(flags = 0x04, ownCount = 1, orderBytes = byteArrayOf(0x10)))
        assertNotNull(valid)
        assertEquals(listOf("own:https://r0.example.com"), valid!!.relay!!.policy!!.order)
    }

    @Test
    fun `Pairing v4 dual-relay codes remain 100 percent backward compatible`() {
        val pubKey = ByteArray(32) { 0x11 }
        val secret = ByteArray(32) { 0x22 }
        val out = ByteArrayOutputStream()
        out.write(4) // DUAL_RELAY_PAIRING_VERSION
        out.write(pubKey)
        out.write(secret)
        out.write(ByteArray(16) { 0x33 }) // relayId
        val officialUrl = "https://sg.relay.kettu.sh".toByteArray(Charsets.ISO_8859_1)
        out.write(1)
        out.write(officialUrl.size)
        out.write(officialUrl)
        val ownUrl = "https://my.example.com:7443".toByteArray(Charsets.ISO_8859_1)
        out.write(ownUrl.size)
        out.write(ownUrl)
        out.write(0) // hasPin = 0

        val parsed = PairingCode.parseFragment(Base64Url.encode(out.toByteArray()))
        assertNotNull(parsed)
        assertEquals(listOf("https://sg.relay.kettu.sh"), parsed!!.relay?.urls)
        assertEquals("https://my.example.com:7443", parsed.relay?.own?.url)
        assertEquals(1, parsed.relay?.ownEndpoints(Relay.MAIN)?.size)
    }

    // ------------------------------------------------------------------------
    // 2. ListedRegion.group, MAX_LISTED=48, kr1. token g scope, AccountService
    // ------------------------------------------------------------------------

    @Test
    fun `ListedRegion group defaults to community, MAX_LISTED is 48, and kr1 token g scope parses accurately`() {
        assertEquals(48, RelayRegions.MAX_LISTED)
        assertEquals(48, RelayStats.MAX_REGIONS)

        val mainRegion = ListedRegion(id = "main", name = "Main", origin = Relay.MAIN, group = null)
        val omittedRegion = ListedRegion(id = "jp-1", name = "Tokyo", origin = "https://jp.relay.kettu.sh", group = null)
        val officialRegion = ListedRegion(id = "sg-pro", name = "Singapore Pro", origin = "https://sg-pro.relay.kettu.sh", group = RelayGroup.OFFICIAL)
        val communityRegion = ListedRegion(id = "us-free", name = "US Free", origin = "https://us-free.relay.kettu.sh", group = RelayGroup.COMMUNITY)

        assertNull(mainRegion.effectiveGroup)
        assertEquals(RelayGroup.COMMUNITY, omittedRegion.effectiveGroup)
        assertEquals(RelayGroup.OFFICIAL, officialRegion.effectiveGroup)
        assertEquals(RelayGroup.COMMUNITY, communityRegion.effectiveGroup)

        fun makeKr1(payloadJson: String): String =
            "kr1.${Base64Url.encode(payloadJson.toByteArray())}.fakesig"

        assertEquals(
            listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
            Relay.relayTokenGroups(makeKr1("""{"sub":"u1","exp":9999999999,"g":["official","community"]}""")),
        )
        assertEquals(
            listOf(RelayGroup.COMMUNITY),
            Relay.relayTokenGroups(makeKr1("""{"sub":"u1","exp":9999999999,"g":["community"]}""")),
        )
        assertEquals(
            listOf(RelayGroup.COMMUNITY),
            Relay.relayTokenGroups(makeKr1("""{"sub":"u1","exp":9999999999}""")),
        )
        assertNull(Relay.relayTokenGroups("not-a-kr1-token"))
    }

    @Test
    fun `AccountService parses relayGroups from me, account, and relay token endpoints`() = runBlocking {
        val kr1Pro = "kr1.${Base64Url.encode("""{"sub":"u1","g":["official","community"]}""".toByteArray())}.sig"
        val meJson = """{"account":{"id":"u1","email":"a@b.com","name":"Ada"},"subscription":{"status":"active"},"relayGroups":["official","community"]}"""
        val service = AccountService(
            baseUrl = "https://account.test.invalid",
            fetcher = AccountHttpFetcher { req ->
                when {
                    req.url.endsWith("/api/v1/me") || req.url.endsWith("/api/v1/account") ->
                        AccountHttpResponse(200, meJson.toByteArray())
                    req.url.endsWith("/api/v1/relay/token") -> AccountHttpResponse(
                        200,
                        """{"token":"$kr1Pro","expiresAt":${System.currentTimeMillis() + 3_600_000L},"relayGroups":["official","community"]}""".toByteArray(),
                    )
                    else -> AccountHttpResponse(404, ByteArray(0))
                }
            },
        )

        val me = service.me("access_tok", "en")
        assertEquals(listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), me.account.relayGroups)
        assertTrue(me.account.hasOfficialRelayEntitlement)

        val acct = service.account("access_tok", "en")
        assertEquals(listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), acct.account.relayGroups)

        val tok = service.relayToken("access_tok")
        assertEquals(listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY), tok.relayGroups)
        assertTrue(RelayGroup.OFFICIAL in tok.effectiveRelayGroups)
    }

    // ------------------------------------------------------------------------
    // 3. Host-Admin multi-relay RPCs, settings normalization, and models
    // ------------------------------------------------------------------------

    @Test
    fun `HostClientAdmin multi-relay RPCs and HostSettings normalization work end-to-end`() = runBlocking {
        val seenCalls = mutableListOf<Pair<String, JsonObject>>()
        val fakeChannel = object : HostChannel {
            override val events: Flow<HostEvent> = emptyFlow()
            override suspend fun request(method: String, params: JsonObject): JsonElement? {
                seenCalls.add(method to params)
                return when (method) {
                    "remote.addOwnRelay" -> buildJsonObject {
                        put("ok", true)
                        put("id", "own_1")
                        put("url", "https://nas.example.com:7443")
                        put("version", "0.2.0")
                    }
                    "remote.updateOwnRelay" -> buildJsonObject {
                        put("ok", true)
                        put("id", "own_1")
                        put("url", "https://nas.example.com:7443")
                    }
                    "remote.removeOwnRelay" -> buildJsonObject { put("ok", true) }
                    "remote.reorderRelays" -> buildJsonObject { put("ok", true) }
                    "remote.setRelayMode" -> buildJsonObject { put("ok", true) }
                    else -> null
                }
            }
        }
        val client = HostClient(fakeChannel)

        val addRes = client.addOwnRelay(url = "https://nas.example.com:7443", key = "krk_abc", pin = null, name = "Home NAS")
        assertTrue(addRes is OwnRelayCheck.Ok)
        assertEquals("own_1", (addRes as OwnRelayCheck.Ok).id)

        val updRes = client.updateOwnRelay(id = "own_1", name = "Office NAS", enabled = true)
        assertTrue(updRes is OwnRelayCheck.Ok)

        client.removeOwnRelay("own_1")
        client.reorderRelays(listOf("own_1", "official", "community"))
        client.setRelayMode(RelayRoutingMode.PRIORITY)

        assertEquals(
            listOf(
                "remote.addOwnRelay",
                "remote.updateOwnRelay",
                "remote.removeOwnRelay",
                "remote.reorderRelays",
                "remote.setRelayMode",
            ),
            seenCalls.map { it.first },
        )

        val details = KettuJson.decodeFromString<HostDetails>(
            """{"name":"Box","system":"darwin","version":"0.2.0","multiRelay":true}""",
        )
        assertEquals(true, details.multiRelay)

        val ownA = HostSettings.OwnRelayConfig(id = "own_a", name = "A", url = "https://a.example.com", enabled = true)
        val ownB = HostSettings.OwnRelayConfig(id = "own_b", name = "B", url = "https://b.example.com", enabled = true)
        val normalized = HostSettings.normalizeRelayOrder(
            order = listOf("own:own_b", "unknown_slot", "own:own_b", "official"),
            ownRelays = listOf(ownA, ownB),
        )
        assertEquals(listOf("own:own_b", "official", "own:own_a", "community"), normalized)

        val patchJson = HostSettingsPatch()
            .relayMode(RelayRoutingMode.PRIORITY)
            .officialRelay(true)
            .communityRelay(false)
            .relayOrder(listOf("official", "community"))
            .json
            .toString()
        assertTrue(patchJson.contains(""""relayMode":"priority""""))
        assertTrue(patchJson.contains(""""officialRelay":true"""))
        assertTrue(patchJson.contains(""""communityRelay":false"""))

        val report = KettuJson.decodeFromString<RemoteAccessStatus>(
            """{"state":"on","hostName":"Box","relay":{"state":"on","mode":"priority","order":["own:own_1","official","community"],"officialEnabled":true,"communityEnabled":true,"relays":[],"ownRelays":[{"id":"own_1","name":"NAS","url":"https://nas.example.com","enabled":true,"connection":{"state":"connected"}}]}}""",
        )
        val onReport = report.relay as RelayReport.On
        assertEquals(RelayRoutingMode.PRIORITY, onReport.mode)
        assertEquals(listOf("own:own_1", "official", "community"), onReport.order)
        assertEquals(1, onReport.ownRelays.size)
        assertEquals("own_1", onReport.ownRelays.first().id)
        assertEquals(1, report.allOwnRelays.size)
    }

    // ------------------------------------------------------------------------
    // 4. RelayDial Priority tiered staggered dial & zero token leakage
    // ------------------------------------------------------------------------

    @Test
    fun `RelayDial Priority mode advances immediately on tier refusal, staggers on silence, and never leaks token to own relays`() = runBlocking {
        val ownOrigin = "https://own.example.com:7443"
        val officialOrigin = "https://sg-pro.relay.kettu.sh"
        val sentConnectPayloads = Collections.synchronizedMap(LinkedHashMap<String, String>())

        // Case A: tier 0 refuses immediately (4404 offline) -> tier 1 starts immediately without waiting tierStaggerMs.
        val startedAt = System.nanoTime()
        val resRefusal = RelayDial.dial(
            relays = listOf(
                RelayEndpoint(ownOrigin, sendsToken = false, tier = 0),
                RelayEndpoint(officialOrigin, sendsToken = true, tier = 1, group = RelayGroup.OFFICIAL),
            ),
            id = "host123",
            token = "kr1.secret_account_token.sig",
            timeoutMs = 5_000L,
            mode = RelayRoutingMode.PRIORITY,
            tierStaggerMs = 2_000L,
            open = { url, _ ->
                val isOwn = url.startsWith("wss://own.example.com")
                FakeRelaySocket(
                    behavior = if (isOwn) RefusalBehavior.Close(4404, "offline") else RefusalBehavior.Join,
                    onSentText = { text -> sentConnectPayloads[url] = text },
                )
            },
        )
        val refusalElapsedMs = (System.nanoTime() - startedAt) / 1_000_000L
        assertTrue(resRefusal is RelayDialResult.Joined)
        assertEquals(officialOrigin, (resRefusal as RelayDialResult.Joined).relay)
        assertTrue(refusalElapsedMs < 1_000L, "Immediate refusal must advance without waiting 2s stagger (took ${refusalElapsedMs}ms)")

        // Security invariant: own relay connect payload NEVER contains kr1 token; official relay DOES.
        val ownEntry = sentConnectPayloads.entries.first { it.key.startsWith("wss://own.example.com") }
        val officialEntry = sentConnectPayloads.entries.first { it.key.startsWith("wss://sg-pro.relay.kettu.sh") }
        assertFalse(ownEntry.value.contains("secret_account_token"), "Own relay MUST NOT receive Kettu token: ${ownEntry.value}")
        assertFalse(ownEntry.value.contains(""""token""""), "Own relay connect message MUST NOT include token field: ${ownEntry.value}")
        assertTrue(officialEntry.value.contains("kr1.secret_account_token.sig"))

        // Case B: tier 0 hangs silently -> tier 1 starts after tierStaggerMs (~180ms).
        val hangStart = System.nanoTime()
        val resStagger = RelayDial.dial(
            relays = listOf(
                RelayEndpoint(ownOrigin, sendsToken = false, tier = 0),
                RelayEndpoint(officialOrigin, sendsToken = true, tier = 1, group = RelayGroup.OFFICIAL),
            ),
            id = "host123",
            token = "kr1.tok.sig",
            timeoutMs = 3_000L,
            mode = RelayRoutingMode.PRIORITY,
            tierStaggerMs = 180L,
            open = { url, _ ->
                val isOwn = url.startsWith("wss://own.example.com")
                FakeRelaySocket(if (isOwn) RefusalBehavior.Hang else RefusalBehavior.Join)
            },
        )
        val hangElapsedMs = (System.nanoTime() - hangStart) / 1_000_000L
        assertTrue(resStagger is RelayDialResult.Joined)
        assertEquals(officialOrigin, (resStagger as RelayDialResult.Joined).relay)
        assertTrue(hangElapsedMs >= 140L, "Silent tier 0 must wait stagger before advancing (took ${hangElapsedMs}ms)")
    }

    // ------------------------------------------------------------------------
    // 5. RelayRegionService tiering, entitlement filtering, and NO_COMMUNITY RD filtering
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService enforces Priority order, Free entitlement, per-host overrides, and NO_COMMUNITY Data Lane policy`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-multi-relay-test").toFile()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val communityUs = "https://us-free.relay.test"
            val ownA = OwnRelayEndpoint(url = "https://own-a.example.com:7443", id = "own_a", name = "NAS")
            val ownB = OwnRelayEndpoint(url = "https://own-b.example.com:7443", id = "own_b", name = "VPS")
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"Singapore Pro","url":"$officialSg","group":"official","state":"active"},{"id":"us-free","name":"US Free","url":"$communityUs","group":"community","state":"active"}]""",
            )
            val proTokenStr = "kr1.${Base64Url.encode("""{"g":["official","community"]}""".toByteArray())}.sig"
            val freeTokenStr = "kr1.${Base64Url.encode("""{"g":["community"]}""".toByteArray())}.sig"
            var currentToken = RelayToken(
                token = proTokenStr,
                expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                relayGroups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = dir.resolve("regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = { currentToken },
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
                        officialSg -> 20
                        communityUs -> 15
                        ownA.url -> 35
                        ownB.url -> 50
                        main -> 10
                        else -> 80
                    }
                },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.registerOwnRelays(listOf(ownA, ownB))
                service.measureAll()
                withTimeout(10_000L) {
                    while (service.snapshot().regions.size < 2 || service.token() == null) {
                        delay(20)
                    }
                }

                val hostId = "host-1"
                val relay = HostRelay(
                    id = Relay.hostId(ByteArray(32) { 0x33 }),
                    urls = listOf(officialSg, communityUs, main),
                    own = ownA,
                    owns = listOf(ownA, ownB),
                    groups = listOf(RelayGroup.OFFICIAL, RelayGroup.COMMUNITY),
                    policy = RelayPolicy(
                        mode = RelayRoutingMode.PRIORITY,
                        order = listOf("own_a", "official", "own_b", "community"),
                    ),
                )
                service.seedHostRegions(hostId, listOf(officialSg, communityUs))

                // 1. Follow host policy (Priority): own_a (tier 0) -> officialSg (tier 1) -> own_b (tier 2) -> communityUs (tier 3)
                val rankedPro = service.rankedEndpoints(hostId, relay, includeOfficial = true, routePreference = HostRelayPreference.FOLLOW)
                assertEquals(ownA.url, rankedPro[0].origin)
                assertEquals(0, rankedPro[0].tier)
                assertFalse(rankedPro[0].sendsToken)

                val officialEntry = rankedPro.first { it.origin == officialSg }
                val ownBEntry = rankedPro.first { it.origin == ownB.url }
                val communityEntry = rankedPro.first { it.origin == communityUs }
                assertTrue(officialEntry.tier!! < ownBEntry.tier!!)
                assertTrue(ownBEntry.tier!! < communityEntry.tier!!)

                // 2. Per-host prefer:community puts communityUs at tier 0 while keeping fallback tiers.
                val preferCommunity = service.rankedEndpoints(hostId, relay, includeOfficial = true, routePreference = HostRelayPreference.PREFER_COMMUNITY)
                assertEquals(communityUs, preferCommunity.first().origin)
                assertEquals(0, preferCommunity.first().tier)
                assertTrue(preferCommunity.size > 1)

                // 3. Per-host prefer:own:<ownB> puts ownB at tier 0.
                val preferOwnB = service.rankedEndpoints(hostId, relay, includeOfficial = true, routePreference = HostRelayPreference.PreferOwn(ownB.url))
                assertEquals(ownB.url, preferOwnB.first().origin)
                assertEquals(0, preferOwnB.first().tier)

                // 4. Remote Desktop Data Lane under NO_COMMUNITY: strictly includes own_a, officialSg, own_b in order, EXCLUDES communityUs and main!
                val rdPro = service.rankedDataLaneEndpoints(
                    hostId = hostId,
                    hostRelay = relay,
                    policy = DataLaneRelayPolicy.NO_COMMUNITY,
                    includeOfficial = true,
                    routePreference = HostRelayPreference.FOLLOW,
                )
                assertEquals(listOf(ownA.url, officialSg, ownB.url), rdPro.endpoints.map { it.origin })
                assertTrue(rdPro.endpoints.none { it.origin == communityUs || it.origin == main })
                assertTrue(rdPro.excludedBlockedRelay)

                // 5. NO_OFFICIAL excludes ALL cloud relays (even paid officialSg), keeping ONLY own_a and own_b.
                val ownOnlyRd = service.rankedDataLaneEndpoints(
                    hostId = hostId,
                    hostRelay = relay,
                    policy = DataLaneRelayPolicy.NO_OFFICIAL,
                    includeOfficial = true,
                    routePreference = HostRelayPreference.FOLLOW,
                )
                assertEquals(listOf(ownA.url, ownB.url), ownOnlyRd.endpoints.map { it.origin })
                assertTrue(ownOnlyRd.endpoints.all { !it.sendsToken })

                // 6. Free account (community-only token): NO_COMMUNITY excludes officialSg (not entitled) & communityUs (blocked), leaving only own relays!
                currentToken = RelayToken(
                    token = freeTokenStr,
                    expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                    relayGroups = listOf(RelayGroup.COMMUNITY),
                )
                assertEquals(freeTokenStr, service.token(refused = proTokenStr))

                val rdFree = service.rankedDataLaneEndpoints(
                    hostId = hostId,
                    hostRelay = relay,
                    policy = DataLaneRelayPolicy.NO_COMMUNITY,
                    includeOfficial = true,
                    routePreference = HostRelayPreference.FOLLOW,
                )
                assertEquals(listOf(ownA.url, ownB.url), rdFree.endpoints.map { it.origin })
                assertTrue(rdFree.endpoints.none { it.origin == officialSg || it.origin == communityUs || it.origin == main })
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 6. ClientDataLane Remote Desktop routing & Community/Main fail-closed
    // ------------------------------------------------------------------------

    @Test
    fun `ClientDataLane NO_COMMUNITY blocks community and main relays and refuses to dial them`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-rd-block-test").toFile()
        try {
            val main = "https://main.relay.test"
            val communityUs = "https://us-free.relay.test"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"us-free","name":"US Free","url":"$communityUs","group":"community","state":"active"}]""",
            )
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = dir.resolve("regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = {
                    RelayToken(
                        token = "kr1.${Base64Url.encode("""{"g":["community"]}""".toByteArray())}.sig",
                        expiresAtMs = System.currentTimeMillis() + 3_600_000L,
                        relayGroups = listOf(RelayGroup.COMMUNITY),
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
                pinger = { 20 },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                withTimeout(10_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(20)
                    }
                }

                val dialedRelays = CopyOnWriteArrayList<String>()
                val deviceKey = NoiseKeyPair.generate()
                val hostKey = NoiseKeyPair.generate()
                val host = KnownHost(
                    name = "CommunityOnlyBox",
                    publicKey = hostKey.publicKey,
                    addresses = emptyList(),
                    relay = HostRelay(
                        id = Relay.hostId(hostKey.publicKey),
                        urls = listOf(communityUs, main),
                        groups = listOf(RelayGroup.COMMUNITY),
                        policy = RelayPolicy(mode = RelayRoutingMode.PRIORITY, order = listOf("community")),
                    ),
                )
                val channel = RemoteChannel(
                    host = host,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> service.token(refused) },
                        allowed = { true },
                        isSignedIn = { true },
                        regions = service,
                        open = { url, _ ->
                            dialedRelays.add(url)
                            FakeRelaySocket(RefusalBehavior.Close(4404, "offline"))
                        },
                    ),
                )
                try {
                    var caught: HostRpcException? = null
                    try {
                        ClientDataLane.dial(
                            via = channel,
                            policy = DataLaneRelayPolicy.NO_COMMUNITY,
                            timeoutMs = 1_500L,
                        )
                    } catch (e: HostRpcException) {
                        caught = e
                    }
                    assertNotNull(caught, "RD dial over community/main-only host must fail closed")
                    assertEquals("restricted", caught!!.code)
                    assertTrue(caught.officialRelayRestricted)
                    assertTrue(dialedRelays.isEmpty(), "Blocked community/main relays MUST NEVER be dialed for RD: $dialedRelays")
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

    // ------------------------------------------------------------------------
    // 7. RemoteChannel Priority anti-flap auto-failback after cooldown
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel anti-flap auto-failback holds on lower tier during cooldown and promotes after cooldown`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-failback-test").toFile()
        val hostScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        val transports = CopyOnWriteArrayList<MemoryTransport>()
        try {
            val main = "https://main.relay.test"
            val officialSg = "https://sg-pro.relay.test"
            val ownA = OwnRelayEndpoint(url = "https://own-primary.example.com:7443", id = "own_a", name = "Primary NAS")
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[{"id":"sg-pro","name":"Singapore Pro","url":"$officialSg","group":"official","state":"active"}]""",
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
                pinger = { ep -> if (ep.origin == officialSg) 20 else 30 },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.registerOwnRelays(listOf(ownA))
                service.measureAll()
                withTimeout(10_000L) {
                    while (service.snapshot().regions.isEmpty() || service.token() == null) {
                        delay(20)
                    }
                }

                val deviceKey = NoiseKeyPair.generate()
                val hostKey = NoiseKeyPair.generate()
                val ownOnline = AtomicBoolean(false)

                val hostRelay = HostRelay(
                    id = Relay.hostId(hostKey.publicKey),
                    urls = listOf(officialSg),
                    own = ownA,
                    owns = listOf(ownA),
                    groups = listOf(RelayGroup.OFFICIAL),
                    policy = RelayPolicy(mode = RelayRoutingMode.PRIORITY, order = listOf("own:${ownA.url}", "official")),
                )
                val host = KnownHost(
                    name = "FailbackBox",
                    publicKey = hostKey.publicKey,
                    addresses = emptyList(),
                    relay = hostRelay,
                )
                service.seedHostRegions(host.id, listOf(officialSg))

                val channel = RemoteChannel(
                    host = host,
                    client = ClientInfo(version = "0.2.0", platform = "android"),
                    deviceKey = { deviceKey },
                    relay = RemoteChannel.RelayAccess(
                        main = main,
                        token = { refused -> service.token(refused) },
                        allowed = { true },
                        isSignedIn = { true },
                        regions = service,
                        staggerMs = 30L,
                        open = { url, _ ->
                            val isOwn = url.startsWith("wss://own-primary.example.com")
                            if (isOwn && !ownOnline.get()) {
                                FakeRelaySocket(RefusalBehavior.Close(4404, "offline"))
                            } else {
                                val (clientEnd, hostEnd) = MemoryTransport.pair()
                                transports.add(clientEnd)
                                transports.add(hostEnd)
                                hostScope.launch {
                                    serveNoiseHost(hostKey, hostEnd, hostRelay)
                                }
                                BridgedRelaySocket(clientEnd)
                            }
                        },
                    ),
                    timing = RemoteChannel.Timing(
                        backoffMs = 50L,
                        maxBackoffMs = 200L,
                        compareAfterMs = 120L,
                        priorityTierStaggerMs = 120L,
                        failbackCooldownMs = 550L,
                    ),
                )
                try {
                    channel.start()
                    // 1. Primary own_a is down -> connects on fallback tier 1 (officialSg).
                    withTimeout(8_000L) {
                        while (channel.connectionState.value != ConnectionState.Online) delay(20)
                    }
                    assertEquals(officialSg, (channel.reachState.value as? HostReach.Relay)?.origin)

                    // 2. Primary own_a recovers immediately; during cooldown (even after compareAfterMs=120ms), must NOT flap early!
                    ownOnline.set(true)
                    delay(260)
                    assertEquals(officialSg, (channel.reachState.value as? HostReach.Relay)?.origin, "Must not flap before failback cooldown")

                    // 3. Once failbackCooldownMs (550ms) elapses, scheduled failback timer promotes seamlessly to tier 0 (own_a)!
                    withTimeout(8_000L) {
                        while ((channel.reachState.value as? HostReach.Relay)?.origin != ownA.url) delay(25)
                    }
                    assertEquals(ownA.url, (channel.reachState.value as? HostReach.Relay)?.origin)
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

    // ------------------------------------------------------------------------
    // 8. Discovery.ownRelayHostsMany key isolation & deduplication
    // ------------------------------------------------------------------------

    @Test
    fun `Discovery ownRelayHostsMany isolates access keys per relay and deduplicates hosts by relayId`() = runBlocking {
        val sentKeyByUrl = Collections.synchronizedMap(LinkedHashMap<String, String>())
        val sharedPubKey = ByteArray(32) { 0x77 }
        val uniquePubKey = ByteArray(32) { 0x88.toByte() }
        val sharedHostRelayId = Relay.hostId(sharedPubKey)
        val uniqueHostRelayId = Relay.hostId(uniquePubKey)
        val sharedKeyB64 = Base64Url.encode(sharedPubKey)
        val uniqueKeyB64 = Base64Url.encode(uniquePubKey)

        val linkA = OwnRelay.Link(url = "https://nas.example.com", key = "krk_secret_key_for_nas_1")
        val linkB = OwnRelay.Link(url = "https://vps.example.com", key = "krk_secret_key_for_vps_2")

        val result = Discovery.ownRelayHostsMany(
            links = listOf(linkA, linkB),
            fetch = { endpoint, url, accessKey ->
                sentKeyByUrl[url] = accessKey
                val body = if (endpoint.origin == "https://nas.example.com") {
                    """{"hosts":[{"id":"$sharedHostRelayId","key":"$sharedKeyB64","name":"Workstation","platform":"darwin"}]}"""
                } else {
                    """{"hosts":[{"id":"$sharedHostRelayId","key":"$sharedKeyB64","name":"Workstation","platform":"darwin"},{"id":"$uniqueHostRelayId","key":"$uniqueKeyB64","name":"LinuxBox","platform":"linux"}]}"""
                }
                200 to body.toByteArray()
            },
        )

        assertEquals("krk_secret_key_for_nas_1", sentKeyByUrl["https://nas.example.com${Discovery.HOSTS_PATH}"])
        assertEquals("krk_secret_key_for_vps_2", sentKeyByUrl["https://vps.example.com${Discovery.HOSTS_PATH}"])

        assertTrue(result is OwnRelayHosts.Listed)
        val hosts = (result as OwnRelayHosts.Listed).hosts
        assertEquals(2, hosts.size)
        assertEquals(setOf(sharedHostRelayId, uniqueHostRelayId), hosts.map { it.relayId }.toSet())
    }

    // ------------------------------------------------------------------------
    // 9. RelayUiModel pure chain/preview/warning logic & RouteKind enums
    // ------------------------------------------------------------------------

    @Test
    fun `RelayUiModel builds chain order, normal vs RD preview, and disable warnings accurately`() {
        val own1 = HostSettings.OwnRelayConfig(id = "own_1", name = "Home NAS", url = "https://nas.example.com", enabled = true)
        val own2 = HostSettings.OwnRelayConfig(id = "own_2", name = "Backup VPS", url = "https://vps.example.com", enabled = false)
        val remote = HostSettings.Remote(
            relayMode = RelayRoutingMode.PRIORITY,
            officialRelay = true,
            communityRelay = true,
            ownRelays = listOf(own1, own2),
            relayOrder = listOf("own:own_1", "community", "official", "own:own_2"),
        )
        val entries = RelayUiModel.buildRelayChainEntries(
            remote = remote,
            status = null,
            hasOfficialEntitlement = true,
        )
        assertEquals(listOf("own:own_1", "community", "official", "own:own_2"), entries.map { it.slot })
        assertEquals(1, entries[0].priorityRank)
        assertEquals(2, entries[1].priorityRank)
        assertEquals(3, entries[2].priorityRank)
        assertNull(entries[3].priorityRank)

        val preview = RelayUiModel.buildRoutePreview(entries, RelayRoutingMode.PRIORITY)
        assertEquals(listOf("own:own_1", "community", "official"), preview.normalSlots.map { it.slot })
        assertEquals(listOf("own:own_1", "official"), preview.remoteDesktopRelaySlots.map { it.slot })
        assertTrue(preview.remoteDesktopRelaySlots.none { it.kind == RelayUiModel.ChainSlotKind.COMMUNITY })

        val moved = RelayUiModel.moveRelaySlotByDelta(listOf("own:own_1", "community", "official", "own:own_2"), "official", -1)
        assertEquals(listOf("own:own_1", "official", "community", "own:own_2"), moved)

        assertEquals(
            RemoteDesktopRouteKind.OFFICIAL_RELAY,
            RemoteDesktopRouteKind.fromDataLaneRoute(DataLaneRouteKind.OFFICIAL_RELAY),
        )
        assertEquals(
            RemoteDesktopRouteKind.OFFICIAL_RELAY,
            RemoteDesktopRouteKind.fromRaw("official-relay"),
        )
        assertTrue(DataLaneRouteKind.COMMUNITY_RELAY.isBlockedForRemoteDesktop)
        assertFalse(DataLaneRouteKind.OFFICIAL_RELAY.isBlockedForRemoteDesktop)
        assertFalse(DataLaneRouteKind.OWN_RELAY.isBlockedForRemoteDesktop)
    }

    // ------------------------------------------------------------------------
    // Test helpers
    // ------------------------------------------------------------------------

    private sealed class RefusalBehavior {
        data object Join : RefusalBehavior()
        data class Close(val code: Int, val reason: String) : RefusalBehavior()
        data object Hang : RefusalBehavior()
    }

    private class FakeRelaySocket(
        private val behavior: RefusalBehavior,
        private val onSentText: ((String) -> Unit)? = null,
    ) : RelaySocket {
        @Volatile
        private var closed = false
        private var joinedSent = false

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            if (message is RelaySocketMessage.Text) {
                onSentText?.invoke(message.text)
            }
        }

        override suspend fun receive(): RelaySocketMessage {
            return when (behavior) {
                is RefusalBehavior.Join -> {
                    if (!joinedSent) {
                        joinedSent = true
                        RelaySocketMessage.Text("""{"type":"joined"}""")
                    } else {
                        while (!closed) delay(50)
                        throw RelaySocketClosedException(1000, "closed")
                    }
                }
                is RefusalBehavior.Close -> throw RelaySocketClosedException(behavior.code, behavior.reason)
                is RefusalBehavior.Hang -> {
                    while (!closed) delay(50)
                    throw RelaySocketClosedException(1000, "closed")
                }
            }
        }

        override suspend fun drained(below: Int) = Unit

        override fun close() {
            closed = true
        }
    }

    private class BridgedRelaySocket(
        private val mem: MemoryTransport,
    ) : RelaySocket {
        private var joinedDelivered = false

        override suspend fun open() = Unit

        override fun send(message: RelaySocketMessage) {
            when (message) {
                is RelaySocketMessage.Text -> Unit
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
            mem.close()
        }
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
            val standbyMode = hello.str("standby")
            if (standbyMode == "join") {
                sendJson(jsonObj("type" to "standby"))
            } else {
                val map = LinkedHashMap<String, JsonElement>()
                map["type"] = JsonPrimitive("welcome")
                map["protocol"] = JsonPrimitive(4)
                map["host"] = jsonObj("name" to "FailbackBox", "platform" to "darwin", "version" to "0.3.0")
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
                map["device"] = jsonObj("id" to "dev-1", "name" to "Pixel")
                map["resume"] = JsonPrimitive("resume_tok_fb")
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
                        val map = LinkedHashMap<String, JsonElement>()
                        map["type"] = JsonPrimitive("welcome")
                        map["protocol"] = JsonPrimitive(4)
                        map["host"] = jsonObj("name" to "FailbackBox", "platform" to "darwin", "version" to "0.3.0")
                        map["features"] = JsonArray(listOf(JsonPrimitive("bytes"), JsonPrimitive("standby")))
                        map["terminal"] = JsonPrimitive(false)
                        map["addresses"] = JsonArray(emptyList())
                        map["device"] = jsonObj("id" to "dev-1", "name" to "Pixel")
                        map["resume"] = JsonPrimitive("resume_tok_fb")
                        map["resumed"] = jsonObj("request" to 0)
                        sendJson(JsonObject(map))
                    }
                }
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
