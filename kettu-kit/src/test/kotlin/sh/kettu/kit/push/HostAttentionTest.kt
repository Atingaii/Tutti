package sh.kettu.kit.push

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.KettuNotificationSoundScenario

class HostAttentionTest {

    private fun parse(raw: String): HostAttention? = HostAttention.fromEvent(KettuJson.parseToJsonElement(raw))

    @Test
    fun `a request keeps the option the host lets a notification allow once`() {
        val attention = parse(
            """{"type":"attention","attention":{"kind":"permission","sessionId":"s1","title":"Fix login",
            "body":"Wants to run ./gradlew test","allowOnce":{"requestId":"r7","optionId":"allow"}}}""",
        )
        assertEquals(
            HostAttention(
                kind = HostAttention.Kind.PERMISSION,
                sessionId = "s1",
                title = "Fix login",
                body = "Wants to run ./gradlew test",
                allowOnce = HostAttention.AllowOnce(requestId = "r7", optionId = "allow"),
            ),
            attention,
        )
    }

    @Test
    fun `a request without a whole allow once offers none`() {
        val attention = parse(
            """{"type":"attention","attention":{"kind":"permission","sessionId":"s1","title":"t","body":"b",
            "allowOnce":{"requestId":"r7"}}}""",
        )
        assertNull(attention!!.allowOnce)
    }

    @Test
    fun `turn ends and errors are read, other kinds and events are not`() {
        assertEquals(
            HostAttention.Kind.TURN_ENDED,
            parse("""{"type":"attention","attention":{"kind":"turn-ended","sessionId":"s1","title":"t","body":"b"}}""")?.kind,
        )
        assertEquals(
            HostAttention.Kind.ERROR,
            parse("""{"type":"attention","attention":{"kind":"error","sessionId":"s1","title":"t","body":"b"}}""")?.kind,
        )
        assertNull(parse("""{"type":"attention","attention":{"kind":"routine-paused","agentId":"a","title":"t","body":"b"}}"""))
        assertNull(parse("""{"type":"attention","attention":{"kind":"task-ended","taskId":"k","title":"t","body":"b"}}"""))
        assertNull(parse("""{"type":"host.load","attention":{"kind":"error","sessionId":"s1","title":"t","body":"b"}}"""))
    }

    @Test
    fun `a notice without its session or text is dropped`() {
        assertNull(parse("""{"type":"attention","attention":{"kind":"error","title":"t","body":"b"}}"""))
        assertNull(parse("""{"type":"attention","attention":{"kind":"error","sessionId":"","title":"t","body":"b"}}"""))
        assertNull(parse("""{"type":"attention","attention":{"kind":"error","sessionId":"s1","title":3,"body":"b"}}"""))
        assertNull(parse("""{"type":"attention","attention":{"kind":"error","sessionId":"s1","title":"t"}}"""))
    }

    @Test
    fun `long text is cut to what a notification shows without splitting a character`() {
        val title = "a".repeat(118) + "😀" + "tail"
        val attention = parse(
            """{"type":"attention","attention":{"kind":"error","sessionId":"s1","title":"$title","body":"${"b".repeat(500)}"}}""",
        )!!
        assertEquals("a".repeat(118) + "…", attention.title)
        assertEquals(HostAttention.MAX_BODY, attention.body.length)
        assertEquals("b".repeat(HostAttention.MAX_BODY - 1) + "…", attention.body)
    }

    @Test
    fun `parses soundScenario override and routine-ended attention events`() {
        val botNotice = parse(
            """{"type":"attention","attention":{"kind":"turn-ended","sessionId":"s-bot","title":"Bot","body":"Done","soundScenario":"bot"}}""",
        )
        assertEquals(HostAttention.Kind.TURN_ENDED, botNotice?.kind)
        assertEquals(KettuNotificationSoundScenario.BOT, botNotice?.soundScenario)

        val routineNotice = parse(
            """{"type":"attention","attention":{"kind":"routine-ended","sessionId":"s-rt","title":"Nightly","body":"Finished","soundScenario":"subtask"}}""",
        )
        assertEquals(HostAttention.Kind.ROUTINE_ENDED, routineNotice?.kind)
        assertEquals(KettuNotificationSoundScenario.SUBTASK, routineNotice?.soundScenario)
    }

    @Test
    fun `a finished turn says how many background tasks go on`() {
        fun tasks(kind: String, count: String) = parse(
            """{"type":"attention","attention":{"kind":"$kind","sessionId":"s1","title":"t","body":"b",
            "backgroundTasks":$count}}""",
        )!!.backgroundTasks
        assertEquals(2, tasks("turn-ended", "2"))
        assertEquals(0, tasks("turn-ended", "-1"))
        assertEquals(0, tasks("turn-ended", "null"))
        assertEquals(0, tasks("error", "2"))
    }
}
