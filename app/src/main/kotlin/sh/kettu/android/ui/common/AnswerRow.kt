package cn.sparkon.tutti.ui.common

import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Modifier
import androidx.compose.ui.layout.IntrinsicMeasurable
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp

/** Buttons in here show their whole label, on further lines when a line is too short for it. */
internal val LocalWholeButtonLabels = staticCompositionLocalOf { false }

private data class AnswerRowData(val weight: Float = 0f, val main: Boolean = false)

/** Merges with what an earlier modifier of the same button set. */
private class AnswerRowDataModifier(private val set: (AnswerRowData) -> AnswerRowData) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any =
        set(parentData as? AnswerRowData ?: AnswerRowData())
}

internal object AnswerRowScope {
    /** Takes a share of the width the row has left, as in a `Row`. */
    fun Modifier.weight(weight: Float): Modifier = then(AnswerRowDataModifier { it.copy(weight = weight) })

    /** The answer that comes first when the buttons take several rows. Without one it is the last. */
    fun Modifier.mainAnswer(): Modifier = then(AnswerRowDataModifier { it.copy(main = true) })
}

/**
 * The answers to a request. They share one row while each label fits in it whole, and go on to
 * further rows when they do not, the main answer first. With no weighted button, a main answer that
 * is the last one stands at the end of a single row.
 */
@Composable
internal fun AnswerRow(
    modifier: Modifier = Modifier.fillMaxWidth(),
    spacing: Dp = 8.dp,
    content: @Composable AnswerRowScope.() -> Unit,
) {
    Layout(
        modifier = modifier,
        content = {
            CompositionLocalProvider(LocalWholeButtonLabels provides true) { AnswerRowScope.content() }
        },
    ) { measurables, constraints ->
        val gap = spacing.roundToPx()
        val data = measurables.map { it.answerRowData }
        val natural = measurables.map { it.maxIntrinsicWidth(Constraints.Infinity) }
        val available = if (constraints.hasBoundedWidth) constraints.maxWidth else natural.sum() + gap * natural.size
        val rows = arrangeAnswers(
            natural = natural,
            weights = data.map { it.weight },
            main = data.indexOfFirst { it.main }.takeIf { it >= 0 } ?: data.lastIndex,
            gap = gap,
            available = available,
        )
        val placed = rows.map { row ->
            row.map { slot -> slot to measurables[slot.index].measure(Constraints.fixedWidth(slot.width)) }
        }
        val heights = placed.map { row -> row.maxOf { (_, placeable) -> placeable.height } }
        val height = heights.sum() + gap * (heights.size - 1).coerceAtLeast(0)
        layout(available.coerceAtLeast(constraints.minWidth), height.coerceIn(constraints.minHeight, constraints.maxHeight)) {
            var y = 0
            placed.forEachIndexed { index, row ->
                for ((slot, placeable) in row) placeable.placeRelative(slot.x, y + (heights[index] - placeable.height) / 2)
                y += heights[index] + gap
            }
        }
    }
}

private val IntrinsicMeasurable.answerRowData: AnswerRowData
    get() = parentData as? AnswerRowData ?: AnswerRowData()

/** Where a button goes in its row, by its place among the buttons. */
internal data class AnswerSlot(val index: Int, val x: Int, val width: Int)

/**
 * The rows for buttons whose labels need the [natural] widths. No button gets less than that unless
 * it is wider than a whole row, which it then has to itself.
 */
internal fun arrangeAnswers(
    natural: List<Int>,
    weights: List<Float>,
    main: Int,
    gap: Int,
    available: Int,
): List<List<AnswerSlot>> {
    if (natural.isEmpty()) return emptyList()
    val all = natural.indices.toList()
    if (natural.sum() + gap * (natural.size - 1) <= available) {
        val widths = sharedWidths(natural, weights, available - gap * (natural.size - 1))
        val row = slots(all, widths, gap)
        val end = row.last()
        // Buttons that share no room stay at the start, but for a main answer in the last place.
        return listOf(if (row.size > 1 && main == natural.lastIndex) row.dropLast(1) + end.copy(x = available - end.width) else row)
    }
    // A row reads from the least to the main answer, unless the main one leads it already.
    val others = all - main
    val order = listOf(main) + if (main == 0) others else others.reversed()
    val rows = mutableListOf<MutableList<Int>>()
    var used = 0
    for (index in order) {
        val width = minOf(natural[index], available)
        if (rows.isNotEmpty() && used + gap + width <= available) {
            rows.last() += index
            used += gap + width
        } else {
            rows += mutableListOf(index)
            used = width
        }
    }
    return rows.map { row ->
        val widths = sharedWidths(
            natural = row.map { minOf(natural[it], available) },
            weights = row.map { 1f },
            available = available - gap * (row.size - 1),
        )
        slots(row, widths, gap)
    }
}

private fun slots(indices: List<Int>, widths: List<Int>, gap: Int): List<AnswerSlot> {
    var x = 0
    return indices.mapIndexed { place, index ->
        AnswerSlot(index, x, widths[place]).also { x += widths[place] + gap }
    }
}

/** Shares [available] by weight among the weighted buttons, none below its [natural] width. */
private fun sharedWidths(natural: List<Int>, weights: List<Float>, available: Int): List<Int> {
    val widths = natural.toMutableList()
    var sharing = natural.indices.filter { weights[it] > 0f }
    while (sharing.isNotEmpty()) {
        val room = available - natural.indices.filter { it !in sharing }.sumOf { widths[it] }
        val total = sharing.sumOf { weights[it].toDouble() }
        val share = sharing.associateWith { (room * weights[it] / total).toInt() }
        val tight = sharing.filter { share.getValue(it) < natural[it] }
        if (tight.isEmpty()) {
            for (index in sharing) widths[index] = share.getValue(index)
            // What rounding leaves goes to the last, so the row ends where the screen does.
            widths[sharing.last()] += room - share.values.sum()
            break
        }
        sharing = sharing - tight.toSet()
    }
    return widths
}
