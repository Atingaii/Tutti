package cn.sparkon.tutti.ui.composer

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.size
import androidx.compose.ui.layout.layout
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.TextLayoutResult
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.rememberTextMeasurer
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DropdownMenu
import sh.kettu.kit.model.PromptSuggestion
import kotlin.math.roundToInt

/**
 * Computed layout result placing up to 3 lines of gray inline preview text and a trailing
 * `28x22dp` `→|` acceptance pill right at the end of the final visible line.
 */
internal data class SuggestionInlineLayout(
    val displayText: String,
    val pillLeftPx: Int,
    val pillCenterYPx: Int,
)

/**
 * Plan B1 inline next-message suggestion overlay rendered inside an empty idle composer:
 * - Up to 3 lines of quiet gray preview text, truncated cleanly on line 3 with `…` leaving exact
 *   room for the trailing pill.
 * - Trailing `28x22dp` bordered pill containing ONLY the `→|` icon (`KettuIcon.ArrowRightToLine`,
 *   no "Tab" label text) inside an expanded `48x42dp` hit target.
 * - Tapping the gray preview text lets focus pass through to `BasicTextField` normally so users
 *   can start typing immediately; tapping the `→|` pill accepts into the draft; long-pressing
 *   opens a native `DropdownMenu` with **Edit this**, **Send now**, and **Dismiss suggestion**.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun SuggestionInlineOverlay(
    rawSuggestion: String,
    textStyle: TextStyle,
    onAccept: () -> Unit,
    onSendNow: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val preview = remember(rawSuggestion) { PromptSuggestion.previewText(rawSuggestion) } ?: return
    val colors = Palette.colors
    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    val textMeasurer = rememberTextMeasurer()
    var menuOpen by remember(rawSuggestion) { mutableStateOf(false) }

    val pillVisualWidthDp = 28.dp
    val pillVisualHeightDp = 22.dp
    val pillGapDp = 6.dp
    val hitWidthDp = 48.dp
    val hitHeightDp = 42.dp

    BoxWithConstraints(modifier = modifier.fillMaxWidth()) {
        val maxWidthPx = constraints.maxWidth
        val pillVisualWidthPx = with(density) { pillVisualWidthDp.roundToPx() }
        val pillVisualHeightPx = with(density) { pillVisualHeightDp.roundToPx() }
        val pillGapPx = with(density) { pillGapDp.roundToPx() }
        val hitWidthPx = with(density) { hitWidthDp.roundToPx() }
        val hitHeightPx = with(density) { hitHeightDp.roundToPx() }

        val layout = remember(preview, textStyle, maxWidthPx, pillVisualWidthPx, pillGapPx) {
            measureSuggestionInlineLayout(
                preview = preview,
                textStyle = textStyle,
                maxWidthPx = maxWidthPx,
                pillWidthPx = pillVisualWidthPx,
                pillGapPx = pillGapPx,
                measure = { candidate, widthPx ->
                    textMeasurer.measure(
                        text = candidate,
                        style = textStyle,
                        constraints = Constraints(maxWidth = widthPx.coerceAtLeast(1)),
                    )
                },
            )
        }

        val minOverlayHeightDp = with(density) {
            (layout.pillCenterYPx + pillVisualHeightPx / 2).coerceAtLeast(pillVisualHeightPx).toDp()
        }

        // Gray inline preview text — intentionally NOT clickable so taps pass through to BasicTextField.
        Text(
            text = layout.displayText,
            style = textStyle,
            color = colors.ink3.copy(alpha = 0.72f),
            maxLines = 3,
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = minOverlayHeightDp),
        )

        // Expanded 48x42dp touch target centered directly over the 28x22dp visual `→|` pill without
        // inflating the composer height or clamping vertical alignment in raw pixels.
        val (hitOffsetX, hitOffsetY) = computeSuggestionPillHitOffset(
            pillLeftPx = layout.pillLeftPx,
            pillCenterYPx = layout.pillCenterYPx,
            pillVisualWidthPx = pillVisualWidthPx,
            hitWidthPx = hitWidthPx,
            hitHeightPx = hitHeightPx,
        )
        val acceptDescription = KettuStrings.t("Use suggested message")

        Box(
            modifier = Modifier
                .layout { measurable, _ ->
                    val placeable = measurable.measure(
                        Constraints.fixed(hitWidthPx, hitHeightPx),
                    )
                    layout(0, 0) {
                        placeable.placeRelative(hitOffsetX, hitOffsetY)
                    }
                }
                .size(width = hitWidthDp, height = hitHeightDp)
                .semantics {
                    contentDescription = acceptDescription
                    role = Role.Button
                }
                .combinedClickable(
                    onClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                        onAccept()
                    },
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        menuOpen = true
                    },
                ),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(width = pillVisualWidthDp, height = pillVisualHeightDp)
                    .clip(RoundedCornerShape(7.dp))
                    .background(colors.subtle)
                    .border(0.75.dp, colors.lineStrong, RoundedCornerShape(7.dp)),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.ArrowRightToLine,
                    size = 13.dp,
                    tint = colors.ink2,
                )
            }

            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
            ) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Edit this"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.iconInk) },
                    onClick = {
                        menuOpen = false
                        onAccept()
                    },
                )
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Send now"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Send, size = 16.dp, tint = colors.control) },
                    onClick = {
                        menuOpen = false
                        onSendNow()
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            KettuStrings.t("Dismiss suggestion"),
                            style = KettuType.body,
                            color = colors.dangerStrong,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Close, size = 16.dp, tint = colors.dangerStrong) },
                    onClick = {
                        menuOpen = false
                        onDismiss()
                    },
                )
            }
        }
    }
}

/**
 * Pure layout solver for Plan B1: fits [preview] within at most 3 lines while reserving
 * `pillGapPx + pillWidthPx` at the end of the final visible line so the `→|` pill sits directly
 * after the final character (or after `…` when truncated at line 3).
 */
private fun measureSuggestionInlineLayout(
    preview: String,
    textStyle: TextStyle,
    maxWidthPx: Int,
    pillWidthPx: Int,
    pillGapPx: Int,
    measure: (String, Int) -> TextLayoutResult,
): SuggestionInlineLayout {
    val safeWidth = maxWidthPx.coerceAtLeast(pillWidthPx + pillGapPx + 1)
    val reservePx = pillWidthPx + pillGapPx

    fun fitsWithPill(result: TextLayoutResult): Boolean {
        if (result.lineCount > 3) return false
        val last = result.lineCount - 1
        val lineRight = result.getLineRight(last)
        return lineRight + reservePx <= safeWidth
    }

    val full = measure(preview, safeWidth)
    if (fitsWithPill(full)) {
        val last = full.lineCount - 1
        val pillLeft = (full.getLineRight(last).roundToInt() + pillGapPx)
            .coerceIn(0, (safeWidth - pillWidthPx).coerceAtLeast(0))
        val centerY = ((full.getLineTop(last) + full.getLineBottom(last)) / 2f).roundToInt()
        return SuggestionInlineLayout(
            displayText = preview,
            pillLeftPx = pillLeft,
            pillCenterYPx = centerY,
        )
    }

    // If the text fits in 1-2 lines but only the pill overflows the final line, placing the pill
    // on the next line still stays within the 3-line budget without truncating any characters.
    if (full.lineCount < 3) {
        val last = full.lineCount - 1
        val lineHeight = (full.getLineBottom(last) - full.getLineTop(last)).coerceAtLeast(18f)
        val nextLineCenterY = (full.getLineBottom(last) + lineHeight / 2f).roundToInt()
        return SuggestionInlineLayout(
            displayText = preview,
            pillLeftPx = 0,
            pillCenterYPx = nextLineCenterY,
        )
    }

    // Binary search for the longest prefix + "…" that fits in <= 3 lines with the trailing pill.
    var lo = 0
    var hi = preview.length
    var bestText = "…"
    var bestResult = measure(bestText, safeWidth)
    while (lo <= hi) {
        val mid = (lo + hi) ushr 1
        val candidate = preview.substring(0, mid).trimEnd() + "…"
        val measured = measure(candidate, safeWidth)
        if (fitsWithPill(measured)) {
            bestText = candidate
            bestResult = measured
            lo = mid + 1
        } else {
            hi = mid - 1
        }
    }

    val last = (bestResult.lineCount - 1).coerceAtLeast(0)
    val pillLeft = (bestResult.getLineRight(last).roundToInt() + pillGapPx)
        .coerceIn(0, (safeWidth - pillWidthPx).coerceAtLeast(0))
    val centerY = ((bestResult.getLineTop(last) + bestResult.getLineBottom(last)) / 2f).roundToInt()
    return SuggestionInlineLayout(
        displayText = bestText,
        pillLeftPx = pillLeft,
        pillCenterYPx = centerY,
    )
}

/**
 * Computes the top-left offset of the expanded touch target so the centered visual `→|` pill
 * stays pixel-aligned with the final line's vertical center across every screen density.
 */
internal fun computeSuggestionPillHitOffset(
    pillLeftPx: Int,
    pillCenterYPx: Int,
    pillVisualWidthPx: Int,
    hitWidthPx: Int,
    hitHeightPx: Int,
): Pair<Int, Int> {
    val hitOffsetX = pillLeftPx - (hitWidthPx - pillVisualWidthPx) / 2
    val hitOffsetY = pillCenterYPx - hitHeightPx / 2
    return hitOffsetX to hitOffsetY
}
