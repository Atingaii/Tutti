package sh.kettu.kit.model

import kotlin.math.hypot
import kotlin.math.pow

/** Sticky toggle mode for on-screen modifier keys. */
enum class StickyModifierMode {
    OFF,
    ONE_SHOT,
    LOCKED,
}

/**
 * Immutable state machine for sticky modifier keys (`Meta`, `Ctrl`, `Alt`, `Shift`).
 *
 * - Single tap on `OFF` arms the modifier in `ONE_SHOT` mode (auto-cleared after the next click/key).
 * - Double tap (or second tap within [DEFAULT_DOUBLE_TAP_WINDOW_MS]) promotes it to `LOCKED`.
 * - Single tap on an active (`ONE_SHOT` or `LOCKED`) modifier turns it `OFF`.
 */
data class StickyModifierState(
    val modes: Map<RemoteDesktopModifier, StickyModifierMode> = emptyMap(),
) {
    fun modeOf(modifier: RemoteDesktopModifier): StickyModifierMode =
        modes[modifier] ?: StickyModifierMode.OFF

    fun isActive(modifier: RemoteDesktopModifier): Boolean =
        modeOf(modifier) != StickyModifierMode.OFF

    fun isLocked(modifier: RemoteDesktopModifier): Boolean =
        modeOf(modifier) == StickyModifierMode.LOCKED

    /** Returns active modifiers in stable wire order. */
    fun activeModifiers(): List<RemoteDesktopModifier> =
        RemoteDesktopModifier.entries.filter { isActive(it) }

    /** Applies a single tap or explicit double tap to [modifier]. */
    fun onTap(
        modifier: RemoteDesktopModifier,
        isDoubleTap: Boolean = false,
    ): StickyModifierState {
        val current = modeOf(modifier)
        val next = if (isDoubleTap) {
            when (current) {
                StickyModifierMode.LOCKED -> StickyModifierMode.OFF
                StickyModifierMode.OFF, StickyModifierMode.ONE_SHOT -> StickyModifierMode.LOCKED
            }
        } else {
            when (current) {
                StickyModifierMode.OFF -> StickyModifierMode.ONE_SHOT
                StickyModifierMode.ONE_SHOT, StickyModifierMode.LOCKED -> StickyModifierMode.OFF
            }
        }
        return withMode(modifier, next)
    }

    /**
     * Timestamp-aware tap handler for touch buttons that fire on every tap.
     *
     * A second tap on a `ONE_SHOT` modifier within [doubleTapWindowMs] promotes it to `LOCKED`
     * instead of turning it off. Returns the updated state and whether the tap locked the key.
     */
    fun onTimedTap(
        modifier: RemoteDesktopModifier,
        nowMs: Long,
        previousTapMs: Long?,
        doubleTapWindowMs: Long = DEFAULT_DOUBLE_TAP_WINDOW_MS,
    ): Pair<StickyModifierState, Boolean> {
        val current = modeOf(modifier)
        val withinWindow = previousTapMs != null && (nowMs - previousTapMs) in 0L..doubleTapWindowMs
        return if (current == StickyModifierMode.ONE_SHOT && withinWindow) {
            withMode(modifier, StickyModifierMode.LOCKED) to true
        } else {
            onTap(modifier, isDoubleTap = false) to false
        }
    }

    /** Clears all `ONE_SHOT` modifiers after dispatching an input event while keeping `LOCKED` ones. */
    fun consumeOneShot(): StickyModifierState {
        if (modes.values.none { it == StickyModifierMode.ONE_SHOT }) return this
        val remaining = modes.filterValues { it == StickyModifierMode.LOCKED }
        return StickyModifierState(remaining)
    }

    /** Resets all modifiers to `OFF`. */
    fun clearAll(): StickyModifierState = StickyModifierState()

    private fun withMode(
        modifier: RemoteDesktopModifier,
        mode: StickyModifierMode,
    ): StickyModifierState {
        val next = LinkedHashMap(modes)
        if (mode == StickyModifierMode.OFF) {
            next.remove(modifier)
        } else {
            next[modifier] = mode
        }
        return StickyModifierState(next)
    }

    companion object {
        const val DEFAULT_DOUBLE_TAP_WINDOW_MS: Long = 350L
    }
}

/**
 * Pure Kotlin viewport and cursor math model for mobile remote desktop interaction.
 *
 * Manages:
 * - Normalized `[0f, 1f]` cursor coordinates with nonlinear trackpad acceleration.
 * - Pinch zoom in `[1.0f, 4.0f]` with anchored focal-point scaling and strict pan clamping.
 * - Automatic edge-follow panning when the trackpad cursor approaches the zoomed viewport edge.
 * - Screen-to-desktop and desktop-to-screen normalized coordinate transforms.
 */
data class TrackpadViewportState(
    val cursorX: Float = 0.5f,
    val cursorY: Float = 0.5f,
    val zoom: Float = MIN_ZOOM,
    /** Normalized desktop X coordinate at the center of the visible viewport. */
    val panX: Float = 0.5f,
    /** Normalized desktop Y coordinate at the center of the visible viewport. */
    val panY: Float = 0.5f,
) {
    /** Clamps zoom, cursor, and viewport pan bounds into valid invariants. */
    fun normalized(): TrackpadViewportState {
        val z = sanitize(zoom, MIN_ZOOM).coerceIn(MIN_ZOOM, MAX_ZOOM)
        val cx = sanitize(cursorX, 0.5f).coerceIn(0f, 1f)
        val cy = sanitize(cursorY, 0.5f).coerceIn(0f, 1f)
        val halfSpan = 0.5f / z
        val minPan = halfSpan
        val maxPan = 1f - halfSpan
        val px = sanitize(panX, 0.5f).coerceIn(minPan, maxPan)
        val py = sanitize(panY, 0.5f).coerceIn(minPan, maxPan)
        return TrackpadViewportState(
            cursorX = cx,
            cursorY = cy,
            zoom = z,
            panX = px,
            panY = py,
        )
    }

    /**
     * Applies a trackpad touch delta with nonlinear acceleration, cursor clamping, and edge-follow pan.
     * The cursor it gives is where the computer's pointer is to be: sent as a position, the two
     * cannot drift apart, whatever the display's scale and the size of the picture.
     */
    fun applyTrackpadDelta(
        rawDxPx: Float,
        rawDyPx: Float,
        surfaceWidthPx: Float,
        surfaceHeightPx: Float,
        sensitivity: Float = 1.0f,
    ): TrackpadViewportState {
        val clean = normalized()
        if (!rawDxPx.isFinite() || !rawDyPx.isFinite() || (rawDxPx == 0f && rawDyPx == 0f)) {
            return clean
        }
        val (accelDxPx, accelDyPx) = accelerateDelta(rawDxPx, rawDyPx, sensitivity)

        val safeSurfaceW = surfaceWidthPx.takeIf { it.isFinite() && it > 1f } ?: 1080f
        val safeSurfaceH = surfaceHeightPx.takeIf { it.isFinite() && it > 1f } ?: 1920f

        // Dividing by zoom keeps cursor motion visually consistent when zoomed in for fine targets.
        val normDx = (accelDxPx / safeSurfaceW) / clean.zoom
        val normDy = (accelDyPx / safeSurfaceH) / clean.zoom

        val nextCursorX = (clean.cursorX + normDx).coerceIn(0f, 1f)
        val nextCursorY = (clean.cursorY + normDy).coerceIn(0f, 1f)

        return clean.copy(cursorX = nextCursorX, cursorY = nextCursorY).withEdgeFollowPan()
    }

    /** Updates cursor from an authoritative host cursor event and optionally edge-follows the viewport. */
    fun withRemoteCursor(
        x: Float,
        y: Float,
        edgeFollow: Boolean = true,
    ): TrackpadViewportState {
        val updated = normalized().copy(
            cursorX = sanitize(x, cursorX).coerceIn(0f, 1f),
            cursorY = sanitize(y, cursorY).coerceIn(0f, 1f),
        )
        return if (edgeFollow) updated.withEdgeFollowPan() else updated.normalized()
    }

    /**
     * Adjusts viewport pan when zoomed so the cursor remains inside a comfortable inner margin
     * instead of disappearing past the edge of the screen.
     */
    fun withEdgeFollowPan(edgeMarginFraction: Float = EDGE_FOLLOW_MARGIN): TrackpadViewportState {
        val clean = normalized()
        if (clean.zoom <= MIN_ZOOM + 1e-4f) return clean

        val visibleSpan = 1f / clean.zoom
        val halfSpan = visibleSpan * 0.5f
        val margin = (visibleSpan * edgeMarginFraction.coerceIn(0f, 0.45f))

        var nextPanX = clean.panX
        var nextPanY = clean.panY

        val leftLimit = nextPanX - halfSpan + margin
        val rightLimit = nextPanX + halfSpan - margin
        if (clean.cursorX < leftLimit) {
            nextPanX -= (leftLimit - clean.cursorX)
        } else if (clean.cursorX > rightLimit) {
            nextPanX += (clean.cursorX - rightLimit)
        }

        val topLimit = nextPanY - halfSpan + margin
        val bottomLimit = nextPanY + halfSpan - margin
        if (clean.cursorY < topLimit) {
            nextPanY -= (topLimit - clean.cursorY)
        } else if (clean.cursorY > bottomLimit) {
            nextPanY += (clean.cursorY - bottomLimit)
        }

        return clean.copy(panX = nextPanX, panY = nextPanY).normalized()
    }

    /**
     * Applies a two-finger pinch zoom factor (`> 1` zooms in, `< 1` zooms out) around a normalized
     * viewport focal point `[0..1]` plus optional two-finger viewport pan deltas.
     */
    fun applyPinchZoom(
        zoomFactor: Float,
        focusViewportX: Float = 0.5f,
        focusViewportY: Float = 0.5f,
        panDeltaViewportX: Float = 0f,
        panDeltaViewportY: Float = 0f,
    ): TrackpadViewportState {
        val clean = normalized()
        if (!zoomFactor.isFinite() || zoomFactor <= 0f) return clean

        val fx = sanitize(focusViewportX, 0.5f).coerceIn(0f, 1f)
        val fy = sanitize(focusViewportY, 0.5f).coerceIn(0f, 1f)
        val oldZoom = clean.zoom
        val newZoom = (oldZoom * zoomFactor).coerceIn(MIN_ZOOM, MAX_ZOOM)

        // Desktop point currently beneath the pinch centroid before zooming.
        val desktopFocusX = clean.panX + (fx - 0.5f) / oldZoom
        val desktopFocusY = clean.panY + (fy - 0.5f) / oldZoom

        // Re-anchor that desktop point beneath the focal point at the new zoom level,
        // then apply viewport pan (dragging fingers right moves viewport center left).
        val panShiftX = sanitize(panDeltaViewportX, 0f) / newZoom
        val panShiftY = sanitize(panDeltaViewportY, 0f) / newZoom
        val nextPanX = desktopFocusX - (fx - 0.5f) / newZoom - panShiftX
        val nextPanY = desktopFocusY - (fy - 0.5f) / newZoom - panShiftY

        return clean.copy(
            zoom = newZoom,
            panX = nextPanX,
            panY = nextPanY,
        ).normalized()
    }

    /** Pans the zoomed viewport directly by normalized screen drag delta. */
    fun applyDirectPan(deltaViewportX: Float, deltaViewportY: Float): TrackpadViewportState {
        val clean = normalized()
        if (clean.zoom <= MIN_ZOOM + 1e-4f) return clean
        val dx = sanitize(deltaViewportX, 0f) / clean.zoom
        val dy = sanitize(deltaViewportY, 0f) / clean.zoom
        return clean.copy(
            panX = clean.panX - dx,
            panY = clean.panY - dy,
        ).normalized()
    }

    /** Resets zoom and pan to the default `1.0x` fit view while preserving cursor position. */
    fun resetZoom(): TrackpadViewportState =
        copy(zoom = MIN_ZOOM, panX = 0.5f, panY = 0.5f).normalized()

    /**
     * Converts a touch coordinate `(viewX, viewY)` inside the letterboxed video frame rectangle
     * into a normalized `[0f, 1f]` host desktop coordinate accounting for current zoom and pan.
     */
    fun screenToDesktopNormalized(
        viewX: Float,
        viewY: Float,
        videoLeft: Float,
        videoTop: Float,
        videoWidth: Float,
        videoHeight: Float,
    ): Pair<Float, Float> {
        val clean = normalized()
        if (!videoWidth.isFinite() || videoWidth <= 0f || !videoHeight.isFinite() || videoHeight <= 0f) {
            return clean.cursorX to clean.cursorY
        }
        val viewportNormX = ((viewX - videoLeft) / videoWidth).coerceIn(0f, 1f)
        val viewportNormY = ((viewY - videoTop) / videoHeight).coerceIn(0f, 1f)
        val desktopX = (clean.panX + (viewportNormX - 0.5f) / clean.zoom).coerceIn(0f, 1f)
        val desktopY = (clean.panY + (viewportNormY - 0.5f) / clean.zoom).coerceIn(0f, 1f)
        return desktopX to desktopY
    }

    /**
     * Converts a normalized `[0f, 1f]` host desktop coordinate (such as the cursor position) into
     * a normalized viewport position `[0f, 1f]` within the visible video rectangle.
     */
    fun desktopToViewportNormalized(desktopX: Float, desktopY: Float): Pair<Float, Float> {
        val clean = normalized()
        val vx = 0.5f + (sanitize(desktopX, 0.5f) - clean.panX) * clean.zoom
        val vy = 0.5f + (sanitize(desktopY, 0.5f) - clean.panY) * clean.zoom
        return vx to vy
    }

    companion object {
        const val MIN_ZOOM: Float = 1.0f
        const val MAX_ZOOM: Float = 4.0f
        const val EDGE_FOLLOW_MARGIN: Float = 0.14f

        /**
         * Nonlinear trackpad acceleration curve.
         *
         * Small slow movements stay sub-1x for accurate clicking of small UI controls, while fast
         * flicks smoothly accelerate up to ~2.8x so users can traverse a 4K monitor in one swipe.
         */
        fun accelerateDelta(
            rawDx: Float,
            rawDy: Float,
            sensitivity: Float = 1.0f,
        ): Pair<Float, Float> {
            if (!rawDx.isFinite() || !rawDy.isFinite()) return 0f to 0f
            val mag = hypot(rawDx.toDouble(), rawDy.toDouble()).toFloat()
            if (mag <= 1e-6f) return 0f to 0f
            val safeSens = sensitivity.takeIf { it.isFinite() && it > 0f } ?: 1.0f
            // Smooth curve: ~0.78x at 1px, ~1.18x at 5px, ~1.88x at 20px, capped at 2.85x.
            val gain = (0.72f + 0.24f * mag.toDouble().pow(0.55).toFloat()).coerceAtMost(2.85f) * safeSens
            return (rawDx * gain) to (rawDy * gain)
        }

        private fun sanitize(value: Float, fallback: Float): Float =
            if (value.isFinite()) value else fallback
    }
}
