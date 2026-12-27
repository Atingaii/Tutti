package cn.sparkon.tutti.ui.usage

import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.model.BreakdownRow
import sh.kettu.kit.model.DayTotal
import sh.kettu.kit.model.RestRow
import sh.kettu.kit.model.UsageCalendar
import sh.kettu.kit.model.UsageMetric
import sh.kettu.kit.model.UsageScope
import kotlin.math.roundToInt
import kotlin.math.roundToLong

/**
 * Computed presentation metrics for a single breakdown row under one consistent unit.
 *
 * When viewing cost, rows without pricing (`row.value == null`) remain explicitly unpriced with
 * `metricValue = null`, `share = null`, and zero bar/donut fractions so token counts are never
 * mixed into dollar sums or percentages.
 */
internal data class BreakdownEntryMetrics(
    val row: BreakdownRow,
    val metricValue: Double?,
    val isUnpriced: Boolean,
    val share: Double?,
    val barRelativeToMax: Float,
    val barRelativeToTotal: Float,
)

/**
 * Aggregated metrics for a breakdown card (agents, models, or projects).
 */
internal data class BreakdownCardMetrics(
    val kind: UsageMetric.Kind,
    val entries: List<BreakdownEntryMetrics>,
    val knownTotal: Double,
    val knownMax: Double,
    val pricedRowCount: Int,
    val unpricedRowCount: Int,
    val hasPartialCostCoverage: Boolean,
    val hasNoCostData: Boolean,
)

/**
 * A single visible slice in the agent breakdown donut chart.
 * Only priced entries with a strictly positive value produce a slice.
 */
internal data class BreakdownDonutSlice(
    val rowIndex: Int,
    val key: String,
    val value: Double,
    val share: Double,
    val sweepDegrees: Float,
)

/**
 * Computes consistent totals, shares, and bar fractions for breakdown rows without falling back
 * missing cost values to token counts.
 */
internal fun computeBreakdownMetrics(
    rows: List<BreakdownRow>,
    metric: UsageMetric,
    scope: UsageScope,
    hasUnpricedTokensInScope: Boolean = false,
): BreakdownCardMetrics {
    val kind = metric.kind(scope)
    val isCost = kind == UsageMetric.Kind.COST

    val resolvedValues = rows.map { row ->
        when (kind) {
            UsageMetric.Kind.COST -> row.value?.takeIf { it.isFinite() }?.coerceAtLeast(0.0)
            UsageMetric.Kind.TOKENS -> (row.value?.takeIf { it.isFinite() } ?: row.total.toDouble()).coerceAtLeast(0.0)
            UsageMetric.Kind.REQUESTS, UsageMetric.Kind.TURNS ->
                (row.value?.takeIf { it.isFinite() } ?: 0.0).coerceAtLeast(0.0)
        }
    }

    val knownTotal = resolvedValues.sumOf { it ?: 0.0 }
    val knownMax = resolvedValues.filterNotNull().maxOrNull() ?: 0.0
    val pricedRowCount = resolvedValues.count { it != null }
    val unpricedRowCount = resolvedValues.count { it == null }

    val entries = rows.mapIndexed { idx, row ->
        val value = resolvedValues[idx]
        val isUnpriced = isCost && value == null
        val share = if (!isUnpriced && value != null && knownTotal > 0.0) {
            (value / knownTotal).coerceIn(0.0, 1.0)
        } else {
            null
        }
        val barRelativeToMax = if (!isUnpriced && value != null && value > 0.0 && knownMax > 0.0) {
            (value / knownMax).toFloat().coerceIn(0f, 1f)
        } else {
            0f
        }
        val barRelativeToTotal = if (!isUnpriced && value != null && value > 0.0 && knownTotal > 0.0) {
            (value / knownTotal).toFloat().coerceIn(0f, 1f)
        } else {
            0f
        }
        BreakdownEntryMetrics(
            row = row,
            metricValue = value,
            isUnpriced = isUnpriced,
            share = share,
            barRelativeToMax = barRelativeToMax,
            barRelativeToTotal = barRelativeToTotal,
        )
    }

    val hasPartialCostCoverage = isCost && knownTotal > 0.0 && (unpricedRowCount > 0 || hasUnpricedTokensInScope)
    val hasNoCostData = isCost && rows.isNotEmpty() && knownTotal <= 0.0

    return BreakdownCardMetrics(
        kind = kind,
        entries = entries,
        knownTotal = knownTotal,
        knownMax = knownMax,
        pricedRowCount = pricedRowCount,
        unpricedRowCount = unpricedRowCount,
        hasPartialCostCoverage = hasPartialCostCoverage,
        hasNoCostData = hasNoCostData,
    )
}

/**
 * Builds donut chart slices strictly from priced, positive-value entries so unpriced rows
 * never contribute tokens as angles.
 */
internal fun computeDonutSlices(metrics: BreakdownCardMetrics): List<BreakdownDonutSlice> {
    if (metrics.knownTotal <= 0.0) return emptyList()
    return metrics.entries.mapIndexedNotNull { index, entry ->
        val value = entry.metricValue
        if (entry.isUnpriced || value == null || value <= 0.0) {
            null
        } else {
            val share = (value / metrics.knownTotal).coerceIn(0.0, 1.0)
            BreakdownDonutSlice(
                rowIndex = index,
                key = entry.row.key,
                value = value,
                share = share,
                sweepDegrees = (share * 360.0).toFloat(),
            )
        }
    }
}

/**
 * Computes heatmap quartiles strictly in the selected metric without falling back missing cost
 * days to token counts.
 */
internal fun computeHeatLevels(
    days: List<DayTotal>,
    metric: UsageMetric,
    scope: UsageScope,
): List<Int> = UsageCalendar.heatLevels(
    days.map { day ->
        metric.value(day.parts, scope)
            ?.takeIf { it.isFinite() }
            ?.coerceAtLeast(0.0)
            ?: 0.0
    },
)

/**
 * Resolves the overview card cost estimate without borrowing unfiltered global totals when a
 * filtered view or already-loaded summary has no pricing data.
 */
internal fun resolveOverviewCost(
    partsCost: Double?,
    figuresTokens: Long,
    rangeTotalCost: Double?,
    hasAgentFilter: Boolean,
    scope: UsageScope,
): Double? {
    val canFallbackToRangeTotal = !hasAgentFilter && scope == UsageScope.COMPUTER && figuresTokens == 0L
    return if (canFallbackToRangeTotal) {
        partsCost ?: rangeTotalCost
    } else {
        partsCost
    }
}

/**
 * Formats a breakdown percentage share, showing "<1%" for tiny non-zero shares and "—" when
 * the row is unpriced or has no computable denominator.
 */
internal fun formatBreakdownShare(share: Double?): String {
    if (share == null || !share.isFinite()) return "—"
    val clamped = share.coerceIn(0.0, 1.0)
    if (clamped > 0.0 && clamped < 0.005) return "<1%"
    return "${(clamped * 100.0).roundToInt()}%"
}

/**
 * Formats the primary value of a breakdown row strictly in the active metric unit.
 */
internal fun formatBreakdownPrimaryValue(
    entry: BreakdownEntryMetrics,
    metric: UsageMetric,
    scope: UsageScope,
): String = if (entry.isUnpriced) {
    KettuStrings.t("Unpriced")
} else {
    formatMetricValue(entry.metricValue ?: 0.0, metric, scope)
}

/**
 * Formats the folded "Show N more" aggregate value without falling back unpriced cost to tokens.
 */
internal fun formatBreakdownRestValue(
    rest: RestRow,
    metric: UsageMetric,
    scope: UsageScope,
): String = when (metric.kind(scope)) {
    UsageMetric.Kind.COST -> rest.value?.takeIf { it.isFinite() }?.let { formatUsd(it) }
        ?: KettuStrings.t("Unpriced")
    UsageMetric.Kind.TOKENS -> formatCompactNumber(rest.total.toDouble())
    UsageMetric.Kind.REQUESTS, UsageMetric.Kind.TURNS ->
        formatLongInteger((rest.value?.takeIf { it.isFinite() } ?: 0.0).roundToLong())
}

/**
 * Formats secondary metadata for an agent breakdown row without duplicating token counts when
 * viewing the Tokens metric.
 */
internal fun formatBreakdownAgentMeta(
    entry: BreakdownEntryMetrics,
    kind: UsageMetric.Kind,
): String {
    val shareText = formatBreakdownShare(entry.share)
    return if (kind == UsageMetric.Kind.TOKENS) {
        shareText
    } else {
        "$shareText · ${formatCompactNumber(entry.row.total.toDouble())} tokens" // not a count: shortened, such as 1.2M
    }
}

/**
 * Returns the concise localized label identifying the active chart metric unit.
 */
internal fun formatMetricBadgeLabel(
    metric: UsageMetric,
    scope: UsageScope,
): String = when (metric.kind(scope)) {
    UsageMetric.Kind.COST -> KettuStrings.t("Est. cost")
    UsageMetric.Kind.TOKENS -> KettuStrings.t("Tokens")
    UsageMetric.Kind.REQUESTS -> KettuStrings.t("Requests")
    UsageMetric.Kind.TURNS -> KettuStrings.t("Turns")
}
