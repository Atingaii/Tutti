package cn.sparkon.tutti.ui.requests

import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_MS
import cn.sparkon.tutti.ui.common.ANSWER_PAUSE_OPEN_MS
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.AnswerableItem
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotDeliveryEntry
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry

class PendingDeliveryDockTest {

    private lateinit var prevLocale: String

    @BeforeEach
    fun setUp() {
        prevLocale = KettuStrings.currentLocale
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = prevLocale
    }

    private fun delivery(
        id: String,
        reqId: String = "breq-$id",
        title: String = "Deliver $id",
        files: Int? = 3,
        added: Int? = 42,
        removed: Int? = 12,
    ): ThreadRequest.BotDelivery = ThreadRequest.BotDelivery(
        BotDeliveryEntry(
            id = id,
            botId = "bot-1",
            requestId = reqId,
            title = title,
            projectName = "KettuApp",
            branch = "fix/$id",
            delivery = BotDelivery(
                summary = "Ready to ship",
                files = files,
                added = added,
                removed = removed,
            ),
        ),
    )

    private fun permission(id: String): ThreadRequest.Permission {
        val perm = PendingPermission(
            requestId = "req-$id",
            options = listOf(
                PendingPermission.Option(id = "allow", name = "Allow", kind = PermissionKind.ALLOW_ONCE),
            ),
        )
        return ThreadRequest.Permission(
            tool = ToolEntry(id = id, title = "run_shell", permission = perm),
            permission = perm,
        )
    }

    private fun question(id: String): ThreadRequest.Questions {
        val perm = PendingPermission(
            requestId = "req-$id",
            questions = listOf(PendingQuestion(question = "Continue?", header = "Question")),
        )
        return ThreadRequest.Questions(
            tool = ToolEntry(id = id, title = "ask", permission = perm),
            permission = perm,
            questions = perm.questions.orEmpty(),
        )
    }

    private fun botWorkApproval(id: String): ThreadRequest.BotWorkRequest = ThreadRequest.BotWorkRequest(
        BotWorkRequestEntry(
            id = id,
            workSessionId = "work-$id",
            toolTitle = "run_shell",
            permission = PendingPermission(requestId = "req-$id"),
        ),
    )

    @Test
    fun `partition separates deliveries out of blocking bottom dock while keeping approvals and excluding inline questions`() {
        val perm = permission("p1")
        val ask = question("q1")
        val work = botWorkApproval("w1")
        val del1 = delivery("d1")
        val del2 = delivery("d2")

        val part = partitionBottomDockRequests(listOf(perm, ask, del1, work, del2))

        assertEquals(listOf(perm, work), part.blockingRequests)
        assertEquals(listOf(del1, del2), part.deliveries)
        assertTrue(perm.usesBlockingBottomDock)
        assertTrue(work.usesBlockingBottomDock)
        assertFalse(ask.usesBlockingBottomDock)
        assertFalse(del1.usesBlockingBottomDock)
    }

    @Test
    fun `delivery dock defaults to collapsed and yields to blocking approval then returns collapsed`() {
        val del1 = delivery("d1")
        val del2 = delivery("d2")

        // Default collapsed when deliveries arrive.
        val initial = reconcileDeliveryDockState(
            deliveries = listOf(del1, del2),
            hasBlockingApproval = false,
            expanded = false,
            selectedId = null,
        )
        assertEquals(
            DeliveryDockUiState(visible = true, expanded = false, activeIndex = 0, selectedId = "d1"),
            initial,
        )

        // User expands and pages to second delivery.
        val expandedSecond = reconcileDeliveryDockState(
            deliveries = listOf(del1, del2),
            hasBlockingApproval = false,
            expanded = true,
            selectedId = "d2",
        )
        assertEquals(
            DeliveryDockUiState(visible = true, expanded = true, activeIndex = 1, selectedId = "d2"),
            expandedSecond,
        )

        // Blocking approval takes priority: delivery dock hides and collapses.
        val duringApproval = reconcileDeliveryDockState(
            deliveries = listOf(del1, del2),
            hasBlockingApproval = true,
            expanded = expandedSecond.expanded,
            selectedId = expandedSecond.selectedId,
        )
        assertFalse(duringApproval.visible)
        assertFalse(duringApproval.expanded)
        assertEquals("d2", duringApproval.selectedId)

        // Approval finishes: collapsed delivery row comes back immediately.
        val afterApproval = reconcileDeliveryDockState(
            deliveries = listOf(del1, del2),
            hasBlockingApproval = false,
            expanded = duringApproval.expanded,
            selectedId = duringApproval.selectedId,
        )
        assertTrue(afterApproval.visible)
        assertFalse(afterApproval.expanded)
        assertEquals(1, afterApproval.activeIndex)
        assertEquals("d2", afterApproval.selectedId)
    }

    @Test
    fun `remote resolution of active delivery advances cleanly and last resolution resets expansion`() {
        val del1 = delivery("d1")
        val del2 = delivery("d2")

        // Active delivery d1 resolved on desktop while d2 remains waiting.
        val afterFirst = reconcileDeliveryDockState(
            deliveries = listOf(del2),
            hasBlockingApproval = false,
            expanded = true,
            selectedId = "d1",
        )
        assertEquals(
            DeliveryDockUiState(visible = true, expanded = true, activeIndex = 0, selectedId = "d2"),
            afterFirst,
        )

        // Remaining delivery d2 resolved on desktop -> hidden & collapsed.
        val afterAll = reconcileDeliveryDockState(
            deliveries = emptyList(),
            hasBlockingApproval = false,
            expanded = afterFirst.expanded,
            selectedId = afterFirst.selectedId,
        )
        assertEquals(
            DeliveryDockUiState(visible = false, expanded = false, activeIndex = 0, selectedId = null),
            afterAll,
        )
    }

    @Test
    fun `expanding delivery dock and shifting deliveries engage AnswerPause protection`() {
        var now = 1_000L
        val pause = AnswerPause(now = { now })
        val del1 = delivery("d1")
        val del2 = delivery("d2")
        val waiting = listOf(del1.answerKey, del2.answerKey)

        // While collapsed, composer stands in place.
        pause.composer(draft = "typing something")
        assertFalse(pause.active)

        // Expanding reveals delivery actions -> brief pause protects against accidental taps.
        pause.show(
            item = AnswerableItem(id = del1.answerKey, mayFollowAnswer = false) { false },
            waiting = waiting,
            keyboardUp = false,
        )
        assertTrue(pause.active)
        val earlyTap = pause.press()
        assertTrue(earlyTap.dropped)

        // After the open hold passes, actions become tappable.
        now += ANSWER_PAUSE_OPEN_MS + 10L
        assertFalse(pause.active)
        assertFalse(pause.press().dropped)

        // User pages from d1 to d2 after settling -> no redundant pause.
        pause.show(
            item = AnswerableItem(id = del2.answerKey, mayFollowAnswer = false) { false },
            waiting = waiting,
            keyboardUp = false,
        )
        assertFalse(pause.active)

        // Delivery d2 resolved on desktop -> d1 shifts into view -> pause engages again.
        pause.show(
            item = AnswerableItem(id = del1.answerKey, mayFollowAnswer = false) { false },
            waiting = listOf(del1.answerKey),
            keyboardUp = false,
        )
        assertTrue(pause.active)

        // After settling, answering d1 on-device with another delivery taking its place still pauses
        // because mayFollowAnswer is false for deliveries.
        now += ANSWER_PAUSE_MS + 10L
        assertFalse(pause.active)
        val del3 = delivery("d3")
        pause.show(
            item = AnswerableItem(id = del1.answerKey, mayFollowAnswer = false) { true },
            waiting = listOf(del1.answerKey, del3.answerKey),
            keyboardUp = false,
        )
        now += ANSWER_PAUSE_MS + 10L
        pause.show(
            item = AnswerableItem(id = del3.answerKey, mayFollowAnswer = false) { false },
            waiting = listOf(del3.answerKey),
            keyboardUp = false,
        )
        assertTrue(pause.active)

        // Collapsing clears pause; re-expanding pauses again.
        pause.composer(draft = "still typing")
        assertFalse(pause.active)
        pause.show(
            item = AnswerableItem(id = del3.answerKey, mayFollowAnswer = false) { false },
            waiting = listOf(del3.answerKey),
            keyboardUp = false,
        )
        assertTrue(pause.active)
    }

    @Test
    fun `formatDeliveryChangeCount shows file count or line stats fallback in EN and ZH`() {
        val withFiles = BotDelivery(files = 4, added = 128, removed = 42)
        val linesOnly = BotDelivery(files = null, added = 19, removed = 5)
        val empty = BotDelivery()

        KettuStrings.currentLocale = "en"
        assertEquals("4 files", formatDeliveryChangeCount(withFiles))
        assertEquals("+19 -5", formatDeliveryChangeCount(linesOnly))
        assertNull(formatDeliveryChangeCount(empty))

        KettuStrings.currentLocale = "zh-CN"
        assertEquals("4 个文件", formatDeliveryChangeCount(withFiles))
        assertEquals("+19 -5", formatDeliveryChangeCount(linesOnly))
    }
}
