package sh.kettu.kit.push

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class AttentionPartsTest {

    private fun parts(raw: String) = AttentionParts.fromJson(KettuJson.parseToJsonElement(raw))

    private fun attention(kind: String, parts: String, more: String = "") = HostAttention.fromEvent(
        KettuJson.parseToJsonElement(
            """{"type":"attention","attention":{"kind":"$kind","sessionId":"s1","title":"t","body":"b","parts":$parts$more}}""",
        ),
    )

    @Test
    fun `every kind of request is read`() {
        assertEquals(AttentionParts.Run("npm test", moreLines = 2), parts("""{"kind":"run","command":"npm test","moreLines":2}"""))
        assertEquals(AttentionParts.Run(null, agentWords = "Runs it"), parts("""{"kind":"run","agentWords":"Runs it","moreLines":2}"""))
        assertEquals(AttentionParts.Run(null), parts("""{"kind":"run"}"""))
        assertEquals(
            AttentionParts.Files(AttentionParts.Change.EDIT, "src/a.ts", moreFiles = 3),
            parts("""{"kind":"edit","file":"src/a.ts","moreFiles":3}"""),
        )
        assertEquals(
            AttentionParts.Files(AttentionParts.Change.DELETE, null, agentWords = "Old files"),
            parts("""{"kind":"delete","agentWords":"Old files"}"""),
        )
        assertEquals(AttentionParts.Files(AttentionParts.Change.MOVE, "a"), parts("""{"kind":"move","file":"a"}"""))
        assertEquals(AttentionParts.Use("search"), parts("""{"kind":"use","tool":"search"}"""))
        assertEquals(AttentionParts.Ask("Which one?"), parts("""{"kind":"ask","question":"Which one?"}"""))
        assertEquals(AttentionParts.Permission, parts("""{"kind":"permission"}"""))
    }

    @Test
    fun `a turn's end is read`() {
        assertEquals(
            AttentionParts.TurnEnded("Fix login", done = true, reply = "Fixed.", changedFiles = 2, backgroundTasks = 1),
            parts("""{"kind":"turn-ended","session":"Fix login","done":true,"reply":"Fixed.","changedFiles":2,"backgroundTasks":1}"""),
        )
        for (reason in AttentionParts.Reason.entries) {
            assertEquals(
                AttentionParts.TurnEnded("s", reason = reason),
                parts("""{"kind":"turn-ended","session":"s","reason":"${reason.rawValue}"}"""),
            )
        }
    }

    @Test
    fun `an unknown kind or a malformed field leaves the text to speak`() {
        val long = "x".repeat(HostAttention.MAX_BODY + 1)
        for (raw in listOf(
            "null", "3", "[]", "{}",
            """{"kind":"dance"}""",
            """{"kind":"use"}""",
            """{"kind":"ask","question":""}""",
            """{"kind":"run","command":3}""",
            """{"kind":"run","command":"$long"}""",
            """{"kind":"run","command":"a","moreLines":0}""",
            """{"kind":"run","command":"a","moreLines":"2"}""",
            """{"kind":"edit","file":"a","moreFiles":1.5}""",
            """{"kind":"turn-ended"}""",
            """{"kind":"turn-ended","session":"s","reason":"tired"}""",
            """{"kind":"turn-ended","session":"s","changedFiles":-1}""",
        )) {
            assertNull(parts(raw), raw)
        }
    }

    @Test
    fun `an event keeps its text next to the parts, and only the parts of its own kind`() {
        val request = attention("permission", """{"kind":"run","command":"npm test"}""")!!
        assertEquals("b", request.body)
        assertEquals(AttentionParts.Run("npm test"), request.parts)
        assertNull(attention("error", """{"kind":"run","command":"npm test"}""")!!.parts)
        assertNull(attention("turn-ended", """{"kind":"permission"}""")!!.parts)
        assertNull(attention("permission", """{"kind":"turn-ended","session":"s"}""")!!.parts)
        assertNotNull(attention("permission", """{"kind":"dance"}"""))
    }

    @Test
    fun `the parts tell how many background tasks go on when the event does not`() {
        val parts = """{"kind":"turn-ended","session":"s","reply":"r","backgroundTasks":2}"""
        assertEquals(2, attention("turn-ended", parts)!!.backgroundTasks)
        assertEquals(3, attention("turn-ended", parts, ""","backgroundTasks":3""")!!.backgroundTasks)
    }
}
