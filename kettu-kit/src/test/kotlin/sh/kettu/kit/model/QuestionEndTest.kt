package sh.kettu.kit.model

import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** Why an agent's question ended before the user answered it. */
class QuestionEndTest {

    private fun parse(json: String): JsonObject = ModelJson.parseToJsonElement(json) as JsonObject

    private val open = """
        "kind":"tool","id":"ask","title":"AskUserQuestion","toolKind":"other","status":"pending",
        "question":"\nWhich store?\nBoth keep the data on this computer."
    """

    private val waiting = """
        "permission":{"requestId":"r1","options":[],
          "questions":[{"header":"Store","question":"Which store?","options":[{"label":"SQLite"},{"label":"Files"}]}]}
    """

    private fun tool(json: String): ToolEntry =
        (ThreadEntry.fromJson(parse(json)) as ThreadEntry.Tool).entry

    private fun ended(field: String): ToolEntry =
        tool("""{$open,"permission":null,"permissionResult":"withdrawn"$field}""")

    @Test
    fun `reads each reason and takes any other value as none`() {
        assertEquals(QuestionEnd.CANCELLED, ended(""","questionEnd":"cancelled"""").unansweredEnd)
        assertEquals(QuestionEnd.INTERRUPTED, ended(""","questionEnd":"interrupted"""").unansweredEnd)
        assertEquals(QuestionEnd.REPLACED, ended(""","questionEnd":"replaced"""").unansweredEnd)
        for (field in listOf("", ""","questionEnd":null""", ""","questionEnd":"expired"""", ""","questionEnd":{"a":1}""")) {
            assertNull(ended(field).questionEnd, field)
        }
    }

    @Test
    fun `an update ends the open question and a later one opens it again`() {
        val state = ThreadState.fromSnapshot(
            SessionSnapshot(
                session = parse(
                    """{
                      "id":"s1","agentId":"claude-code","projectPath":"/repo","status":"running",
                      "title":"Notes","config":[],"commands":[],"usage":null,"error":null,
                      "turnStartedAt":1000,"turnStartUsed":null,"createdAt":1000,"updatedAt":1000,
                      "parentId":null,"origin":"user","subagent":null,"queue":[],"queuePaused":false
                    }""",
                ),
                entries = listOf(parse("{$open,$waiting}")),
                seq = 1,
            ),
        )
        fun entry() = state.byId["ask"] as ThreadEntry.Tool
        assertTrue(entry().toPendingRequest() is ThreadRequest.Questions)
        assertNull(entry().entry.unansweredEnd)

        state.applyPatch(
            Patch.EntryUpdate(
                "ask",
                parse("""{"permission":null,"permissionResult":"cancelled","questionEnd":"replaced"}"""),
            ),
        )
        assertNull(entry().toPendingRequest())
        assertEquals(QuestionEnd.REPLACED, entry().entry.unansweredEnd)
        assertEquals("Which store?", entry().entry.questionLine)

        state.applyPatch(Patch.EntryUpdate("ask", parse("""{$waiting,"permissionResult":null,"questionEnd":null}""")))
        assertNotNull(entry().toPendingRequest())
        assertNull(entry().entry.unansweredEnd)
    }

    @Test
    fun `an answered question has no such reason`() {
        val answered = tool(
            """{$open,"permission":null,"questionEnd":"cancelled",
              "permissionResult":{"optionId":"a","kind":"allow_once","name":"SQLite"}}""",
        )
        assertTrue(answered.permissionResult is PermissionResult.Answered)
        assertNull(answered.unansweredEnd)
    }
}
