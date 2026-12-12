package cn.sparkon.tutti.ui.main

import androidx.activity.BackEventCompat
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import kotlin.math.abs
import kotlin.math.roundToInt
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection

/**
 * Identity of a single layer rendered in [PhoneMainShell]'s 2-layer navigation stack.
 * Stable [stateKey] values let Compose `key(...)` and `SaveableStateHolder` preserve composition
 * and scroll state across push, pop, and predictive-back handoffs without re-mounting screens.
 */
internal sealed interface PhoneNavEntry {
    val stateKey: String

    /**
     * All primary tabs share a single stable [stateKey] (`"tab_root"`) so switching sections in
     * [PhoneFloatingBottomBar] never destroys and remounts [PhoneTabRootContent], its Haze blur
     * surface, its top bar, or the sliding bottom dock indicator. Per-tab scroll and UI state stay
     * isolated inside `PhoneTabRootContent` under `"tab_content:<section>"`.
     */
    data class TabRoot(val section: AppSection) : PhoneNavEntry {
        override val stateKey: String = TAB_ROOT_STATE_KEY
    }

    data class Route(
        val section: AppSection,
        val depth: Int,
        val route: AppRoute,
    ) : PhoneNavEntry {
        override val stateKey: String = "route:${section.name}:$depth:$route"
    }
}

internal const val TAB_ROOT_STATE_KEY = "tab_root"
internal const val TAB_DOCK_OVERSCROLL_DAMPING = 0.18f
internal const val TAB_DOCK_MAX_STRETCH_X = 0.07f
internal const val TAB_DOCK_MAX_LIFT_Y = 0.05f

/**
 * Maps a horizontal touch X offset inside the 4-tab dock track to a continuous fractional slot
 * index in `0f..(tabCount - 1)` with gentle rubber-band damping beyond either end.
 */
internal fun tabSlotPositionFromOffset(
    offsetPx: Float,
    slotWidthPx: Float,
    tabCount: Int,
): Float {
    if (tabCount <= 1 || slotWidthPx <= 0f) return 0f
    val maxIndex = (tabCount - 1).toFloat()
    val raw = (offsetPx / slotWidthPx) - 0.5f
    return when {
        raw < 0f -> raw * TAB_DOCK_OVERSCROLL_DAMPING
        raw > maxIndex -> maxIndex + (raw - maxIndex) * TAB_DOCK_OVERSCROLL_DAMPING
        else -> raw
    }
}

/** Rounds a fractional tab slot position to the nearest valid tab index. */
internal fun nearestTabIndex(slotPosition: Float, tabCount: Int): Int {
    if (tabCount <= 1) return 0
    return slotPosition.roundToInt().coerceIn(0, tabCount - 1)
}

/**
 * Computes subtle horizontal stretch and vertical lift for the Liquid Glass sliding tab pill while
 * it travels between tabs or tracks a live finger scrub.
 */
internal fun computeTabPillLiquidScale(
    currentPosition: Float,
    targetIndex: Int,
    isDragging: Boolean,
): Pair<Float, Float> {
    val travel = (abs(targetIndex - currentPosition) + if (isDragging) 0.45f else 0f).coerceIn(0f, 1f)
    return (1f + TAB_DOCK_MAX_STRETCH_X * travel) to (1f + TAB_DOCK_MAX_LIFT_Y * travel)
}

/** Resolves the top entry for [stack] in [section] (`TabRoot` when the stack is empty). */
internal fun phoneTopNavEntry(section: AppSection, stack: List<AppRoute>): PhoneNavEntry =
    if (stack.isEmpty()) {
        PhoneNavEntry.TabRoot(section)
    } else {
        PhoneNavEntry.Route(section = section, depth = stack.lastIndex, route = stack.last())
    }

/** Resolves the entry immediately beneath the top of a non-empty [stack]. */
internal fun phonePreviousNavEntry(section: AppSection, stack: List<AppRoute>): PhoneNavEntry =
    if (stack.size <= 1) {
        PhoneNavEntry.TabRoot(section)
    } else {
        PhoneNavEntry.Route(
            section = section,
            depth = stack.lastIndex - 1,
            route = stack[stack.lastIndex - 1],
        )
    }

/**
 * Pure frame-level transform outputs for the 2-layer phone navigation stack.
 * Consumed directly inside `graphicsLayer` so push, pop, and 120Hz predictive-back frames cause
 * zero recompositions.
 */
internal data class PhoneTransitionVisuals(
    val underlayOffsetFraction: Float,
    val underlayScrimAlpha: Float,
    val overlayOffsetFraction: Float,
    val overlayOffsetDp: Float,
    val overlayScale: Float,
    val overlayCornerDp: Float,
    val overlayAlpha: Float,
    val overlayShadowDp: Float,
    val edgeShadowAlpha: Float,
)

internal const val PUSH_POP_PARALLAX_FRACTION = 0.16f
internal const val PREDICTIVE_LEFT_MAX_SLIDE_FRACTION = 0.55f
internal const val NAV_UNDERLAY_MAX_SCRIM_ALPHA_LIGHT = 0.06f
internal const val NAV_UNDERLAY_MAX_SCRIM_ALPHA_DARK = 0.22f
internal const val NAV_EDGE_SHADOW_MAX_ALPHA_LIGHT = 0.08f
internal const val NAV_EDGE_SHADOW_MAX_ALPHA_DARK = 0.24f

/**
 * Computes full-bleed horizontal push/pop parallax transforms for [progress] in `0f..1f`:
 * - `0f`: overlay off-screen right (`+100%`), underlay at rest (`0%`, scrim `0`).
 * - `1f`: overlay settled (`0%`), underlay shifted `-16%` with subtle theme-tuned scrim.
 */
internal fun computePushPopVisuals(
    progress: Float,
    isDark: Boolean,
): PhoneTransitionVisuals {
    val p = progress.coerceIn(0f, 1f)
    val maxScrim = if (isDark) NAV_UNDERLAY_MAX_SCRIM_ALPHA_DARK else NAV_UNDERLAY_MAX_SCRIM_ALPHA_LIGHT
    val maxEdgeShadow = if (isDark) NAV_EDGE_SHADOW_MAX_ALPHA_DARK else NAV_EDGE_SHADOW_MAX_ALPHA_LIGHT
    // Fade the left-edge drop shadow smoothly to zero at both endpoints so settled screens cast none.
    val edgeVisibility = (4f * p * (1f - p)).coerceIn(0f, 1f)
    return PhoneTransitionVisuals(
        underlayOffsetFraction = -PUSH_POP_PARALLAX_FRACTION * p,
        underlayScrimAlpha = maxScrim * p,
        overlayOffsetFraction = 1f - p,
        overlayOffsetDp = 0f,
        overlayScale = 1f,
        overlayCornerDp = 0f,
        overlayAlpha = 1f,
        overlayShadowDp = 0f,
        edgeShadowAlpha = maxEdgeShadow * edgeVisibility,
    )
}

/**
 * Returns whether the 2-layer predictive-back drag stack should mount beneath the top screen.
 * Right-edge drags keep the active screen full-bleed so system edge-arrow affordances never fight
 * counter-directional card motion; releasing still runs a crisp rightward full-bleed Pop.
 */
internal fun shouldShowPredictiveBackLayer(
    progress: Float,
    swipeEdge: Int,
): Boolean = swipeEdge != BackEventCompat.EDGE_RIGHT && progress > 0.001f

/**
 * Computes full-bleed horizontal predictive-back transforms while the user drags with [progress]
 * in `0f..1f`:
 * - Left-edge drags slide the full-bleed overlay smoothly rightward up to 55% of the screen width
 *   using the exact same curve as [computePushPopVisuals] for C1 handoff continuity on commit.
 * - Right-edge drags stay settled at `progress = 1f` with no shrinking card or corner clipping.
 */
internal fun computePredictiveBackVisuals(
    progress: Float,
    swipeEdge: Int,
    isDark: Boolean,
): PhoneTransitionVisuals {
    if (swipeEdge == BackEventCompat.EDGE_RIGHT) {
        return computePushPopVisuals(progress = 1f, isDark = isDark)
    }
    val pushProgress = 1f - (progress.coerceIn(0f, 1f) * PREDICTIVE_LEFT_MAX_SLIDE_FRACTION)
    return computePushPopVisuals(progress = pushProgress, isDark = isDark)
}

/**
 * Maps a committed predictive-back gesture ([commitProgress], [swipeEdge]) into the exact
 * starting `progress` (`0f..1f`) for the unified full-bleed [computePushPopVisuals] Pop animation.
 */
internal fun predictiveCommitStartProgress(
    commitProgress: Float,
    swipeEdge: Int,
): Float {
    if (swipeEdge == BackEventCompat.EDGE_RIGHT) return 1f
    return (1f - commitProgress.coerceIn(0f, 1f) * PREDICTIVE_LEFT_MAX_SLIDE_FRACTION).coerceIn(0f, 1f)
}

/** 手机端 2 层导航转场方向。 */
internal enum class PhoneTransitionKind { Push, Pop }

/** 手机端 2 层导航栈中单层的渲染角色。 */
internal enum class PhoneLayerRole { Active, Underlay, Overlay }

/**
 * 单个渲染图层专属的视觉进度来源。
 * 每个转场图层直接绑定所属转场实例或预测性返回手势的进度读取器，绝不回退读取外部可置空的
 * `activeTransition` 状态，从根源杜绝动画结束/手势提交瞬间的单帧回弹闪屏。
 */
internal sealed interface PhoneLayerVisualSource {
    /** 静止激活层，固定保持就位状态。 */
    data object Static : PhoneLayerVisualSource

    /** 绑定某一次 Push/Pop 转场实例的独占动画进度（`0f..1f`）。 */
    class Transition(
        val progressProvider: () -> Float,
    ) : PhoneLayerVisualSource

    /** 绑定预测性返回手势实时拖拽进度与滑动边缘。 */
    class PredictiveBack(
        val progressProvider: () -> Float,
        val swipeEdgeProvider: () -> Int,
    ) : PhoneLayerVisualSource
}

/** 手机端 2 层导航渲染树中的单个图层描述。 */
internal data class PhoneRenderLayer(
    val entry: PhoneNavEntry,
    val role: PhoneLayerRole,
    val visualSource: PhoneLayerVisualSource,
)

/** 按图层绑定的 [PhoneLayerVisualSource] 计算当前帧的纯视觉变换参数。 */
internal fun resolvePhoneLayerVisuals(
    source: PhoneLayerVisualSource,
    isDark: Boolean,
): PhoneTransitionVisuals = when (source) {
    PhoneLayerVisualSource.Static -> computePushPopVisuals(progress = 1f, isDark = isDark)
    is PhoneLayerVisualSource.Transition -> computePushPopVisuals(
        progress = source.progressProvider(),
        isDark = isDark,
    )
    is PhoneLayerVisualSource.PredictiveBack -> computePredictiveBackVisuals(
        progress = source.progressProvider(),
        swipeEdge = source.swipeEdgeProvider(),
        isDark = isDark,
    )
}

/** 构建当前帧应挂载的手机端导航图层列表，确保每个图层持有独立且不可串台的视觉来源。 */
internal fun buildPhoneRenderLayers(
    transitionUnderlay: PhoneNavEntry?,
    transitionOverlay: PhoneNavEntry?,
    transitionVisualSource: PhoneLayerVisualSource.Transition?,
    isPredictiveDragging: Boolean,
    section: AppSection,
    currentStack: List<AppRoute>,
    predictiveVisualSource: PhoneLayerVisualSource.PredictiveBack,
): List<PhoneRenderLayer> = when {
    transitionUnderlay != null && transitionOverlay != null && transitionVisualSource != null -> listOf(
        PhoneRenderLayer(
            entry = transitionUnderlay,
            role = PhoneLayerRole.Underlay,
            visualSource = transitionVisualSource,
        ),
        PhoneRenderLayer(
            entry = transitionOverlay,
            role = PhoneLayerRole.Overlay,
            visualSource = transitionVisualSource,
        ),
    )
    isPredictiveDragging && currentStack.isNotEmpty() -> listOf(
        PhoneRenderLayer(
            entry = phonePreviousNavEntry(section, currentStack),
            role = PhoneLayerRole.Underlay,
            visualSource = predictiveVisualSource,
        ),
        PhoneRenderLayer(
            entry = phoneTopNavEntry(section, currentStack),
            role = PhoneLayerRole.Overlay,
            visualSource = predictiveVisualSource,
        ),
    )
    else -> listOf(
        PhoneRenderLayer(
            entry = phoneTopNavEntry(section, currentStack),
            role = PhoneLayerRole.Active,
            visualSource = PhoneLayerVisualSource.Static,
        ),
    )
}

/** 已提交、等待 [PhoneMainShell] 在下一次组合中平滑接管的预测性返回手势快照。 */
internal data class CommittedPredictiveBack(
    val gestureId: Int,
    val progress: Float,
    val swipeEdge: Int,
)

/**
 * 集中管理 Android 14+ 预测性返回手势的进度与提交流转：
 * - 拖动期间直接写入 `progressState` / `swipeEdgeState`，120Hz 零重组驱动 `graphicsLayer`；
 * - 松手提交时记录快照但暂不清零进度，待 [PhoneMainShell] 重组切入 `Pop` 转场并在 `SideEffect`
 *   提交后按 `gestureId` 清理，避免提交当帧与连续手势触发单帧回弹闪屏。
 */
internal class PredictiveBackGestureState {
    val progressState = mutableFloatStateOf(0f)
    val swipeEdgeState = mutableIntStateOf(BackEventCompat.EDGE_LEFT)

    val visualSource = PhoneLayerVisualSource.PredictiveBack(
        progressProvider = { progressState.floatValue },
        swipeEdgeProvider = { swipeEdgeState.intValue },
    )

    var activeGestureId: Int = 0
        private set

    var pendingCommit: CommittedPredictiveBack? = null
        private set

    /** 启动新一轮预测性返回手势并分配递增 ID，使旧手势的延迟清理不会误伤新手势。 */
    fun onGestureStart(): Int {
        activeGestureId += 1
        pendingCommit = null
        return activeGestureId
    }

    /** 记录手势拖拽过程中的实时进度与触发边缘。 */
    fun onGestureProgress(progress: Float, swipeEdge: Int) {
        progressState.floatValue = progress.coerceIn(0f, 1f)
        swipeEdgeState.intValue = swipeEdge
    }

    /**
     * 提交预测性返回手势：保存提交快照但保留 `progressState` 当前值，
     * 直到重组接管为 `Pop` 转场后再清理，防止重组前 Draw 阶段画面弹回 0px。
     */
    fun onGestureCommit(): CommittedPredictiveBack {
        val commit = CommittedPredictiveBack(
            gestureId = activeGestureId,
            progress = progressState.floatValue.coerceIn(0f, 1f),
            swipeEdge = swipeEdgeState.intValue,
        )
        pendingCommit = commit
        return commit
    }

    /** 仅当手势 ID 未变化时清零进度（用于提交完成清理、未出栈回退或取消回弹结束）。 */
    fun finishGestureCleanup(gestureId: Int) {
        if (pendingCommit?.gestureId == gestureId) {
            pendingCommit = null
        }
        if (activeGestureId == gestureId) {
            progressState.floatValue = 0f
        }
    }

    /** 切换 Tab 等强制重置场景下立即清空挂起快照与进度。 */
    fun resetImmediate() {
        pendingCommit = null
        progressState.floatValue = 0f
    }
}
