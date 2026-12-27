package cn.sparkon.tutti.theme

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TextSizeScaleTest {

    @Test
    fun `default system font scale 1_0 preserves exact step scales after upgrade`() {
        assertEquals(1.00f, resolveEffectiveFontScale(1.0f, null), 0.0001f)
        assertEquals(0.85f, resolveEffectiveFontScale(1.0f, TextSizeStep.XSmall), 0.0001f)
        assertEquals(0.92f, resolveEffectiveFontScale(1.0f, TextSizeStep.Small), 0.0001f)
        assertEquals(0.96f, resolveEffectiveFontScale(1.0f, TextSizeStep.Medium), 0.0001f)
        assertEquals(1.00f, resolveEffectiveFontScale(1.0f, TextSizeStep.Large), 0.0001f)
        assertEquals(1.08f, resolveEffectiveFontScale(1.0f, TextSizeStep.XLarge), 0.0001f)
        assertEquals(1.18f, resolveEffectiveFontScale(1.0f, TextSizeStep.XXLarge), 0.0001f)
        assertEquals(1.30f, resolveEffectiveFontScale(1.0f, TextSizeStep.XXXLarge), 0.0001f)

        assertEquals(100, displayedTextSizePercent(1.0f, null))
        assertEquals(85, displayedTextSizePercent(1.0f, TextSizeStep.XSmall))
        assertEquals(130, displayedTextSizePercent(1.0f, TextSizeStep.XXXLarge))
    }

    @Test
    fun `large system font scale multiplies instead of shrinking and stays readable and bounded`() {
        // System 1.5x: dragging to 100% or 130% must never shrink below 1.5x.
        assertEquals(1.50f, resolveEffectiveFontScale(1.5f, null), 0.0001f)
        assertEquals(150, displayedTextSizePercent(1.5f, null))
        assertEquals(1.50f, resolveEffectiveFontScale(1.5f, TextSizeStep.Large), 0.0001f)
        assertEquals(1.95f, resolveEffectiveFontScale(1.5f, TextSizeStep.XXXLarge), 0.0001f)
        assertEquals(195, displayedTextSizePercent(1.5f, TextSizeStep.XXXLarge))

        // System 2.0x: Follows system displays 200%, 85% stays readable (1.70), 100% stays 2.00,
        // and 130% grows above 2.00 without blowing past the safe upper cap.
        assertEquals(2.00f, resolveEffectiveFontScale(2.0f, null), 0.0001f)
        assertEquals(200, displayedTextSizePercent(2.0f, null))

        val at85 = resolveEffectiveFontScale(2.0f, TextSizeStep.XSmall)
        val at100 = resolveEffectiveFontScale(2.0f, TextSizeStep.Large)
        val at130 = resolveEffectiveFontScale(2.0f, TextSizeStep.XXXLarge)
        assertEquals(1.70f, at85, 0.0001f)
        assertEquals(2.00f, at100, 0.0001f)
        assertTrue(at130 > at100, "130% step at 2.0x system must grow above 2.0x, got $at130")
        assertTrue(at130 <= 2.40f, "130% step at 2.0x system must stay bounded to avoid breaking layout, got $at130")

        // Very small system font scale + XSmall stays above readable minimum floor.
        val tiny = resolveEffectiveFontScale(0.85f, TextSizeStep.XSmall)
        assertTrue(tiny >= 0.75f, "Minimum combined font scale must stay readable, got $tiny")
    }
}
