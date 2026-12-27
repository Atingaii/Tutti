package sh.kettu.kit.client

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.ReportOrigin

/**
 * Protocol tests for `agents.draftReport` parameter encoding and response decoding across host
 * responses (non-empty draft with fallback metadata, null draft, blank draft, and RPC failures).
 */
class HostClientDraftReportTest {

    @Test
    fun `draftReport encodes nullable origin and context fields and decodes non-empty draft with fallbackFrom`() = runTest {
        val channel = FixtureChannel().respond(
            "agents.draftReport",
            buildJsonObject {
                put("draft", "Opening the report sheet showed a blank list.")
                put("agent", "Claude Code")
                put("fallbackFrom", "Codex")
            },
        )

        val result = HostClient(channel).draftReport(
            origin = ReportOrigin.RECORDING,
            sessionId = null,
            agentId = null,
            error = null,
            language = "zh-CN",
        )

        val recorded = channel.lastRequest
        assertNotNull(recorded)
        assertEquals("agents.draftReport", recorded!!.method)
        assertEquals(JsonPrimitive("recording"), recorded.params["origin"])
        assertEquals(JsonNull, recorded.params["sessionId"])
        assertEquals(JsonNull, recorded.params["agentId"])
        assertEquals(JsonNull, recorded.params["error"])
        assertEquals(JsonPrimitive("zh-CN"), recorded.params["language"])

        assertEquals("Opening the report sheet showed a blank list.", result.draft)
        assertEquals("Claude Code", result.agent)
        assertEquals("Codex", result.fallbackFrom)
    }

    @Test
    fun `draftReport sends null origin when opened manually and decodes null draft payload`() = runTest {
        val channel = FixtureChannel().respond(
            "agents.draftReport",
            buildJsonObject {
                put("draft", JsonNull)
                put("agent", JsonNull)
            },
        )

        val result = HostClient(channel).draftReport(
            origin = null,
            sessionId = null,
            agentId = null,
            error = null,
            language = "en",
        )

        val recorded = channel.lastRequest
        assertNotNull(recorded)
        assertEquals(JsonNull, recorded!!.params["origin"])
        assertEquals(JsonPrimitive("en"), recorded.params["language"])
        assertNull(result.draft)
        assertNull(result.agent)
        assertNull(result.fallbackFrom)
    }

    @Test
    fun `draftReport decodes empty JSON object as null draft and propagates RPC errors`() = runTest {
        val emptyChannel = FixtureChannel().respond("agents.draftReport", buildJsonObject {})
        val empty = HostClient(emptyChannel).draftReport(null, null, null, null, "en")
        assertNull(empty.draft)
        assertNull(empty.agent)
        assertNull(empty.fallbackFrom)

        val failingChannel = FixtureChannel().fail(
            method = "agents.draftReport",
            code = "agent_error",
            message = "Claude Code: could not draft a problem report",
        )
        val err = runCatching {
            HostClient(failingChannel).draftReport(ReportOrigin.HOST, null, null, null, "en")
        }.exceptionOrNull() as? HostRpcException
        assertNotNull(err)
        assertEquals("agent_error", err!!.code)
        assertEquals("Claude Code: could not draft a problem report", err.message)
    }
}
