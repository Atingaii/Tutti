package cn.sparkon.tutti.ui.composer

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.bottomSafeResidualPadding

/**
 * Shared bottom translucent fade backdrop behind floating Liquid Glass composer trays and request
 * docks across Session, New Session, Bot Chat, and Task screens:
 * - Softens messages gliding behind the upper half of the glass tray without a hard divider line.
 * - Reaches opaque [surfaceColor] across the lower tray margin and bottom safe-area inset so
 *   scrolled thread lines never peek beneath the rounded bottom edge of the floating tray.
 */
@Composable
fun ComposerBottomBackdrop(
    modifier: Modifier = Modifier,
    fadeHeight: Dp = 18.dp,
    surfaceColor: Color = Palette.colors.app,
    applyBottomInsets: Boolean = false,
    minBottomWhenNoNavBar: Dp = 14.dp,
    content: @Composable ColumnScope.() -> Unit,
) {
    val baseAlpha = surfaceColor.alpha

    Box(modifier = modifier.fillMaxWidth()) {
        Box(
            modifier = Modifier
                .matchParentSize()
                .background(
                    Brush.verticalGradient(
                        0.00f to surfaceColor.copy(alpha = 0f),
                        0.22f to surfaceColor.copy(alpha = baseAlpha * 0.24f),
                        0.50f to surfaceColor.copy(alpha = baseAlpha * 0.78f),
                        0.72f to surfaceColor.copy(alpha = baseAlpha),
                        1.00f to surfaceColor.copy(alpha = baseAlpha),
                    ),
                ),
        )
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = (fadeHeight * 0.45f).coerceAtLeast(0.dp))
                .then(
                    if (applyBottomInsets) {
                        Modifier.bottomSafeResidualPadding(minBottomWhenNoNavBar = minBottomWhenNoNavBar)
                    } else {
                        Modifier
                    },
                ),
            horizontalAlignment = Alignment.CenterHorizontally,
            content = content,
        )
    }
}
