package cn.sparkon.tutti.ui.common

import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.drawBehind
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextRange
import androidx.compose.ui.unit.dp

/** Draws a rounded pill behind each of [ranges] of a text, one per line a range runs over. */
internal fun Modifier.inlinePills(
    ranges: List<TextRange>,
    background: Color,
    border: Color,
    layoutResult: () -> TextLayoutResult?,
): Modifier = if (ranges.isEmpty()) this else drawBehind {
    val layout = layoutResult() ?: return@drawBehind
    val textLength = layout.layoutInput.text.length
    val maxIdx = textLength - 1
    if (maxIdx < 0) return@drawBehind
    val visibleEnd = layout.getLineEnd(layout.lineCount - 1, visibleEnd = true)
    val radius = CornerRadius(5.dp.toPx(), 5.dp.toPx())
    val padX = 2.dp.toPx()
    val insetY = 2.dp.toPx()
    val strokeWidth = 0.5.dp.toPx()

    for (range in ranges) {
        val start = range.start.coerceIn(0, maxIdx)
        // Text cut off by a line limit has no place to draw at.
        if (start >= visibleEnd) continue
        val endExclusive = range.end.coerceIn(start + 1, textLength)
        val startLine = layout.getLineForOffset(start)
        val endLine = layout.getLineForOffset((endExclusive - 1).coerceAtLeast(start))

        for (line in startLine..endLine) {
            val segStart = if (line == startLine) start else layout.getLineStart(line)
            val segEndExclusive = if (line == endLine) endExclusive else layout.getLineEnd(line, visibleEnd = true)
            if (segEndExclusive <= segStart) continue

            val firstBox = layout.getBoundingBox(segStart.coerceIn(0, maxIdx))
            val lastBox = layout.getBoundingBox((segEndExclusive - 1).coerceIn(0, maxIdx))
            val left = (minOf(firstBox.left, lastBox.left) - padX).coerceAtLeast(0f)
            val right = (maxOf(firstBox.right, lastBox.right) + padX).coerceAtMost(size.width)
            val lineTop = layout.getLineTop(line)
            val lineBottom = layout.getLineBottom(line)
            val boxTop = (lineTop + insetY).coerceAtMost(lineBottom - 2f)
            val boxSize = Size(
                width = (right - left).coerceAtLeast(4f),
                height = (lineBottom - lineTop - insetY * 2f).coerceAtLeast(10f),
            )
            val topLeft = Offset(left, boxTop)
            drawRoundRect(color = background, topLeft = topLeft, size = boxSize, cornerRadius = radius)
            drawRoundRect(
                color = border,
                topLeft = topLeft,
                size = boxSize,
                cornerRadius = radius,
                style = Stroke(width = strokeWidth),
            )
        }
    }
}
