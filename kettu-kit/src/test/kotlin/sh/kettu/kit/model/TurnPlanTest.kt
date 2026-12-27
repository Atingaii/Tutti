package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test

class TurnPlanTest {
    private fun plan(id: String, vararg statuses: PlanItem.Status) =
        PlanEntry(id, statuses.mapIndexed { i, status -> PlanItem(content = "Step $i", status = status) })

    private val unfinished = plan("p", PlanItem.Status.IN_PROGRESS, PlanItem.Status.PENDING)
    private val finished = plan("done", PlanItem.Status.COMPLETED)

    private fun prompt(id: String, steered: Boolean? = null) =
        ThreadEntry.User(UserEntry(id = id, content = emptyList(), steered = steered))

    @Test
    fun `the plan of the turn that runs is shown as running`() {
        assertEquals(
            TurnPlan(unfinished, running = true),
            latestTurnPlan(listOf(prompt("u1"), ThreadEntry.Plan(unfinished)), null, turnRuns = true),
        )
    }

    @Test
    fun `a plan an earlier turn left unfinished is not this turn's`() {
        val entries = listOf(prompt("u1"), ThreadEntry.Plan(unfinished), prompt("u2"))
        assertNull(latestTurnPlan(entries, null, turnRuns = true))
        assertNull(latestTurnPlan(entries, null, turnRuns = false))
        assertNull(latestTurnPlan(listOf(prompt("u2")), unfinished, turnRuns = true))
    }

    @Test
    fun `a plan carried into the new turn is that turn's`() {
        val carried = plan("carried", PlanItem.Status.IN_PROGRESS)
        val entries = listOf(prompt("u1"), ThreadEntry.Plan(unfinished), prompt("u2"), ThreadEntry.Plan(carried))
        assertEquals(TurnPlan(carried, running = true), latestTurnPlan(entries, null, turnRuns = true))
    }

    @Test
    fun `a message sent into the turn, or still on its way, starts no turn`() {
        val entries = listOf(
            prompt("u1"),
            ThreadEntry.Plan(unfinished),
            prompt("u2", steered = true),
            prompt("${OPTIMISTIC_ENTRY_PREFIX}1"),
        )
        assertEquals(TurnPlan(unfinished, running = true), latestTurnPlan(entries, null, turnRuns = true))
    }

    @Test
    fun `a plan before the page is shown but not as running when its turn is not known`() {
        assertEquals(TurnPlan(unfinished, running = false), latestTurnPlan(emptyList(), unfinished, turnRuns = true))
    }

    @Test
    fun `once the turn ended an unfinished plan stays and a finished one goes`() {
        fun entries(plan: PlanEntry) = listOf(prompt("u1"), ThreadEntry.Plan(plan))
        assertEquals(TurnPlan(unfinished, running = false), latestTurnPlan(entries(unfinished), null, turnRuns = false))
        assertNull(latestTurnPlan(entries(finished), null, turnRuns = false))
        assertEquals(TurnPlan(finished, running = true), latestTurnPlan(entries(finished), null, turnRuns = true))
    }
}
