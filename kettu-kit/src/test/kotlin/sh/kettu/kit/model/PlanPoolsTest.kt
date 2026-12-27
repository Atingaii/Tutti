package sh.kettu.kit.model

import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/** `plan-pools.json` is the same file as in Kettu for HarmonyOS, so both apps keep one rule. */
class PlanPoolsTest {
    @Serializable
    private data class Fixture(val now: Double, val cases: List<Case>)

    @Serializable
    private data class Case(val name: String, val limits: List<PlanLimit>, val expected: Expected? = null)

    @Serializable
    private data class Expected(val usedUp: Boolean, val pools: List<Pool>)

    @Serializable
    private data class Pool(val name: String?, val window: String, val percent: Int, val reached: Boolean)

    private val fixture: Fixture = Json { ignoreUnknownKeys = true }.decodeFromString(
        checkNotNull(javaClass.classLoader.getResource("plan-pools.json")).readText(),
    )

    @Test
    fun `a plan is summed up by its pools`() {
        assertTrue(fixture.cases.size > 10)
        for (case in fixture.cases) {
            val actual = case.limits.planSummary(fixture.now)?.let { summary ->
                Expected(
                    usedUp = summary.usedUp,
                    pools = summary.pools.map {
                        Pool(it.name, it.window.limit.window, it.window.percent, it.window.reached)
                    },
                )
            }
            assertEquals(case.expected, actual, case.name)
        }
    }

    @Test
    fun `a plan that is used up comes before one with a pool used up`() {
        fun host(vararg plans: Pair<String, String>) = listOf(
            HostPlanSnapshot(
                hostId = "h",
                agents = plans.map { (agent, case) ->
                    AgentStatus(
                        id = agent,
                        name = agent,
                        state = "ready",
                        limits = fixture.cases.single { it.name == case }.limits,
                    )
                },
            ),
        )
        val used = "the plan's own limit used up"
        val one = "one pool used up"
        assertEquals("b", pickFullestPlanLimit(host("a" to one, "b" to used), fixture.now)?.label)
        assertEquals("a", pickFullestPlanLimit(host("a" to used, "b" to one), fixture.now)?.label)
        assertEquals("b", pickFullestPlanLimit(host("a" to "a plan far from its limit", "b" to one), fixture.now)?.label)
    }
}
