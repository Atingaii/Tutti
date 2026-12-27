package cn.sparkon.tutti.system

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.push.AttentionParts
import sh.kettu.kit.push.AttentionParts.Change
import sh.kettu.kit.push.AttentionParts.Reason
import sh.kettu.kit.push.HostAttention

class NoticeWordsTest {
    private val locale = KettuStrings.currentLocale

    @AfterEach
    fun restore() {
        KettuStrings.currentLocale = locale
    }

    private fun words(parts: AttentionParts?, language: String): NoticeWords {
        KettuStrings.currentLocale = language
        val turn = parts is AttentionParts.TurnEnded
        return NoticeWords.of(
            HostAttention(
                kind = if (turn) HostAttention.Kind.TURN_ENDED else HostAttention.Kind.PERMISSION,
                sessionId = "s1",
                title = "Title as sent",
                body = "Text as sent",
                parts = parts,
            ),
        )
    }

    private fun check(parts: AttentionParts, en: String, zh: String) {
        assertEquals(en, words(parts, "en").body)
        assertEquals(zh, words(parts, "zh-CN").body)
    }

    @Test
    fun `a request is said in the app's language, with its command and files as sent`() {
        check(AttentionParts.Run("npm test"), "Wants to run npm test", "想运行 npm test")
        check(AttentionParts.Run("a %@ b", 1), "Wants to run a %@ b … and 1 more line", "想运行 a %@ b …（后面还有 1 行）")
        check(AttentionParts.Run("ls", 3), "Wants to run ls … and 3 more lines", "想运行 ls …（后面还有 3 行）")
        check(
            AttentionParts.Run(null, agentWords = "Runs the tests"),
            "Wants to run a command. The agent says: Runs the tests",
            "想运行一条命令。智能体的说明：Runs the tests",
        )
        check(AttentionParts.Run(null), "Wants to run a command", "想运行一条命令")
        check(AttentionParts.Files(Change.EDIT, "a.ts"), "Wants to edit a.ts", "想修改 a.ts")
        check(AttentionParts.Files(Change.DELETE, "a.ts", 1), "Wants to delete a.ts and 1 more file", "想删除 a.ts 和另外 1 个文件")
        check(AttentionParts.Files(Change.MOVE, "a.ts", 2), "Wants to move a.ts and 2 more files", "想移动 a.ts 和另外 2 个文件")
        check(AttentionParts.Files(Change.EDIT, null, agentWords = "Old notes"), "Wants to edit Old notes", "想修改 Old notes")
        check(AttentionParts.Use("search"), "Wants to use search", "想使用 search")
        check(AttentionParts.Ask("Which one?"), "Asks: Which one?", "在问：Which one?")
        check(AttentionParts.Permission, "Asks for permission", "请求权限")
        assertEquals("Title as sent", words(AttentionParts.Permission, "zh-CN").title)
    }

    @Test
    fun `a finished turn is said in the app's language, with its reply and title as sent`() {
        val done = AttentionParts.TurnEnded("Fix login", done = true, reply = "Fixed.", changedFiles = 2)
        assertEquals(NoticeWords("Fix login · done", "Fixed. 2 files changed."), words(done, "en"))
        assertEquals(NoticeWords("Fix login · 已完成", "Fixed.改动了 2 个文件。"), words(done, "zh-CN"))
        assertEquals("Fixed. 1 file changed.", words(done.copy(changedFiles = 1), "en").body)
        assertEquals("Fix login", words(done.copy(done = false), "zh-CN").title)

        fun ended(reason: Reason) = AttentionParts.TurnEnded("s", reason = reason)
        check(ended(Reason.END_TURN), "Finished", "已结束")
        check(ended(Reason.CANCELLED), "Cancelled", "已取消")
        check(ended(Reason.MAX_TOKENS), "Stopped at the token limit", "已在 token 上限处停止")
        check(ended(Reason.MAX_TURN_REQUESTS), "Stopped at the request limit", "已在请求上限处停止")
        check(ended(Reason.REFUSAL), "The agent refused", "智能体拒绝了请求")
    }

    @Test
    fun `the text as sent stays where the parts cannot say it`() {
        assertEquals(NoticeWords("Title as sent", "Text as sent"), words(null, "zh-CN"))
        // The reply is only in the text.
        assertEquals("Text as sent", words(AttentionParts.TurnEnded("s", done = true), "zh-CN").body)
        // Files with neither a name nor the agent's words.
        assertEquals("Text as sent", words(AttentionParts.Files(Change.EDIT, null), "zh-CN").body)
        // Words that would be cut.
        assertEquals("Text as sent", words(AttentionParts.Run("x".repeat(HostAttention.MAX_BODY)), "en").body)
    }
}
