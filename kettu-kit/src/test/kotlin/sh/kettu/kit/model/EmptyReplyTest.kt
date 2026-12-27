package sh.kettu.kit.model

import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.jsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource
import sh.kettu.kit.core.KettuJson

/** The cases of the desktop app's `empty-reply.test.ts`. */
class EmptyReplyTest {
    private fun json(raw: String): JsonObject = KettuJson.parseToJsonElement(raw).jsonObject

    private fun rest(more: String) = if (more.isEmpty()) "" else ",$more"

    private fun entry(kind: String, id: String = kind, more: String = "") =
        json("""{"kind":"$kind","id":"$id"${rest(more)}}""")

    private fun user(id: String = "ask", more: String = "", text: String = "Why is the build slow?") =
        entry("user", id, """"content":[{"type":"text","text":"$text"}]${rest(more)}""")

    private fun agent(markdown: String, id: String = "agent", attachments: String = "[]") =
        entry("agent", id, """"markdown":"$markdown","attachments":$attachments,"streaming":false""")

    private fun notice(more: String = "", severity: String = "info", id: String = "notice") =
        entry("notice", id, """"severity":"$severity","title":"Something"${rest(more)}""")

    private fun end(id: String = "end", stopReason: String = "end_turn") =
        entry("turn_end", id, """"stopReason":"$stopReason","durationMs":90000""")

    private val thought = entry("thought", more = """"markdown":"Let me think.","streaming":false""")

    private fun replies(entries: List<JsonObject>, session: String = ""): Map<String, EmptyReply> {
        val view = JsonObject(json("""{"id":"s","agentId":"codex","projectPath":"/app","status":"ready","origin":"user"}""") + json("{$session}"))
        return ThreadState.fromSnapshot(SessionSnapshot(session = view, entries = entries, seq = 1)).emptyReplies()
    }

    private fun isEmpty(vararg entries: JsonObject) = "end" in replies(entries.toList())

    /** Whether Retry is offered; null when the turn is not empty at all. */
    private fun retry(vararg entries: JsonObject, session: String = "") =
        replies(entries.toList(), session)["end"]?.retryable

    @Test
    fun `finds a turn that gave nothing`() {
        val turns = listOf(
            listOf(thought, agent("\\n")),
            listOf(agent(" \\t\\n\u00a0")),
            listOf(thought),
            emptyList(),
            listOf(notice(""""configWarning":{}"""), agent("\\n")),
            listOf(notice(""""restarted":true""")),
            listOf(notice(""""runsOn":{"provider":"p"}""")),
        )
        turns.forEach { assertEquals(true, isEmpty(user(), *it.toTypedArray(), end()), "$it") }
    }

    @Test
    fun `leaves out a turn with anything to show`() {
        val turns = listOf(
            listOf(thought, agent("Because of the cache.")),
            listOf(agent("Done.", id = "first"), agent("\\n")),
            listOf(agent("", attachments = """[{"kind":"link","uri":"file:///a","name":"a"}]""")),
            listOf(entry("tool"), agent("\\n")),
            listOf(entry("artifact")),
            listOf(entry("subagent")),
            listOf(entry("plan", more = """"items":[]""")),
            listOf(entry("genui")),
            listOf(entry("compaction")),
            listOf(entry("session_message", more = """"content":[]""")),
            listOf(entry("something_new")),
            listOf(notice()),
            listOf(notice(severity = "error")),
            listOf(user("steer", """"steered":true"""), agent("\\n")),
        )
        turns.forEach { assertEquals(false, isEmpty(user(), *it.toTypedArray(), end()), "$it") }
    }

    @ParameterizedTest
    @ValueSource(strings = ["cancelled", "max_tokens", "max_turn_requests", "refusal", "something_new"])
    fun `leaves out a turn that was stopped or failed`(reason: String) {
        assertEquals(false, isEmpty(user(), thought, agent("\\n"), end(stopReason = reason)))
    }

    @Test
    fun `tells a command from a message`() {
        assertEquals(false, isEmpty(user(text = "/compact"), end()))
        assertEquals(false, isEmpty(user(text = "  /review the diff"), end()))
        assertEquals(true, isEmpty(user(text = "/tmp/build.log is long, why?"), end()))
        assertEquals(true, isEmpty(user(text = "What does /compact do?"), end()))
        val expanded = entry("user", "ask", """"content":[{"type":"text","text":"x","command":{"name":"x","sent":"y"}}]""")
        assertEquals(false, isEmpty(expanded, end()))
        assertEquals(false, isEmpty(user(more = """"approval":true"""), end()))
        assertEquals(false, isEmpty(user(more = """"shown":true"""), end()))
    }

    @Test
    fun `leaves out the rounds background work sets off`() {
        val before = arrayOf(user(), agent("Started.", id = "first"), end("before"))
        val ended = notice(""""backgroundEnded":true""")
        assertEquals(false, isEmpty(*before, ended, thought, agent("\\n"), end()))
        assertEquals(false, isEmpty(*before, agent("\\n"), end()))
        assertEquals(false, isEmpty(user(), end(), ended, agent("All done."), end("after")))
        assertEquals(false, isEmpty(user(), end(), agent("All done."), end("after")))
    }

    @Test
    fun `waits for background work of the latest turn`() {
        val waiting = """"waitingBackground":true"""
        assertNull(retry(user(), end(), session = waiting))
        assertEquals(false, retry(user(), end(), user("next"), session = waiting))
    }

    @Test
    fun `says nothing of a turn whose message is not loaded`() {
        assertEquals(false, isEmpty(thought, agent("\\n"), end()))
        assertEquals(false, isEmpty(entry("takeover"), thought, end()))
    }

    @Test
    fun `finds an earlier turn, without Retry`() {
        val later = arrayOf(user("next"), agent("Here it is.", id = "reply"), end("after"))
        assertEquals(mapOf("end" to EmptyReply("end", retryable = false)), replies(listOf(user(), agent("\\n"), end(), *later)))
    }

    @Test
    fun `offers Retry only for the user's own message of the latest turn`() {
        assertEquals(true, retry(user(), agent("\\n"), end()))
        assertEquals(true, retry(user(), end(), notice(severity = "warning")))
        assertEquals(false, retry(user(), end(), user("next")))
        assertEquals(false, retry(user(), end(), notice(severity = "error")))
        for (field in listOf(""""kettu":true""", """"from":{"sessionId":"x"}""", """"channel":{}""")) {
            assertEquals(false, retry(user(more = field), end()), field)
        }
        assertEquals(false, retry(user(), end(), session = """"parentId":"p","origin":"bot_work""""))
        assertEquals(false, retry(user(), end(), session = """"origin":"subagent""""))
    }
}
