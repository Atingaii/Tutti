package cn.sparkon.tutti.ui.swarm

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_MS
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_OPEN_MS
import cn.sparkon.tutti.ui.common.AnswerPause
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.SwarmLaneTask
import sh.kettu.kit.model.SwarmLaneTaskStatus
import sh.kettu.kit.model.SwarmPendingApproval
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry

/** The dialog of a swarm's waiting block holds its answers when another request takes the place of the one shown. */
class SwarmAnswerPauseTest {

    private var time = 1_000L
    private val pause = AnswerPause { time }

    private fun approval(requestId: String): SwarmPendingApproval {
        val pending = PendingPermission(
            requestId = requestId,
            options = listOf(PendingPermission.Option(id = "allow", name = "Allow", kind = PermissionKind.ALLOW_ONCE)),
        )
        val request = ThreadRequest.Permission(ToolEntry(id = "tool", title = "Run", permission = pending), pending)
        return permissionApproval(request, "entry", "atlas", "s", 0L)
    }

    private fun show(approval: SwarmPendingApproval) {
        val block = SwarmLaneTask(
            id = "ask-${approval.sessionId}-${approval.entryId}",
            agentId = approval.memberName,
            title = approval.title,
            status = SwarmLaneTaskStatus.WAITING,
            start = 0L,
            approval = approval,
        )
        val item = swarmAnswerable(block, approval)
        pause.show(item, listOf(item.id))
    }

    @Test
    fun `opening the dialog and replacing its request both hold answers for a moment`() {
        show(approval("first"))
        assertTrue(pause.active)
        assertEquals(ANSWER_PAUSE_OPEN_MS, pause.remainingMs)
        time += ANSWER_PAUSE_OPEN_MS
        assertFalse(pause.active)

        show(approval("second"))
        assertTrue(pause.press().dropped)
        assertEquals(ANSWER_PAUSE_MS, pause.remainingMs)
        time += ANSWER_PAUSE_MS
        assertFalse(pause.press().dropped)
    }

    @Test
    fun `the same request drawn again after opening holds nothing more`() {
        show(approval("first"))
        time += ANSWER_PAUSE_OPEN_MS
        val openCount = pause.count
        repeat(3) { show(approval("first")) }
        assertFalse(pause.active)
        assertEquals(openCount, pause.count)
    }
}
