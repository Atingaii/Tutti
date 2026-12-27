package cn.sparkon.tutti.ui.genui

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.DatePicker
import androidx.compose.material3.DatePickerDialog
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.RadioButton
import androidx.compose.material3.RadioButtonDefaults
import androidx.compose.material3.SelectableDates
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberDatePickerState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.text.drawText
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.requests.SelectableOptionCard
import cn.sparkon.tutti.ui.requests.resolveOptionCardColumns
import cn.sparkon.tutti.ui.requests.shouldStackSegmentedChoices
import cn.sparkon.tutti.ui.requests.splitRecommendedOptionLabel
import sh.kettu.kit.model.GenUiChartPoint
import sh.kettu.kit.model.GenUiNode
import sh.kettu.kit.model.GenUiState
import sh.kettu.kit.model.GenUiTone
import sh.kettu.kit.model.GenUiValue
import sh.kettu.kit.model.evalGenUiCondition
import sh.kettu.kit.model.evalGenUiExpr
import sh.kettu.kit.model.formatGenUiMetricValue
import sh.kettu.kit.model.formatGenUiNumber
import sh.kettu.kit.model.genUiValuesEqual
import sh.kettu.kit.model.interpolateGenUiText
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneOffset
import kotlin.math.PI
import kotlin.math.abs
import kotlin.math.atan2
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.round

/** Shared rendering context threaded through every Tier-1 GenUI node composable. */
data class GenUiRenderContext(
    val state: GenUiState,
    val readOnly: Boolean,
    val busy: Boolean,
    val onChange: (String, GenUiValue) -> Unit,
    val onButton: (GenUiNode.Button) -> Unit,
) {
    val interactive: Boolean get() = !readOnly && !busy
}

/** Renders an ordered list of Tier-1 GenUI nodes with consistent vertical spacing. */
@Composable
fun GenUiNodeList(
    nodes: List<GenUiNode>,
    ctx: GenUiRenderContext,
    gap: Dp = 10.dp,
    modifier: Modifier = Modifier,
) {
    val visible = remember(nodes, ctx.state) {
        nodes.filter { evalGenUiCondition(it.visibleWhen, ctx.state) }
    }
    if (visible.isEmpty()) return
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(gap),
    ) {
        visible.forEach { node ->
            GenUiNodeView(node = node, ctx = ctx)
        }
    }
}

/** Dispatches a single Tier-1 [GenUiNode] to its native Jetpack Compose renderer. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun GenUiNodeView(
    node: GenUiNode,
    ctx: GenUiRenderContext,
) {
    if (!evalGenUiCondition(node.visibleWhen, ctx.state)) return
    val colors = Palette.colors

    when (node) {
        is GenUiNode.Stack -> StackNodeView(node, ctx)
        is GenUiNode.Grid -> GridNodeView(node, ctx)
        is GenUiNode.Tabs -> TabsNodeView(node, ctx)
        is GenUiNode.Section -> SectionNodeView(node, ctx)
        is GenUiNode.Divider -> HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        is GenUiNode.Text -> TextNodeView(node, ctx)
        is GenUiNode.Metric -> MetricNodeView(node, ctx)
        is GenUiNode.Badge -> BadgeNodeView(node, ctx)
        is GenUiNode.Progress -> ProgressNodeView(node, ctx)
        is GenUiNode.Kv -> KvNodeView(node, ctx)
        is GenUiNode.Callout -> CalloutNodeView(node, ctx)
        is GenUiNode.Table -> TableNodeView(node, ctx)
        is GenUiNode.Chart -> ChartNodeView(node, ctx)
        is GenUiNode.Slider -> SliderNodeView(node, ctx)
        is GenUiNode.NumberInput -> NumberInputNodeView(node, ctx)
        is GenUiNode.TextInput -> TextInputNodeView(node, ctx)
        is GenUiNode.Switch -> SwitchNodeView(node, ctx)
        is GenUiNode.Segmented -> SegmentedNodeView(node, ctx)
        is GenUiNode.Select -> SelectNodeView(node, ctx)
        is GenUiNode.RadioGroup -> RadioGroupNodeView(node, ctx)
        is GenUiNode.CheckboxGroup -> CheckboxGroupNodeView(node, ctx)
        is GenUiNode.DatePicker -> DatePickerNodeView(node, ctx)
        is GenUiNode.Button -> GenUiButtonView(node, ctx)
        is GenUiNode.Unknown -> GenUiUnknownNodeCard(node)
    }
}

/** Quiet fallback card rendered for unknown GenUI block types so sibling nodes continue to render (`g4-thread`). */
@Composable
private fun GenUiUnknownNodeCard(node: GenUiNode.Unknown) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.subtle)
            .border(1.dp, colors.lineStrong, shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Shapes, size = 15.dp, tint = colors.ink3)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = KettuStrings.tf("Unsupported block (%@)", node.rawType.ifBlank { "unknown" }),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = KettuStrings.t("This version of Kettu doesn’t support this block yet."),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
    }
}

// ============================================================================
// Semantic tone helpers
// ============================================================================

private fun toneForeground(tone: GenUiTone?, colors: KettuColors): Color = when (tone) {
    GenUiTone.ACCENT -> colors.control
    GenUiTone.OK -> colors.success
    GenUiTone.WARN -> colors.warning
    GenUiTone.DANGER -> colors.danger
    GenUiTone.FOX -> colors.att
    GenUiTone.NEUTRAL, null -> colors.ink2
}

private fun toneBackground(tone: GenUiTone?, colors: KettuColors): Color = when (tone) {
    GenUiTone.ACCENT -> colors.controlTint
    GenUiTone.OK -> colors.successTint
    GenUiTone.WARN -> colors.warningTint
    GenUiTone.DANGER -> colors.dangerTint
    GenUiTone.FOX -> colors.attTint
    GenUiTone.NEUTRAL, null -> colors.subtle
}

private fun toneBorder(tone: GenUiTone?, colors: KettuColors): Color = when (tone) {
    GenUiTone.ACCENT -> colors.control.copy(alpha = 0.24f)
    GenUiTone.OK -> colors.successEdge
    GenUiTone.WARN -> colors.warning.copy(alpha = 0.24f)
    GenUiTone.DANGER -> colors.dangerBorder
    GenUiTone.FOX -> colors.attRing
    GenUiTone.NEUTRAL, null -> colors.lineSubtle
}

private fun chartToneColor(tone: GenUiTone?, index: Int, colors: KettuColors): Color {
    val palette = listOf(
        colors.control,
        colors.ok,
        colors.attDot,
        colors.merged,
        colors.info,
        colors.warning,
        colors.danger,
        colors.ink3,
    )
    return when (tone) {
        GenUiTone.ACCENT -> colors.control
        GenUiTone.OK -> colors.ok
        GenUiTone.WARN -> colors.warning
        GenUiTone.DANGER -> colors.danger
        GenUiTone.FOX -> colors.attDot
        GenUiTone.NEUTRAL -> colors.ink3
        null -> palette[index % palette.size]
    }
}

// ============================================================================
// Layout nodes (stack, grid, tabs, section)
// ============================================================================

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StackNodeView(node: GenUiNode.Stack, ctx: GenUiRenderContext) {
    val spacing = when (node.gap) {
        GenUiNode.StackGap.SM -> 6.dp
        GenUiNode.StackGap.MD -> 10.dp
        GenUiNode.StackGap.LG -> 16.dp
    }
    val visible = remember(node.children, ctx.state) {
        node.children.filter { evalGenUiCondition(it.visibleWhen, ctx.state) }
    }
    if (visible.isEmpty()) return

    if (node.direction == GenUiNode.StackDirection.HORIZONTAL) {
        val allCompactInline = visible.all { it is GenUiNode.Badge || it is GenUiNode.Button || it is GenUiNode.Text }
        if (allCompactInline) {
            FlowRow(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(spacing),
                verticalArrangement = Arrangement.spacedBy(spacing),
            ) {
                visible.forEach { child -> GenUiNodeView(child, ctx) }
            }
        } else {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(spacing),
                verticalAlignment = Alignment.Top,
            ) {
                visible.forEach { child ->
                    Box(modifier = Modifier.weight(1f)) {
                        GenUiNodeView(child, ctx)
                    }
                }
            }
        }
    } else {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(spacing),
        ) {
            visible.forEach { child -> GenUiNodeView(child, ctx) }
        }
    }
}

@Composable
private fun GridNodeView(node: GenUiNode.Grid, ctx: GenUiRenderContext) {
    val visible = remember(node.children, ctx.state) {
        node.children.filter { evalGenUiCondition(it.visibleWhen, ctx.state) }
    }
    if (visible.isEmpty()) return

    BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
        val effectiveCols = when {
            maxWidth < 260.dp -> 1
            maxWidth < 360.dp -> min(node.columns, 2)
            else -> node.columns.coerceIn(2, 4)
        }
        val rows = remember(visible, effectiveCols) { visible.chunked(effectiveCols) }
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            rows.forEach { rowChildren ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    rowChildren.forEach { child ->
                        Box(modifier = Modifier.weight(1f)) {
                            GenUiNodeView(child, ctx)
                        }
                    }
                    repeat(effectiveCols - rowChildren.size) {
                        Spacer(modifier = Modifier.weight(1f))
                    }
                }
            }
        }
    }
}

@Composable
private fun TabsNodeView(node: GenUiNode.Tabs, ctx: GenUiRenderContext) {
    if (node.tabs.isEmpty()) return
    val colors = Palette.colors
    var activeId by rememberSaveable(node.id, node.defaultTab) {
        mutableStateOf(node.defaultTab ?: node.tabs.first().id)
    }
    val active = node.tabs.firstOrNull { it.id == activeId } ?: node.tabs.first()

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .clip(RoundedCornerShape(9.dp))
                .background(colors.subtle)
                .padding(3.dp),
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            node.tabs.forEach { tab ->
                val selected = tab.id == active.id
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .background(if (selected) colors.raised else Color.Transparent)
                        .clickable { activeId = tab.id }
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = tab.label,
                        style = KettuType.facts.copy(
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                        ),
                        color = if (selected) colors.ink else colors.ink2,
                        maxLines = 1,
                    )
                }
            }
        }
        GenUiNodeList(nodes = active.children, ctx = ctx)
    }
}

@Composable
private fun SectionNodeView(node: GenUiNode.Section, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    var open by rememberSaveable(node.id, node.title, node.defaultOpen) {
        mutableStateOf(node.defaultOpen)
    }
    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(0.5.dp, colors.lineSubtle, shape)
            .background(colors.subtle.copy(alpha = 0.25f))
            .padding(11.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .then(
                    if (node.collapsible) {
                        Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { open = !open }
                    } else {
                        Modifier
                    },
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = interpolateGenUiText(node.title, ctx.state),
                    style = KettuType.section.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                if (!node.subtitle.isNullOrBlank()) {
                    Text(
                        text = interpolateGenUiText(node.subtitle!!, ctx.state),
                        style = KettuType.facts.copy(fontSize = 12.sp),
                        color = colors.ink3,
                    )
                }
            }
            if (node.collapsible) {
                KettuIconView(
                    icon = if (open) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                    size = 14.dp,
                    tint = colors.ink3,
                )
            }
        }

        AnimatedVisibility(
            visible = open,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            GenUiNodeList(nodes = node.children, ctx = ctx)
        }
    }
}

// ============================================================================
// Display nodes (text, metric, badge, progress, kv, callout)
// ============================================================================

@Composable
private fun TextNodeView(node: GenUiNode.Text, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val base = when (node.size) {
        GenUiNode.TextSize.SM -> KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 18.sp)
        GenUiNode.TextSize.MD -> KettuType.body.copy(fontSize = 14.sp, lineHeight = 20.sp)
        GenUiNode.TextSize.LG -> KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold)
    }
    val style = if (node.mono) base.copy(fontFamily = KettuType.code.fontFamily ?: KettuMonoFont) else base
    val textColor = if (node.tone != null) toneForeground(node.tone, colors) else colors.ink
    Text(
        text = interpolateGenUiText(node.content, ctx.state),
        style = style,
        color = textColor,
    )
}

@Composable
private fun MetricNodeView(node: GenUiNode.Metric, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val evaluated = if (node.expr != null) evalGenUiExpr(node.expr!!, ctx.state) else node.value
    val formatted = formatGenUiMetricValue(evaluated, node.precision)
    val deltaText = when {
        node.deltaExpr != null -> evalGenUiExpr(node.deltaExpr!!, ctx.state)?.displayString().orEmpty()
        node.delta != null -> interpolateGenUiText(node.delta!!, ctx.state)
        else -> ""
    }
    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.subtle.copy(alpha = 0.55f))
            .border(0.5.dp, colors.lineSubtle, shape)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Text(
            text = interpolateGenUiText(node.label, ctx.state),
            style = KettuType.tag.copy(fontSize = 11.5.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        Text(
            text = "${node.prefix.orEmpty()}$formatted${node.suffix.orEmpty()}",
            style = KettuType.navTitle.copy(
                fontSize = 18.sp,
                fontWeight = FontWeight.SemiBold,
                fontFeatureSettings = "tnum",
            ),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (deltaText.isNotEmpty()) {
            Text(
                text = deltaText,
                style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                color = if (node.deltaTone != null) toneForeground(node.deltaTone, colors) else colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun BadgeNodeView(node: GenUiNode.Badge, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    KettuTag(
        text = interpolateGenUiText(node.text, ctx.state),
        color = toneForeground(node.tone, colors),
        background = toneBackground(node.tone, colors),
        borderColor = toneBorder(node.tone, colors),
    )
}

@Composable
private fun ProgressNodeView(node: GenUiNode.Progress, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val rawVal = if (node.expr != null) {
        evalGenUiExpr(node.expr!!, ctx.state)?.asDoubleOrNull() ?: 0.0
    } else {
        node.value ?: 0.0
    }
    val maxVal = if (node.max > 0.0 && node.max.isFinite()) node.max else 100.0
    val ratio = ((if (rawVal.isFinite()) rawVal else 0.0) / maxVal).coerceIn(0.0, 1.0).toFloat()
    val pct = round(ratio * 100f).toInt()
    val fillColor = when (node.tone) {
        GenUiTone.OK -> colors.ok
        GenUiTone.WARN -> colors.warning
        GenUiTone.DANGER -> colors.dangerStrong
        GenUiTone.FOX -> colors.attDot
        GenUiTone.NEUTRAL -> colors.ink2
        GenUiTone.ACCENT, null -> colors.control
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (!node.label.isNullOrBlank()) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = interpolateGenUiText(node.label!!, ctx.state),
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = "$pct%",
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium, fontFeatureSettings = "tnum"),
                    color = colors.ink3,
                )
            }
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .height(6.dp)
                .clip(RoundedCornerShape(999.dp))
                .background(colors.track.copy(alpha = 0.55f)),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxWidth(ratio)
                    .height(6.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(fillColor),
            )
        }
    }
}

@Composable
private fun KvNodeView(node: GenUiNode.Kv, ctx: GenUiRenderContext) {
    if (node.items.isEmpty()) return
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth()) {
        node.items.forEachIndexed { idx, item ->
            val itemExpr = item.expr
            val itemValue = item.value
            val resolved = when {
                itemExpr != null -> evalGenUiExpr(itemExpr, ctx.state)?.displayString()
                itemValue is GenUiValue.Str -> interpolateGenUiText(itemValue.value, ctx.state)
                itemValue != null && itemValue !is GenUiValue.Null -> itemValue.displayString()
                else -> null
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 6.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = interpolateGenUiText(item.label, ctx.state),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = resolved?.takeIf { it.isNotEmpty() } ?: "—",
                    style = if (item.mono) {
                        KettuType.code.copy(fontSize = 12.5.sp)
                    } else {
                        KettuType.facts.copy(fontWeight = FontWeight.Medium)
                    },
                    color = colors.ink,
                    textAlign = TextAlign.End,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (idx < node.items.lastIndex) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }
        }
    }
}

@Composable
private fun CalloutNodeView(node: GenUiNode.Callout, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    SelectionContainer {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(shape)
                .background(toneBackground(node.tone, colors))
                .border(0.5.dp, toneBorder(node.tone, colors), shape)
                .padding(horizontal = 12.dp, vertical = 9.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            if (!node.title.isNullOrBlank()) {
                Text(
                    text = interpolateGenUiText(node.title!!, ctx.state),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = toneForeground(node.tone, colors),
                )
            }
            Text(
                text = interpolateGenUiText(node.content, ctx.state),
                style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 19.sp),
                color = colors.ink,
            )
        }
    }
}

// ============================================================================
// Interactive data nodes (table, chart)
// ============================================================================

@Composable
private fun TableNodeView(node: GenUiNode.Table, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    var query by rememberSaveable(node.id, "search") { mutableStateOf("") }
    var activeFilterIdx by rememberSaveable(node.id, "filter") { mutableStateOf<Int?>(null) }
    var sortKey by rememberSaveable(node.id, "sortKey") { mutableStateOf(node.defaultSort?.key) }
    var sortDesc by rememberSaveable(node.id, "sortDesc") { mutableStateOf(node.defaultSort?.desc ?: false) }

    val selectable = node.selectable
    val bindKey = node.bindSelection
    val selectedIds = remember(bindKey, ctx.state) {
        if (bindKey == null) emptySet()
        else ctx.state[bindKey]?.asStringList()?.toSet() ?: emptySet()
    }

    val filteredRows = remember(node.rows, node.columns, node.filters, activeFilterIdx, query, sortKey, sortDesc) {
        var rows = node.rows
        val filter = activeFilterIdx?.let { node.filters.getOrNull(it) }
        if (filter != null) {
            rows = rows.filter { row ->
                val cell = row.cells[filter.key] ?: GenUiValue.Null
                genUiValuesEqual(cell, filter.value)
            }
        }
        val q = query.trim().lowercase()
        if (q.isNotEmpty()) {
            rows = rows.filter { row ->
                node.columns.any { col ->
                    val cellText = row.cells[col.key]?.displayString().orEmpty()
                    cellText.lowercase().contains(q)
                }
            }
        }
        val sk = sortKey
        if (sk != null) {
            rows = rows.sortedWith { a, b ->
                val va = a.cells[sk]
                val vb = b.cells[sk]
                val cmp = if (va is GenUiValue.Num && vb is GenUiValue.Num) {
                    va.value.compareTo(vb.value)
                } else {
                    va?.displayString().orEmpty().compareTo(vb?.displayString().orEmpty(), ignoreCase = true)
                }
                if (sortDesc) -cmp else cmp
            }
        }
        rows
    }

    fun toggleSort(key: String) {
        if (sortKey == key) {
            sortDesc = !sortDesc
        } else {
            sortKey = key
            sortDesc = false
        }
    }

    fun toggleRow(rowId: String) {
        if (!ctx.interactive || selectable == GenUiNode.TableSelectable.NONE || bindKey == null) return
        if (selectable == GenUiNode.TableSelectable.SINGLE) {
            val next = if (rowId in selectedIds) "" else rowId
            ctx.onChange(bindKey, GenUiValue.Str(next))
            return
        }
        val next = LinkedHashSet(selectedIds)
        if (!next.add(rowId)) next.remove(rowId)
        ctx.onChange(bindKey, GenUiValue.StrList(next.toList()))
    }

    fun toggleAllVisible() {
        if (!ctx.interactive || selectable != GenUiNode.TableSelectable.MULTI || bindKey == null) return
        val allSelected = filteredRows.isNotEmpty() && filteredRows.all { it.id in selectedIds }
        val next = LinkedHashSet(selectedIds)
        for (row in filteredRows) {
            if (allSelected) next.remove(row.id) else next.add(row.id)
        }
        ctx.onChange(bindKey, GenUiValue.StrList(next.toList()))
    }

    val shape = RoundedCornerShape(10.dp)
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .border(0.5.dp, colors.lineSubtle, shape)
            .background(colors.card),
    ) {
        if (node.searchable || node.filters.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle.copy(alpha = 0.45f))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (node.searchable) {
                    GenUiCompactTextField(
                        value = query,
                        onValueChange = { query = it },
                        placeholder = node.searchPlaceholder ?: KettuStrings.t("Filter rows…"),
                        enabled = true,
                        leadingIcon = KettuIcon.Search,
                    )
                }
                if (node.filters.isNotEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        GenUiFilterChip(
                            label = KettuStrings.t("All"),
                            selected = activeFilterIdx == null,
                            onClick = { activeFilterIdx = null },
                        )
                        node.filters.forEachIndexed { idx, filter ->
                            GenUiFilterChip(
                                label = filter.label,
                                selected = activeFilterIdx == idx,
                                onClick = { activeFilterIdx = if (activeFilterIdx == idx) null else idx },
                            )
                        }
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        val hScroll = rememberScrollState()
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(hScroll),
        ) {
            // Table header row
            Row(
                modifier = Modifier
                    .background(colors.subtle.copy(alpha = 0.35f))
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (selectable != GenUiNode.TableSelectable.NONE) {
                    Box(
                        modifier = Modifier.width(34.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        if (selectable == GenUiNode.TableSelectable.MULTI) {
                            val allChecked = filteredRows.isNotEmpty() && filteredRows.all { it.id in selectedIds }
                            Checkbox(
                                checked = allChecked,
                                onCheckedChange = { toggleAllVisible() },
                                enabled = ctx.interactive,
                                modifier = Modifier.size(20.dp),
                                colors = CheckboxDefaults.colors(
                                    checkedColor = colors.control,
                                    uncheckedColor = colors.ink3,
                                ),
                            )
                        }
                    }
                }
                node.columns.forEach { col ->
                    val colWidth = if (col.numeric) 88.dp else 128.dp
                    val sortIndicator = if (col.sortable && sortKey == col.key) {
                        if (sortDesc) " ↓" else " ↑"
                    } else {
                        ""
                    }
                    Text(
                        text = col.label + sortIndicator,
                        style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold),
                        color = if (sortKey == col.key) colors.ink else colors.ink3,
                        textAlign = if (col.numeric) TextAlign.End else TextAlign.Start,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier
                            .widthIn(min = colWidth, max = 180.dp)
                            .width(colWidth)
                            .then(
                                if (col.sortable) {
                                    Modifier
                                        .clip(RoundedCornerShape(4.dp))
                                        .clickable { toggleSort(col.key) }
                                } else {
                                    Modifier
                                },
                            )
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            if (filteredRows.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 18.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = KettuStrings.t("No matching rows"),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            } else {
                filteredRows.forEachIndexed { idx, row ->
                    val isSelected = row.id in selectedIds
                    Row(
                        modifier = Modifier
                            .background(if (isSelected) colors.controlTint else Color.Transparent)
                            .then(
                                if (selectable != GenUiNode.TableSelectable.NONE && ctx.interactive) {
                                    Modifier.clickable { toggleRow(row.id) }
                                } else {
                                    Modifier
                                },
                            )
                            .padding(horizontal = 8.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        if (selectable != GenUiNode.TableSelectable.NONE) {
                            Box(
                                modifier = Modifier.width(34.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (selectable == GenUiNode.TableSelectable.SINGLE) {
                                    RadioButton(
                                        selected = isSelected,
                                        onClick = { toggleRow(row.id) },
                                        enabled = ctx.interactive,
                                        modifier = Modifier.size(20.dp),
                                        colors = RadioButtonDefaults.colors(
                                            selectedColor = colors.control,
                                            unselectedColor = colors.ink3,
                                        ),
                                    )
                                } else {
                                    Checkbox(
                                        checked = isSelected,
                                        onCheckedChange = { toggleRow(row.id) },
                                        enabled = ctx.interactive,
                                        modifier = Modifier.size(20.dp),
                                        colors = CheckboxDefaults.colors(
                                            checkedColor = colors.control,
                                            uncheckedColor = colors.ink3,
                                        ),
                                    )
                                }
                            }
                        }
                        node.columns.forEach { col ->
                            val colWidth = if (col.numeric) 88.dp else 128.dp
                            val cellVal = row.cells[col.key]
                            val cellText = if (cellVal == null || cellVal is GenUiValue.Null) {
                                "—"
                            } else {
                                cellVal.displayString()
                            }
                            Text(
                                text = cellText,
                                style = if (col.mono) {
                                    KettuType.code.copy(fontSize = 12.sp)
                                } else {
                                    KettuType.facts.copy(
                                        fontSize = 12.5.sp,
                                        fontFeatureSettings = if (col.numeric) "tnum" else null,
                                    )
                                },
                                color = colors.ink,
                                textAlign = if (col.numeric) TextAlign.End else TextAlign.Start,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .width(colWidth)
                                    .padding(horizontal = 6.dp),
                            )
                        }
                    }
                    if (idx < filteredRows.lastIndex) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    }
                }
            }
        }
    }
}

@Composable
private fun GenUiFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(999.dp)
    Box(
        modifier = Modifier
            .clip(shape)
            .background(if (selected) colors.primaryBg else colors.card)
            .border(0.5.dp, if (selected) colors.control.copy(alpha = 0.35f) else colors.line, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 4.dp),
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(
                fontSize = 11.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = if (selected) colors.primaryInk else colors.ink2,
        )
    }
}

@Composable
private fun ChartNodeView(node: GenUiNode.Chart, ctx: GenUiRenderContext) {
    if (node.data.isEmpty()) return
    val colors = Palette.colors
    val bindSelectedKey = node.bindSelected
    var localSelected by rememberSaveable(node.id) { mutableStateOf<String?>(null) }
    val selectedLabel = if (bindSelectedKey != null) {
        ctx.state[bindSelectedKey]?.asStringOrNull()?.takeIf { it.isNotEmpty() }
    } else {
        localSelected
    }

    fun pick(label: String) {
        val next = if (selectedLabel == label) "" else label
        localSelected = next.ifEmpty { null }
        if (bindSelectedKey != null && ctx.interactive) {
            ctx.onChange(bindSelectedKey, GenUiValue.Str(next))
        }
    }

    val chartHeight = (node.height ?: 180).coerceIn(140, 320).dp
    val activePoint = node.data.firstOrNull { it.label == selectedLabel }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        when (node.chartType) {
            GenUiNode.ChartType.BAR -> BarChartCanvas(
                data = node.data,
                unit = node.unit.orEmpty(),
                selectedLabel = selectedLabel,
                height = chartHeight,
                colors = colors,
                onPick = ::pick,
            )
            GenUiNode.ChartType.LINE -> LineChartCanvas(
                data = node.data,
                unit = node.unit.orEmpty(),
                selectedLabel = selectedLabel,
                height = chartHeight,
                colors = colors,
                onPick = ::pick,
            )
            GenUiNode.ChartType.DONUT -> DonutChartView(
                data = node.data,
                unit = node.unit.orEmpty(),
                selectedLabel = selectedLabel,
                activePoint = activePoint,
                height = chartHeight,
                colors = colors,
                onPick = ::pick,
            )
        }
        if (!activePoint?.note.isNullOrBlank()) {
            val noteShape = RoundedCornerShape(8.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(noteShape)
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = activePoint!!.label,
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                Text(
                    text = "· ${activePoint.note}",
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.ink2,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun BarChartCanvas(
    data: List<GenUiChartPoint>,
    unit: String,
    selectedLabel: String?,
    height: Dp,
    colors: KettuColors,
    onPick: (String) -> Unit,
) {
    val textMeasurer = rememberTextMeasurer()
    val maxVal = remember(data) { max(1.0, data.maxOf { abs(it.value) }) }
    val valueStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Normal, color = colors.ink2)
    val labelStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Normal, color = colors.ink3)
    val selectedLabelStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = colors.ink)

    Canvas(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .pointerInput(data, selectedLabel) {
                detectTapGestures { tap ->
                    val padX = 12.dp.toPx()
                    val plotW = (size.width - padX * 2f).coerceAtLeast(1f)
                    val slot = plotW / data.size
                    val idx = ((tap.x - padX) / slot).toInt().coerceIn(0, data.lastIndex)
                    onPick(data[idx].label)
                }
            },
    ) {
        val padTop = 20.dp.toPx()
        val padBottom = 22.dp.toPx()
        val padX = 12.dp.toPx()
        val plotH = (size.height - padTop - padBottom).coerceAtLeast(24f)
        val plotW = (size.width - padX * 2f).coerceAtLeast(1f)
        val slot = plotW / data.size
        val barW = min(38.dp.toPx(), max(10.dp.toPx(), slot * 0.56f))
        val baselineY = padTop + plotH

        drawLine(
            color = colors.lineSubtle,
            start = Offset(padX, baselineY),
            end = Offset(size.width - padX, baselineY),
            strokeWidth = 1.dp.toPx(),
        )

        data.forEachIndexed { idx, pt ->
            val h = max(3.dp.toPx(), ((max(0.0, pt.value) / maxVal) * plotH).toFloat())
            val x = padX + idx * slot + (slot - barW) / 2f
            val y = baselineY - h
            val isSelected = selectedLabel == pt.label
            val alpha = if (selectedLabel != null && !isSelected) 0.38f else 1f
            val fill = chartToneColor(pt.tone, idx, colors).copy(alpha = alpha)

            drawRoundRect(
                color = fill,
                topLeft = Offset(x, y),
                size = Size(barW, h),
                cornerRadius = CornerRadius(5.dp.toPx(), 5.dp.toPx()),
            )

            val valText = formatGenUiNumber(pt.value) + unit
            val valLayout = textMeasurer.measure(valText, valueStyle)
            val valX = (x + barW / 2f - valLayout.size.width / 2f).coerceIn(0f, size.width - valLayout.size.width)
            drawText(
                textLayoutResult = valLayout,
                topLeft = Offset(valX, (y - valLayout.size.height - 3.dp.toPx()).coerceAtLeast(0f)),
            )

            val lblLayout = textMeasurer.measure(
                text = pt.label,
                style = if (isSelected) selectedLabelStyle else labelStyle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val lblX = (x + barW / 2f - lblLayout.size.width / 2f).coerceIn(0f, size.width - lblLayout.size.width)
            drawText(
                textLayoutResult = lblLayout,
                topLeft = Offset(lblX, baselineY + 5.dp.toPx()),
            )
        }
    }
}

@Composable
private fun LineChartCanvas(
    data: List<GenUiChartPoint>,
    unit: String,
    selectedLabel: String?,
    height: Dp,
    colors: KettuColors,
    onPick: (String) -> Unit,
) {
    val textMeasurer = rememberTextMeasurer()
    val maxVal = remember(data) { max(1.0, data.maxOf { abs(it.value) }) }
    val valueStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Normal, color = colors.ink2)
    val labelStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Normal, color = colors.ink3)
    val selectedLabelStyle = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold, color = colors.ink)

    Canvas(
        modifier = Modifier
            .fillMaxWidth()
            .height(height)
            .pointerInput(data, selectedLabel) {
                detectTapGestures { tap ->
                    val padX = 18.dp.toPx()
                    val plotW = (size.width - padX * 2f).coerceAtLeast(1f)
                    val idx = if (data.size == 1) {
                        0
                    } else {
                        round(((tap.x - padX) / plotW) * (data.size - 1)).toInt().coerceIn(0, data.lastIndex)
                    }
                    onPick(data[idx].label)
                }
            },
    ) {
        val padTop = 22.dp.toPx()
        val padBottom = 22.dp.toPx()
        val padX = 18.dp.toPx()
        val plotH = (size.height - padTop - padBottom).coerceAtLeast(24f)
        val plotW = (size.width - padX * 2f).coerceAtLeast(1f)
        val baselineY = padTop + plotH

        drawLine(
            color = colors.lineSubtle,
            start = Offset(padX, baselineY),
            end = Offset(size.width - padX, baselineY),
            strokeWidth = 1.dp.toPx(),
        )

        val points = data.mapIndexed { idx, pt ->
            val x = padX + if (data.size == 1) plotW / 2f else (idx.toFloat() / (data.size - 1)) * plotW
            val y = baselineY - ((max(0.0, pt.value) / maxVal) * plotH).toFloat()
            Offset(x, y)
        }

        if (points.size > 1) {
            val areaPath = Path().apply {
                moveTo(points.first().x, baselineY)
                points.forEach { p -> lineTo(p.x, p.y) }
                lineTo(points.last().x, baselineY)
                close()
            }
            drawPath(path = areaPath, color = colors.control.copy(alpha = 0.12f))

            val linePath = Path().apply {
                moveTo(points.first().x, points.first().y)
                for (i in 1 until points.size) {
                    lineTo(points[i].x, points[i].y)
                }
            }
            drawPath(
                path = linePath,
                color = colors.control,
                style = Stroke(width = 2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
        }

        data.forEachIndexed { idx, pt ->
            val p = points[idx]
            val isSelected = selectedLabel == pt.label
            val dotColor = chartToneColor(pt.tone, 0, colors)
            val radius = if (isSelected) 5.5.dp.toPx() else 4.dp.toPx()

            drawCircle(color = colors.card, radius = radius + 1.5.dp.toPx(), center = p)
            drawCircle(color = dotColor, radius = radius, center = p)

            val valText = formatGenUiNumber(pt.value) + unit
            val valLayout = textMeasurer.measure(valText, valueStyle)
            val valX = (p.x - valLayout.size.width / 2f).coerceIn(0f, size.width - valLayout.size.width)
            drawText(
                textLayoutResult = valLayout,
                topLeft = Offset(valX, (p.y - valLayout.size.height - 6.dp.toPx()).coerceAtLeast(0f)),
            )

            val lblLayout = textMeasurer.measure(
                text = pt.label,
                style = if (isSelected) selectedLabelStyle else labelStyle,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            val lblX = (p.x - lblLayout.size.width / 2f).coerceIn(0f, size.width - lblLayout.size.width)
            drawText(
                textLayoutResult = lblLayout,
                topLeft = Offset(lblX, baselineY + 5.dp.toPx()),
            )
        }
    }
}

@Composable
private fun DonutChartView(
    data: List<GenUiChartPoint>,
    unit: String,
    selectedLabel: String?,
    activePoint: GenUiChartPoint?,
    height: Dp,
    colors: KettuColors,
    onPick: (String) -> Unit,
) {
    val total = remember(data) { data.sumOf { max(0.0, it.value) } }
    val ringSize = min(height.value, 160f).dp
    val sliceAngles = remember(data, total) {
        var cursor = 0f
        data.map { pt ->
            val sweep = if (total > 0.0) ((max(0.0, pt.value) / total) * 360.0).toFloat() else 0f
            val start = cursor
            cursor += sweep
            Triple(pt, start, sweep)
        }
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier.size(ringSize),
            contentAlignment = Alignment.Center,
        ) {
            Canvas(
                modifier = Modifier
                    .size(ringSize)
                    .pointerInput(sliceAngles, selectedLabel) {
                        detectTapGestures { tap ->
                            val cx = size.width / 2f
                            val cy = size.height / 2f
                            val dx = tap.x - cx
                            val dy = tap.y - cy
                            val dist = hypot(dx, dy)
                            val maxR = size.width / 2f
                            if (dist < maxR * 0.28f || dist > maxR) return@detectTapGestures
                            var angle = (atan2(dy.toDouble(), dx.toDouble()) * 180.0 / PI + 90.0).toFloat()
                            if (angle < 0f) angle += 360f
                            val hit = sliceAngles.firstOrNull { (_, start, sweep) ->
                                angle >= start && angle <= start + sweep
                            }
                            if (hit != null) onPick(hit.first.label)
                        }
                    },
            ) {
                val baseStroke = 16.dp.toPx()
                val selStroke = 21.dp.toPx()
                val pad = selStroke / 2f + 2.dp.toPx()
                val arcSize = Size(size.width - pad * 2f, size.height - pad * 2f)

                sliceAngles.forEachIndexed { idx, (pt, start, sweep) ->
                    if (sweep <= 0f) return@forEachIndexed
                    val isSelected = selectedLabel == pt.label
                    val alpha = if (selectedLabel != null && !isSelected) 0.38f else 1f
                    drawArc(
                        color = chartToneColor(pt.tone, idx, colors).copy(alpha = alpha),
                        startAngle = -90f + start,
                        sweepAngle = sweep,
                        useCenter = false,
                        topLeft = Offset(pad, pad),
                        size = arcSize,
                        style = Stroke(width = if (isSelected) selStroke else baseStroke),
                    )
                }
            }
            Column(horizontalAlignment = Alignment.CenterHorizontally) {
                Text(
                    text = formatGenUiNumber(activePoint?.value ?: total) + unit,
                    style = KettuType.navTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                )
                Text(
                    text = activePoint?.label ?: KettuStrings.t("Total"),
                    style = KettuType.tag.copy(fontSize = 10.5.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.widthIn(max = ringSize * 0.56f),
                )
            }
        }

        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            data.forEachIndexed { idx, pt ->
                val isSelected = selectedLabel == pt.label
                val pct = if (total > 0.0) round((max(0.0, pt.value) / total) * 100.0).toInt() else 0
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (isSelected) colors.controlTint else Color.Transparent)
                        .clickable { onPick(pt.label) }
                        .padding(horizontal = 8.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(9.dp)
                            .clip(CircleShape)
                            .background(chartToneColor(pt.tone, idx, colors)),
                    )
                    Text(
                        text = pt.label,
                        style = KettuType.facts.copy(
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                        ),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = "${formatGenUiNumber(pt.value)}$unit ($pct%)",
                        style = KettuType.facts.copy(fontFeatureSettings = "tnum"),
                        color = colors.ink2,
                    )
                }
            }
        }
    }
}

// ============================================================================
// Input nodes (slider, number_input, text_input, switch, segmented, select,
//              radio_group, checkbox_group, date_picker)
// ============================================================================

@Composable
private fun SliderNodeView(node: GenUiNode.Slider, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val current = (ctx.state[node.bind]?.asDoubleOrNull() ?: node.min).coerceIn(node.min, node.max)
    val step = node.step ?: 1.0

    fun snap(raw: Double): Double {
        val stepped = node.min + round((raw - node.min) / step) * step
        // Normalize floating-point rounding drift such as 0.30000000000000004
        val normalized = round(stepped * 1_000_000.0) / 1_000_000.0
        return normalized.coerceIn(node.min, node.max)
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = node.label,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
            val sliderUnit = node.unit
            Text(
                text = buildString {
                    append(formatGenUiNumber(current))
                    if (!sliderUnit.isNullOrEmpty()) {
                        if (!sliderUnit.startsWith(" ")) append(' ')
                        append(sliderUnit)
                    }
                },
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold, fontFeatureSettings = "tnum"),
                color = colors.control,
            )
        }
        Slider(
            value = current.toFloat(),
            onValueChange = { v ->
                val snapped = snap(v.toDouble())
                if (snapped != current) {
                    ctx.onChange(node.bind, GenUiValue.Num(snapped))
                }
            },
            valueRange = node.min.toFloat()..node.max.toFloat(),
            enabled = ctx.interactive,
            colors = SliderDefaults.colors(
                thumbColor = colors.control,
                activeTrackColor = colors.control,
                inactiveTrackColor = colors.track,
            ),
            modifier = Modifier.fillMaxWidth(),
        )
        if (node.marks.isNotEmpty()) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                node.marks.forEach { mark ->
                    Text(
                        text = mark.label,
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.ink3,
                    )
                }
            }
        }
    }
}

@Composable
private fun NumberInputNodeView(node: GenUiNode.NumberInput, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asDoubleOrNull() ?: node.min ?: 0.0
    val step = node.step ?: 1.0
    var textDraft by remember(node.bind, current) { mutableStateOf(formatGenUiNumber(current)) }

    fun clamp(value: Double): Double {
        var out = round(value * 1_000_000.0) / 1_000_000.0
        node.min?.let { out = max(it, out) }
        node.max?.let { out = min(it, out) }
        return out
    }

    val minBound = node.min
    val maxBound = node.max
    val unitLabel = node.unit
    val canDec = ctx.interactive && (minBound == null || current > minBound)
    val canInc = ctx.interactive && (maxBound == null || current < maxBound)

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = node.label,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            StepButton(label = "−", enabled = canDec) {
                val next = clamp(current - step)
                textDraft = formatGenUiNumber(next)
                ctx.onChange(node.bind, GenUiValue.Num(next))
            }
            Box(modifier = Modifier.weight(1f)) {
                GenUiCompactTextField(
                    value = textDraft,
                    onValueChange = { raw ->
                        textDraft = raw
                        raw.trim().toDoubleOrNull()?.takeIf { it.isFinite() }?.let { parsed ->
                            ctx.onChange(node.bind, GenUiValue.Num(clamp(parsed)))
                        }
                    },
                    placeholder = node.placeholder,
                    enabled = ctx.interactive,
                    keyboardType = KeyboardType.Decimal,
                )
            }
            StepButton(label = "+", enabled = canInc) {
                val next = clamp(current + step)
                textDraft = formatGenUiNumber(next)
                ctx.onChange(node.bind, GenUiValue.Num(next))
            }
            if (!unitLabel.isNullOrBlank()) {
                Text(
                    text = unitLabel,
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }
    }
}

@Composable
private fun StepButton(label: String, enabled: Boolean, onClick: () -> Unit) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(9.dp)
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(shape)
            .background(if (enabled) colors.subtle else colors.subtle.copy(alpha = 0.45f))
            .border(0.5.dp, colors.line, shape)
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.button.copy(fontWeight = FontWeight.SemiBold),
            color = if (enabled) colors.ink else colors.disabled,
        )
    }
}

@Composable
private fun TextInputNodeView(node: GenUiNode.TextInput, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asStringOrNull().orEmpty()
    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = node.label,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
        )
        GenUiCompactTextField(
            value = current,
            onValueChange = { raw ->
                val clipped = node.maxLength?.let { if (raw.length > it) raw.take(it) else raw } ?: raw
                ctx.onChange(node.bind, GenUiValue.Str(clipped))
            },
            placeholder = node.placeholder,
            enabled = ctx.interactive,
            singleLine = !node.multiline,
            minHeight = if (node.multiline) 76.dp else 36.dp,
        )
    }
}

@Composable
private fun SwitchNodeView(node: GenUiNode.Switch, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val checked = ctx.state[node.bind]?.isTruthy() ?: false
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .kettuSwitchRow(
                checked = checked,
                enabled = ctx.interactive,
                onCheckedChange = { ctx.onChange(node.bind, GenUiValue.Bool(it)) },
            )
            .padding(vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = node.label,
                style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
            val switchDesc = node.description
            if (!switchDesc.isNullOrBlank()) {
                Text(
                    text = switchDesc,
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.ink3,
                )
            }
        }
        KettuSwitch(
            checked = checked,
            onCheckedChange = { ctx.onChange(node.bind, GenUiValue.Bool(it)) },
            enabled = ctx.interactive,
            decorative = true,
        )
    }
}

@Composable
private fun SegmentedNodeView(node: GenUiNode.Segmented, ctx: GenUiRenderContext) {
    if (node.options.isEmpty()) return
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asStringOrNull() ?: node.options.first().value

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val segLabel = node.label
        if (!segLabel.isNullOrBlank()) {
            Text(
                text = segLabel,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
        }
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val stackVertically = shouldStackSegmentedChoices(
                labels = node.options.map { it.label },
                availableWidthDp = maxWidth.value,
            )
            if (stackVertically) {
                // Fall back to full-width stacked selectable cards whenever labels would clip
                // inside a horizontal segmented bar on narrow screens.
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    node.options.forEach { opt ->
                        val (cleanLabel, recommended) = splitRecommendedOptionLabel(opt.label)
                        SelectableOptionCard(
                            title = cleanLabel,
                            description = null,
                            selected = current == opt.value,
                            multiSelect = false,
                            recommended = recommended,
                            enabled = ctx.interactive,
                            onClick = { ctx.onChange(node.bind, GenUiValue.Str(opt.value)) },
                        )
                    }
                }
            } else {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .padding(3.dp),
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    node.options.forEach { opt ->
                        val selected = current == opt.value
                        Box(
                            modifier = Modifier
                                .weight(1f)
                                .heightIn(min = 36.dp)
                                .clip(RoundedCornerShape(8.dp))
                                .background(if (selected) colors.raised else Color.Transparent)
                                .clickable(enabled = ctx.interactive) {
                                    ctx.onChange(node.bind, GenUiValue.Str(opt.value))
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = opt.label,
                                style = KettuType.facts.copy(
                                    fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                ),
                                color = if (selected) colors.ink else colors.ink2,
                                softWrap = true,
                                textAlign = TextAlign.Center,
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun SelectNodeView(node: GenUiNode.Select, ctx: GenUiRenderContext) {
    if (node.options.isEmpty()) return
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asStringOrNull() ?: node.options.first().value
    val selectedOpt = node.options.firstOrNull { it.value == current } ?: node.options.first()
    var menuOpen by remember { mutableStateOf(false) }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = node.label,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
        )
        Box(modifier = Modifier.fillMaxWidth()) {
            val shape = RoundedCornerShape(9.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 38.dp)
                    .clip(shape)
                    .background(colors.card)
                    .border(0.5.dp, colors.lineStrong, shape)
                    .clickable(enabled = ctx.interactive) { menuOpen = true }
                    .padding(horizontal = 11.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = selectedOpt.label,
                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
            }
            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
                containerColor = colors.card,
            ) {
                node.options.forEach { opt ->
                    DropdownMenuItem(
                        text = {
                            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                                Text(
                                    text = opt.label,
                                    style = KettuType.facts.copy(
                                        fontSize = 14.sp,
                                        fontWeight = if (opt.value == current) FontWeight.SemiBold else FontWeight.Normal,
                                    ),
                                    color = if (opt.value == current) colors.control else colors.ink,
                                )
                                val optDesc = opt.description
                                if (!optDesc.isNullOrBlank()) {
                                    Text(
                                        text = optDesc,
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        },
                        onClick = {
                            menuOpen = false
                            ctx.onChange(node.bind, GenUiValue.Str(opt.value))
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun RadioGroupNodeView(node: GenUiNode.RadioGroup, ctx: GenUiRenderContext) {
    if (node.options.isEmpty()) return
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asStringOrNull().orEmpty()
    val requestedCols = node.columns ?: if (node.options.size <= 3) node.options.size else 2

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val segLabel = node.label
        if (!segLabel.isNullOrBlank()) {
            Text(
                text = segLabel,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
        }
        BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
            val cols = resolveOptionCardColumns(
                labels = node.options.map { it.label },
                descriptions = node.options.map { it.description },
                availableWidthDp = maxWidth.value,
                requestedColumns = requestedCols,
            )
            if (cols == 1) {
                Column(
                    modifier = Modifier.fillMaxWidth(),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    node.options.forEach { opt ->
                        val (cleanLabel, recommended) = splitRecommendedOptionLabel(opt.label)
                        SelectableOptionCard(
                            title = cleanLabel,
                            description = opt.description,
                            selected = current == opt.value,
                            multiSelect = false,
                            recommended = recommended,
                            enabled = ctx.interactive,
                            onClick = { ctx.onChange(node.bind, GenUiValue.Str(opt.value)) },
                        )
                    }
                }
            } else {
                val rows = remember(node.options, cols) { node.options.chunked(cols) }
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    rows.forEach { rowOpts ->
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            rowOpts.forEach { opt ->
                                val selected = current == opt.value
                                val shape = RoundedCornerShape(12.dp)
                                Column(
                                    modifier = Modifier
                                        .weight(1f)
                                        .heightIn(min = 44.dp)
                                        .clip(shape)
                                        .background(if (selected) colors.attTint else colors.card)
                                        .border(
                                            width = if (selected) 1.25.dp else 0.75.dp,
                                            color = if (selected) colors.fox else colors.line,
                                            shape = shape,
                                        )
                                        .clickable(enabled = ctx.interactive) {
                                            ctx.onChange(node.bind, GenUiValue.Str(opt.value))
                                        }
                                        .padding(horizontal = 12.dp, vertical = 10.dp),
                                    verticalArrangement = Arrangement.spacedBy(3.dp),
                                ) {
                                    Text(
                                        text = opt.label,
                                        style = KettuType.facts.copy(
                                            fontSize = 14.sp,
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
                                        ),
                                        color = colors.ink,
                                        softWrap = true,
                                    )
                                    val optDesc = opt.description
                                    if (!optDesc.isNullOrBlank()) {
                                        Text(
                                            text = optDesc,
                                            style = KettuType.tag.copy(fontSize = 12.sp),
                                            color = colors.ink2,
                                            softWrap = true,
                                        )
                                    }
                                }
                            }
                            repeat(cols - rowOpts.size) {
                                Spacer(modifier = Modifier.weight(1f))
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun CheckboxGroupNodeView(node: GenUiNode.CheckboxGroup, ctx: GenUiRenderContext) {
    if (node.options.isEmpty()) return
    val colors = Palette.colors
    val selected = remember(ctx.state[node.bind]) {
        ctx.state[node.bind]?.asStringList()?.toSet() ?: emptySet()
    }

    fun toggle(value: String) {
        if (!ctx.interactive) return
        val next = LinkedHashSet(selected)
        if (!next.add(value)) next.remove(value)
        ctx.onChange(node.bind, GenUiValue.StrList(next.toList()))
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        val segLabel = node.label
        if (!segLabel.isNullOrBlank()) {
            Text(
                text = segLabel,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
        }
        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
            node.options.forEach { opt ->
                val checked = opt.value in selected
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(enabled = ctx.interactive) { toggle(opt.value) }
                        .padding(horizontal = 4.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Checkbox(
                        checked = checked,
                        onCheckedChange = { toggle(opt.value) },
                        enabled = ctx.interactive,
                        modifier = Modifier.size(20.dp),
                        colors = CheckboxDefaults.colors(
                            checkedColor = colors.control,
                            uncheckedColor = colors.ink3,
                        ),
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(1.dp),
                    ) {
                        Text(
                            text = opt.label,
                            style = KettuType.facts.copy(fontSize = 13.5.sp),
                            color = colors.ink,
                        )
                        val optDesc = opt.description
                        if (!optDesc.isNullOrBlank()) {
                            Text(
                                text = optDesc,
                                style = KettuType.tag.copy(fontSize = 11.5.sp),
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun DatePickerNodeView(node: GenUiNode.DatePicker, ctx: GenUiRenderContext) {
    val colors = Palette.colors
    val current = ctx.state[node.bind]?.asStringOrNull().orEmpty()
    var showDialog by remember { mutableStateOf(false) }

    val minMillis = remember(node.min) { parseIsoDateToUtcMillis(node.min) }
    val maxMillis = remember(node.max) { parseIsoDateToUtcMillis(node.max) }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = node.label,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
        )
        val shape = RoundedCornerShape(9.dp)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 38.dp)
                .clip(shape)
                .background(colors.card)
                .border(0.5.dp, colors.lineStrong, shape)
                .clickable(enabled = ctx.interactive) { showDialog = true }
                .padding(horizontal = 11.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Calendar, size = 15.dp, tint = colors.ink3)
            Text(
                text = current.ifBlank { KettuStrings.t("Select date") },
                style = KettuType.facts.copy(fontSize = 13.5.sp, fontFeatureSettings = "tnum"),
                color = if (current.isBlank()) colors.ink3 else colors.ink,
                modifier = Modifier.weight(1f),
            )
            if (current.isNotBlank() && ctx.interactive) {
                KettuIconView(
                    icon = KettuIcon.Close,
                    size = 13.dp,
                    tint = colors.ink3,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable { ctx.onChange(node.bind, GenUiValue.Str("")) }
                        .padding(2.dp),
                )
            }
        }
    }

    if (showDialog) {
        val initialMillis = remember(current) { parseIsoDateToUtcMillis(current) }
        val pickerState = rememberDatePickerState(
            initialSelectedDateMillis = initialMillis,
            selectableDates = object : SelectableDates {
                override fun isSelectableDate(utcTimeMillis: Long): Boolean {
                    if (minMillis != null && utcTimeMillis < minMillis) return false
                    if (maxMillis != null && utcTimeMillis > maxMillis) return false
                    return true
                }
            },
        )
        DatePickerDialog(
            onDismissRequest = { showDialog = false },
            confirmButton = {
                TextButton(
                    onClick = {
                        pickerState.selectedDateMillis?.let { millis ->
                            ctx.onChange(node.bind, GenUiValue.Str(formatUtcMillisToIsoDate(millis)))
                        }
                        showDialog = false
                    },
                ) {
                    Text(KettuStrings.t("OK"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        ) {
            DatePicker(state = pickerState)
        }
    }
}

private fun parseIsoDateToUtcMillis(raw: String?): Long? {
    if (raw.isNullOrBlank()) return null
    return runCatching {
        LocalDate.parse(raw.trim()).atStartOfDay(ZoneOffset.UTC).toInstant().toEpochMilli()
    }.getOrNull()
}

private fun formatUtcMillisToIsoDate(millis: Long): String =
    Instant.ofEpochMilli(millis).atZone(ZoneOffset.UTC).toLocalDate().toString()

// ============================================================================
// Action node (button) & compact text field
// ============================================================================

@Composable
fun GenUiButtonView(
    button: GenUiNode.Button,
    ctx: GenUiRenderContext,
    modifier: Modifier = Modifier,
) {
    if (!evalGenUiCondition(button.visibleWhen, ctx.state)) return
    val behavior = button.behavior
    val condDisabled = button.disabledWhen != null && evalGenUiCondition(button.disabledWhen, ctx.state)
    val enabled = !ctx.busy && !condDisabled && (!ctx.readOnly || behavior == GenUiNode.ButtonBehavior.COPY)
    val variant = button.variant ?: if (behavior == GenUiNode.ButtonBehavior.SUBMIT) {
        GenUiNode.ButtonVariant.PRIMARY
    } else {
        GenUiNode.ButtonVariant.SUBTLE
    }
    val kettuStyle = when (variant) {
        GenUiNode.ButtonVariant.PRIMARY -> KettuButtonStyle.Primary
        GenUiNode.ButtonVariant.SUBTLE -> KettuButtonStyle.Subtle
        GenUiNode.ButtonVariant.GHOST -> KettuButtonStyle.Ghost
        GenUiNode.ButtonVariant.DANGER -> KettuButtonStyle.Danger
    }
    val icon = when {
        behavior == GenUiNode.ButtonBehavior.COPY -> KettuIcon.Copy
        behavior == GenUiNode.ButtonBehavior.RESET -> KettuIcon.Undo
        behavior == GenUiNode.ButtonBehavior.SUBMIT && variant == GenUiNode.ButtonVariant.PRIMARY -> KettuIcon.Check
        else -> null
    }
    KettuButton(
        text = interpolateGenUiText(button.label, ctx.state),
        onClick = { ctx.onButton(button) },
        style = kettuStyle,
        icon = icon,
        enabled = enabled,
        compact = true,
        maxLines = Int.MAX_VALUE,
        modifier = modifier,
    )
}

@Composable
private fun GenUiCompactTextField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String?,
    enabled: Boolean,
    singleLine: Boolean = true,
    minHeight: Dp = 36.dp,
    keyboardType: KeyboardType = KeyboardType.Text,
    leadingIcon: KettuIcon? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(9.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = minHeight)
            .clip(shape)
            .background(if (enabled) colors.card else colors.subtle.copy(alpha = 0.5f))
            .border(0.5.dp, colors.lineStrong, shape)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = if (singleLine) Alignment.CenterVertically else Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        if (leadingIcon != null) {
            KettuIconView(icon = leadingIcon, size = 14.dp, tint = colors.ink3)
        }
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty() && !placeholder.isNullOrEmpty()) {
                Text(
                    text = placeholder,
                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                    color = colors.ink3,
                    maxLines = if (singleLine) 1 else 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                enabled = enabled,
                singleLine = singleLine,
                textStyle = KettuType.facts.copy(fontSize = 13.5.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                keyboardOptions = KeyboardOptions(keyboardType = keyboardType),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}
