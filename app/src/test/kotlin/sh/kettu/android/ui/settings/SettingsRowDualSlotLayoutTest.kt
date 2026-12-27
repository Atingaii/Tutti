package cn.sparkon.tutti.ui.settings

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SettingsRowDualSlotLayoutTest {

    @Test
    fun bothSlotsFit_neitherTruncatesAndFullWidthIsUsed() {
        val budgets = computeSettingsRowDualSlotBudgets(
            availableWidth = 320,
            gapPx = 12,
            leftIntrinsicWidth = 64,
            rightIntrinsicWidth = 96,
        )

        assertTrue(budgets.leftMaxWidth >= 64)
        assertTrue(budgets.rightMaxWidth >= 96)
        assertEquals(12, budgets.gapPx)
        assertEquals(320, budgets.leftMaxWidth + budgets.rightMaxWidth + budgets.gapPx)
    }

    @Test
    fun usageRowConflict_shortLeftPreservedInFullLongRightGetsRemainder() {
        // Short title ("用量") + long trailing ("100% · Google Antigravity · work-profile")
        val budgets = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 44,
            rightIntrinsicWidth = 420,
        )

        assertEquals(44, budgets.leftMaxWidth)
        assertEquals(300 - 12 - 44, budgets.rightMaxWidth)
        assertEquals(12, budgets.gapPx)
    }

    @Test
    fun fluidCloudConflict_shortRightPreservedInFullLongLeftGetsRemainder() {
        // Long title + subtitle on left, compact readiness badge ("已允许" / "Allowed") on right
        val budgets = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 460,
            rightIntrinsicWidth = 62,
        )

        assertEquals(62, budgets.rightMaxWidth)
        assertEquals(300 - 12 - 62, budgets.leftMaxWidth)
        assertEquals(12, budgets.gapPx)
    }

    @Test
    fun mediumShorterSlotUnderCap_preservedInFullWithoutTruncation() {
        // usable = 288, 55% cap = 158; shorter left = 150 fits completely under cap
        val budgets = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 150,
            rightIntrinsicWidth = 340,
        )

        assertEquals(150, budgets.leftMaxWidth)
        assertEquals(138, budgets.rightMaxWidth)
    }

    @Test
    fun bothSlotsExceedCap_shorterCappedAt55PercentAndLongerGetsRemaining45Percent() {
        // usable = 288, 55% cap = 158
        val leftShorter = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 220,
            rightIntrinsicWidth = 300,
        )
        assertEquals(158, leftShorter.leftMaxWidth)
        assertEquals(130, leftShorter.rightMaxWidth)

        val rightShorter = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 320,
            rightIntrinsicWidth = 210,
        )
        assertEquals(158, rightShorter.rightMaxWidth)
        assertEquals(130, rightShorter.leftMaxWidth)
    }

    @Test
    fun emptyTrailingOrEmptyLeft_allocatesFullWidthWithoutGapWaste() {
        val noRight = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 260,
            rightIntrinsicWidth = 0,
        )
        assertEquals(300, noRight.leftMaxWidth)
        assertEquals(0, noRight.rightMaxWidth)
        assertEquals(0, noRight.gapPx)

        val noLeft = computeSettingsRowDualSlotBudgets(
            availableWidth = 300,
            gapPx = 12,
            leftIntrinsicWidth = 0,
            rightIntrinsicWidth = 180,
        )
        assertEquals(0, noLeft.leftMaxWidth)
        assertEquals(300, noLeft.rightMaxWidth)
        assertEquals(0, noLeft.gapPx)
    }

    @Test
    fun degenerateZeroOrTinyWidth_clampsSafelyWithoutOverflow() {
        val zero = computeSettingsRowDualSlotBudgets(
            availableWidth = 0,
            gapPx = 12,
            leftIntrinsicWidth = 50,
            rightIntrinsicWidth = 50,
        )
        assertEquals(SettingsRowDualSlotBudgets(0, 0, 0), zero)

        val tiny = computeSettingsRowDualSlotBudgets(
            availableWidth = 8,
            gapPx = 12,
            leftIntrinsicWidth = 50,
            rightIntrinsicWidth = 50,
        )
        assertEquals(0, tiny.leftMaxWidth)
        assertEquals(0, tiny.rightMaxWidth)
        assertEquals(8, tiny.gapPx)
    }
}
