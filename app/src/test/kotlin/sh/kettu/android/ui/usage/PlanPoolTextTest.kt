package cn.sparkon.tutti.ui.usage

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.settings.pickFullestPlanLimit
import cn.sparkon.tutti.widget.WidgetPlanAccount
import cn.sparkon.tutti.widget.resolveWidgetLimitCard
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.HostPlanSnapshot
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PlanLimitDisplayMode

/** The preview and the widgets say which pool of a plan is used up. */
class PlanPoolTextTest {
    private val previousLocale = KettuStrings.currentLocale

    @BeforeEach
    fun setUp() {
        KettuStrings.currentLocale = "en"
    }

    @AfterEach
    fun tearDown() {
        KettuStrings.currentLocale = previousLocale
    }

    private val now = 1_800_000_000_000L

    private fun limit(window: String, label: String, used: Double) =
        PlanLimit(window = window, label = label, usedPercent = used, resetsAt = now + 86_400_000.0)

    private fun pools(claude: Double, gemini: Double) = listOf(
        limit("seven_day_gemini_models", "Weekly · Gemini Models", gemini),
        limit("seven_day_claude_and_gpt_models", "Weekly · Claude and GPT models", claude),
    )

    private fun agent(limits: List<PlanLimit>) =
        AgentStatus(id = "antigravity", name = "Antigravity", state = "ready", limits = limits)

    @Test
    fun `the preview has a ring for each pool`() {
        fun preview(limits: List<PlanLimit>, mode: PlanLimitDisplayMode) = pickFullestPlanLimit(
            hosts = listOf(HostPlanSnapshot("h", listOf(agent(limits)))),
            displayMode = mode,
            nowMs = now.toDouble(),
        ).map { it.label }

        val two = pools(claude = 100.0, gemini = 40.0)
        assertEquals(listOf("100% · Claude/GPT", "40% · Gemini"), preview(two, PlanLimitDisplayMode.USED))
        assertEquals(listOf("0% left · Claude/GPT", "60% left · Gemini"), preview(two, PlanLimitDisplayMode.LEFT))
        assertEquals(
            listOf("30% · Antigravity"),
            preview(listOf(limit("seven_day", "Weekly", 30.0)), PlanLimitDisplayMode.USED),
        )
    }

    @Test
    fun `a widget says a plan is full only when every pool is used up`() {
        fun card(limits: List<PlanLimit>) = resolveWidgetLimitCard(
            WidgetPlanAccount(name = "Antigravity", windowLabel = "Weekly", percent = 0, limits = limits),
            PlanLimitDisplayMode.USED,
            now.toDouble(),
        )

        val one = card(pools(claude = 100.0, gemini = 40.0))
        assertFalse(one.isReached)
        assertEquals("Claude/GPT", one.leadPool)
        assertEquals(listOf("Claude/GPT" to 100, "Gemini" to 40), one.detailRows.map { it.label to it.usedPercent })
        assertEquals(listOf(100, 40), one.rings.map { it.usedPercent })
        assertTrue(card(pools(claude = 100.0, gemini = 100.0)).isReached)
    }
}
