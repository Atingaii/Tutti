package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.KettuJson
import java.io.File

/**
 * Protocol decoding, legacy cache compatibility, and round-trip serialization tests for
 * [SessionInterrupted] on [SessionSummary] and [SessionView].
 */
class SessionInterruptedProtocolTest {

    private fun summaryJson(id: String, interruptedFragment: String? = null): JsonObject {
        val extra = if (interruptedFragment != null) ", $interruptedFragment" else ""
        val raw = """
            {
              "id": "$id",
              "agentId": "codex",
              "projectPath": "/work/app",
              "scratch": false,
              "title": "Session $id",
              "status": "ready",
              "attention": "none",
              "permissionCount": 0,
              "createdAt": 1765000000000,
              "updatedAt": 1765000010000,
              "parentId": null,
              "origin": "user"$extra
            }
        """.trimIndent()
        return KettuJson.parseToJsonElement(raw).jsonObject
    }

    @Test
    fun `sessions list, sessionsDelta, and sessionsAndRunState decode desktop SessionInterrupted objects`() = runTest {
        val restartItem = summaryJson(
            "s-restart",
            """
            "interrupted": {
              "at": 1765000012345,
              "reason": "restart",
              "waitingForUser": true,
              "waitingBackground": false,
              "futureFlag": true,
              "futureMeta": { "nested": 42 }
            }
            """.trimIndent(),
        )
        val updateItem = summaryJson(
            "s-update",
            """
            "interrupted": {
              "at": 1765000020000.0,
              "reason": "update",
              "waitingBackground": true,
              "fromVersion": "0.1.84"
            }
            """.trimIndent(),
        )
        val crashItem = summaryJson(
            "s-crash",
            """
            "interrupted": {
              "at": 1765000030000,
              "reason": "crash"
            }
            """.trimIndent(),
        )
        val normalItem = summaryJson("s-normal")
        val allItems = JsonArray(listOf(restartItem, updateItem, crashItem, normalItem))

        // 1. Direct sessions.list array (sessions() and sessionsAndRunState())
        val arrayChannel = FixtureChannel().handle("sessions.list") { allItems }
        val arrayClient = HostClient(arrayChannel)

        val listed = arrayClient.sessions()
        assertEquals(4, listed.size)

        val restart = listed.first { it.id == "s-restart" }
        assertTrue(restart.isInterrupted)
        assertEquals(
            SessionInterrupted(
                at = 1765000012345L,
                reason = "restart",
                waitingForUser = true,
                waitingBackground = false,
                fromVersion = null,
            ),
            restart.interrupted,
        )

        val update = listed.first { it.id == "s-update" }
        assertTrue(update.isInterrupted)
        assertEquals(
            SessionInterrupted(
                at = 1765000020000L,
                reason = "update",
                waitingForUser = null,
                waitingBackground = true,
                fromVersion = "0.1.84",
            ),
            update.interrupted,
        )

        val crash = listed.first { it.id == "s-crash" }
        assertTrue(crash.isInterrupted)
        assertEquals(
            SessionInterrupted(at = 1765000030000L, reason = "crash"),
            crash.interrupted,
        )

        val normal = listed.first { it.id == "s-normal" }
        assertFalse(normal.isInterrupted)
        assertNull(normal.interrupted)

        val withRunState = arrayClient.sessionsAndRunState()
        assertEquals(4, withRunState.sessions.size)
        assertTrue(withRunState.sessions.first { it.id == "s-update" }.isInterrupted)

        // 2. Delta object response from sessions.list with `since`
        val deltaChannel = FixtureChannel().handle("sessions.list") {
            buildJsonObject {
                put("revision", 7L)
                put("full", false)
                put("changed", JsonArray(listOf(updateItem, crashItem)))
                put("removed", JsonArray(emptyList()))
            }
        }
        val delta = HostClient(deltaChannel).sessionsDelta(since = 5L)
        assertEquals(7L, delta.revision)
        assertEquals(2, delta.changed.size)
        assertEquals("0.1.84", delta.changed.first { it.id == "s-update" }.interrupted?.fromVersion)
        assertEquals("crash", delta.changed.first { it.id == "s-crash" }.interrupted?.reason)
    }

    @Test
    fun `session summary live events decode SessionInterrupted objects and clear cleanly on null`() {
        val interruptedEventJson = buildJsonObject {
            put("type", "session.summary")
            put("rev", 12L)
            put(
                "summary",
                summaryJson(
                    "s-live",
                    """
                    "interrupted": {
                      "at": 1765000099000,
                      "reason": "update",
                      "waitingForUser": true,
                      "fromVersion": "0.1.84",
                      "extraFutureKey": "ignored"
                    }
                    """.trimIndent(),
                ),
            )
        }
        val parsed = HostEventMessage.fromJsonOrNull(interruptedEventJson)
        assertNotNull(parsed)
        assertTrue(parsed is HostEventMessage.SessionSummaryUpdated)
        val updated = parsed as HostEventMessage.SessionSummaryUpdated
        assertEquals(12L, updated.rev)
        assertTrue(updated.summary.isInterrupted)
        assertEquals("update", updated.summary.interrupted?.reason)
        assertEquals(true, updated.summary.interrupted?.waitingForUser)
        assertEquals("0.1.84", updated.summary.interrupted?.fromVersion)

        val clearedEventJson = buildJsonObject {
            put("type", "session.summary")
            put("rev", 13L)
            put("summary", summaryJson("s-live", "\"interrupted\": null"))
        }
        val cleared = HostEventMessage.fromJson(clearedEventJson) as HostEventMessage.SessionSummaryUpdated
        assertFalse(cleared.summary.isInterrupted)
        assertNull(cleared.summary.interrupted)
    }

    @Test
    fun `decodes legacy boolean, null, omitted, and malformed interrupted values safely`() {
        for (json in listOf(ModelJson, KettuJson)) {
            val legacyTrue = json.decodeFromJsonElement<SessionSummary>(
                summaryJson("s-true", "\"interrupted\": true"),
            )
            assertTrue(legacyTrue.isInterrupted)
            assertEquals(SessionInterrupted(), legacyTrue.interrupted)

            val legacyFalse = json.decodeFromJsonElement<SessionSummary>(
                summaryJson("s-false", "\"interrupted\": false"),
            )
            assertFalse(legacyFalse.isInterrupted)
            assertNull(legacyFalse.interrupted)

            val explicitNull = json.decodeFromJsonElement<SessionSummary>(
                summaryJson("s-null", "\"interrupted\": null"),
            )
            assertFalse(explicitNull.isInterrupted)
            assertNull(explicitNull.interrupted)

            val omitted = json.decodeFromJsonElement<SessionSummary>(
                summaryJson("s-omitted"),
            )
            assertFalse(omitted.isInterrupted)
            assertNull(omitted.interrupted)

            val unexpectedString = json.decodeFromJsonElement<SessionSummary>(
                summaryJson("s-str", "\"interrupted\": \"true\""),
            )
            assertFalse(unexpectedString.isInterrupted)
            assertNull(unexpectedString.interrupted)

            val partialMalformedObject = json.decodeFromJsonElement<SessionSummary>(
                summaryJson(
                    "s-partial",
                    """
                    "interrupted": {
                      "at": "not-a-timestamp",
                      "reason": "crash",
                      "waitingForUser": { "unexpected": true }
                    }
                    """.trimIndent(),
                ),
            )
            assertTrue(partialMalformedObject.isInterrupted)
            assertNull(partialMalformedObject.interrupted?.at)
            assertEquals("crash", partialMalformedObject.interrupted?.reason)
            assertNull(partialMalformedObject.interrupted?.waitingForUser)
        }
    }

    @Test
    fun `SessionSummary and DeviceCache round-trip SessionInterrupted as JsonObject and load legacy v0_0_37 cache`(@TempDir tempDir: File) {
        val original = SessionSummary(
            id = "s-rt",
            agentId = "claude-code",
            projectPath = "/work/kettu",
            title = "Interrupted run",
            status = SessionStatus.READY,
            createdAt = 1_000.0,
            updatedAt = 2_000.0,
            interrupted = SessionInterrupted(
                at = 1765000055555L,
                reason = "update",
                waitingForUser = false,
                waitingBackground = true,
                fromVersion = "0.1.84",
            ),
        )

        val encodedEl = ModelJson.encodeToJsonElement(original).jsonObject
        val interruptedEl = encodedEl["interrupted"]
        assertTrue(interruptedEl is JsonObject, "Expected interrupted to serialize as JsonObject, got $interruptedEl")
        val interruptedObj = interruptedEl as JsonObject
        assertEquals(JsonPrimitive(1765000055555L), interruptedObj["at"])
        assertEquals(JsonPrimitive("update"), interruptedObj["reason"])
        assertEquals(JsonPrimitive(false), interruptedObj["waitingForUser"])
        assertEquals(JsonPrimitive(true), interruptedObj["waitingBackground"])
        assertEquals(JsonPrimitive("0.1.84"), interruptedObj["fromVersion"])

        val roundTrippedModel = ModelJson.decodeFromString<SessionSummary>(ModelJson.encodeToString(original))
        assertEquals(original, roundTrippedModel)
        assertTrue(roundTrippedModel.isInterrupted)

        val roundTrippedKettu = KettuJson.decodeFromString<SessionSummary>(KettuJson.encodeToString(original))
        assertEquals(original, roundTrippedKettu)

        // Legacy empty SessionInterrupted() also round-trips cleanly as `{}` -> SessionInterrupted().
        val legacyRoundTripped = ModelJson.decodeFromString<SessionSummary>(
            ModelJson.encodeToString(original.copy(interrupted = SessionInterrupted())),
        )
        assertTrue(legacyRoundTripped.isInterrupted)
        assertEquals(SessionInterrupted(), legacyRoundTripped.interrupted)

        // Null interrupted round-trips back to null.
        val nullRoundTripped = ModelJson.decodeFromString<SessionSummary>(
            ModelJson.encodeToString(original.copy(interrupted = null)),
        )
        assertFalse(nullRoundTripped.isInterrupted)
        assertNull(nullRoundTripped.interrupted)

        // DeviceCache persistence round-trip + reading legacy cached boolean interrupted from disk.
        val cache = DeviceCache(folder = tempDir, delayMillis = 10L)
        try {
            val hostId = "host-1"
            cache.save(
                CachedLists(
                    savedAt = 10_000L,
                    sessions = listOf(original, original.copy(id = "s-clean", interrupted = null)),
                ),
                hostId,
            )
            cache.flushNow()

            val reloaded = DeviceCache(folder = tempDir, delayMillis = 10L)
            try {
                val restored = reloaded.lists(hostId)
                assertNotNull(restored)
                assertEquals(original, restored!!.sessions.first { it.id == "s-rt" })
                assertNull(restored.sessions.first { it.id == "s-clean" }.interrupted)
            } finally {
                reloaded.close()
            }

            // Simulate a v0.0.37 disk cache containing legacy boolean `interrupted: true` / `false`.
            val legacyHostId = "host-legacy"
            val legacyFile = File(File(tempDir, DeviceCache.hashId(legacyHostId)), "lists.json")
            legacyFile.parentFile.mkdirs()
            legacyFile.writeText(
                """
                {
                  "version": 1,
                  "content": {
                    "savedAt": 5000,
                    "sessions": [
                      ${summaryJson("s-old-true", "\"interrupted\": true")},
                      ${summaryJson("s-old-false", "\"interrupted\": false")}
                    ]
                  }
                }
                """.trimIndent(),
            )
            val legacyLists = cache.lists(legacyHostId)
            assertNotNull(legacyLists)
            assertTrue(legacyLists!!.sessions.first { it.id == "s-old-true" }.isInterrupted)
            assertFalse(legacyLists.sessions.first { it.id == "s-old-false" }.isInterrupted)
        } finally {
            cache.close()
        }
    }

    @Test
    fun `SessionView decodes and round-trips SessionInterrupted object and legacy boolean`() {
        val rawView = """
            {
              "id": "s-view",
              "agentId": "codex",
              "projectPath": "/work/app",
              "status": "ready",
              "title": "Interrupted view",
              "createdAt": 1000,
              "updatedAt": 2000,
              "interrupted": {
                "at": 1765000044444,
                "reason": "update",
                "waitingForUser": true,
                "fromVersion": "0.1.84",
                "unknownFuture": 123
              }
            }
        """.trimIndent()

        val view = ModelJson.decodeFromString<SessionView>(rawView)
        assertTrue(view.isInterrupted)
        assertEquals(
            SessionInterrupted(
                at = 1765000044444L,
                reason = "update",
                waitingForUser = true,
                waitingBackground = null,
                fromVersion = "0.1.84",
            ),
            view.interrupted,
        )

        val reEncoded = ModelJson.encodeToString(view)
        assertEquals(view, ModelJson.decodeFromString<SessionView>(reEncoded))

        val legacyView = ModelJson.decodeFromString<SessionView>(
            """{"id":"s-v2","agentId":"codex","projectPath":"/work/app","status":"ready","interrupted":true}""",
        )
        assertTrue(legacyView.isInterrupted)
        assertEquals(SessionInterrupted(), legacyView.interrupted)
    }
}
