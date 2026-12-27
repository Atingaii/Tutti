package sh.kettu.kit.remote

import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import java.io.File
import java.nio.file.Files
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicLong
import java.util.concurrent.atomic.AtomicReference

class RelayRegionStalePreferTest {
    private val testSeed = ByteArray(32) { (0x41 + it).toByte() }
    private val testPublicKey = CryptoPrimitives.ed25519PublicKey(testSeed)
    private val testKeys = mapOf("k1" to Base64Url.encode(testPublicKey))

    private fun signRegionList(serial: Int, regionsJson: String): SignedRegionList {
        val payloadJson = """{"v":1,"serial":$serial,"issuedAt":1770000000,"regions":$regionsJson}"""
        val payload = Base64Url.encode(payloadJson.toByteArray(Charsets.UTF_8))
        val msg = (RelayRegions.CONTEXT + payload).toByteArray(Charsets.UTF_8)
        val sig = Base64Url.encode(CryptoPrimitives.ed25519Sign(testSeed, msg))
        return SignedRegionList(key = "k1", payload = payload, signature = sig)
    }

    @Test
    fun `SignedRegionList accepts payloads up to 64 KiB and rejects larger payloads`() {
        val midPayload = "A".repeat(32 * 1024)
        val maxPayload = "A".repeat(64 * 1024)
        val tooLargePayload = "A".repeat(64 * 1024 + 1)

        assertNotNull(
            SignedRegionList.fromJson(
                jsonObj("key" to "k1", "payload" to midPayload, "signature" to "AA"),
            ),
        )
        assertNotNull(
            SignedRegionList.fromJson(
                jsonObj("key" to "k1", "payload" to maxPayload, "signature" to "AA"),
            ),
        )
        assertNull(
            SignedRegionList.fromJson(
                jsonObj("key" to "k1", "payload" to tooLargePayload, "signature" to "AA"),
            ),
        )
    }

    @Test
    fun `preferMessage suppresses stale local list after newer host serial and resumes after refresh`() = runBlocking {
        val dir = Files.createTempDirectory("kettu-region-stale-prefer").toFile()
        try {
            val main = "https://relay.example.test"
            val hkOrigin = "https://hk-1.relay.example.test"
            val shOrigin = "https://sh-1.relay.example.test"
            val regionsJson = """[
                {"id":"hk-1","name":"Hong Kong","url":"$hkOrigin","state":"active","penaltyMs":0},
                {"id":"sh-1","name":"Shanghai","url":"$shOrigin","state":"active","penaltyMs":0},
                {"id":"main","name":"Main","url":"$main","state":"active","penaltyMs":0}
            ]"""
            val signed10 = signRegionList(serial = 10, regionsJson = regionsJson)
            val signed12 = signRegionList(serial = 12, regionsJson = regionsJson)

            val clock = AtomicLong(1_770_000_000_000L)
            val currentAnswer = AtomicReference(signed10)
            val releaseRefresh = AtomicReference<CompletableDeferred<Unit>?>(null)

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
                        req.url.endsWith(Relay.REGIONS_PATH) -> {
                            releaseRefresh.get()?.await()
                            val body = Json.encodeToString(JsonObject.serializer(), currentAnswer.get().toJson())
                            AccountHttpResponse(200, body.toByteArray())
                        }
                        else -> AccountHttpResponse(204, ByteArray(0))
                    }
                },
                pinger = { ep ->
                    when (ep.origin) {
                        hkOrigin -> 15
                        shOrigin -> 25
                        else -> 80
                    }
                },
                nowMs = { clock.get() },
            )
            try {
                service.setForeground(true)
                service.setActive(true)
                service.measureAll()
                withTimeout(5_000L) {
                    while (service.preferMessage() == null) delay(10L)
                }
                assertEquals(signed10.payload, service.preferMessage()?.obj("list")?.str("payload"))

                // Simulate returning from background: host forwards serial 12 while local refresh is in flight.
                clock.addAndGet(60_000L)
                val gate = CompletableDeferred<Unit>()
                releaseRefresh.set(gate)
                currentAnswer.set(signed12)

                val hostMsg = JsonObject(
                    mapOf(
                        "type" to JsonPrimitive("relay.regions"),
                        "list" to signed12.toJson(),
                        "regions" to JsonArray(
                            listOf(
                                jsonObj("id" to "hk-1", "rtt" to 10),
                                jsonObj("id" to "sh-1", "rtt" to 20),
                            ),
                        ),
                    ),
                )
                service.hostRegions("host-1", hostMsg)

                // Must not attach the stale serial-10 list to relay.prefer before refresh completes.
                assertNull(service.preferMessage())

                val changeCount = AtomicInteger(0)
                val watcher = launch(Dispatchers.Default) {
                    service.changes().collect { changeCount.incrementAndGet() }
                }
                delay(20L)

                // Release refresh so the service fetches serial 12 and notifies listeners.
                gate.complete(Unit)
                withTimeout(5_000L) {
                    while (service.preferMessage() == null) delay(10L)
                }
                val resumed = service.preferMessage()
                assertNotNull(resumed)
                assertEquals(signed12.payload, resumed?.obj("list")?.str("payload"))
                assertEquals(listOf("hk-1", "sh-1"), resumed?.arr("regions")?.map { (it as JsonPrimitive).content })
                withTimeout(2_000L) {
                    while (changeCount.get() == 0) delay(10L)
                }
                assertTrue(changeCount.get() > 0)
                watcher.cancel()
            } finally {
                service.close()
            }
        } finally {
            dir.deleteRecursively()
        }
    }
}
