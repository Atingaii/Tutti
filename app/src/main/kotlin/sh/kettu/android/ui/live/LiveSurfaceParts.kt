package cn.sparkon.tutti.ui.live

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxScope
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.SiteIconBadge
import cn.sparkon.tutti.ui.common.kettuGlass

// ============================================================================
// Shared Live Surface Building Blocks (D4 / `g6-live` & iOS LiveSurfaceParts)
// ============================================================================

/** Unified operator state shared across Terminal, Device, Browser, and Computer live surfaces. */
enum class SurfaceControlState {
    /** Neither agent nor user is holding active live control. */
    IDLE,
    /** The session's agent is actively driving this surface (fox-orange 3x3 TurnDots). */
    AGENT,
    /** The agent paused and asked the user to complete a step (purple 3x3 TurnDots). */
    ASKS,
    /** The user explicitly took over interactive control (sky-blue surface icon). */
    YOU,
}

/**
 * Native 3x3 animated dot-matrix indicator used across all live surfaces and loading states.
 * Never replaced by a circular spinner or terminal icon when an agent is operating.
 */
@Composable
fun TurnDots(
    modifier: Modifier = Modifier,
    size: Dp = 14.dp,
    color: Color = Palette.colors.paneAgent,
    animated: Boolean = true,
) {
    DotMatrix(
        modifier = modifier,
        size = size,
        color = color,
        animated = animated,
    )
}

/**
 * Unified `.ptabs` pill tab shared by Terminals, Devices, and Browser.
 *
 * Strictly enforces the D4 visual grammar:
 * - `AGENT` -> orange 3x3 [TurnDots] in the icon slot (never a spinner or static terminal icon)
 * - `ASKS` -> purple 3x3 [TurnDots] in the icon slot
 * - `YOU` -> sky-blue kind icon or site favicon
 * - `IDLE` -> neutral kind icon or site favicon
 */
@Composable
fun SurfaceTabPill(
    label: String,
    selected: Boolean,
    control: SurfaceControlState,
    kindIcon: KettuIcon,
    faviconUrl: String? = null,
    onClick: () -> Unit,
    onClose: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val tintColor = when (control) {
        SurfaceControlState.AGENT -> colors.paneAgent
        SurfaceControlState.ASKS -> colors.paneAsks
        SurfaceControlState.YOU -> colors.paneYou
        SurfaceControlState.IDLE -> colors.iconInk
    }
    val bgColor = when {
        selected -> colors.card
        control == SurfaceControlState.AGENT -> colors.paneAgent.copy(alpha = 0.08f)
        control == SurfaceControlState.ASKS -> colors.paneAsks.copy(alpha = 0.08f)
        control == SurfaceControlState.YOU -> colors.paneYou.copy(alpha = 0.08f)
        else -> colors.subtle
    }
    val borderColor = when {
        selected && control != SurfaceControlState.IDLE -> tintColor.copy(alpha = 0.45f)
        selected -> colors.lineStrong
        control != SurfaceControlState.IDLE -> tintColor.copy(alpha = 0.25f)
        else -> colors.lineSubtle
    }

    Row(
        modifier = modifier
            .height(34.dp)
            .widthIn(max = 190.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(bgColor)
            .border(if (selected) 1.dp else 0.5.dp, borderColor, RoundedCornerShape(10.dp))
            .clickable(onClick = onClick)
            .padding(start = 9.dp, end = if (onClose != null && selected) 5.dp else 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        when (control) {
            SurfaceControlState.AGENT -> TurnDots(size = 13.dp, color = colors.paneAgent, animated = true)
            SurfaceControlState.ASKS -> TurnDots(size = 13.dp, color = colors.paneAsks, animated = true)
            SurfaceControlState.YOU -> {
                KettuIconView(icon = kindIcon, size = 14.dp, tint = colors.paneYou)
            }
            SurfaceControlState.IDLE -> {
                if (!faviconUrl.isNullOrEmpty()) {
                    SiteIconBadge(
                        url = faviconUrl,
                        size = 15.dp,
                        cornerRadius = 4.dp,
                        fallbackIcon = kindIcon,
                        fallbackTint = colors.iconInk,
                    )
                } else {
                    KettuIconView(icon = kindIcon, size = 14.dp, tint = if (selected) colors.ink else colors.iconInk)
                }
            }
        }
        Text(
            text = label,
            style = KettuType.tag.copy(
                fontSize = 12.5.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = when {
                selected -> colors.ink
                control == SurfaceControlState.AGENT -> colors.paneAgentInk
                control == SurfaceControlState.ASKS -> colors.paneAsksInk
                control == SurfaceControlState.YOU -> colors.paneYouInk
                else -> colors.ink2
            },
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        if (onClose != null && selected) {
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onClose),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 11.dp, tint = colors.ink3)
            }
        }
    }
}

/**
 * Diagonal 45° hatched viewport tray backing Browser pages, Device streams, and Computer windows.
 */
@Composable
fun SurfaceDiagonalTray(
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = Palette.colors
    val stripeColor = colors.ink.copy(alpha = if (colors.isDark) 0.04f else 0.035f)
    Box(
        modifier = modifier
            .background(colors.desk),
    ) {
        Canvas(modifier = Modifier.fillMaxSize()) {
            val step = 14.dp.toPx()
            val maxDim = size.width + size.height
            var x = -size.height
            while (x < maxDim) {
                drawLine(
                    color = stripeColor,
                    start = Offset(x, 0f),
                    end = Offset(x + size.height, size.height),
                    strokeWidth = 1.dp.toPx(),
                )
                x += step
            }
        }
        content()
    }
}

/** Soft outer control halo framing a live Device frame or Computer window. */
@Composable
fun SurfaceOuterHalo(
    control: SurfaceControlState,
    cornerRadius: Dp = 18.dp,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = Palette.colors
    val glowColor = when (control) {
        SurfaceControlState.AGENT -> colors.paneAgent
        SurfaceControlState.ASKS -> colors.paneAsks
        SurfaceControlState.YOU -> colors.paneYou
        SurfaceControlState.IDLE -> Color.Transparent
    }
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .then(
                if (control != SurfaceControlState.IDLE) {
                    Modifier
                        .shadow(
                            elevation = 14.dp,
                            shape = shape,
                            ambientColor = glowColor.copy(alpha = 0.45f),
                            spotColor = glowColor.copy(alpha = 0.55f),
                        )
                        .border(2.dp, glowColor.copy(alpha = 0.85f), shape)
                } else {
                    Modifier.border(0.75.dp, colors.line, shape)
                },
            )
            .clip(shape),
        content = content,
    )
}

/** Soft inner border glow framing a live Browser viewport page. */
@Composable
fun SurfaceInnerGlow(
    control: SurfaceControlState,
    cornerRadius: Dp = 12.dp,
    modifier: Modifier = Modifier,
    content: @Composable BoxScope.() -> Unit,
) {
    val colors = Palette.colors
    val glowColor = when (control) {
        SurfaceControlState.AGENT -> colors.paneAgent
        SurfaceControlState.ASKS -> colors.paneAsks
        SurfaceControlState.YOU -> colors.paneYou
        SurfaceControlState.IDLE -> Color.Transparent
    }
    val shape = RoundedCornerShape(cornerRadius)
    Box(
        modifier = modifier
            .clip(shape)
            .border(
                width = if (control != SurfaceControlState.IDLE) 2.5.dp else 0.75.dp,
                color = if (control != SurfaceControlState.IDLE) glowColor.copy(alpha = 0.8f) else colors.line,
                shape = shape,
            ),
        content = content,
    )
}

/**
 * Floating tap-guard bubble displayed when the user taps a live surface while an agent controls it.
 * Never silently takes over; directs the user to the explicit `Take over` button.
 */
@Composable
fun SurfaceTapGuardBubble(
    visible: Boolean,
    message: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    AnimatedVisibility(
        visible = visible,
        enter = fadeIn(),
        exit = fadeOut(),
        modifier = modifier,
    ) {
        Row(
            modifier = Modifier
                .kettuGlass(shape = CircleShape, style = KettuGlassStyle.Surface)
                .padding(horizontal = 14.dp, vertical = 9.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Hand, size = 15.dp, tint = colors.control)
            Text(
                text = message,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 2,
            )
        }
    }
}

/** Pulsing green Live pill for active Computer-use and Device streams. */
@Composable
fun LiveStatusPill(modifier: Modifier = Modifier) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .clip(CircleShape)
            .background(colors.ok.copy(alpha = 0.14f))
            .padding(horizontal = 9.dp, vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Box(
            modifier = Modifier
                .size(6.dp)
                .clip(CircleShape)
                .background(colors.ok),
        )
        Text(
            text = KettuStrings.t("Live"),
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = colors.ok,
        )
    }
}

/** Fox-orange cursor badge identifying the active agent on live viewports. */
@Composable
fun AgentPointerBadge(
    agentName: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier,
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Canvas(modifier = Modifier.size(18.dp)) {
            val path = Path().apply {
                moveTo(size.width * 0.18f, size.height * 0.12f)
                lineTo(size.width * 0.48f, size.height * 0.84f)
                lineTo(size.width * 0.58f, size.height * 0.56f)
                lineTo(size.width * 0.86f, size.height * 0.46f)
                close()
            }
            drawPath(path, colors.paneAgent)
        }
        Box(
            modifier = Modifier
                .clip(CircleShape)
                .background(colors.paneAgent)
                .padding(horizontal = 8.dp, vertical = 3.dp),
        ) {
            Text(
                text = agentName,
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = Color.White,
                maxLines = 1,
            )
        }
    }
}

/**
 * Unified bottom operator bar (`.opbar`) for Terminal, Device, Browser, and Computer live views.
 *
 * Strictly separates destructive `Stop` (or `Stop using`) from primary `Take over` so the user
 * never triggers a stop by accident when wanting to take over interactively.
 */
@Composable
fun SurfaceOperatorCard(
    control: SurfaceControlState,
    title: String,
    subtitle: String,
    stopLabel: String = KettuStrings.t("Stop"),
    takeOverLabel: String = KettuStrings.t("Take over"),
    handBackLabel: String = KettuStrings.t("Hand back"),
    skipLabel: String = KettuStrings.t("Skip"),
    doneLabel: String = KettuStrings.t("Done"),
    busy: Boolean = false,
    onStop: (() -> Unit)? = null,
    onTakeOver: (() -> Unit)? = null,
    onHandBack: (() -> Unit)? = null,
    onSkip: (() -> Unit)? = null,
    onDone: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    if (control == SurfaceControlState.IDLE) return
    val colors = Palette.colors
    val leadBg = when (control) {
        SurfaceControlState.AGENT -> colors.paneAgent.copy(alpha = 0.14f)
        SurfaceControlState.ASKS -> colors.paneAsks.copy(alpha = 0.14f)
        SurfaceControlState.YOU -> colors.paneYou.copy(alpha = 0.14f)
        SurfaceControlState.IDLE -> colors.subtle
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 8.dp)
            .kettuGlass(shape = RoundedCornerShape(18.dp), style = KettuGlassStyle.Tray)
            .padding(13.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(leadBg),
                contentAlignment = Alignment.Center,
            ) {
                when (control) {
                    SurfaceControlState.AGENT -> TurnDots(size = 13.dp, color = colors.paneAgent, animated = true)
                    SurfaceControlState.ASKS -> TurnDots(size = 13.dp, color = colors.paneAsks, animated = true)
                    SurfaceControlState.YOU -> KettuIconView(icon = KettuIcon.Hand, size = 16.dp, tint = colors.paneYou)
                    SurfaceControlState.IDLE -> Unit
                }
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle.isNotEmpty()) {
                    Text(
                        text = subtitle,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        when (control) {
            SurfaceControlState.AGENT -> {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (onStop != null) {
                        KettuButton(
                            text = stopLabel,
                            icon = KettuIcon.Stop,
                            style = KettuButtonStyle.Danger,
                            enabled = !busy,
                            onClick = onStop,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    if (onTakeOver != null) {
                        KettuButton(
                            text = takeOverLabel,
                            icon = KettuIcon.Hand,
                            style = KettuButtonStyle.Primary,
                            enabled = !busy,
                            onClick = onTakeOver,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
            SurfaceControlState.ASKS -> {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (onSkip != null) {
                        KettuButton(
                            text = skipLabel,
                            style = KettuButtonStyle.Subtle,
                            enabled = !busy,
                            onClick = onSkip,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    if (onDone != null) {
                        KettuButton(
                            text = doneLabel,
                            icon = KettuIcon.Check,
                            style = KettuButtonStyle.Primary,
                            enabled = !busy,
                            onClick = onDone,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
            SurfaceControlState.YOU -> {
                if (onHandBack != null) {
                    KettuButton(
                        text = handBackLabel,
                        icon = KettuIcon.ArrowRight,
                        style = KettuButtonStyle.Primary,
                        enabled = !busy,
                        onClick = onHandBack,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            SurfaceControlState.IDLE -> Unit
        }
    }
}
