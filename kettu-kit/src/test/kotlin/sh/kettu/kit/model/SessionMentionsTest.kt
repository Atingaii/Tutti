package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

/** Cases of desktop's `bot-session-mentions.test.ts` for reading a sent message. */
class SessionMentionsTest {
    private val general =
        "Referenced sessions (the user picked these; read them with get_session / read_session_history " +
            "and message them with send_message, using the exact id):"
    private val legacy =
        "(use `get_session`, `read_session_history`, or `send_message` with exact `id`):"

    private fun line(id: String, title: String, rest: String = "", project: String = "/srv/app") =
        "- [$title](kettu://session/$id) (`sessionId`: `$id`, `project`: `$project`$rest)"

    private fun chips(raw: String): String = splitSessionMentionsPrompt(raw)!!.parts().joinToString("") {
        when (it) {
            is SessionMentionPart.Text -> it.text
            is SessionMentionPart.Mention -> "<${it.session.sessionId}>"
        }
    }

    @Test
    fun `reads the general header with a computer, its name and a status`() {
        val raw = listOf(
            "Compare \"Fix [OAuth] redirect\" and \"Run CI checks\"",
            "",
            general,
            line("sess_1", "Fix \\[OAuth\\] redirect"),
            line("sess_2", "Run CI checks", ", `host`: `h1`, `hostName`: `Linux Server`, `status`: `running`"),
            line("sess_1", "Fix \\[OAuth\\] redirect"),
        ).joinToString("\n")
        val expected = SessionMentionsPrompt(
            text = "Compare \"Fix [OAuth] redirect\" and \"Run CI checks\"",
            sessions = listOf(
                SessionMention("sess_1", null, null, "/srv/app", "Fix [OAuth] redirect"),
                SessionMention("sess_2", "h1", "Linux Server", "/srv/app", "Run CI checks"),
            ),
        )
        assertEquals(expected, splitSessionMentionsPrompt(raw))
        assertEquals(expected, splitSessionMentionsPrompt(raw.replace("\n", "\r\n") + "\r\n"))
        assertEquals("Compare <sess_1> and <sess_2>", chips(raw))
    }

    @Test
    fun `reads both headers of Bot chats`() {
        for (header in listOf("Referenced project session $legacy", "Referenced project sessions $legacy")) {
            assertEquals("Check <sess_1>", chips("Check \"One\"\n\n$header\n${line("sess_1", "One")}"))
        }
    }

    @Test
    fun `keeps a message whose block is not whole as it is`() {
        val good = line("sess_1", "One")
        for (raw in listOf(
            "plain message",
            "Referenced sessions are great",
            "hi\n\n$general",
            "hi\n\n$general\n- malformed",
            "hi\n\n$general\n$good\n- malformed",
            "hi\n\n$general\n$good\n\nand one more thing",
            "hi\n$general\n$good",
            "hi\n\n$general\n${good.replace("`sessionId`: `sess_1`", "`sessionId`: `sess_2`")}",
            "hi\n\n$general\n${good.replace("kettu://", "https://")}",
        )) {
            assertNull(splitSessionMentionsPrompt(raw), raw)
            assertEquals(raw, visibleUserText(raw))
        }
    }

    @Test
    fun `gives each session of an equal title its own chip`() {
        val block = "$general\n${line("s1", "Fix build")}\n${line("s2", "Fix build")}"
        assertEquals("<s1> then <s2>, not \"Fix build\"", chips("\"Fix build\" then \"Fix build\", not \"Fix build\"\n\n$block"))
        // A session without a place in the text follows it.
        assertEquals("see <s1>\n<s2>", chips("see \"Fix build\"\n\n$block"))
        assertEquals("<s1> <s2>", chips(block))
        assertEquals("\"Fix build\" \"Fix build\"", visibleUserText(block))
    }

    @Test
    fun `reads titles and ids literally`() {
        val raw = "do \"a.* (b) \$1\"\n\n$general\n${line("s1", "a.* (b) \$1", project = "none")}"
        assertEquals("do <s1>", chips(raw))
        assertEquals("", splitSessionMentionsPrompt(raw)!!.sessions.single().projectPath)
        assertEquals("do \"a.* (b) \$1\"", visibleUserText(raw))
    }
}
