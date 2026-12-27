package cn.sparkon.tutti.ui.common

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.FastOutSlowInEasing
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.foundation.IndicationNodeFactory
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.FocusInteraction
import androidx.compose.foundation.interaction.HoverInteraction
import androidx.compose.foundation.interaction.InteractionSource
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.PressInteraction
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Stable
import androidx.compose.runtime.State
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Shape
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.graphics.drawscope.ContentDrawScope
import androidx.compose.ui.graphics.isSpecified
import androidx.compose.ui.input.pointer.PointerEventPass
import androidx.compose.ui.input.pointer.SuspendingPointerInputModifierNode
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.MeasureResult
import androidx.compose.ui.layout.MeasureScope
import androidx.compose.ui.node.DelegatableNode
import androidx.compose.ui.node.DelegatingNode
import androidx.compose.ui.node.DrawModifierNode
import androidx.compose.ui.node.LayoutModifierNode
import androidx.compose.ui.node.ModifierNodeElement
import androidx.compose.ui.platform.InspectorInfo
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.isSpecified
import androidx.compose.ui.unit.sp
import dev.chrisbanes.haze.HazeInputScale
import dev.chrisbanes.haze.HazeProgressive
import dev.chrisbanes.haze.HazeState
import dev.chrisbanes.haze.HazeStyle
import dev.chrisbanes.haze.HazeTint
import dev.chrisbanes.haze.hazeEffect
import dev.chrisbanes.haze.hazeSource
import dev.chrisbanes.haze.rememberHazeState
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.SessionNavigationHelpers

/**
 * Shared [HazeState] provided by a screen container so floating chrome (docks, FABs, bars, trays,
 * popovers) automatically samples real-time backdrop blur when available and degrades cleanly when
 * absent or on Android versions below API 31.
 */
val LocalKettuHazeState = compositionLocalOf<HazeState?> { null }

/** Standard height of Kettu's floating phone top bar (excluding status bar inset). */
const val PHONE_TOP_BAR_HEIGHT_DP = 54

/**
 * Top inset (status bar + floating top bar height) provided by [PhoneMainShell] so primary tabs
 * reserve top clearance while still letting their lists scroll smoothly behind the floating glass
 * top bar. Defaults to `0.dp` on tablet or pushed routes.
 */
val LocalTopBarOverlayPadding = compositionLocalOf { 0.dp }

/**
 * Callback provided by [PhoneMainShell] so the active primary tab reports whether its scroll
 * container has scrolled past the rest threshold (`> 4.dp`), driving the top bar glass veil.
 */
val LocalTopBarScrollReporter = compositionLocalOf<((Boolean) -> Unit)?> { null }

/**
 * Shared refresh action bridge registered by the active primary Usage tab so [PhoneUnifiedTopBar]
 * renders the Refresh glass button cleanly in the single top bar.
 */
@Stable
class TopBarRefreshActionState {
    var busy by mutableStateOf(false)
    var enabled by mutableStateOf(false)
    var onRefresh by mutableStateOf<(() -> Unit)?>(null)
}

/**
 * Provided by [PhoneTabRootContent] so `UsageTabScreen` binds its refresh action directly to the
 * unified phone top bar instead of rendering a redundant second header bar.
 */
val LocalUsageTopBarRefreshState = compositionLocalOf<TopBarRefreshActionState?> { null }

/**
 * Tracks whether a [LazyListState] has scrolled past [threshold] (`4.dp` by default) using
 * [derivedStateOf] so scrolling triggers at most one recomposition when crossing the threshold.
 */
@Composable
fun rememberLazyListScrolledState(
    listState: LazyListState,
    threshold: Dp = 4.dp,
): State<Boolean> {
    val thresholdPx = with(LocalDensity.current) { threshold.roundToPx() }
    return remember(listState, thresholdPx) {
        derivedStateOf {
            listState.firstVisibleItemIndex > 0 || listState.firstVisibleItemScrollOffset > thresholdPx
        }
    }
}

/**
 * Unified circular Liquid Glass icon button used across all primary and secondary top bars:
 * - `38.dp` frosted glass circle (`KettuGlassStyle.Surface`) centered inside a `48.dp` touch target
 * - Tactile `0.92f` spring press scale + clean non-ripple highlight confined to the glass disc
 * - Optional corner [badgeCount] (`99+` cap) with `2.dp` [badgeCutoutColor] cutout ring
 * - Optional corner activity dot ([showActivityDot]) when a quiet indicator is preferred
 */
@Composable
fun KettuGlassIconButton(
    icon: KettuIcon,
    contentDescription: String,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
    loading: Boolean = false,
    visualSize: Dp = 38.dp,
    touchSize: Dp = 48.dp,
    iconSize: Dp = 18.dp,
    tint: Color = Color.Unspecified,
    badgeCount: Int = 0,
    badgeContainerColor: Color = Color.Unspecified,
    badgeContentColor: Color = Color.Unspecified,
    badgeCutoutColor: Color = Color.Unspecified,
    showActivityDot: Boolean = false,
    activityDotColor: Color = Color.Unspecified,
    shadowElevation: Dp = 4.dp,
    hazeState: HazeState? = LocalKettuHazeState.current,
) {
    val colors = Palette.colors
    val resolvedTint = if (tint.isSpecified) tint else colors.ink
    val resolvedCutout = if (badgeCutoutColor.isSpecified) badgeCutoutColor else colors.app
    val resolvedDotColor = if (activityDotColor.isSpecified) activityDotColor else colors.attDot
    val badgeText = if (badgeCount > 0) SessionNavigationHelpers.formatWaitingBadge(badgeCount) else null
    val interactionSource = remember { MutableInteractionSource() }
    val indication = LocalIndication.current
    val interactive = enabled && !loading

    Box(
        modifier = modifier
            .size(touchSize)
            .semantics {
                this.contentDescription = contentDescription
                role = Role.Button
            }
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                enabled = interactive,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(visualSize)
                .alpha(if (enabled || loading) 1f else 0.45f)
                .kettuPressScale(
                    pressedScale = 0.92f,
                    enabled = interactive,
                    interactionSource = interactionSource,
                ),
            contentAlignment = Alignment.Center,
        ) {
            Box(
                modifier = Modifier
                    .size(visualSize)
                    .kettuGlass(
                        shape = CircleShape,
                        style = KettuGlassStyle.Surface,
                        hazeState = hazeState,
                        shadowElevation = shadowElevation,
                    )
                    .indication(interactionSource = interactionSource, indication = indication),
                contentAlignment = Alignment.Center,
            ) {
                if (loading) {
                    DotMatrix(
                        size = 14.dp,
                        color = colors.fox,
                        animated = true,
                    )
                } else {
                    KettuIconView(
                        icon = icon,
                        size = iconSize,
                        tint = resolvedTint,
                    )
                }
            }

            if (badgeText != null) {
                val resolvedBadgeBg = if (badgeContainerColor.isSpecified) badgeContainerColor else colors.attDot
                val resolvedBadgeFg = if (badgeContentColor.isSpecified) badgeContentColor else Color.White
                val xShift = when {
                    badgeText.length >= 3 -> 9.dp
                    badgeText.length == 2 -> 7.dp
                    else -> 4.dp
                }
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = xShift, y = (-6).dp)
                        .heightIn(min = 16.dp)
                        .clip(BadgePillShape)
                        .background(resolvedCutout)
                        .padding(1.5.dp)
                        .clip(BadgePillShape)
                        .background(resolvedBadgeBg)
                        .padding(horizontal = 4.dp, vertical = 1.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Text(
                        text = badgeText,
                        style = KettuType.tag.copy(
                            fontSize = 9.5.sp,
                            lineHeight = 11.sp,
                            fontWeight = FontWeight.Bold,
                            fontFeatureSettings = "tnum",
                        ),
                        color = resolvedBadgeFg,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
            } else if (showActivityDot) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 1.dp, y = (-1).dp)
                        .size(11.dp)
                        .clip(CircleShape)
                        .background(resolvedCutout)
                        .padding(2.dp)
                        .clip(CircleShape)
                        .background(resolvedDotColor),
                )
            }
        }
    }
}

/** Creates and remembers a [HazeState] configured for Kettu's glass surfaces. */
@Composable
fun rememberKettuHazeState(): HazeState = rememberHazeState()

/** Marks a scrollable or content container as the live blur source for descendant glass chrome. */
fun Modifier.kettuHazeSource(
    state: HazeState,
    zIndex: Float = 0f,
    key: Any? = null,
): Modifier = hazeSource(state = state, zIndex = zIndex, key = key)

/**
 * Semantic frosted-glass surface tiers matching Kettu's cross-platform material system.
 */
enum class KettuGlassStyle {
    /** Floating tab dock, compose button, top bar glass circles, scope capsule, and plan strip. */
    Surface,

    /** Floating bottom composer tray, request bar/dock, and project/bot new-session capsules. */
    Tray,

    /** Scroll-activated top bar veil with progressive vertical fade and no drop shadow. */
    Bar,

    /** Floating dropdown menus and anchored popovers. */
    Popover,
}

/**
 * Raised surface tiers matching Kettu's card, control, and popover elevation tokens.
 */
enum class KettuRaise {
    Card,
    Control,
    Popover,
}

private val DarkSurfaceGlassTint = Color(0xFF242428)
private val BadgePillShape = RoundedCornerShape(999.dp)
private val DarkGlassRimBrush = Brush.verticalGradient(
    listOf(
        Color.White.copy(alpha = 0.22f),
        Color.White.copy(alpha = 0.07f),
    ),
)
private val LightGlassRimBrush = Brush.verticalGradient(
    listOf(
        Color.White.copy(alpha = 0.65f),
        Color.Black.copy(alpha = 0.09f),
    ),
)
private val BarProgressiveGradient = HazeProgressive.verticalGradient(
    startIntensity = 1f,
    endIntensity = 0f,
    preferPerformance = true,
)

private val PressScaleSpring = spring<Float>(
    dampingRatio = 0.72f,
    stiffness = 620f,
)

internal fun KettuGlassStyle.defaultShadowElevation(): Dp = when (this) {
    KettuGlassStyle.Surface -> 8.dp
    KettuGlassStyle.Tray -> 10.dp
    KettuGlassStyle.Bar -> 0.dp
    KettuGlassStyle.Popover -> 12.dp
}

internal fun KettuGlassStyle.resolveHazeStyle(
    colors: KettuColors,
    tint: Color,
): HazeStyle {
    val baseTintColor = when (this) {
        KettuGlassStyle.Surface -> if (colors.isDark) {
            DarkSurfaceGlassTint.copy(alpha = 0.72f)
        } else {
            Color.White.copy(alpha = 0.68f)
        }
        KettuGlassStyle.Tray -> colors.tray.copy(alpha = if (colors.isDark) 0.74f else 0.78f)
        KettuGlassStyle.Bar -> colors.app.copy(alpha = if (colors.isDark) 0.78f else 0.76f)
        KettuGlassStyle.Popover -> colors.raised.copy(alpha = 0.84f)
    }
    val fallbackBase = resolveFallbackColor(colors = colors, tint = tint)
    val backgroundColor = when (this) {
        KettuGlassStyle.Surface -> colors.card
        KettuGlassStyle.Tray -> colors.tray
        KettuGlassStyle.Bar -> colors.app
        KettuGlassStyle.Popover -> colors.raised
    }
    val blurRadius = when (this) {
        KettuGlassStyle.Surface -> 22.dp
        KettuGlassStyle.Tray -> 24.dp
        KettuGlassStyle.Bar -> 20.dp
        KettuGlassStyle.Popover -> 24.dp
    }
    val noiseFactor = when (this) {
        KettuGlassStyle.Surface -> 0.03f
        KettuGlassStyle.Tray -> 0.03f
        KettuGlassStyle.Bar -> 0.02f
        KettuGlassStyle.Popover -> 0.025f
    }
    val tints = if (tint.isSpecified && tint.alpha > 0f) {
        listOf(HazeTint(baseTintColor), HazeTint(tint))
    } else {
        listOf(HazeTint(baseTintColor))
    }
    return HazeStyle(
        backgroundColor = backgroundColor,
        tints = tints,
        blurRadius = blurRadius,
        noiseFactor = noiseFactor,
        fallbackTint = HazeTint(fallbackBase),
    )
}

internal fun KettuGlassStyle.resolveFallbackColor(
    colors: KettuColors,
    tint: Color,
): Color {
    val base = when (this) {
        KettuGlassStyle.Surface -> colors.card.copy(alpha = 0.94f)
        KettuGlassStyle.Tray -> colors.tray.copy(alpha = 0.95f)
        KettuGlassStyle.Bar -> colors.app.copy(alpha = 0.94f)
        KettuGlassStyle.Popover -> colors.raised.copy(alpha = 0.96f)
    }
    return if (tint.isSpecified && tint.alpha > 0f) {
        tint.compositeOver(base)
    } else {
        base
    }
}

/**
 * Applies a calibrated dual-tone shadow that always specifies both [ambientColor] and [spotColor],
 * avoiding Android's harsh default black spot halo.
 */
@Composable
fun Modifier.kettuShadow(
    elevation: Dp,
    shape: Shape,
    ambientAlphaLight: Float = 0.06f,
    spotAlphaLight: Float = 0.11f,
    ambientAlphaDark: Float = 0.30f,
    spotAlphaDark: Float = 0.50f,
): Modifier {
    if (elevation <= 0.dp) return this
    val isDark = Palette.colors.isDark
    val ambient = Color.Black.copy(alpha = if (isDark) ambientAlphaDark else ambientAlphaLight)
    val spot = Color.Black.copy(alpha = if (isDark) spotAlphaDark else spotAlphaLight)
    return this.shadow(
        elevation = elevation,
        shape = shape,
        clip = false,
        ambientColor = ambient,
        spotColor = spot,
    )
}

/**
 * Applies Kettu's frosted Liquid Glass surface:
 * 1. Dual-tone soft drop shadow outside the clip boundary (when elevation > 0).
 * 2. Clipping to [shape].
 * 3. Live [hazeEffect] backdrop blur when [hazeState] is provided (with automatic translucent
 *    fallback on Android < 12), or crisp translucent fill when [hazeState] is null.
 * 4. Inner `0.5.dp` top-lit specular hairline rim (or semantic [borderColor] such as `attRing`).
 */
@Composable
fun Modifier.kettuGlass(
    shape: Shape,
    style: KettuGlassStyle = KettuGlassStyle.Surface,
    hazeState: HazeState? = LocalKettuHazeState.current,
    tint: Color = Color.Unspecified,
    borderColor: Color = Color.Unspecified,
    borderWidth: Dp = 0.5.dp,
    showBorder: Boolean = style != KettuGlassStyle.Bar,
    shadowElevation: Dp = Dp.Unspecified,
    alpha: Float = 1f,
    progressive: HazeProgressive? = null,
): Modifier {
    val clampedAlpha = alpha.coerceIn(0f, 1f)
    if (clampedAlpha <= 0.001f) return this

    val colors = Palette.colors
    val resolvedShadow = if (shadowElevation.isSpecified) shadowElevation else style.defaultShadowElevation()
    val hazeStyle = remember(style, colors, tint) {
        style.resolveHazeStyle(colors = colors, tint = tint)
    }
    val fallbackColor = remember(style, colors, tint) {
        style.resolveFallbackColor(colors = colors, tint = tint)
    }

    var result = this
    if (resolvedShadow > 0.dp) {
        val isDark = colors.isDark
        result = result.shadow(
            elevation = resolvedShadow,
            shape = shape,
            clip = false,
            ambientColor = Color.Black.copy(alpha = (if (isDark) 0.30f else 0.06f) * clampedAlpha),
            spotColor = Color.Black.copy(alpha = (if (isDark) 0.50f else 0.11f) * clampedAlpha),
        )
    }

    result = result.clip(shape)

    result = if (hazeState != null) {
        val resolvedProgressive = progressive ?: if (style == KettuGlassStyle.Bar) BarProgressiveGradient else null
        result.hazeEffect(state = hazeState, style = hazeStyle) {
            this.alpha = clampedAlpha
            // 开启 Haze 自动降采样：20-24dp 大半径模糊在降采样纹理上视觉一致，
            // 同时将高分屏实时 RenderEffect 模糊的 GPU 填充开销降至原来的 1/4 ~ 1/9。
            this.inputScale = HazeInputScale.Auto
            if (resolvedProgressive != null) {
                this.progressive = resolvedProgressive
            }
        }
    } else if (style == KettuGlassStyle.Bar) {
        val topColor = fallbackColor.copy(alpha = fallbackColor.alpha * clampedAlpha)
        result.background(
            brush = Brush.verticalGradient(
                0f to topColor,
                0.78f to topColor.copy(alpha = topColor.alpha * 0.85f),
                1f to topColor.copy(alpha = 0f),
            ),
            shape = shape,
        )
    } else {
        result.background(
            color = fallbackColor.copy(alpha = fallbackColor.alpha * clampedAlpha),
            shape = shape,
        )
    }

    if (showBorder && borderWidth > 0.dp) {
        result = if (borderColor.isSpecified) {
            result.border(borderWidth, borderColor.copy(alpha = borderColor.alpha * clampedAlpha), shape)
        } else {
            val rimBrush = if (clampedAlpha >= 0.999f) {
                if (colors.isDark) DarkGlassRimBrush else LightGlassRimBrush
            } else if (colors.isDark) {
                Brush.verticalGradient(
                    listOf(
                        Color.White.copy(alpha = 0.22f * clampedAlpha),
                        Color.White.copy(alpha = 0.07f * clampedAlpha),
                    ),
                )
            } else {
                Brush.verticalGradient(
                    listOf(
                        Color.White.copy(alpha = 0.65f * clampedAlpha),
                        Color.Black.copy(alpha = 0.09f * clampedAlpha),
                    ),
                )
            }
            result.border(borderWidth, rimBrush, shape)
        }
    }

    return result
}

/**
 * Applies Kettu's raised solid surface styling (hairline ring + calibrated dual-tone shadow)
 * matching the three elevation levels (`Card`, `Control`, `Popover`).
 */
@Composable
fun Modifier.kettuRaised(
    raise: KettuRaise = KettuRaise.Card,
    shape: Shape = RoundedCornerShape(14.dp),
    fill: Color = Color.Unspecified,
    borderColor: Color = Color.Unspecified,
): Modifier {
    val colors = Palette.colors
    val isDark = colors.isDark
    val resolvedFill = when {
        fill.isSpecified -> fill
        raise == KettuRaise.Popover -> colors.raised
        else -> colors.card
    }
    val elevation = when (raise) {
        KettuRaise.Card -> 1.5.dp
        KettuRaise.Control -> 2.dp
        KettuRaise.Popover -> 12.dp
    }
    val ambientAlpha = when (raise) {
        KettuRaise.Card -> if (isDark) 0.26f else 0.04f
        KettuRaise.Control -> if (isDark) 0.28f else 0.05f
        KettuRaise.Popover -> if (isDark) 0.32f else 0.06f
    }
    val spotAlpha = when (raise) {
        KettuRaise.Card -> if (isDark) 0.36f else 0.06f
        KettuRaise.Control -> if (isDark) 0.40f else 0.08f
        KettuRaise.Popover -> if (isDark) 0.55f else 0.14f
    }
    val ring = when {
        borderColor.isSpecified -> borderColor
        raise == KettuRaise.Card -> if (isDark) Color.White.copy(alpha = 0.11f) else Color.Black.copy(alpha = 0.08f)
        raise == KettuRaise.Control -> if (isDark) Color.White.copy(alpha = 0.16f) else Color.Black.copy(alpha = 0.14f)
        else -> if (isDark) Color.White.copy(alpha = 0.14f) else Color.Black.copy(alpha = 0.10f)
    }
    return this
        .shadow(
            elevation = elevation,
            shape = shape,
            clip = false,
            ambientColor = Color.Black.copy(alpha = ambientAlpha),
            spotColor = Color.Black.copy(alpha = spotAlpha),
        )
        .clip(shape)
        .background(resolvedFill, shape)
        .border(0.5.dp, ring, shape)
}

/**
 * Clean non-ripple press indication: smoothly fades a subtle [hoverColor] highlight (`60ms` in,
 * `140ms` out) in the draw phase with zero radial Material ripple wave and zero recompositions.
 */
data class KettuPressIndication(
    val hoverColor: Color,
) : IndicationNodeFactory {
    override fun create(interactionSource: InteractionSource): DelegatableNode =
        KettuPressIndicationNode(interactionSource = interactionSource, hoverColor = hoverColor)
}

private class KettuPressIndicationNode(
    private val interactionSource: InteractionSource,
    private val hoverColor: Color,
) : Modifier.Node(), DrawModifierNode {
    private val overlayAlpha = Animatable(0f)

    override fun onAttach() {
        coroutineScope.launch {
            var pressCount = 0
            var hoverCount = 0
            var focusCount = 0
            var animJob: Job? = null
            interactionSource.interactions.collect { interaction ->
                when (interaction) {
                    is PressInteraction.Press -> pressCount++
                    is PressInteraction.Release,
                    is PressInteraction.Cancel,
                    -> pressCount = (pressCount - 1).coerceAtLeast(0)
                    is HoverInteraction.Enter -> hoverCount++
                    is HoverInteraction.Exit -> hoverCount = (hoverCount - 1).coerceAtLeast(0)
                    is FocusInteraction.Focus -> focusCount++
                    is FocusInteraction.Unfocus -> focusCount = (focusCount - 1).coerceAtLeast(0)
                }
                val target = when {
                    pressCount > 0 -> 1f
                    hoverCount > 0 || focusCount > 0 -> 0.7f
                    else -> 0f
                }
                val durationMs = if (target > overlayAlpha.value) 60 else 140
                animJob?.cancel()
                animJob = coroutineScope.launch {
                    overlayAlpha.animateTo(
                        targetValue = target,
                        animationSpec = tween(durationMillis = durationMs, easing = FastOutSlowInEasing),
                    )
                }
            }
        }
    }

    override fun ContentDrawScope.draw() {
        drawContent()
        val factor = overlayAlpha.value
        if (factor > 0.001f) {
            drawRect(color = hoverColor.copy(alpha = hoverColor.alpha * factor))
        }
    }
}

/**
 * Tactile spring press scale for floating buttons, pills, and interactive cards.
 * Runs entirely in a [Modifier.Node] graphics layer with zero recompositions and observes pointer
 * press state passively without consuming events, so downstream `clickable` and parent scrolling
 * containers continue working normally.
 */
fun Modifier.kettuPressScale(
    pressedScale: Float = 0.94f,
    enabled: Boolean = true,
    interactionSource: InteractionSource? = null,
): Modifier = this then KettuPressScaleElement(
    pressedScale = pressedScale,
    enabled = enabled,
    interactionSource = interactionSource,
)

private data class KettuPressScaleElement(
    val pressedScale: Float,
    val enabled: Boolean,
    val interactionSource: InteractionSource?,
) : ModifierNodeElement<KettuPressScaleNode>() {
    override fun create(): KettuPressScaleNode = KettuPressScaleNode(
        pressedScale = pressedScale,
        enabled = enabled,
        interactionSource = interactionSource,
    )

    override fun update(node: KettuPressScaleNode) {
        node.updateParams(
            pressedScale = pressedScale,
            enabled = enabled,
            interactionSource = interactionSource,
        )
    }

    override fun InspectorInfo.inspectableProperties() {
        name = "kettuPressScale"
        properties["pressedScale"] = pressedScale
        properties["enabled"] = enabled
    }
}

private class KettuPressScaleNode(
    private var pressedScale: Float,
    private var enabled: Boolean,
    private var interactionSource: InteractionSource?,
) : DelegatingNode(), LayoutModifierNode {
    private val scale = Animatable(1f)
    private var animJob: Job? = null
    private var interactionJob: Job? = null

    init {
        delegate(
            SuspendingPointerInputModifierNode {
                awaitEachGesture {
                    val down = awaitFirstDown(requireUnconsumed = false, pass = PointerEventPass.Initial)
                    if (!enabled || interactionSource != null) return@awaitEachGesture
                    animatePressed(true)
                    val downPos = down.position
                    val slop = viewConfiguration.touchSlop
                    try {
                        while (true) {
                            val event = awaitPointerEvent(pass = PointerEventPass.Final)
                            val change = event.changes.firstOrNull { it.id == down.id }
                            if (change == null || !change.pressed) {
                                break
                            }
                            val dx = change.position.x - downPos.x
                            val dy = change.position.y - downPos.y
                            val outOfBounds = change.position.x < 0f ||
                                change.position.y < 0f ||
                                change.position.x > size.width ||
                                change.position.y > size.height
                            if (outOfBounds || dx * dx + dy * dy > slop * slop) {
                                break
                            }
                        }
                    } finally {
                        animatePressed(false)
                    }
                }
            },
        )
    }

    override fun onAttach() {
        startCollectingInteractions()
    }

    override fun onDetach() {
        interactionJob?.cancel()
        interactionJob = null
        animJob?.cancel()
        animJob = null
    }

    fun updateParams(
        pressedScale: Float,
        enabled: Boolean,
        interactionSource: InteractionSource?,
    ) {
        val sourceChanged = this.interactionSource != interactionSource
        val enabledChanged = this.enabled != enabled
        this.pressedScale = pressedScale
        this.enabled = enabled
        this.interactionSource = interactionSource
        if (!enabled) {
            animatePressed(false)
        }
        if (isAttached && (sourceChanged || enabledChanged)) {
            startCollectingInteractions()
        }
    }

    private fun startCollectingInteractions() {
        interactionJob?.cancel()
        interactionJob = null
        val source = interactionSource ?: return
        if (!enabled) return
        interactionJob = coroutineScope.launch {
            var pressCount = 0
            source.interactions.collect { interaction ->
                when (interaction) {
                    is PressInteraction.Press -> pressCount++
                    is PressInteraction.Release,
                    is PressInteraction.Cancel,
                    -> pressCount = (pressCount - 1).coerceAtLeast(0)
                }
                animatePressed(pressCount > 0)
            }
        }
    }

    private fun animatePressed(pressed: Boolean) {
        if (!isAttached) return
        val target = if (pressed && enabled) pressedScale else 1f
        animJob?.cancel()
        animJob = coroutineScope.launch {
            scale.animateTo(targetValue = target, animationSpec = PressScaleSpring)
        }
    }

    override fun MeasureScope.measure(
        measurable: Measurable,
        constraints: Constraints,
    ): MeasureResult {
        val placeable = measurable.measure(constraints)
        return layout(placeable.width, placeable.height) {
            placeable.placeWithLayer(0, 0) {
                val s = scale.value
                scaleX = s
                scaleY = s
            }
        }
    }
}
