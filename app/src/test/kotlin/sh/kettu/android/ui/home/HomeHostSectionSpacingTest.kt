package cn.sparkon.tutti.ui.home

import androidx.compose.ui.unit.dp
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.math.abs

class HomeHostSectionSpacingTest {

    @Test
    fun `first and subsequent computer headers keep identical symmetric inner padding and outer section gap`() {
        val first = HomeHostSectionSpacing.headerMetrics(isFirst = true)
        val second = HomeHostSectionSpacing.headerMetrics(isFirst = false)

        assertEquals(0.dp, first.outerTopGap)
        assertTrue(second.outerTopGap > 0.dp)
        assertEquals(first.minRowHeight, second.minRowHeight)
        assertEquals(first.contentTopPadding, first.contentBottomPadding)
        assertEquals(second.contentTopPadding, second.contentBottomPadding)
        assertEquals(first.contentTopPadding, second.contentTopPadding)
        assertEquals(first.contentBottomPadding, second.contentBottomPadding)
    }

    @Test
    fun `collapsed host spacing is identical between first-to-second and second-to-third hosts across font scales`() {
        for (textHeightDp in listOf(16f, 18f, 24f, 34f)) {
            val firstToSecond = HomeHostSectionSpacing.measureVisualGapDp(
                precedingIsFirst = true,
                precedingTail = HomeHostSectionTail.COLLAPSED,
                headerTextHeightDp = textHeightDp,
            )
            val secondToThird = HomeHostSectionSpacing.measureVisualGapDp(
                precedingIsFirst = false,
                precedingTail = HomeHostSectionTail.COLLAPSED,
                headerTextHeightDp = textHeightDp,
            )
            assertEquals(
                firstToSecond,
                secondToThird,
                0.001f,
                "Collapsed host gap drifted at textHeightDp=$textHeightDp",
            )
        }
    }

    @Test
    fun `spacing before the next computer is consistent across collapsed, populated, empty, and offline sections`() {
        for (textHeightDp in listOf(18f, 34f)) {
            val collapsedGap = HomeHostSectionSpacing.measureVisualGapDp(
                precedingIsFirst = false,
                precedingTail = HomeHostSectionTail.COLLAPSED,
                headerTextHeightDp = textHeightDp,
            )
            val emptyOrOfflineGap = HomeHostSectionSpacing.measureVisualGapDp(
                precedingIsFirst = false,
                precedingTail = HomeHostSectionTail.EMPTY_OR_OFFLINE_HINT,
                headerTextHeightDp = textHeightDp,
            )
            val populatedGap = HomeHostSectionSpacing.measureVisualGapDp(
                precedingIsFirst = false,
                precedingTail = HomeHostSectionTail.DRILLDOWN_PROJECT,
                headerTextHeightDp = textHeightDp,
            )

            assertEquals(
                collapsedGap,
                emptyOrOfflineGap,
                0.001f,
                "Collapsed vs empty/offline gap mismatch at textHeightDp=$textHeightDp",
            )
            assertTrue(
                abs(populatedGap - collapsedGap) <= 1.0f,
                "Populated ($populatedGap) vs collapsed ($collapsedGap) gap diverged at textHeightDp=$textHeightDp",
            )
        }
    }
}
