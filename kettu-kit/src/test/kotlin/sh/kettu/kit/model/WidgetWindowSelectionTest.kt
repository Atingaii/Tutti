package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class WidgetWindowSelectionTest {
    private val now = 1_700_000_000_000.0

    private fun limit(
        window: String,
        label: String,
        usedPercent: Double,
        state: PlanLimit.State = PlanLimit.State.OK,
        models: List<String>? = null,
    ) = PlanLimit(
        window = window,
        label = label,
        usedPercent = usedPercent,
        resetsAt = now + 3_600_000.0,
        state = state,
        observedAt = now,
        models = models,
    )

    @Test
    fun `selection ids round-trip cleanly across plain and scoped windows`() {
        val cases = listOf(
            WidgetWindowSelection.DUAL to "dual",
            WidgetWindowSelection.FIVE_HOUR to "5h",
            WidgetWindowSelection.WEEKLY to "7d",
            WidgetWindowSelection.other("monthly") to "w:monthly",
            WidgetWindowSelection.scoped("Claude and GPT", WidgetWindowKind.DUAL) to "scope:Claude and GPT|dual",
            WidgetWindowSelection.scoped("Gemini Pro", WidgetWindowKind.FIVE_HOUR) to "scope:Gemini Pro|5h",
            WidgetWindowSelection.scoped("Gemini Pro", WidgetWindowKind.OTHER, "annual") to "scope:Gemini Pro|w:annual",
        )
        for ((sel, expectedId) in cases) {
            assertEquals(expectedId, sel.id)
            assertEquals(sel, WidgetWindowSelection.fromId(expectedId))
        }
        assertNull(WidgetWindowSelection.fromId("scope:|dual"))
        assertNull(WidgetWindowSelection.fromId("scope:MissingPipe"))
        assertNull(WidgetWindowSelection.fromId("w:"))
        assertNull(WidgetWindowSelection.fromId("unknown"))
    }

    @Test
    fun `dual window resolution places weekly outer and five-hour inner from the same pool`() {
        val limits = listOf(
            limit(window = "five_hour", label = "5-hour", usedPercent = 29.0),
            limit(window = "seven_day", label = "7-day", usedPercent = 72.0),
        )
        val resolved = WidgetWindowResolver.resolve(limits, WidgetWindowSelection.DUAL, now)
        assertTrue(resolved.isDual)
        assertEquals("7d", resolved.outerWindow?.limit?.widgetBriefLabel)
        assertEquals("5h", resolved.innerWindow?.limit?.widgetBriefLabel)
        assertEquals("5h", resolved.primaryWindow?.limit?.widgetBriefLabel)
        assertEquals(listOf("7d", "5h"), resolved.ringWindows.map { it.limit.widgetBriefLabel })
    }

    @Test
    fun `showsHighBadge triggers at 85 percent warn or bad or reached`() {
        val below85 = WidgetWindowResolver.resolve(
            listOf(limit(window = "five_hour", label = "5-hour", usedPercent = 84.0)),
            WidgetWindowSelection.FIVE_HOUR,
            now,
        )
        assertFalse(below85.showsHighBadge)

        val at85 = WidgetWindowResolver.resolve(
            listOf(limit(window = "five_hour", label = "5-hour", usedPercent = 85.0)),
            WidgetWindowSelection.FIVE_HOUR,
            now,
        )
        assertTrue(at85.showsHighBadge)

        val reached = WidgetWindowResolver.resolve(
            listOf(limit(window = "five_hour", label = "5-hour", usedPercent = 100.0, state = PlanLimit.State.REACHED)),
            WidgetWindowSelection.FIVE_HOUR,
            now,
        )
        assertTrue(reached.showsHighBadge)
    }

    @Test
    fun `multi-pool account picks tightest pool by default and respects pinned scope`() {
        val limits = listOf(
            limit(window = "five_hour_gemini_pro", label = "5-hour · Gemini Pro", usedPercent = 30.0),
            limit(window = "seven_day_gemini_pro", label = "7-day · Gemini Pro", usedPercent = 40.0),
            limit(window = "five_hour_claude_gpt", label = "5-hour · Claude and GPT", usedPercent = 88.0),
            limit(window = "seven_day_claude_gpt", label = "7-day · Claude and GPT", usedPercent = 50.0),
        )
        val auto = WidgetWindowResolver.resolve(limits, null, now)
        assertEquals("Claude and GPT", auto.scope)
        assertTrue(auto.showsHighBadge)
        assertEquals(2, auto.multiPoolSections.size)

        val pinned = WidgetWindowResolver.resolve(
            limits,
            WidgetWindowSelection.scoped("Gemini Pro", WidgetWindowKind.FIVE_HOUR),
            now,
        )
        assertEquals("Gemini Pro", pinned.scope)
        assertFalse(pinned.showsHighBadge)
        assertTrue(pinned.multiPoolSections.isEmpty())
    }
}
