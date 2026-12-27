package cn.sparkon.tutti.ui.usage

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.FullestPlanLimit
import sh.kettu.kit.model.PlanPool
import sh.kettu.kit.model.isFiveHourWindow
import sh.kettu.kit.model.isWeeklyWindow

/** Whose limit it is: the plan's name alone, or with the pool when only that one is meant. */
internal fun planPoolSubject(plan: String, pool: PlanPool): String =
    pool.name?.let { "$plan · $it" } ?: plan

/** What is used up: the whole plan, or the pool and the window of it. */
internal fun planUsedUpText(fullest: FullestPlanLimit): String {
    val lead = fullest.summary.lead
    if (fullest.summary.usedUp) return KettuStrings.tf("%@ plan limit reached", fullest.label)
    // A provider's window has the provider in front of its id.
    val limit = lead.window.limit.let { it.copy(window = it.window.substringAfter(':')) }
    val key = when {
        limit.isFiveHourWindow -> "%@ 5-hour limit used up"
        limit.isWeeklyWindow -> "%@ weekly limit used up"
        limit.window == "monthly" -> "%@ monthly limit used up"
        else -> "%@ limit used up"
    }
    return KettuStrings.tf(key, planPoolSubject(fullest.label, lead))
}
