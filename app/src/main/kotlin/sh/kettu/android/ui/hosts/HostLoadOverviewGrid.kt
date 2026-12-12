package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.IntrinsicMeasureScope
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasurePolicy
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import sh.kettu.kit.model.HostLoad
import sh.kettu.kit.model.LoadLevel
import java.util.Locale
import kotlin.math.roundToInt

private val LoadOverviewGridSpacing = 10.dp
private val LoadMetricTileCornerRadius = 10.dp
private val LoadMetricTilePadding = 10.dp

internal enum class HostLoadMetricKind {
    CPU,
    MEMORY,
    DISK,
    NETWORK,
}

internal enum class HostLoadMetricTone {
    CONTROL,
    VIOLET,
    OK,
    WARN,
    CRITICAL,
}

/**
 * Display model for one metric card inside the computer detail Load overview grid.
 */
internal data class HostLoadMetricCardSpec(
    val kind: HostLoadMetricKind,
    val icon: KettuIcon,
    val title: String,
    val primaryValue: String,
    val detailLines: List<String>,
    val progress: Float?,
    val tone: HostLoadMetricTone,
)

/**
 * Exact pixel bounds for a single cell placed by [UniformTwoByTwoGrid].
 */
internal data class UniformGridCellPlacement(
    val x: Int,
    val y: Int,
    val width: Int,
    val height: Int,
)

/**
 * Computed geometry for a 2-column uniform grid where all cells share the exact same
 * width and height.
 */
internal data class UniformGridLayoutPlan(
    val totalWidthPx: Int,
    val totalHeightPx: Int,
    val cellWidthPx: Int,
    val cellHeightPx: Int,
    val placements: List<UniformGridCellPlacement>,
)

/**
 * Computes the equal column width for a 2-column grid given the available container width
 * and horizontal gap.
 */
internal fun resolveUniformTwoByTwoCellWidth(
    containerWidthPx: Int,
    horizontalSpacingPx: Int,
): Int {
    val safeWidth = containerWidthPx.coerceAtLeast(0)
    val safeGap = horizontalSpacingPx.coerceAtLeast(0).coerceAtMost(safeWidth)
    return ((safeWidth - safeGap) / 2).coerceAtLeast(0)
}

/**
 * Resolves equal cell width, equal cell height, and 2-column grid coordinates across both rows.
 *
 * Every cell receives the maximum natural height measured across all cells at [cellWidthPx],
 * preventing taller cards such as Disk (with capacity plus read/write throughput) from leaving
 * sibling cards in either row shorter.
 */
internal fun resolveUniformTwoByTwoGridLayout(
    containerWidthPx: Int,
    horizontalSpacingPx: Int,
    verticalSpacingPx: Int,
    naturalHeightsPx: List<Int>,
): UniformGridLayoutPlan {
    val safeWidth = containerWidthPx.coerceAtLeast(0)
    val safeHGap = horizontalSpacingPx.coerceAtLeast(0).coerceAtMost(safeWidth)
    val safeVGap = verticalSpacingPx.coerceAtLeast(0)
    val cellWidth = resolveUniformTwoByTwoCellWidth(safeWidth, safeHGap)
    if (naturalHeightsPx.isEmpty()) {
        return UniformGridLayoutPlan(
            totalWidthPx = safeWidth,
            totalHeightPx = 0,
            cellWidthPx = cellWidth,
            cellHeightPx = 0,
            placements = emptyList(),
        )
    }

    val cellHeight = naturalHeightsPx.maxOf { it.coerceAtLeast(0) }
    val rowCount = (naturalHeightsPx.size + 1) / 2
    val totalHeight = rowCount * cellHeight + (rowCount - 1) * safeVGap
    val secondColumnX = (safeWidth - cellWidth).coerceAtLeast(cellWidth + safeHGap)
    val totalWidth = if (naturalHeightsPx.size > 1) {
        maxOf(safeWidth, secondColumnX + cellWidth)
    } else {
        maxOf(safeWidth, cellWidth)
    }

    val placements = naturalHeightsPx.indices.map { index ->
        val column = index % 2
        val row = index / 2
        UniformGridCellPlacement(
            x = if (column == 0) 0 else secondColumnX,
            y = row * (cellHeight + safeVGap),
            width = cellWidth,
            height = cellHeight,
        )
    }

    return UniformGridLayoutPlan(
        totalWidthPx = totalWidth,
        totalHeightPx = totalHeight,
        cellWidthPx = cellWidth,
        cellHeightPx = cellHeight,
        placements = placements,
    )
}

/**
 * Builds the four overview metric cards (CPU, Memory, Disk, Network) from a [HostLoad] snapshot.
 */
internal fun buildHostLoadOverviewCards(load: HostLoad): List<HostLoadMetricCardSpec> {
    val cores = load.cpu.cores
    val coresText = if (cores == cores.roundToInt().toDouble()) {
        "${cores.roundToInt()}"
    } else {
        String.format(Locale.US, "%.1f", cores)
    }
    val cpuSubtitle = buildString {
        append(KettuStrings.tf("%@ cores", coresText))
        if (load.container) append(" · ${KettuStrings.t("container")}")
    }

    val memoryTone = when (load.memory.level) {
        LoadLevel.CRITICAL -> HostLoadMetricTone.CRITICAL
        LoadLevel.WARN -> HostLoadMetricTone.WARN
        LoadLevel.OK -> HostLoadMetricTone.VIOLET
    }

    val diskTone = when (load.disk?.level) {
        LoadLevel.CRITICAL -> HostLoadMetricTone.CRITICAL
        LoadLevel.WARN -> HostLoadMetricTone.WARN
        else -> HostLoadMetricTone.OK
    }
    val diskDetails = buildList {
        add(
            load.disk?.let { "${it.name} · ${formatByteSize(it.total)}" }
                ?: KettuStrings.t("Unavailable"),
        )
        load.io?.let { io ->
            add(
                KettuStrings.tf(
                    "R %@ · W %@",
                    formatRate(io.readPerSecond),
                    formatRate(io.writePerSecond),
                ),
            )
        }
    }

    return listOf(
        HostLoadMetricCardSpec(
            kind = HostLoadMetricKind.CPU,
            icon = KettuIcon.Cpu,
            title = "CPU",
            primaryValue = "${load.cpu.percent.roundToInt()}%",
            detailLines = listOf(cpuSubtitle),
            progress = (load.cpu.percent / 100.0).toFloat().coerceIn(0f, 1f),
            tone = HostLoadMetricTone.CONTROL,
        ),
        HostLoadMetricCardSpec(
            kind = HostLoadMetricKind.MEMORY,
            icon = KettuIcon.Chip,
            title = KettuStrings.t("Memory (RAM)"),
            primaryValue = "${load.memory.percent.roundToInt()}%",
            detailLines = listOf("${formatByteSize(load.memory.used)} / ${formatByteSize(load.memory.total)}"),
            progress = (load.memory.percent / 100.0).toFloat().coerceIn(0f, 1f),
            tone = memoryTone,
        ),
        HostLoadMetricCardSpec(
            kind = HostLoadMetricKind.DISK,
            icon = KettuIcon.HardDrive,
            title = KettuStrings.t("Disk"),
            primaryValue = load.disk?.let { KettuStrings.tf("%@ free", formatByteSize(it.free)) } ?: "—",
            detailLines = diskDetails,
            progress = load.disk?.usedShare?.toFloat()?.coerceIn(0f, 1f),
            tone = diskTone,
        ),
        HostLoadMetricCardSpec(
            kind = HostLoadMetricKind.NETWORK,
            icon = KettuIcon.Network,
            title = KettuStrings.t("Network"),
            primaryValue = load.network?.let { "↓ ${formatRate(it.receivePerSecond)}" } ?: "—",
            detailLines = listOf(
                load.network?.let { "↑ ${formatRate(it.sendPerSecond)}" } ?: KettuStrings.t("Idle"),
            ),
            progress = null,
            tone = HostLoadMetricTone.CONTROL,
        ),
    )
}

/**
 * [MeasurePolicy] for a 2-column grid where all cells are measured with the same width and the
 * maximum natural height across every cell, ensuring uniform sizing across both rows and columns.
 */
internal fun uniformTwoByTwoGridMeasurePolicy(
    horizontalSpacing: Dp,
    verticalSpacing: Dp,
): MeasurePolicy = object : MeasurePolicy {
    override fun MeasureScope.measure(
        measurables: List<Measurable>,
        constraints: Constraints,
    ): MeasureResult {
        val hGapPx = horizontalSpacing.roundToPx().coerceAtLeast(0)
        val vGapPx = verticalSpacing.roundToPx().coerceAtLeast(0)
        if (measurables.isEmpty()) {
            return layout(constraints.minWidth, constraints.minHeight) {}
        }

        val containerWidth = if (constraints.hasBoundedWidth) {
            constraints.maxWidth
        } else {
            val inferredCellWidth = measurables.maxOf { it.maxIntrinsicWidth(Constraints.Infinity) }
            maxOf(constraints.minWidth, inferredCellWidth * 2 + hGapPx)
        }
        val cellWidth = resolveUniformTwoByTwoCellWidth(containerWidth, hGapPx)
        val naturalHeights = measurables.map { it.maxIntrinsicHeight(cellWidth) }
        val plan = resolveUniformTwoByTwoGridLayout(
            containerWidthPx = containerWidth,
            horizontalSpacingPx = hGapPx,
            verticalSpacingPx = vGapPx,
            naturalHeightsPx = naturalHeights,
        )

        val fixedConstraints = Constraints.fixed(
            width = plan.cellWidthPx,
            height = plan.cellHeightPx,
        )
        val placeables = measurables.map { it.measure(fixedConstraints) }
        val layoutWidth = constraints.constrainWidth(plan.totalWidthPx)
        val layoutHeight = constraints.constrainHeight(plan.totalHeightPx)

        return layout(layoutWidth, layoutHeight) {
            placeables.forEachIndexed { index, placeable ->
                val cell = plan.placements[index]
                placeable.placeRelative(x = cell.x, y = cell.y)
            }
        }
    }

    override fun IntrinsicMeasureScope.minIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int {
        if (measurables.isEmpty()) return 0
        val hGapPx = horizontalSpacing.roundToPx().coerceAtLeast(0)
        val maxCell = measurables.maxOf { it.minIntrinsicWidth(height) }
        return if (measurables.size > 1) maxCell * 2 + hGapPx else maxCell
    }

    override fun IntrinsicMeasureScope.maxIntrinsicWidth(
        measurables: List<IntrinsicMeasurable>,
        height: Int,
    ): Int {
        if (measurables.isEmpty()) return 0
        val hGapPx = horizontalSpacing.roundToPx().coerceAtLeast(0)
        val maxCell = measurables.maxOf { it.maxIntrinsicWidth(height) }
        return if (measurables.size > 1) maxCell * 2 + hGapPx else maxCell
    }

    override fun IntrinsicMeasureScope.minIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = computeIntrinsicHeight(measurables, width)

    override fun IntrinsicMeasureScope.maxIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int = computeIntrinsicHeight(measurables, width)

    private fun IntrinsicMeasureScope.computeIntrinsicHeight(
        measurables: List<IntrinsicMeasurable>,
        width: Int,
    ): Int {
        if (measurables.isEmpty()) return 0
        val hGapPx = horizontalSpacing.roundToPx().coerceAtLeast(0)
        val vGapPx = verticalSpacing.roundToPx().coerceAtLeast(0)
        val effectiveWidth = if (width == Constraints.Infinity) {
            measurables.maxOf { it.maxIntrinsicWidth(Constraints.Infinity) } * 2 + hGapPx
        } else {
            width
        }
        val cellWidth = resolveUniformTwoByTwoCellWidth(effectiveWidth, hGapPx)
        val naturalHeights = measurables.map { it.maxIntrinsicHeight(cellWidth) }
        return resolveUniformTwoByTwoGridLayout(
            containerWidthPx = effectiveWidth,
            horizontalSpacingPx = hGapPx,
            verticalSpacingPx = vGapPx,
            naturalHeightsPx = naturalHeights,
        ).totalHeightPx
    }
}

/**
 * 2-column grid layout that enforces equal width and equal height across all child cards.
 */
@Composable
internal fun UniformTwoByTwoGrid(
    horizontalSpacing: Dp,
    verticalSpacing: Dp,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val measurePolicy = remember(horizontalSpacing, verticalSpacing) {
        uniformTwoByTwoGridMeasurePolicy(
            horizontalSpacing = horizontalSpacing,
            verticalSpacing = verticalSpacing,
        )
    }
    Layout(
        content = content,
        modifier = modifier,
        measurePolicy = measurePolicy,
    )
}

/**
 * Dashboard 4-card live system load overview (CPU, Memory, Disk, Network) with optional battery bar.
 */
@Composable
internal fun HostLoadOverviewCard(
    load: HostLoad?,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
    ) {
        if (load == null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 24.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                CircularProgressIndicator(modifier = Modifier.size(18.dp), strokeWidth = 2.dp, color = colors.control)
                Spacer(Modifier.width(10.dp))
                Text(text = KettuStrings.t("Reading live load…"), style = KettuType.facts, color = colors.ink3)
            }
            return@KettuCard
        }

        val cards = buildHostLoadOverviewCards(load)

        Column(verticalArrangement = Arrangement.spacedBy(LoadOverviewGridSpacing)) {
            UniformTwoByTwoGrid(
                horizontalSpacing = LoadOverviewGridSpacing,
                verticalSpacing = LoadOverviewGridSpacing,
                modifier = Modifier.fillMaxWidth(),
            ) {
                cards.forEach { card ->
                    val accent = when (card.tone) {
                        HostLoadMetricTone.CONTROL -> colors.control
                        HostLoadMetricTone.VIOLET -> colors.violet
                        HostLoadMetricTone.OK -> colors.ok
                        HostLoadMetricTone.WARN -> colors.limitWarn
                        HostLoadMetricTone.CRITICAL -> colors.dangerStrong
                    }
                    LoadMetricMiniTile(
                        icon = card.icon,
                        title = card.title,
                        primaryValue = card.primaryValue,
                        detailLines = card.detailLines,
                        progress = card.progress,
                        accent = accent,
                    )
                }
            }

            load.power?.let { power ->
                PowerStatusBar(power = power, hasBatteryBar = load.battery != null)
            }

            load.battery?.let { battery ->
                BatteryStatusBar(battery = battery, power = load.power)
            }
        }
    }
}

@Composable
private fun LoadMetricMiniTile(
    icon: KettuIcon,
    title: String,
    primaryValue: String,
    detailLines: List<String>,
    progress: Float?,
    accent: Color,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier
            .fillMaxSize()
            .clip(RoundedCornerShape(LoadMetricTileCornerRadius))
            .background(colors.subtle)
            .padding(LoadMetricTilePadding),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(icon = icon, size = 14.dp, tint = accent)
                Text(
                    text = title,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
            Text(
                text = primaryValue,
                style = KettuType.navTitle.copy(
                    fontSize = 17.sp,
                    fontFeatureSettings = "tnum",
                ),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            detailLines.forEach { line ->
                Text(
                    text = line,
                    style = KettuType.tag.copy(fontFeatureSettings = "tnum"),
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (progress != null) {
            Spacer(Modifier.weight(1f))
            Spacer(Modifier.height(6.dp))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(4.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(colors.line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(progress)
                        .height(4.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(accent),
                )
            }
        }
    }
}
