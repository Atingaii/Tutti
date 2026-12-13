package sh.kettu.kit.model

/** Display mode for a plan-limit widget window selection. */
enum class WidgetWindowKind(val rawValue: String) {
    /** Concentric dual rings: outer weekly (7d), inner 5-hour (5h) with 5h headline figure. */
    DUAL("dual"),
    /** 5-hour rolling window only. */
    FIVE_HOUR("5h"),
    /** 7-day weekly window only. */
    WEEKLY("7d"),
    /** Another single window identified by its raw `PlanLimit.window` id (e.g. `monthly`, `annual`). */
    OTHER("other"),
}

/**
 * Self-describing window selection persisted for Plan Limits widget configuration.
 * Encodes an optional model-pool scope (for multi-pool accounts) alongside the window kind.
 */
data class WidgetWindowSelection(
    val scope: String? = null,
    val kind: WidgetWindowKind,
    val windowId: String? = null,
) {
    val effectiveWindowId: String? = if (kind == WidgetWindowKind.OTHER) windowId else null

    /** Canonical stable identifier for persistence. */
    val id: String
        get() {
            val suffix = when (kind) {
                WidgetWindowKind.DUAL -> "dual"
                WidgetWindowKind.FIVE_HOUR -> "5h"
                WidgetWindowKind.WEEKLY -> "7d"
                WidgetWindowKind.OTHER -> "w:${effectiveWindowId.orEmpty()}"
            }
            return if (!scope.isNullOrEmpty()) "scope:$scope|$suffix" else suffix
        }

    companion object {
        val DUAL: WidgetWindowSelection = WidgetWindowSelection(kind = WidgetWindowKind.DUAL)
        val FIVE_HOUR: WidgetWindowSelection = WidgetWindowSelection(kind = WidgetWindowKind.FIVE_HOUR)
        val WEEKLY: WidgetWindowSelection = WidgetWindowSelection(kind = WidgetWindowKind.WEEKLY)

        fun other(windowId: String): WidgetWindowSelection =
            WidgetWindowSelection(kind = WidgetWindowKind.OTHER, windowId = windowId)

        fun scoped(scope: String, kind: WidgetWindowKind, windowId: String? = null): WidgetWindowSelection =
            WidgetWindowSelection(scope = scope, kind = kind, windowId = if (kind == WidgetWindowKind.OTHER) windowId else null)

        /** Reconstructs a selection from its canonical identifier. */
        fun fromId(id: String): WidgetWindowSelection? {
            val scopePart: String?
            val rest: String
            if (id.startsWith("scope:")) {
                val bar = id.lastIndexOf('|')
                if (bar < 0) return null
                val rawScope = id.substring(6, bar)
                if (rawScope.isEmpty()) return null
                scopePart = rawScope
                rest = id.substring(bar + 1)
            } else {
                scopePart = null
                rest = id
            }
            return when (rest) {
                "dual" -> WidgetWindowSelection(scope = scopePart, kind = WidgetWindowKind.DUAL)
                "5h" -> WidgetWindowSelection(scope = scopePart, kind = WidgetWindowKind.FIVE_HOUR)
                "7d" -> WidgetWindowSelection(scope = scopePart, kind = WidgetWindowKind.WEEKLY)
                else -> {
                    if (!rest.startsWith("w:")) return null
                    val rawWindow = rest.removePrefix("w:")
                    if (rawWindow.isEmpty()) return null
                    WidgetWindowSelection(scope = scopePart, kind = WidgetWindowKind.OTHER, windowId = rawWindow)
                }
            }
        }

        /** Concise pool name for picker rows and widget headers (e.g. `"Claude and GPT"` -> `"Claude & GPT"`). */
        fun shortScope(scope: String): String = scope.replace(" and ", " & ")

        /** Compact pool name for narrow multi-pool card columns (e.g. `"Claude and GPT"` -> `"Claude/GPT"`). */
        fun compactScope(scope: String): String = scope.replace(" and ", "/")
    }
}

/** One independent model pool inside a multi-pool account for side-by-side widget rendering. */
data class WidgetPoolSection(
    val scope: String,
    val displayScope: String,
    val windows: List<CardWindow>,
    val weekly: CardWindow?,
    val fiveHour: CardWindow?,
)

/**
 * Deterministic, pool-consistent set of windows resolved for rendering a Plan Limits widget card.
 * Outer and inner rings always originate from the exact same model pool.
 */
data class ResolvedWidgetLimits(
    val scope: String?,
    val mode: WidgetWindowKind,
    val isDual: Boolean,
    val primaryWindow: CardWindow?,
    val outerWindow: CardWindow?,
    val innerWindow: CardWindow?,
    val ringWindows: List<CardWindow>,
    val detailWindows: List<CardWindow>,
    val multiPoolSections: List<WidgetPoolSection>,
    val poolWindows: List<CardWindow>,
) {
    /** Tightest visible window across detail/ring windows (reached first, then highest used percent). */
    val tightestVisibleWindow: CardWindow?
        get() {
            val visible = detailWindows.ifEmpty { ringWindows }
            return visible.maxWithOrNull { a, b ->
                if (a.reached != b.reached) {
                    if (a.reached) 1 else -1
                } else {
                    a.percent.compareTo(b.percent)
                }
            }
        }

    /** True when any visible window is exhausted or at/above [WidgetWindowResolver.HIGH_USAGE_THRESHOLD_PERCENT] (85%). */
    val showsHighBadge: Boolean
        get() {
            val visible = detailWindows.ifEmpty { ringWindows }
            if (visible.any { it.reached || it.level == PlanLimitLevel.BAD }) return true
            val tightest = tightestVisibleWindow ?: return false
            return tightest.level == PlanLimitLevel.WARN && tightest.percent >= WidgetWindowResolver.HIGH_USAGE_THRESHOLD_PERCENT
        }
}

private const val FIVE_HOURS_MS: Double = 5.0 * 3_600_000.0
private const val SEVEN_DAYS_MS: Double = 7.0 * 86_400_000.0

/** True when this window represents a 5-hour rolling quota (plan-wide or scoped). */
val PlanLimit.isFiveHourWindow: Boolean
    get() = lengthMs == FIVE_HOURS_MS

/** True when this window represents a 7-day weekly quota (plan-wide or scoped). */
val PlanLimit.isWeeklyWindow: Boolean
    get() = lengthMs == SEVEN_DAYS_MS

/** Short cycle label safe for tight widget columns (`"5h"`, `"7d"`, `"30d"`, `"1y"`). */
val PlanLimit.widgetBriefLabel: String
    get() = when {
        isFiveHourWindow -> "5h"
        isWeeklyWindow -> "7d"
        window == "monthly" -> "30d"
        window == "annual" -> "1y"
        else -> label
    }

/**
 * Resolves cascading widget window options and pool-consistent ring/detail windows for a list of
 * [PlanLimit] entries belonging to a single account.
 */
object WidgetWindowResolver {
    /** Used percentage threshold at which Plan Limits widgets surface the High badge (matching iOS PR #222). */
    const val HIGH_USAGE_THRESHOLD_PERCENT: Int = 85

    private val defaultOptions = listOf(
        WidgetWindowSelection.DUAL,
        WidgetWindowSelection.FIVE_HOUR,
        WidgetWindowSelection.WEEKLY,
    )

    /** Returns dynamic window choices tailored to this account's actual quota structure. */
    fun windowOptions(limits: List<PlanLimit>, now: Double): List<WidgetWindowSelection> {
        val groups = limits.cardGroups(now)
        if (groups.isEmpty()) return defaultOptions

        val planGroup = groups.firstOrNull { it.scope == null }
        if (planGroup != null) {
            return optionsForPool(planGroup.windows, scope = null).ifEmpty { defaultOptions }
        }

        val choices = mutableListOf<WidgetWindowSelection>()
        for (group in groups) {
            val scope = group.scope ?: continue
            choices.addAll(optionsForPool(group.windows, scope = scope))
        }
        return choices.ifEmpty { defaultOptions }
    }

    /** First (recommended) window option for an account's limits. */
    fun defaultWindow(limits: List<PlanLimit>, now: Double): WidgetWindowSelection =
        windowOptions(limits, now).firstOrNull() ?: WidgetWindowSelection.DUAL

    /** Resolves deterministic, same-pool windows for rendering a Plan Limits widget card. */
    fun resolve(
        limits: List<PlanLimit>,
        selection: WidgetWindowSelection?,
        now: Double,
    ): ResolvedWidgetLimits {
        val groups = limits.cardGroups(now)
        val planGroup = groups.firstOrNull { it.scope == null }
        val scopedGroups = groups.filter { it.scope != null }
        val isMultiPoolAccount = planGroup == null && scopedGroups.size >= 2

        val requestedKind = selection?.kind ?: WidgetWindowKind.DUAL
        val requestedScope = selection?.scope

        val targetGroup: CardGroup?
        val pinnedScope: Boolean
        val matchedScope = if (requestedScope != null) groups.firstOrNull { it.scope == requestedScope } else null
        when {
            matchedScope != null -> {
                targetGroup = matchedScope
                pinnedScope = true
            }
            planGroup != null -> {
                targetGroup = planGroup
                pinnedScope = false
            }
            scopedGroups.isNotEmpty() -> {
                targetGroup = pickTightestPool(scopedGroups, requestedKind) ?: scopedGroups.first()
                pinnedScope = false
            }
            else -> {
                targetGroup = groups.firstOrNull()
                pinnedScope = false
            }
        }

        val poolWindows = targetGroup?.windows.orEmpty()
        val weekly = poolWindows.firstOrNull { it.limit.isWeeklyWindow }
        val fiveHour = poolWindows.firstOrNull { it.limit.isFiveHourWindow }

        val multiPools = if (isMultiPoolAccount && !pinnedScope) {
            scopedGroups.take(2).mapNotNull { group ->
                val scope = group.scope ?: return@mapNotNull null
                val w7 = group.windows.firstOrNull { it.limit.isWeeklyWindow }
                val w5 = group.windows.firstOrNull { it.limit.isFiveHourWindow }
                val ordered = listOfNotNull(w7, w5)
                val rings = ordered.ifEmpty { group.windows.take(2) }
                WidgetPoolSection(
                    scope = scope,
                    displayScope = WidgetWindowSelection.compactScope(scope),
                    windows = rings,
                    weekly = w7,
                    fiveHour = w5,
                )
            }
        } else {
            emptyList()
        }

        return when (requestedKind) {
            WidgetWindowKind.DUAL -> {
                if (weekly != null && fiveHour != null) {
                    ResolvedWidgetLimits(
                        scope = targetGroup?.scope,
                        mode = WidgetWindowKind.DUAL,
                        isDual = true,
                        primaryWindow = fiveHour,
                        outerWindow = weekly,
                        innerWindow = fiveHour,
                        ringWindows = listOf(weekly, fiveHour),
                        detailWindows = listOf(weekly, fiveHour),
                        multiPoolSections = multiPools,
                        poolWindows = poolWindows,
                    )
                } else if (poolWindows.size >= 2) {
                    val outer = poolWindows[0]
                    val inner = poolWindows[1]
                    ResolvedWidgetLimits(
                        scope = targetGroup?.scope,
                        mode = WidgetWindowKind.DUAL,
                        isDual = true,
                        primaryWindow = inner,
                        outerWindow = outer,
                        innerWindow = inner,
                        ringWindows = listOf(outer, inner),
                        detailWindows = listOf(outer, inner),
                        multiPoolSections = multiPools,
                        poolWindows = poolWindows,
                    )
                } else {
                    val sole = poolWindows.firstOrNull()
                    val fallbackMode = when {
                        sole == null -> WidgetWindowKind.DUAL
                        sole.limit.isFiveHourWindow -> WidgetWindowKind.FIVE_HOUR
                        sole.limit.isWeeklyWindow -> WidgetWindowKind.WEEKLY
                        else -> WidgetWindowKind.OTHER
                    }
                    ResolvedWidgetLimits(
                        scope = targetGroup?.scope,
                        mode = fallbackMode,
                        isDual = false,
                        primaryWindow = sole,
                        outerWindow = null,
                        innerWindow = null,
                        ringWindows = listOfNotNull(sole),
                        detailWindows = listOfNotNull(sole),
                        multiPoolSections = multiPools,
                        poolWindows = poolWindows,
                    )
                }
            }
            WidgetWindowKind.FIVE_HOUR -> {
                val picked = fiveHour ?: poolWindows.firstOrNull()
                val effective = when {
                    picked?.limit?.isFiveHourWindow == true -> WidgetWindowKind.FIVE_HOUR
                    picked?.limit?.isWeeklyWindow == true -> WidgetWindowKind.WEEKLY
                    else -> WidgetWindowKind.OTHER
                }
                ResolvedWidgetLimits(
                    scope = targetGroup?.scope,
                    mode = effective,
                    isDual = false,
                    primaryWindow = picked,
                    outerWindow = null,
                    innerWindow = null,
                    ringWindows = listOfNotNull(picked),
                    detailWindows = listOfNotNull(picked),
                    multiPoolSections = multiPools,
                    poolWindows = poolWindows,
                )
            }
            WidgetWindowKind.WEEKLY -> {
                val picked = weekly ?: poolWindows.firstOrNull()
                val effective = when {
                    picked?.limit?.isWeeklyWindow == true -> WidgetWindowKind.WEEKLY
                    picked?.limit?.isFiveHourWindow == true -> WidgetWindowKind.FIVE_HOUR
                    else -> WidgetWindowKind.OTHER
                }
                ResolvedWidgetLimits(
                    scope = targetGroup?.scope,
                    mode = effective,
                    isDual = false,
                    primaryWindow = picked,
                    outerWindow = null,
                    innerWindow = null,
                    ringWindows = listOfNotNull(picked),
                    detailWindows = listOfNotNull(picked),
                    multiPoolSections = multiPools,
                    poolWindows = poolWindows,
                )
            }
            WidgetWindowKind.OTHER -> {
                val targetId = selection?.effectiveWindowId
                val picked = poolWindows.firstOrNull { it.limit.window == targetId } ?: poolWindows.firstOrNull()
                ResolvedWidgetLimits(
                    scope = targetGroup?.scope,
                    mode = WidgetWindowKind.OTHER,
                    isDual = false,
                    primaryWindow = picked,
                    outerWindow = null,
                    innerWindow = null,
                    ringWindows = listOfNotNull(picked),
                    detailWindows = listOfNotNull(picked),
                    multiPoolSections = multiPools,
                    poolWindows = poolWindows,
                )
            }
        }
    }

    private fun optionsForPool(windows: List<CardWindow>, scope: String?): List<WidgetWindowSelection> {
        val has5h = windows.any { it.limit.isFiveHourWindow }
        val has7d = windows.any { it.limit.isWeeklyWindow }
        return when {
            has5h && has7d -> listOf(
                WidgetWindowSelection(scope = scope, kind = WidgetWindowKind.DUAL),
                WidgetWindowSelection(scope = scope, kind = WidgetWindowKind.FIVE_HOUR),
                WidgetWindowSelection(scope = scope, kind = WidgetWindowKind.WEEKLY),
            )
            has5h -> listOf(WidgetWindowSelection(scope = scope, kind = WidgetWindowKind.FIVE_HOUR))
            has7d -> listOf(WidgetWindowSelection(scope = scope, kind = WidgetWindowKind.WEEKLY))
            windows.isNotEmpty() -> listOf(
                WidgetWindowSelection(
                    scope = scope,
                    kind = WidgetWindowKind.OTHER,
                    windowId = windows.first().limit.window,
                ),
            )
            else -> emptyList()
        }
    }

    private fun pickTightestPool(groups: List<CardGroup>, kind: WidgetWindowKind): CardGroup? {
        fun score(group: CardGroup): Pair<Int, Int> {
            val candidate = when (kind) {
                WidgetWindowKind.FIVE_HOUR, WidgetWindowKind.DUAL ->
                    group.windows.firstOrNull { it.limit.isFiveHourWindow } ?: group.windows.firstOrNull()
                WidgetWindowKind.WEEKLY ->
                    group.windows.firstOrNull { it.limit.isWeeklyWindow } ?: group.windows.firstOrNull()
                WidgetWindowKind.OTHER ->
                    group.windows.maxWithOrNull { a, b ->
                        if (a.reached != b.reached) {
                            if (a.reached) 1 else -1
                        } else {
                            a.percent.compareTo(b.percent)
                        }
                    }
            } ?: return 0 to -1
            return (if (candidate.reached) 1 else 0) to candidate.percent
        }

        return groups.maxWithOrNull { a, b ->
            val sa = score(a)
            val sb = score(b)
            if (sa.first != sb.first) sa.first.compareTo(sb.first) else sa.second.compareTo(sb.second)
        }
    }
}
