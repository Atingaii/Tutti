package cn.sparkon.tutti.ui.common

import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.Spring
import androidx.compose.animation.core.spring
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.Orientation
import androidx.compose.foundation.gestures.draggable
import androidx.compose.foundation.gestures.rememberDraggableState
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.width
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.compositionLocalOf
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlin.math.roundToInt
import kotlinx.coroutines.launch
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette

/** 列表行侧滑后露出的单个操作按钮定义。 */
@Immutable
data class SwipeRowAction(
    val icon: KettuIcon,
    val label: String,
    val backgroundColor: Color,
    val contentColor: Color = Color.White,
    val onClick: () -> Unit,
)

/**
 * Builds TalkBack custom accessibility actions mirroring a [SwipeRevealRow]'s leading and trailing
 * swipe actions in their exact order, routing each invocation through [onInvoke].
 */
internal fun buildSwipeAccessibilityActions(
    leadingActions: List<SwipeRowAction>,
    trailingActions: List<SwipeRowAction>,
    onInvoke: (SwipeRowAction) -> Unit,
): List<CustomAccessibilityAction> = buildList(leadingActions.size + trailingActions.size) {
    for (action in leadingActions) {
        if (action.label.isNotBlank()) {
            add(
                CustomAccessibilityAction(action.label) {
                    onInvoke(action)
                    true
                },
            )
        }
    }
    for (action in trailingActions) {
        if (action.label.isNotBlank()) {
            add(
                CustomAccessibilityAction(action.label) {
                    onInvoke(action)
                    true
                },
            )
        }
    }
}

/**
 * Custom accessibility actions provided by an enclosing [SwipeRevealRow] so the row's clickable
 * semantics node can expose them directly on the focused TalkBack element (and merge them with
 * any additional custom actions such as drag-reorder steps).
 */
internal val LocalSwipeRevealActions = compositionLocalOf<List<CustomAccessibilityAction>> {
    emptyList()
}

/**
 * Merges swipe actions ahead of any extra custom accessibility actions (such as drag-reorder
 * steps) so neither overwrites the other on the same semantics node.
 */
internal fun mergeSwipeAccessibilityActions(
    swipeActions: List<CustomAccessibilityAction>,
    extraActions: List<CustomAccessibilityAction> = emptyList(),
): List<CustomAccessibilityAction> = when {
    swipeActions.isEmpty() -> extraActions
    extraActions.isEmpty() -> swipeActions
    else -> swipeActions + extraActions
}

/**
 * Attaches the enclosing [SwipeRevealRow]'s custom accessibility actions to the same semantics
 * node as the row's click/tap modifier, preserving [extraActions] after the swipe actions.
 * Leaves the modifier untouched when neither list has any actions.
 */
@Composable
internal fun Modifier.swipeRevealSemantics(
    extraActions: List<CustomAccessibilityAction> = emptyList(),
): Modifier {
    val merged = mergeSwipeAccessibilityActions(LocalSwipeRevealActions.current, extraActions)
    return if (merged.isNotEmpty()) {
        this.semantics { customActions = merged }
    } else {
        this
    }
}

private val EmptySwipeClose: () -> Unit = {}

private val SwipeSettleSpring = spring<Float>(
    dampingRatio = Spring.DampingRatioNoBouncy,
    stiffness = Spring.StiffnessMedium,
)

/**
 * 两段式侧滑操作行（对齐 iOS swipeActions 交互体验）：
 * - 左滑露出右侧按钮组（例如「归档」+「删除」），松手吸附停留供点击选择，绝不误触发直接归档或删除；
 * - 右滑露出左侧按钮组（例如「置顶/取消置顶」+「标为已读/未读」）；
 * - 使用原生水平 draggable，不干扰外层 LazyColumn 垂直滚动；
 * - 通过共享 openedKey 确保整个列表同时最多仅展开一行，展开新行或列表滚动时自动平滑收回。
 */
@Composable
fun SwipeRevealRow(
    itemKey: String,
    openedKey: String?,
    onOpenedKeyChange: (String?) -> Unit,
    leadingActions: List<SwipeRowAction> = emptyList(),
    trailingActions: List<SwipeRowAction> = emptyList(),
    actionWidth: Dp = 74.dp,
    contentBackground: Color = Palette.colors.app,
    idleBackground: Color = contentBackground,
    modifier: Modifier = Modifier,
    content: @Composable (isRevealed: Boolean, close: () -> Unit) -> Unit,
) {
    // 无任何侧滑动作时走零状态、零协程、零手势直通路径，降低首页大列表组合与滚动开销
    if (leadingActions.isEmpty() && trailingActions.isEmpty()) {
        CompositionLocalProvider(LocalSwipeRevealActions provides emptyList()) {
            Box(modifier = modifier.fillMaxWidth()) {
                content(false, EmptySwipeClose)
            }
        }
        return
    }

    val density = LocalDensity.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()
    val leadingWidthPx = with(density) { (actionWidth * leadingActions.size).toPx() }
    val trailingWidthPx = with(density) { (actionWidth * trailingActions.size).toPx() }
    val maxOverscrollPx = with(density) { 20.dp.toPx() }

    val offsetX = remember(itemKey) { Animatable(0f) }
    var thresholdCrossedSide by remember(itemKey) { mutableIntStateOf(0) }
    val latestOpenedKey by rememberUpdatedState(openedKey)
    val latestOnOpenedKeyChange by rememberUpdatedState(onOpenedKeyChange)
    val isOtherOrNoneOpened = openedKey != itemKey

    // 仅当本行不是当前展开行且存在非零位移时才平滑弹回关闭，避免切换展开行时无关行反复重启协程
    LaunchedEffect(isOtherOrNoneOpened, itemKey) {
        if (isOtherOrNoneOpened && offsetX.value != 0f) {
            offsetX.animateTo(0f, animationSpec = SwipeSettleSpring)
        }
    }

    val closeSelf: () -> Unit = remember(itemKey, scope, offsetX) {
        {
            if (latestOpenedKey == itemKey) {
                latestOnOpenedKeyChange(null)
            }
            if (offsetX.value != 0f || offsetX.isRunning) {
                scope.launch {
                    offsetX.animateTo(0f, animationSpec = SwipeSettleSpring)
                }
            }
        }
    }

    val invokeAction: (SwipeRowAction) -> Unit = remember(closeSelf) {
        { action ->
            closeSelf()
            action.onClick()
        }
    }

    val accessibilityActions = remember(leadingActions, trailingActions, invokeAction) {
        buildSwipeAccessibilityActions(
            leadingActions = leadingActions,
            trailingActions = trailingActions,
            onInvoke = invokeAction,
        )
    }

    val dragState = rememberDraggableState { delta ->
        val raw = offsetX.value + delta
        val minBound = if (trailingWidthPx > 0f) -(trailingWidthPx + maxOverscrollPx) else 0f
        val maxBound = if (leadingWidthPx > 0f) (leadingWidthPx + maxOverscrollPx) else 0f
        // 超出按钮总宽时施加阻尼，保持原生弹性手感
        val damped = when {
            raw < -trailingWidthPx && trailingWidthPx > 0f -> {
                val extra = raw + trailingWidthPx
                -trailingWidthPx + extra * 0.25f
            }
            raw > leadingWidthPx && leadingWidthPx > 0f -> {
                val extra = raw - leadingWidthPx
                leadingWidthPx + extra * 0.25f
            }
            else -> raw
        }.coerceIn(minBound, maxBound)
        // Fire semantic threshold haptic once when crossing into the reveal zone.
        if (trailingWidthPx > 0f && damped <= -trailingWidthPx * 0.4f) {
            if (thresholdCrossedSide != -1) {
                thresholdCrossedSide = -1
                haptics.threshold()
            }
        } else if (leadingWidthPx > 0f && damped >= leadingWidthPx * 0.4f) {
            if (thresholdCrossedSide != 1) {
                thresholdCrossedSide = 1
                haptics.threshold()
            }
        } else if (
            (thresholdCrossedSide == -1 && damped > -trailingWidthPx * 0.25f) ||
            (thresholdCrossedSide == 1 && damped < leadingWidthPx * 0.25f)
        ) {
            thresholdCrossedSide = 0
        }
        scope.launch {
            offsetX.snapTo(damped)
        }
    }

    // 用 derivedStateOf 隔离布尔阈值切换，确保 120Hz 水平拖拽仅走布局阶段 offset 而不每帧重组 content
    val showLeading by remember(offsetX) { derivedStateOf { offsetX.value > 0.5f } }
    val showTrailing by remember(offsetX) { derivedStateOf { offsetX.value < -0.5f } }
    val isOffsetActive by remember(offsetX) { derivedStateOf { kotlin.math.abs(offsetX.value) > 0.5f } }
    val isRevealed by remember(openedKey, itemKey, offsetX) {
        derivedStateOf { openedKey == itemKey || kotlin.math.abs(offsetX.value) > 1f }
    }

    Box(
        modifier = modifier
            .fillMaxWidth()
            .clipToBounds(),
    ) {
        // 左侧露出的按钮组（右滑显示）
        if (leadingActions.isNotEmpty() && showLeading) {
            Row(
                modifier = Modifier
                    .matchParentSize(),
                horizontalArrangement = Arrangement.Start,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                leadingActions.forEach { action ->
                    SwipeActionButton(
                        action = action,
                        width = actionWidth,
                        onClick = { invokeAction(action) },
                    )
                }
            }
        }

        // 右侧露出的按钮组（左滑显示）
        if (trailingActions.isNotEmpty() && showTrailing) {
            Row(
                modifier = Modifier
                    .matchParentSize(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                trailingActions.forEach { action ->
                    SwipeActionButton(
                        action = action,
                        width = actionWidth,
                        onClick = { invokeAction(action) },
                    )
                }
            }
        }

        // 前景内容层：静止时使用 idleBackground（可透出树线），滑动时使用不透明 contentBackground 遮盖底层按钮
        val activeBg = if (isOffsetActive) contentBackground else idleBackground
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .offset { IntOffset(offsetX.value.roundToInt(), 0) }
                .background(activeBg)
                .draggable(
                    orientation = Orientation.Horizontal,
                    state = dragState,
                    onDragStarted = {
                        thresholdCrossedSide = when {
                            trailingWidthPx > 0f && offsetX.value <= -trailingWidthPx * 0.4f -> -1
                            leadingWidthPx > 0f && offsetX.value >= leadingWidthPx * 0.4f -> 1
                            else -> 0
                        }
                        // 开始拖拽当前行时，立即收起列表中之前展开的其他行
                        if (latestOpenedKey != null && latestOpenedKey != itemKey) {
                            latestOnOpenedKeyChange(null)
                        }
                    },
                    onDragStopped = { velocity ->
                        val current = offsetX.value
                        val target = when {
                            // 左滑露出右侧按钮（归档 / 删除）
                            current < 0f && trailingWidthPx > 0f -> {
                                val openTrailing = velocity < -550f ||
                                    (velocity <= 350f && -current >= trailingWidthPx * 0.4f)
                                if (openTrailing) -trailingWidthPx else 0f
                            }
                            // 右滑露出左侧按钮（置顶 / 未读）
                            current > 0f && leadingWidthPx > 0f -> {
                                val openLeading = velocity > 550f ||
                                    (velocity >= -350f && current >= leadingWidthPx * 0.4f)
                                if (openLeading) leadingWidthPx else 0f
                            }
                            else -> 0f
                        }
                        if (target != 0f) {
                            latestOnOpenedKeyChange(itemKey)
                        } else if (latestOpenedKey == itemKey) {
                            latestOnOpenedKeyChange(null)
                        }
                        scope.launch {
                            offsetX.animateTo(target, animationSpec = SwipeSettleSpring)
                        }
                    },
                ),
        ) {
            CompositionLocalProvider(LocalSwipeRevealActions provides accessibilityActions) {
                content(isRevealed, closeSelf)
            }
        }
    }
}

@Composable
private fun SwipeActionButton(
    action: SwipeRowAction,
    width: Dp,
    onClick: () -> Unit,
) {
    Box(
        modifier = Modifier
            .width(width)
            .fillMaxHeight()
            .background(action.backgroundColor)
            .clickable(onClick = onClick)
            .padding(horizontal = 4.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            KettuIconView(
                icon = action.icon,
                size = 18.dp,
                tint = action.contentColor,
            )
            Text(
                text = action.label,
                style = KettuType.tag.copy(
                    fontSize = 11.sp,
                    fontWeight = FontWeight.Medium,
                    lineHeight = 13.sp,
                ),
                color = action.contentColor,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}
