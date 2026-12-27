package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** The widths are estimates for the labels at a font size of 200% on a screen 412 dp wide, in dp. */
class AnswerRowTest {
    private val gap = 8
    private val available = 380

    private fun arrange(natural: List<Int>, main: Int = natural.lastIndex, weights: List<Float> = natural.map { 0f }) =
        arrangeAnswers(natural, weights, main, gap, available)

    private fun order(rows: List<List<AnswerSlot>>) = rows.map { row -> row.map { it.index } }

    private fun assertWhole(natural: List<Int>, rows: List<List<AnswerSlot>>) {
        assertEquals(natural.indices.toList(), rows.flatten().map { it.index }.sorted())
        for (row in rows) {
            var end = -gap
            for (slot in row) {
                assertTrue(slot.x >= end + gap, "$slot starts inside the one before it")
                assertTrue(slot.width >= minOf(natural[slot.index], available), "$slot cuts its label")
                end = slot.x + slot.width
            }
            assertTrue(end <= available, "$row is wider than the screen")
        }
    }

    @Test
    fun `answers that do not fit go on to further rows, the main one first`() {
        // Later, Deny, Always allow, Allow once.
        val english = listOf(96, 92, 176, 160)
        val permission = arrange(english)
        assertWhole(english, permission)
        assertEquals(listOf(listOf(3, 2), listOf(1, 0)), order(permission))

        // 暂不处理, 拒绝, 始终允许, 允许一次.
        val chinese = listOf(126, 74, 126, 126)
        val permissionChinese = arrange(chinese)
        assertWhole(chinese, permissionChinese)
        assertEquals(listOf(listOf(3, 2, 1), listOf(0)), order(permissionChinese))

        // Later, Request changes, Approve plan.
        val plan = listOf(96, 230, 186)
        assertWhole(plan, arrange(plan))
        assertEquals(listOf(listOf(2), listOf(1, 0)), order(arrange(plan)))

        // Decline, Allow once, Always allow, with a share of the room each.
        val access = listOf(110, 160, 176)
        val asked = arrange(access, main = 1, weights = listOf(0f, 1f, 1f))
        assertWhole(access, asked)
        assertEquals(listOf(listOf(1, 2), listOf(0)), order(asked))

        // Push PR, Merge, Discard keep their order, as the main one leads it already.
        assertEquals(listOf(listOf(0, 1), listOf(2)), order(arrange(listOf(150, 110, 130), main = 0)))
    }

    @Test
    fun `answers that fit stay in one row`() {
        val natural = listOf(60, 57, 100, 92)
        assertEquals(
            listOf(AnswerSlot(0, 0, 60), AnswerSlot(1, 68, 57), AnswerSlot(2, 133, 100), AnswerSlot(3, 288, 92)),
            arrange(natural).single(),
        )
        // Deny and Allow: Deny first, and the room shared by weight.
        assertEquals(
            listOf(AnswerSlot(0, 0, 155), AnswerSlot(1, 163, 217)),
            arrangeAnswers(listOf(74, 90), listOf(1f, 1.4f), 1, gap, available).single(),
        )
    }

    @Test
    fun `a share too small for a label gives way to it`() {
        val natural = listOf(60, 250)
        val rows = arrange(natural, weights = listOf(1f, 1f))
        assertWhole(natural, rows)
        assertEquals(listOf(AnswerSlot(0, 0, 122), AnswerSlot(1, 130, 250)), rows.single())
    }

    @Test
    fun `a label wider than the screen has a row of its own`() {
        val natural = listOf(90, 600)
        val rows = arrange(natural)
        assertWhole(natural, rows)
        assertEquals(listOf(AnswerSlot(1, 0, 380)), rows.first())
    }
}
