package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.push.HostAttention

class SessionNoticeTest {
    private fun session(attention: SessionAttention, archivedAt: Double? = null) = SessionSummary(
        id = "s-1",
        agentId = "claude-code",
        projectPath = "/work/demo",
        title = "Demo",
        status = SessionStatus.READY,
        createdAt = 1.0,
        updatedAt = 2.0,
        attention = attention,
        archivedAt = archivedAt,
    )

    @Test
    fun `archiving a session withdraws its notification although it is still unread`() {
        val unread = session(SessionAttention.UNREAD)
        assertEquals(NoticeStep.KEEP, noticeStep(HostAttention.Kind.TURN_ENDED, applied = true, unread))
        val archived = unread.copy(archivedAt = 3.0)
        assertEquals(NoticeStep.WITHDRAW, noticeStep(HostAttention.Kind.TURN_ENDED, applied = true, archived))
        assertEquals(NoticeStep.WITHDRAW, noticeStep(HostAttention.Kind.ROUTINE_ENDED, applied = false, archived))
        // Shown before the app was last started.
        assertEquals(NoticeStep.WITHDRAW, noticeStep(null, applied = false, archived))
    }

    @Test
    fun `archiving a session withdraws the notification of an error`() {
        val failed = session(SessionAttention.ERROR)
        assertEquals(NoticeStep.KEEP, noticeStep(HostAttention.Kind.ERROR, applied = true, failed))
        assertEquals(NoticeStep.WITHDRAW, noticeStep(HostAttention.Kind.ERROR, applied = true, failed.copy(archivedAt = 3.0)))
    }

    @Test
    fun `a session read elsewhere withdraws its notification once it had shown as unread`() {
        val read = session(SessionAttention.NONE)
        assertEquals(NoticeStep.WITHDRAW, noticeStep(HostAttention.Kind.TURN_ENDED, applied = true, read))
        assertEquals(NoticeStep.WAIT, noticeStep(HostAttention.Kind.TURN_ENDED, applied = false, read))
    }
}
