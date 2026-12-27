package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.layout.Column
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.Placeable
import androidx.compose.ui.layout.layout
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.text
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.constrainHeight
import androidx.compose.ui.unit.constrainWidth
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.ListedModel
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.ModelOrigin
import sh.kettu.kit.model.modelWords
import kotlin.math.ceil

/** A model in a menu of them: its name, and where it comes from under that. */
@Composable
internal fun ModelMenuText(model: ListedModel, modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Column(modifier = modifier) {
        Text(text = model.name, style = KettuType.facts, color = colors.ink)
        if (model.line.isNotBlank()) {
            Text(
                text = model.line,
                style = KettuType.tag,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

/**
 * A model in one line: its origin muted before its name, then its [badge] and effort. When room is short the
 * source is cut first and then left out, next the effort shortens (when [shortEffort] is shorter) and then
 * drops, then the upstream is cut and left out, and the name is cut last. Without an upstream the source
 * stands in for it. A screen reader always reads the full origin, model name, and effort.
 */
@Composable
internal fun ModelWithOrigin(
    origin: ModelOrigin?,
    name: String,
    nameStyle: TextStyle,
    quietStyle: TextStyle,
    quietColor: Color,
    modifier: Modifier = Modifier,
    nameColor: Color = Palette.colors.ink,
    effort: String? = null,
    shortEffort: String? = null,
    badge: @Composable () -> Unit = {},
) {
    val source = origin?.source.orEmpty()
    val upstream = origin?.upstream.orEmpty()
    val compactEffort = shortEffort?.takeIf { it.isNotBlank() && it != effort }
    val quiet: @Composable (String) -> Unit = { if (it.isNotEmpty()) CutText(it, quietStyle, quietColor) }
    val spoken = listOfNotNull(modelWords(origin?.text, name), effort).joinToString(" ")
    Layout(
        contents = listOf(
            { CutText(name, nameStyle, nameColor) },
            badge,
            { quiet(effort.orEmpty()) },
            { quiet(compactEffort.orEmpty()) },
            { quiet(source) },
            { if (source.isNotEmpty() && upstream.isNotEmpty()) quiet(" \u00B7 $upstream") },
            { quiet(upstream) },
        ),
        modifier = modifier.clearAndSetSemantics { text = AnnotatedString(spoken) },
    ) { measurables, constraints ->
        val gap = 5.dp.roundToPx()
        // Three or four letters.
        val least = (quietStyle.fontSize * 2.4f).roundToPx()
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        fun List<Measurable>.width() = firstOrNull()?.maxIntrinsicWidth(Constraints.Infinity) ?: 0
        fun List<Measurable>.cutTo(width: Int) = firstOrNull()?.measure(loose.copy(maxWidth = width.coerceAtLeast(0)))
        val nameText = measurables[0]
        val badgeRow = measurables[1]
        val effortText = measurables[2]
        val shortEffortText = measurables[3]
        val sourceText = measurables[4]
        val tailText = measurables[5]
        val upstreamText = measurables[6]

        val badgeAt = badgeRow.firstOrNull()?.measure(loose)
        val alone = nameText.width() + (badgeAt?.let { it.width + gap } ?: 0)
        val fullEffortCost = if (effortText.isEmpty()) 0 else effortText.width() + gap
        val shortEffortCost = if (shortEffortText.isEmpty()) fullEffortCost else shortEffortText.width() + gap
        val hasShortEffort = shortEffortText.isNotEmpty() && shortEffortCost < fullEffortCost
        val whole = alone + fullEffortCost
        val wholeShort = alone + shortEffortCost
        val nearest = upstreamText.ifEmpty { sourceText }
        val cutSource = minOf(least, sourceText.width())
        val tail = tailText.width()
        val originWidth = if (sourceText.isEmpty()) nearest.width() else sourceText.width() + tail
        // No more than all of it takes, for a parent that asks without a limit.
        val room = minOf(loose.maxWidth, whole + if (nearest.isEmpty()) 0 else originWidth + gap)
        val besideWhole = room - whole - gap
        val besideWholeShort = room - wholeShort - gap
        val besideAlone = room - alone - gap

        // 0 = omit effort, 1 = short effort, 2 = full effort.
        val lead: List<Placeable>
        val effortTier: Int
        when {
            nearest.isEmpty() -> {
                lead = emptyList()
                effortTier = when {
                    whole <= room -> 2
                    hasShortEffort && wholeShort <= room -> 1
                    else -> 0
                }
            }
            sourceText.isNotEmpty() && cutSource + tail <= besideWhole -> {
                lead = listOfNotNull(sourceText.cutTo(besideWhole - tail), tailText.cutTo(tail))
                effortTier = 2
            }
            upstreamText.isNotEmpty() && upstreamText.width() <= besideWhole -> {
                lead = listOfNotNull(upstreamText.cutTo(besideWhole))
                effortTier = 2
            }
            hasShortEffort && sourceText.isNotEmpty() && cutSource + tail <= besideWholeShort -> {
                lead = listOfNotNull(sourceText.cutTo(besideWholeShort - tail), tailText.cutTo(tail))
                effortTier = 1
            }
            hasShortEffort && upstreamText.isNotEmpty() && upstreamText.width() <= besideWholeShort -> {
                lead = listOfNotNull(upstreamText.cutTo(besideWholeShort))
                effortTier = 1
            }
            hasShortEffort && minOf(least, nearest.width()) <= besideWholeShort -> {
                lead = listOfNotNull(nearest.cutTo(besideWholeShort))
                effortTier = 1
            }
            minOf(least, nearest.width()) <= besideAlone -> {
                lead = listOfNotNull(nearest.cutTo(besideAlone))
                effortTier = 0
            }
            whole <= room -> {
                lead = emptyList()
                effortTier = 2
            }
            hasShortEffort && wholeShort <= room -> {
                lead = emptyList()
                effortTier = 1
            }
            else -> {
                lead = emptyList()
                effortTier = 0
            }
        }
        val effortAt = when (effortTier) {
            2 -> effortText.cutTo(room)
            1 -> shortEffortText.cutTo(room)
            else -> null
        }
        val leadWidth = lead.sumOf { it.width }
        val start = if (lead.isEmpty()) 0 else leadWidth + gap
        val after = listOfNotNull(badgeAt, effortAt)
        val model = nameText.cutTo(room - start - after.sumOf { it.width + gap })
        val placed = lead + listOfNotNull(model) + after
        val height = constraints.constrainHeight(placed.maxOf { it.height })
        layout(constraints.constrainWidth(start + (model?.width ?: 0) + after.sumOf { it.width + gap }), height) {
            var x = 0
            fun place(one: Placeable) {
                one.placeRelative(x, (height - one.height) / 2)
                x += one.width
            }
            lead.forEach(::place)
            x = start
            model?.let(::place)
            for (one in after) {
                x += gap
                place(one)
            }
        }
    }
}

/** One line of text that ends with its letters where it is cut, instead of filling the room it was given. */
@Composable
private fun CutText(text: String, style: TextStyle, color: Color) {
    val measured = remember { arrayOfNulls<TextLayoutResult>(1) }
    Text(
        text = text,
        style = style,
        color = color,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        onTextLayout = { measured[0] = it },
        modifier = Modifier.layout { measurable, constraints ->
            val placeable = measurable.measure(constraints)
            val end = measured[0]?.takeIf { it.hasVisualOverflow && placeable.width == constraints.maxWidth }
                ?.let { ceil(it.getLineRight(0)).toInt() } ?: placeable.width
            layout(end.coerceIn(0, placeable.width), placeable.height) { placeable.placeRelative(0, 0) }
        },
    )
}
