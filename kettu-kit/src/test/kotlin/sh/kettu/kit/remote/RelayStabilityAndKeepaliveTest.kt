package sh.kettu.kit.remote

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
import kotlinx.serialization.json.JsonNull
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
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.int
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.str
import java.io.File
import java.nio.file.Files
import java.util.concurrent.CopyOnWriteArrayList
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.abs

/**
 * Unit and integration tests covering relay stability alignment:
 * - Signed region list optional `penaltyMs` parsing and rejection of invalid values
 * - `PathTimes` 150 ms sweet spot, jitter penalty, fixed-step failure penalty, 90 s / 15 m cooldowns,
 *   and composite-score `shouldMove` hysteresis (`MIN_MOVE_GAIN = 25.0`)
 * - `RelayRegions.rank` and `RelayRegions.fastest` composite scoring and repeated-failure filtering
 * - `RelayRegionService` 3-tier cooldown/drain ordering, manual preference override when degraded,
 *   `preferMessage()` filtering, and change notifications
 * - `RemoteChannel` drop-loop avoidance, `relay.prefer` push, `penaltyMs` smooth switching, and
 *   two-tier relay request keepalive (3 s ping -> +2 s early compare -> +6 s hard disconnect)
 */
class RelayStabilityAndKeepaliveTest {

    private val testSeed = ByteArray(32) { (0x30 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("k1" to Base64Url.encode(testPublicKey))
    private val testClient = ClientInfo(kind = "android", version = "0.0.27", platform = "android 16")

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1763200000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "k1", payload = payload, signature = sig)
    }

    private fun assertNear(expected: Double, actual: Double?, eps: Double = 1e-6) {
        assertNotNull(actual, "Expected $expected, got null")
        assertTrue(abs(expected - actual!!) < eps, "Expected $expected (+/- $eps), got $actual")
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

    // ------------------------------------------------------------------------
    // 1. Optional penaltyMs parsing
    // ------------------------------------------------------------------------

    @Test
    fun `parses optional penaltyMs from signed region list and rejects invalid entries`() {
        val raw = """
            {
              "v": 1,
              "serial": 10,
              "issuedAt": 1000,
              "regions": [
                { "id": "default-zero", "name": "Default", "url": "https://a.relay.kettu.sh", "state": "active" },
                { "id": "zero", "name": "Zero", "url": "https://b.relay.kettu.sh", "state": "active", "penaltyMs": 0 },
                { "id": "loaded", "name": "Loaded", "url": "https://c.relay.kettu.sh", "state": "active", "penaltyMs": 250 },
                { "id": "max", "name": "Max", "url": "https://d.relay.kettu.sh", "state": "active", "penaltyMs": 60000 },
                { "id": "neg", "name": "Neg", "url": "https://e.relay.kettu.sh", "state": "active", "penaltyMs": -1 },
                { "id": "too-big", "name": "TooBig", "url": "https://f.relay.kettu.sh", "state": "active", "penaltyMs": 60001 },
                { "id": "float", "name": "Float", "url": "https://g.relay.kettu.sh", "state": "active", "penaltyMs": 12.5 },
                { "id": "str", "name": "Str", "url": "https://h.relay.kettu.sh", "state": "active", "penaltyMs": "100" },
                { "id": "null-pen", "name": "Null", "url": "https://i.relay.kettu.sh", "state": "active", "penaltyMs": null },
                { "id": "bool-pen", "name": "Bool", "url": "https://j.relay.kettu.sh", "state": "active", "penaltyMs": true }
              ]
            }
        """.trimIndent()
        val parsed = RelayRegions.parseList(Json.parseToJsonElement(raw), Relay.MAIN)
        assertNotNull(parsed)
        assertEquals(listOf("default-zero", "zero", "loaded", "max"), parsed!!.regions.map { it.id })
        assertEquals(0, parsed.regionById("default-zero")?.penaltyMs)
        assertEquals(0, parsed.regionById("zero")?.penaltyMs)
        assertEquals(250, parsed.regionById("loaded")?.penaltyMs)
        assertEquals(250, parsed.regionById("loaded")?.endpoint?.penaltyMs)
        assertEquals(60_000, parsed.regionById("max")?.penaltyMs)
        val leg = HostLegRegion(region = parsed.regionById("loaded")!!, hostRtt = 20)
        assertEquals(250, leg.penaltyMs)
    }

    // ------------------------------------------------------------------------
    // 2. PathTimes sweet spot, jitter, failure penalties, cooldowns, shouldMove
    // ------------------------------------------------------------------------

    @Test
    fun `PathTimes compresses RTT in 150ms sweet spot, adds jitter and fixed-step failure penalties, and enforces cooldowns`() {
        assertEquals(150.0, PathTimes.SWEET_SPOT_RTT_MS)
        assertEquals(0.35, PathTimes.SWEET_SPOT_SLOPE)
        assertNear(0.0, PathTimes.effectiveRtt(0.0))
        assertNear(12.25, PathTimes.effectiveRtt(35.0))
        assertNear(35.0, PathTimes.effectiveRtt(100.0))
        assertNear(52.5, PathTimes.effectiveRtt(150.0))
        assertNear(53.5, PathTimes.effectiveRtt(151.0))
        assertNear(152.5, PathTimes.effectiveRtt(250.0))

        assertEquals(80.0, PathTimes.JITTER_THRESHOLD_MS)
        assertEquals(0.5, PathTimes.JITTER_WEIGHT)
        assertEquals(300.0, PathTimes.MAX_JITTER_PENALTY_MS)
        assertNear(0.0, PathTimes.jitterPenalty(emptyList()))
        assertNear(0.0, PathTimes.jitterPenalty(listOf(40.0)))
        assertNear(0.0, PathTimes.jitterPenalty(listOf(20.0, 30.0, 30.0, 40.0, 110.0)))
        assertNear(40.0, PathTimes.jitterPenalty(listOf(20.0, 30.0, 30.0, 40.0, 190.0)))
        assertNear(300.0, PathTimes.jitterPenalty(listOf(20.0, 20.0, 20.0, 20.0, 900.0)))

        assertEquals(120.0, PathTimes.FAILURE_BASE_PENALTY_MS)
        assertNear(0.0, PathTimes.failurePenalty(0))
        assertNear(120.0, PathTimes.failurePenalty(1))
        assertNear(240.0, PathTimes.failurePenalty(2))
        assertNear(480.0, PathTimes.failurePenalty(3))
        assertNear(480.0, PathTimes.failurePenalty(4))

        var clock = 10_000L
        val times = PathTimes(nowMs = { clock })
        val hotKey = "relay https://hk-1.relay.kettu.sh"

        // Failure penalties escalate 120 -> 240 -> 480 and expire after 10 min.
        times.sample(hotKey, 10.0)
        val base = PathTimes.effectiveRtt(10.0)
        val hotRef = PathRef(hotKey, relay = true)
        times.failed(hotKey, atMs = clock)
        assertNear(base + 120.0, times.score(hotRef, atMs = clock))
        times.failed(hotKey, atMs = clock)
        assertNear(base + 240.0, times.score(hotRef, atMs = clock))
        repeat(3) { times.failed(hotKey, atMs = clock) }
        assertNear(base + 480.0, times.score(hotRef, atMs = clock))
        assertNear(base, times.score(hotRef, atMs = clock + 601_000L))

        // Cooldown lifecycle: 90s single drop, 15m repeated failure (>= 2 within 10m).
        val regionKey = "relay https://sh-1.relay.kettu.sh"
        val t0 = 100_000L
        assertEquals(0, times.recentFailureCount(regionKey, t0))
        assertFalse(times.isCoolingDown(regionKey, t0))
        assertFalse(times.isRepeatedFailureCoolingDown(regionKey, t0))

        times.failed(regionKey, t0)
        assertEquals(1, times.recentFailureCount(regionKey, t0))
        assertTrue(times.isCoolingDown(regionKey, t0))
        assertFalse(times.isRepeatedFailureCoolingDown(regionKey, t0))
        assertTrue(times.isCoolingDown(regionKey, t0 + 89_000L))
        assertFalse(times.isCoolingDown(regionKey, t0 + 90_000L))
        assertEquals(1, times.recentFailureCount(regionKey, t0 + 90_000L))

        val t2 = t0 + 8 * 60_000L
        times.failed(regionKey, t2)
        assertEquals(2, times.recentFailureCount(regionKey, t2))
        assertTrue(times.isCoolingDown(regionKey, t2))
        assertTrue(times.isRepeatedFailureCoolingDown(regionKey, t2))

        // 12 minutes after the 2nd failure: 10m window expired (count == 0), yet 15m cooldown stays active.
        val t12 = t2 + 12 * 60_000L
        assertEquals(0, times.recentFailureCount(regionKey, t12))
        assertTrue(times.isRepeatedFailureCoolingDown(regionKey, t12))
        assertTrue(times.isCoolingDown(regionKey, t12))

        // Exactly 15 minutes after the 2nd failure: repeated-failure cooldown expires.
        val t15 = t2 + 15 * 60_000L
        assertFalse(times.isRepeatedFailureCoolingDown(regionKey, t15))
        assertFalse(times.isCoolingDown(regionKey, t15))

        // Two failures spaced > 10m apart only trigger the 90s single-drop cooldown.
        val otherKey = "relay https://bj-1.relay.kettu.sh"
        times.failed(otherKey, t0)
        val afterWindow = t0 + 601_000L
        times.failed(otherKey, afterWindow)
        assertEquals(1, times.recentFailureCount(otherKey, afterWindow))
        assertFalse(times.isRepeatedFailureCoolingDown(otherKey, afterWindow))
        assertTrue(times.isCoolingDown(otherKey, afterWindow))
        assertFalse(times.isCoolingDown(otherKey, afterWindow + 90_000L))
    }

    @Test
    fun `PathTimes composite scoring and shouldMove enforce ratio and 25ms MIN_MOVE_GAIN hysteresis`() {
        assertEquals(25.0, PathTimes.MIN_MOVE_GAIN)
        val now = 50_000L
        val times = PathTimes(nowMs = { now })

        repeat(5) { times.sample("relay hot", 35.0) }
        repeat(5) { times.sample("relay overseas", 140.0) }
        for (ms in listOf(30.0, 30.0, 30.0, 30.0, 210.0)) {
            times.sample("relay jittery", ms)
        }
        times.sample("direct 192.168.1.8 47821", 100.0)

        val hot = PathRef("relay hot", relay = true)
        val hotLoaded = PathRef("relay hot", relay = true, penaltyMs = 150)
        val overseas = PathRef("relay overseas", relay = true)
        val jittery = PathRef("relay jittery", relay = true)
        val direct = PathRef("direct 192.168.1.8 47821", relay = false, penaltyMs = 400)

        assertNear(12.25, times.score(hot, now))
        assertNear(162.25, times.score(hotLoaded, now))
        assertNear(49.0, times.score(overseas, now))
        // median=30, max=210 -> jitter=180 -> penalty=(180-80)*0.5=50; effectiveRtt(30)=10.5 -> 60.5
        assertNear(60.5, times.score(jittery, now))
        // Direct ignores relay penaltyMs and divides by NO_RELAY_MARGIN.
        assertNear(PathTimes.effectiveRtt(100.0) / 1.2, times.score(direct, now))

        // Single failure pushes 35ms hot relay (+120 -> 132.25) behind healthy 140ms overseas (49.0).
        times.failed(hot.key, now)
        assertEquals(listOf(overseas, hot), times.rank(listOf(hot, overseas), now))
        assertTrue(times.shouldMove(from = hot, to = overseas, failing = false, atMs = now))

        // After failure window expires, penaltyMs=150 still moves off hot onto healthy overseas.
        val later = now + 601_000L
        assertTrue(times.shouldMove(from = hotLoaded, to = overseas, failing = false, atMs = later))

        // Hysteresis check: 100ms relay (35.0) vs 40ms region (14.0): ratio 0.4 <= 0.7, but gain 21 < 25 -> hold.
        val r100 = PathRef("relay r100", relay = true)
        val r40 = PathRef("relay r40", relay = true)
        val d10 = PathRef("direct d10", relay = false)
        times.sample(r100.key, 100.0)
        times.sample(r40.key, 40.0)
        times.sample(d10.key, 10.0)
        assertFalse(times.shouldMove(from = r100, to = r40, failing = false, atMs = later))
        assertTrue(times.shouldMove(from = r100, to = r40, failing = true, atMs = later))
        // 10ms direct (2.92): ratio <= 0.7 AND gain 32.08 >= 25 -> move.
        assertTrue(times.shouldMove(from = r100, to = d10, failing = false, atMs = later))
        assertFalse(times.shouldMove(from = r100, to = r100, failing = true, atMs = later))
        val unknown = PathRef("direct unknown", relay = false)
        assertFalse(times.shouldMove(from = r100, to = unknown, failing = false, atMs = later))
        assertTrue(times.shouldMove(from = unknown, to = r100, failing = false, atMs = later))
    }

    // ------------------------------------------------------------------------
    // 3. RelayRegions.rank and RelayRegions.fastest
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegions rank and fastest apply penaltyMs, failurePenalty, and repeated-failure exclusion`() {
        val sh = ListedRegion(id = "sh-1", name = "Shanghai", origin = "https://sh.relay.kettu.sh", penaltyMs = 150)
        val hk = ListedRegion(id = "hk-1", name = "Hong Kong", origin = "https://hk.relay.kettu.sh", penaltyMs = 0)
        val main = ListedRegion(id = "main", name = "Global", origin = "https://relay.kettu.sh", penaltyMs = 0)
        val list = RegionList(serial = 1, regions = listOf(sh, hk, main))

        // sh-1: 20ms -> 7.0 + 150 = 157.0; hk-1: 40ms -> 14.0; main: 140ms -> 49.0
        val device = mapOf("sh-1" to 20, "hk-1" to 40, "main" to 140)
        assertEquals(listOf("hk-1", "main"), RelayRegions.fastest(list) { device[it.id] })

        // Excluding hk-1 in repeated-failure cooldown selects [main, sh-1].
        assertEquals(
            listOf("main", "sh-1"),
            RelayRegions.fastest(list, deviceRtt = { device[it.id] }, isCoolingDown = { it.id == "hk-1" }),
        )

        // When ALL active regions are cooling down, fall back to all measured active regions by score.
        assertEquals(
            listOf("hk-1", "main"),
            RelayRegions.fastest(list, deviceRtt = { device[it.id] }, isCoolingDown = { true }),
        )

        // rank() incorporates effectiveRtt + penaltyMs + failurePenalty.
        val legs = listOf(
            HostLegRegion(region = sh, hostRtt = 10), // total 30 -> 10.5 + 150 = 160.5
            HostLegRegion(region = hk, hostRtt = 10), // total 50 -> 17.5 (+240 with 2 fails = 257.5)
            HostLegRegion(region = main, hostRtt = 20), // total 160 -> 52.5 + 10 = 62.5
        )
        assertEquals(listOf("hk-1", "main", "sh-1"), RelayRegions.rank(legs) { device[it.id] }.map { it.id })
        assertEquals(
            listOf("main", "sh-1", "hk-1"),
            RelayRegions.rank(
                regions = legs,
                deviceRtt = { device[it.id] },
                failures = { if (it.id == "hk-1") 2 else 0 },
            ).map { it.id },
        )
    }

    // ------------------------------------------------------------------------
    // 4. RelayRegionService cooldown ordering & preferMessage exclusion
    // ------------------------------------------------------------------------

    @Test
    fun `RelayRegionService orders endpoints by cooldown tiers and excludes repeated failures from preferMessage`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-region-cooldown").toFile()
        try {
            val main = Relay.MAIN
            val hkOrigin = "https://hk-1.relay.kettu.sh"
            val shOrigin = "https://sh-1.relay.kettu.sh"
            val sgOrigin = "https://sg-1.relay.kettu.sh"
            val signed = signRegionList(
                serial = 1,
                regionsJson = """[
                    {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active","penaltyMs":0},
                    {"id":"sh-1","name":"Shanghai","url":"$shOrigin","state":"active","penaltyMs":0},
                    {"id":"sg-1","name":"Singapore","url":"$sgOrigin","state":"active","penaltyMs":0},
                    {"id":"main","name":"Global","url":"$main","state":"active","penaltyMs":0}
                ]""",
            )
            val clock = AtomicLong(1_763_200_000_000L)
            val service = RelayRegionService(
                main = main,
                keys = testKeys,
                file = File(dir, "regions.json"),
                accessToken = { "oauth" },
                exchangeRelayToken = { RelayToken("kr1.tok", clock.get() + 3_600_000L) },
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
                        shOrigin -> 10
                        hkOrigin -> 30
                        sgOrigin -> 90
                        main -> 120
                        else -> 200
                    }
                },
                nowMs = { clock.get() },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.snapshot().roundTrips.size < 4) delay(10L)
                }
                assertNotNull(service.token())
                assertEquals(0, service.regionPenalty(hkOrigin))
                assertEquals(0, service.regionPenalty("https://own.example.com:7443"))
                assertTrue(service.regionPenalties().isEmpty())

                val hostId = "host-cooldown"
                val hostRelay = HostRelay(id = Relay.hostId(ByteArray(32) { 0x11 }), urls = listOf(main))
                val hostRegionsMsg = JsonObject(
                    mapOf(
                        "type" to JsonPrimitive("relay.regions"),
                        "list" to signed.toJson(),
                        "regions" to JsonArray(
                            listOf(
                                jsonObj("id" to "hk-1", "rtt" to 40), // total 70 -> effectiveRtt 24.5
                                jsonObj("id" to "main", "rtt" to 80), // total 200 -> effectiveRtt 102.5
                                JsonObject(mapOf("id" to JsonPrimitive("sh-1"), "rtt" to JsonNull)), // device 10 only
                            ),
                        ),
                    ),
                )
                service.hostRegions(hostId, hostRegionsMsg)
                assertEquals(listOf("hk-1", "main", "sh-1"), service.ranked(hostId)?.map { it.id })

                val changeCount = AtomicInteger(0)
                val watcher = launch(Dispatchers.Default) {
                    service.changes().collect { changeCount.incrementAndGet() }
                }
                delay(20L)

                // Manual selection puts hk-1 first when healthy, but a single drop puts hk-1 into
                // 90s cooldown behind healthy main and sh-1 and clears preferredOrigin().
                service.setPreference(RelayPreference.Official("hk-1"))
                assertEquals(hkOrigin, service.rankedEndpoints(hostId, hostRelay, includeOfficial = true).first().origin)
                assertEquals(hkOrigin, service.preferredOrigin(hostId, hostRelay, includeOfficial = true))

                service.failed(hkOrigin)
                assertTrue(service.isCoolingDown(hkOrigin))
                assertFalse(service.isRepeatedFailureCoolingDown(hkOrigin))
                assertEquals(listOf("main", "sh-1", "hk-1"), service.ranked(hostId)?.map { it.id })
                assertEquals(
                    listOf(main, shOrigin, hkOrigin),
                    service.rankedEndpoints(hostId, hostRelay, includeOfficial = true).map { it.origin },
                )
                assertNull(service.preferredOrigin(hostId, hostRelay, includeOfficial = true))

                // Drained region ranks below cooling-down region.
                service.drained(main)
                assertTrue(service.isDrained(main))
                assertEquals(listOf("sh-1", "hk-1", "main"), service.ranked(hostId)?.map { it.id })

                // Advance 3 minutes: 2m drain and 90s drop cooldown expire, while hk-1 still carries
                // its +120 failure penalty (24.5 + 120 = 144.5 > main's 102.5).
                service.setPreference(RelayPreference.Automatic)
                clock.addAndGet(3 * 60_000L)
                assertFalse(service.isCoolingDown(hkOrigin))
                assertFalse(service.isDrained(main))
                assertEquals(listOf("main", "hk-1", "sh-1"), service.ranked(hostId)?.map { it.id })

                // Initial preferMessage picks [sh-1, hk-1] (never includes "main").
                suspend fun preferIds(): List<String>? =
                    service.preferMessage()?.arr("regions")?.map { (it as JsonPrimitive).content }
                assertEquals(listOf("sh-1", "hk-1"), preferIds())

                // Single failure on sh-1 does not exclude it from preferMessage yet.
                val beforeChanges = changeCount.get()
                service.failed(shOrigin)
                assertEquals(listOf("sh-1", "hk-1"), preferIds())

                // Second failure within 10m enters 15m repeated-failure cooldown, notifies listeners,
                // and excludes sh-1 from preferMessage.
                clock.addAndGet(60_000L)
                service.failed(shOrigin)
                assertTrue(service.isRepeatedFailureCoolingDown(shOrigin))
                assertEquals(listOf("hk-1", "sg-1"), preferIds())
                withTimeout(2_000L) {
                    while (changeCount.get() <= beforeChanges) delay(10L)
                }

                // 12 minutes after second sh-1 failure: 10m failure window expired, 15m cooldown still active.
                clock.addAndGet(12 * 60_000L)
                assertEquals(0, service.recentFailureCount(shOrigin))
                assertTrue(service.isRepeatedFailureCoolingDown(shOrigin))
                assertEquals(listOf("hk-1", "sg-1"), preferIds())

                // After 15 minutes total: sh-1 returns to preferMessage.
                clock.addAndGet(3 * 60_000L)
                assertFalse(service.isRepeatedFailureCoolingDown(shOrigin))
                assertEquals(listOf("sh-1", "hk-1"), preferIds())

                watcher.cancel()
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }

    // ------------------------------------------------------------------------
    // 5. RemoteChannel drop-loop avoidance, penaltyMs switching, prefer push
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel avoids just-dropped low-RTT relay, pushes updated prefer, and moves off penalized relay`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val dir = Files.createTempDirectory("kettu-ch-stability").toFile()
            try {
                val main = "https://relay.kettu.test"
                val hkOrigin = "https://hk-1.relay.kettu.test"
                val shOrigin = "https://sh-1.relay.kettu.test"
                val sgOrigin = "https://sg-1.relay.kettu.test"

                fun makeSigned(serial: Int, hkPenalty: Int): SignedRegionList = signRegionList(
                    serial = serial,
                    regionsJson = """[
                        {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active","penaltyMs":$hkPenalty},
                        {"id":"sh-1","name":"Shanghai","url":"$shOrigin","state":"active","penaltyMs":0},
                        {"id":"sg-1","name":"Singapore","url":"$sgOrigin","state":"active","penaltyMs":0},
                        {"id":"main","name":"Global","url":"$main","state":"active","penaltyMs":0}
                    ]""",
                )

                val list10 = makeSigned(serial = 10, hkPenalty = 0)
                val list11 = makeSigned(serial = 11, hkPenalty = 200)
                val servedList = AtomicReference(list10)
                val clock = AtomicLong(1_763_200_000_000L)

                val service = RelayRegionService(
                    main = main,
                    keys = testKeys,
                    file = File(dir, "regions.json"),
                    accessToken = { "oauth" },
                    exchangeRelayToken = { RelayToken("kr1.1", clock.get() + 7_200_000L) },
                    fetcher = AccountHttpFetcher { req ->
                        when {
                            req.url.endsWith(Relay.INFO_PATH) ->
                                AccountHttpResponse(200, """{"relay":"kettu","features":["relay-tokens","regions"]}""".toByteArray())
                            req.url.endsWith(Relay.REGIONS_PATH) ->
                                AccountHttpResponse(
                                    200,
                                    Json.encodeToString(JsonObject.serializer(), servedList.get().toJson()).toByteArray(),
                                )
                            else -> AccountHttpResponse(404, ByteArray(0))
                        }
                    },
                    pinger = { ep ->
                        when (ep.origin) {
                            hkOrigin -> 10
                            shOrigin -> 90
                            sgOrigin -> 110
                            main -> 120
                            else -> 200
                        }
                    },
                    timing = RelayRegionService.Timing(retryGapMs = 0L),
                    nowMs = { clock.get() },
                )

                val hostKey = NoiseKeyPair.generate()
                val deviceKey = NoiseKeyPair.generate()
                val relayId = Relay.hostId(hostKey.publicKey)
                val hostRelay = HostRelay(id = relayId, urls = listOf(main, hkOrigin))
                val known = KnownHost(name = "Studio", publicKey = hostKey.publicKey, relay = hostRelay)

                try {
                    service.setForeground(true)
                    service.setActive(true)
                    service.measureAll()
                    withTimeout(5_000L) {
                        while (service.snapshot().roundTrips.size < 4) delay(10L)
                    }
                    assertNotNull(service.token())

                    // Seed host legs: hk-1 (10+10=20ms) and main (120+20=140ms).
                    service.hostRegions(
                        known.id,
                        JsonObject(
                            mapOf(
                                "type" to JsonPrimitive("relay.regions"),
                                "list" to list10.toJson(),
                                "regions" to JsonArray(
                                    listOf(
                                        jsonObj("id" to "hk-1", "rtt" to 10),
                                        jsonObj("id" to "main", "rtt" to 20),
                                    ),
                                ),
                            ),
                        ),
                    )

                    val dialedUrls = CopyOnWriteArrayList<String>()
                    val receivedPrefers = CopyOnWriteArrayList<List<String>>()
                    val activeHostEnd = AtomicReference<MemoryTransport?>(null)

                    fun launchHostSession(hostEnd: MemoryTransport) {
                        activeHostEnd.set(hostEnd)
                        hostScope.launch {
                            try {
                                val hs = NoiseHandshake(
                                    pattern = NoisePattern.IK,
                                    role = NoiseHandshake.Role.Responder { true },
                                    staticKey = hostKey,
                                )
                                hs.readMessage(hostEnd.receive())
                                delay(30L)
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
                                val welcomeMap = LinkedHashMap<String, JsonElement>()
                                welcomeMap["type"] = JsonPrimitive("welcome")
                                welcomeMap["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
                                welcomeMap["host"] = jsonObj("name" to "Studio", "platform" to "darwin", "version" to "0.3.0")
                                welcomeMap["features"] = JsonArray(
                                    listOf(
                                        JsonPrimitive("bytes"),
                                        JsonPrimitive(STANDBY_FEATURE),
                                        JsonPrimitive(RelayRegions.CHANNEL_FEATURE),
                                    ),
                                )
                                welcomeMap["terminal"] = JsonPrimitive(false)
                                welcomeMap["addresses"] = JsonArray(emptyList())
                                welcomeMap["relay"] = jsonObj(
                                    "id" to hostRelay.id,
                                    "urls" to JsonArray(hostRelay.urls.map { JsonPrimitive(it) }),
                                )
                                welcomeMap["resume"] = JsonPrimitive("resume_tok_stability")
                                if (hello["resume"] != null) {
                                    welcomeMap["resumed"] = jsonObj("request" to 0)
                                }
                                sendJson(JsonObject(welcomeMap))

                                while (true) {
                                    val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                    when (m.value.str("type")) {
                                        "ping" -> sendJson(pongMessage())
                                        "relay.prefer" -> {
                                            val ids = m.value.arr("regions")?.map { (it as JsonPrimitive).content } ?: emptyList()
                                            receivedPrefers.add(ids)
                                        }
                                    }
                                }
                            } catch (_: Throwable) {
                            }
                        }
                    }

                    val access = RemoteChannel.RelayAccess(
                        main = main,
                        token = { service.token(it) },
                        regions = service,
                        staggerMs = 2_000L,
                        open = { url, _ ->
                            dialedUrls.add(url)
                            val (devEnd, hostEnd) = makePair()
                            launchHostSession(hostEnd)
                            BridgedRelaySocket(devEnd)
                        },
                    )
                    val fastTiming = RemoteChannel.Timing(
                        attemptMs = 3_000L,
                        backoffMs = 30L,
                        maxBackoffMs = 100L,
                        compareAfterMs = 60_000L,
                        probeMs = 2_000L,
                    )

                    val channel = RemoteChannel(
                        host = known,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = access,
                        timing = fastTiming,
                    )
                    try {
                        channel.start()
                        withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                        assertEquals(hkOrigin, (channel.reachState.value as HostReach.Relay).origin)
                        withTimeout(5_000L) {
                            while (receivedPrefers.lastOrNull() != listOf("hk-1", "sh-1")) delay(10L)
                        }

                        // Part 1: Drop active hk-1 while hk-1 is still reachable. Immediate 90s cooldown
                        // must steer reconnect directly to healthy main instead of re-entering hk-1!
                        val dialsBeforeDrop = dialedUrls.size
                        activeHostEnd.get()?.close()
                        withTimeout(5_000L) {
                            channel.reachState.first { (it as? HostReach.Relay)?.origin == main }
                        }
                        assertTrue(
                            dialedUrls.drop(dialsBeforeDrop).first().startsWith("wss://relay.kettu.test/"),
                            "Reconnect must dial healthy main first, got ${dialedUrls.drop(dialsBeforeDrop)}",
                        )

                        // Part 2: Second failure on hk-1 within 10m enters 15m repeated-failure cooldown
                        // and pushes updated relay.prefer excluding hk-1 to the connected host.
                        service.failed(hkOrigin)
                        withTimeout(5_000L) {
                            while (receivedPrefers.lastOrNull() != listOf("sh-1", "sg-1")) delay(10L)
                        }
                    } finally {
                        channel.stop()
                    }

                    // Part 3: Advance past cooldown, reconnect on hk-1, then deliver list11 with
                    // hk-1 penaltyMs = 200; comparePaths() must smoothly switch to healthy main!
                    clock.addAndGet(16 * 60_000L)
                    val channel2 = RemoteChannel(
                        host = known,
                        client = testClient,
                        deviceKey = { deviceKey },
                        relay = access,
                        timing = fastTiming,
                    )
                    val seenStates = CopyOnWriteArrayList<ConnectionState>()
                    val subscribed = CompletableDeferred<Unit>()
                    val sawMainReach = CompletableDeferred<Unit>()
                    val stateJob = launch(Dispatchers.Default) {
                        (channel2.messages as SharedFlow<ChannelMessage>)
                            .onSubscription { subscribed.complete(Unit) }
                            .collect { msg ->
                                when (msg) {
                                    is ChannelMessage.State -> seenStates.add(msg.state)
                                    is ChannelMessage.Reach -> if ((msg.reach as? HostReach.Relay)?.origin == main) {
                                        sawMainReach.complete(Unit)
                                    }
                                    else -> Unit
                                }
                            }
                    }
                    try {
                        withTimeout(5_000L) { subscribed.await() }
                        channel2.start()
                        withTimeout(5_000L) { channel2.connectionState.first { it is ConnectionState.Online } }
                        assertEquals(hkOrigin, (channel2.reachState.value as HostReach.Relay).origin)

                        servedList.set(list11)
                        service.failed()
                        withTimeout(5_000L) {
                            while (service.snapshot().serial != 11) delay(10L)
                        }
                        assertEquals(200, service.regionPenalty(hkOrigin))

                        channel2.comparePaths()
                        withTimeout(5_000L) {
                            channel2.reachState.first { (it as? HostReach.Relay)?.origin == main }
                        }
                        withTimeout(5_000L) { sawMainReach.await() }
                        assertEquals(ConnectionState.Online, channel2.connectionState.value)
                        assertFalse(seenStates.any { it is ConnectionState.Reconnecting || it is ConnectionState.Failed })
                    } finally {
                        stateJob.cancel()
                        channel2.stop()
                    }
                } finally {
                    service.close()
                }
            } finally {
                dir.deleteRecursively()
            }
        }
    }

    @Test
    fun `RemoteChannel avoids just-dropped relay on reconnect even without RelayRegionService`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val main = Relay.MAIN
            val regionOrigin = "https://hk.relay.kettu.sh"
            val hostRelay = HostRelay(id = Relay.hostId(hostKey.publicKey), urls = listOf(main, regionOrigin))
            val known = KnownHost(
                name = "NoServiceMac",
                publicKey = hostKey.publicKey,
                relay = hostRelay,
                lastRelay = regionOrigin,
            )

            val dialedUrls = CopyOnWriteArrayList<String>()
            val activeHostEnd = AtomicReference<MemoryTransport?>(null)

            val channel = RemoteChannel(
                host = known,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    main = main,
                    token = { "tok" },
                    regions = null,
                    staggerMs = 2_000L,
                    open = { url, _ ->
                        dialedUrls.add(url)
                        val (devEnd, hostEnd) = makePair()
                        activeHostEnd.set(hostEnd)
                        hostScope.launch {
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
                                ch.open(hostEnd.receive())
                                sendJson(
                                    jsonObj(
                                        "type" to "welcome",
                                        "protocol" to PROTOCOL_VERSION,
                                        "host" to jsonObj("name" to "NoServiceMac", "platform" to "darwin", "version" to "0.3.0"),
                                        "features" to JsonArray(emptyList()),
                                        "terminal" to false,
                                        "addresses" to JsonArray(emptyList()),
                                        "relay" to jsonObj(
                                            "id" to hostRelay.id,
                                            "urls" to JsonArray(hostRelay.urls.map { JsonPrimitive(it) }),
                                        ),
                                        "resume" to "tok_no_svc",
                                    ),
                                )
                                while (true) {
                                    val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                    if (m.value.str("type") == "ping") sendJson(pongMessage())
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        BridgedRelaySocket(devEnd)
                    },
                ),
                timing = RemoteChannel.Timing(attemptMs = 3_000L, backoffMs = 30L, compareAfterMs = 60_000L),
            )
            try {
                channel.start()
                withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                assertEquals(regionOrigin, (channel.reachState.value as HostReach.Relay).origin)

                val beforeDrop = dialedUrls.size
                activeHostEnd.get()?.close()
                withTimeout(5_000L) {
                    channel.reachState.first { (it as? HostReach.Relay)?.origin == main }
                }
                assertTrue(
                    dialedUrls.drop(beforeDrop).first().startsWith("wss://relay.kettu.sh/"),
                    "Expected reconnect to try healthy main first, got ${dialedUrls.drop(beforeDrop)}",
                )
            } finally {
                channel.stop()
            }
        }
    }

    // ------------------------------------------------------------------------
    // 6. Two-tier relay request keepalive (3s ping -> +2s early compare -> +6s hard drop)
    // ------------------------------------------------------------------------

    @Test
    fun `RemoteChannel default keepalive timings match direct 2s+3s, idle 10s+5s, and relay 3s+2s+6s tiers`() {
        val timing = RemoteChannel.Timing()
        assertEquals(10_000L, timing.quietMs)
        assertEquals(5_000L, timing.answerMs)
        assertEquals(2_000L, timing.waitingQuietMs)
        assertEquals(3_000L, timing.waitingAnswerMs)
        assertEquals(3_000L, timing.relayWaitingQuietMs)
        assertEquals(2_000L, timing.relayWaitingEarlyCompareMs)
        assertEquals(6_000L, timing.relayWaitingAnswerMs)
    }

    @Test
    fun `stalled relay request triggers non-destructive early compare and rescues session before hard disconnect`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val main = Relay.MAIN
            val regionOrigin = "https://hk.relay.kettu.sh"
            val hostRelay = HostRelay(id = Relay.hostId(hostKey.publicKey), urls = listOf(regionOrigin, main))
            val known = KnownHost(
                name = "KeepaliveMac",
                publicKey = hostKey.publicKey,
                relay = hostRelay,
                lastRelay = regionOrigin,
            )

            val silenceFirst = AtomicBoolean(false)
            val connectionNumber = AtomicInteger(0)

            val channel = RemoteChannel(
                host = known,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    main = main,
                    token = { "tok" },
                    staggerMs = 2_000L,
                    open = { _, _ ->
                        val connNum = connectionNumber.incrementAndGet()
                        val (devEnd, hostEnd) = makePair()
                        hostScope.launch {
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
                                val hello = (ch.open(hostEnd.receive()) as NoiseChannel.Message.Json).value.jsonObject
                                val welcome = LinkedHashMap<String, JsonElement>()
                                welcome["type"] = JsonPrimitive("welcome")
                                welcome["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
                                welcome["host"] = jsonObj("name" to "KeepaliveMac", "platform" to "darwin", "version" to "0.3.0")
                                welcome["features"] = JsonArray(emptyList())
                                welcome["terminal"] = JsonPrimitive(false)
                                welcome["addresses"] = JsonArray(emptyList())
                                welcome["relay"] = jsonObj(
                                    "id" to hostRelay.id,
                                    "urls" to JsonArray(hostRelay.urls.map { JsonPrimitive(it) }),
                                )
                                welcome["resume"] = JsonPrimitive("tok_early_rescue")
                                if (hello["resume"] != null) {
                                    welcome["resumed"] = jsonObj("request" to 0)
                                }
                                sendJson(JsonObject(welcome))

                                while (true) {
                                    val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                    if (connNum == 1 && silenceFirst.get()) continue
                                    when (m.value.str("type")) {
                                        "ping" -> sendJson(pongMessage())
                                        "request" -> {
                                            val id = m.value.int("id")!!
                                            val params = m.value.jsonObject["params"]!!
                                            sendJson(jsonObj("type" to "response", "id" to id, "result" to params))
                                        }
                                    }
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        BridgedRelaySocket(devEnd)
                    },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 3_000L,
                    backoffMs = 30L,
                    quietMs = 60_000L,
                    answerMs = 60_000L,
                    compareAfterMs = 60_000L,
                    probeMs = 1_500L,
                    relayWaitingQuietMs = 60L,
                    relayWaitingEarlyCompareMs = 50L,
                    relayWaitingAnswerMs = 2_000L,
                ),
            )
            val seenStates = CopyOnWriteArrayList<ConnectionState>()
            val subscribed = CompletableDeferred<Unit>()
            val sawMainReach = CompletableDeferred<Unit>()
            val stateJob = launch(Dispatchers.Default) {
                (channel.messages as SharedFlow<ChannelMessage>)
                    .onSubscription { subscribed.complete(Unit) }
                    .collect { msg ->
                        when (msg) {
                            is ChannelMessage.State -> seenStates.add(msg.state)
                            is ChannelMessage.Reach -> if ((msg.reach as? HostReach.Relay)?.origin == main) {
                                sawMainReach.complete(Unit)
                            }
                            else -> Unit
                        }
                    }
            }
            try {
                withTimeout(5_000L) { subscribed.await() }
                channel.start()
                withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                assertEquals(regionOrigin, (channel.reachState.value as HostReach.Relay).origin)

                // Silence the first relay socket; early compare triggers at 60+50=110ms (long before
                // the 2060ms hard disconnect), moves smoothly to main, and answers the request.
                silenceFirst.set(true)
                val started = System.nanoTime()
                val answer = withTimeout(5_000L) { channel.request("echo", jsonObj("v" to "rescued")) }
                val elapsedMs = (System.nanoTime() - started) / 1_000_000L
                assertEquals("rescued", answer.str("v"))
                assertTrue(elapsedMs < 1_500L, "Expected early rescue before hard disconnect, took ${elapsedMs}ms")
                withTimeout(5_000L) {
                    channel.reachState.first { (it as? HostReach.Relay)?.origin == main }
                }
                withTimeout(5_000L) { sawMainReach.await() }
                assertFalse(seenStates.any { it is ConnectionState.Reconnecting || it is ConnectionState.Failed })
            } finally {
                stateJob.cancel()
                channel.stop()
            }
        }
    }

    @Test
    fun `traffic arriving between early compare and relayWaitingAnswer cancels hard disconnect`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val main = Relay.MAIN
            val hostRelay = HostRelay(id = Relay.hostId(hostKey.publicKey), urls = listOf(main))
            val known = KnownHost(name = "TrafficCancelMac", publicKey = hostKey.publicKey, relay = hostRelay)

            val connections = AtomicInteger(0)
            val pingSeen = CompletableDeferred<Unit>()
            val delayReplies = AtomicBoolean(true)

            val channel = RemoteChannel(
                host = known,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    main = main,
                    token = { "tok" },
                    open = { _, _ ->
                        connections.incrementAndGet()
                        val (devEnd, hostEnd) = makePair()
                        hostScope.launch {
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
                                ch.open(hostEnd.receive())
                                sendJson(
                                    jsonObj(
                                        "type" to "welcome",
                                        "protocol" to PROTOCOL_VERSION,
                                        "host" to jsonObj("name" to "TrafficCancelMac", "platform" to "darwin", "version" to "0.3.0"),
                                        "features" to JsonArray(emptyList()),
                                        "terminal" to false,
                                        "addresses" to JsonArray(emptyList()),
                                        "relay" to jsonObj("id" to hostRelay.id, "urls" to JsonArray(listOf(JsonPrimitive(main)))),
                                        "resume" to "tok_cancel_drop",
                                    ),
                                )
                                while (true) {
                                    val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                    when (m.value.str("type")) {
                                        "ping" -> {
                                            pingSeen.complete(Unit)
                                            // Answer pong at +180ms (past 50ms early compare, before 500ms hard drop).
                                            hostScope.launch {
                                                delay(180L)
                                                sendJson(pongMessage())
                                            }
                                        }
                                        "request" -> {
                                            val id = m.value.int("id")!!
                                            if (!delayReplies.get()) {
                                                sendJson(jsonObj("type" to "response", "id" to id, "result" to jsonObj("ok" to true)))
                                            }
                                        }
                                    }
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        BridgedRelaySocket(devEnd)
                    },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 3_000L,
                    backoffMs = 30L,
                    quietMs = 60_000L,
                    answerMs = 60_000L,
                    compareAfterMs = 60_000L,
                    relayWaitingQuietMs = 60L,
                    relayWaitingEarlyCompareMs = 50L,
                    relayWaitingAnswerMs = 500L,
                ),
            )
            try {
                channel.start()
                withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                val pending = async { channel.request("echo", jsonObj("k" to "v")) }
                withTimeout(2_000L) { pingSeen.await() }
                // Wait past the original 500ms hard-drop deadline; delayed pong at +180ms must keep socket alive.
                delay(600L)
                assertEquals(1, connections.get())
                assertEquals(ConnectionState.Online, channel.connectionState.value)
                pending.cancel()
            } finally {
                channel.stop()
            }
        }
    }

    @Test
    fun `stalled relay request hard-disconnects after relayWaitingQuiet plus relayWaitingAnswer, not direct 5s`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val main = Relay.MAIN
            val hostRelay = HostRelay(id = Relay.hostId(hostKey.publicKey), urls = listOf(main))
            val known = KnownHost(name = "HardDropMac", publicKey = hostKey.publicKey, relay = hostRelay)

            val connections = AtomicInteger(0)
            val silence = AtomicBoolean(false)

            val channel = RemoteChannel(
                host = known,
                client = testClient,
                deviceKey = { deviceKey },
                relay = RemoteChannel.RelayAccess(
                    main = main,
                    token = { "tok" },
                    open = { _, _ ->
                        val conn = connections.incrementAndGet()
                        val (devEnd, hostEnd) = makePair()
                        hostScope.launch {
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
                                val hello = (ch.open(hostEnd.receive()) as NoiseChannel.Message.Json).value.jsonObject
                                val welcome = LinkedHashMap<String, JsonElement>()
                                welcome["type"] = JsonPrimitive("welcome")
                                welcome["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
                                welcome["host"] = jsonObj("name" to "HardDropMac", "platform" to "darwin", "version" to "0.3.0")
                                welcome["features"] = JsonArray(emptyList())
                                welcome["terminal"] = JsonPrimitive(false)
                                welcome["addresses"] = JsonArray(emptyList())
                                welcome["relay"] = jsonObj("id" to hostRelay.id, "urls" to JsonArray(listOf(JsonPrimitive(main))))
                                welcome["resume"] = JsonPrimitive("tok_hard_drop")
                                if (hello["resume"] != null) welcome["resumed"] = jsonObj("request" to 0)
                                sendJson(JsonObject(welcome))

                                while (true) {
                                    val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                    if (conn == 1 && silence.get()) continue
                                    when (m.value.str("type")) {
                                        "ping" -> sendJson(pongMessage())
                                        "request" -> {
                                            val id = m.value.int("id")!!
                                            sendJson(jsonObj("type" to "response", "id" to id, "result" to jsonObj("ok" to true)))
                                        }
                                    }
                                }
                            } catch (_: Throwable) {
                            }
                        }
                        BridgedRelaySocket(devEnd)
                    },
                ),
                timing = RemoteChannel.Timing(
                    attemptMs = 3_000L,
                    backoffMs = 20L,
                    quietMs = 60_000L,
                    answerMs = 60_000L,
                    compareAfterMs = 60_000L,
                    // Keep direct timings much shorter to prove relay uses relayWaiting* timings.
                    waitingQuietMs = 20L,
                    waitingAnswerMs = 20L,
                    relayWaitingQuietMs = 60L,
                    relayWaitingEarlyCompareMs = 50L,
                    relayWaitingAnswerMs = 240L,
                ),
            )
            try {
                channel.start()
                withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                silence.set(true)
                val started = System.nanoTime()
                val pending = async { channel.request("echo", jsonObj("v" to "stalled")) }
                withTimeout(5_000L) {
                    while (connections.get() < 2) delay(10L)
                }
                val elapsedMs = (System.nanoTime() - started) / 1_000_000L
                // Hard disconnect must occur after relayWaitingQuiet + relayWaitingAnswer (300ms), not 40ms or 110ms.
                assertTrue(elapsedMs >= 260L, "Expected hard disconnect after >= 260ms, got ${elapsedMs}ms")
                assertTrue(elapsedMs < 3_000L, "Expected hard disconnect within 3s, got ${elapsedMs}ms")
                pending.cancel()
            } finally {
                channel.stop()
            }
        }
    }

    @Test
    fun `stalled direct request keeps waitingQuiet plus waitingAnswer timing unchanged`() = runBlocking {
        withHostScope { hostScope, makePair ->
            val hostKey = NoiseKeyPair.generate()
            val deviceKey = NoiseKeyPair.generate()
            val addr = DirectAddress("127.0.0.1", 47899)
            val known = KnownHost(name = "DirectMac", publicKey = hostKey.publicKey, addresses = listOf(addr))

            val connections = AtomicInteger(0)
            val silence = AtomicBoolean(false)

            val channel = RemoteChannel(
                host = known,
                client = testClient,
                deviceKey = { deviceKey },
                timing = RemoteChannel.Timing(
                    attemptMs = 3_000L,
                    backoffMs = 20L,
                    quietMs = 60_000L,
                    answerMs = 60_000L,
                    compareAfterMs = 60_000L,
                    waitingQuietMs = 40L,
                    waitingAnswerMs = 60L,
                    // Keep relay timings much longer to prove direct uses waitingQuiet + waitingAnswer.
                    relayWaitingQuietMs = 1_500L,
                    relayWaitingEarlyCompareMs = 500L,
                    relayWaitingAnswerMs = 3_000L,
                ),
                connect = {
                    val conn = connections.incrementAndGet()
                    val (devEnd, hostEnd) = makePair()
                    hostScope.launch {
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
                            val hello = (ch.open(hostEnd.receive()) as NoiseChannel.Message.Json).value.jsonObject
                            val welcome = LinkedHashMap<String, JsonElement>()
                            welcome["type"] = JsonPrimitive("welcome")
                            welcome["protocol"] = JsonPrimitive(PROTOCOL_VERSION)
                            welcome["host"] = jsonObj("name" to "DirectMac", "platform" to "darwin", "version" to "0.3.0")
                            welcome["features"] = JsonArray(emptyList())
                            welcome["terminal"] = JsonPrimitive(false)
                            welcome["addresses"] = JsonArray(listOf(jsonObj("host" to addr.host, "port" to addr.port)))
                            welcome["resume"] = JsonPrimitive("tok_direct_drop")
                            if (hello["resume"] != null) welcome["resumed"] = jsonObj("request" to 0)
                            sendJson(JsonObject(welcome))

                            while (true) {
                                val m = ch.open(hostEnd.receive()) as? NoiseChannel.Message.Json ?: continue
                                if (conn == 1 && silence.get()) continue
                                when (m.value.str("type")) {
                                    "ping" -> sendJson(pongMessage())
                                    "request" -> {
                                        val id = m.value.int("id")!!
                                        sendJson(jsonObj("type" to "response", "id" to id, "result" to jsonObj("ok" to true)))
                                    }
                                }
                            }
                        } catch (_: Throwable) {
                        }
                    }
                    devEnd
                },
            )
            try {
                channel.start()
                withTimeout(5_000L) { channel.connectionState.first { it is ConnectionState.Online } }
                silence.set(true)
                val started = System.nanoTime()
                val pending = async { channel.request("echo", jsonObj("v" to "direct")) }
                withTimeout(5_000L) {
                    while (connections.get() < 2) delay(10L)
                }
                val elapsedMs = (System.nanoTime() - started) / 1_000_000L
                assertTrue(elapsedMs >= 80L, "Expected direct drop after >= 80ms, got ${elapsedMs}ms")
                assertTrue(elapsedMs < 1_000L, "Direct path must use waitingQuiet+waitingAnswer, not relay timings (got ${elapsedMs}ms)")
                pending.cancel()
            } finally {
                channel.stop()
            }
        }
    }
}
