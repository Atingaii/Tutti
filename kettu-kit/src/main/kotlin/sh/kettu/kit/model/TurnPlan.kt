package sh.kettu.kit.model

/** The plan at the top of a session; [running] while the turn it belongs to works on it. */
data class TurnPlan(val plan: PlanEntry, val running: Boolean)

/**
 * The plan of a session's latest turn, or null when that turn has set none: a prompt after a plan
 * started a turn the plan is no part of. A message sent into the running turn starts no turn.
 *
 * [headPlan] is the latest plan before the first of [entries]. With no prompt after it on the page,
 * its turn is not known, so it is shown but not as running. A finished plan goes with its turn.
 */
fun latestTurnPlan(
    entries: List<ThreadEntry>,
    headPlan: PlanEntry?,
    turnRuns: Boolean,
): TurnPlan? {
    var found: PlanEntry? = null
    for (i in entries.lastIndex downTo 0) {
        val entry = entries[i]
        if (entry is ThreadEntry.Plan) {
            found = entry.entry
            break
        }
        // A message still on its way has started nothing yet.
        if (entry is ThreadEntry.User &&
            entry.entry.steered != true &&
            !entry.id.startsWith(OPTIMISTIC_ENTRY_PREFIX)
        ) {
            return null
        }
    }
    val plan = found ?: headPlan ?: return null
    if (plan.items.isEmpty()) return null
    val running = turnRuns && found != null
    if (!running && plan.items.all { it.status == PlanItem.Status.COMPLETED }) return null
    return TurnPlan(plan, running)
}
