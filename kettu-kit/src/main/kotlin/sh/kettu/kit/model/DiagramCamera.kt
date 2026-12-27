package sh.kettu.kit.model

import kotlin.math.max
import kotlin.math.min

/**
 * Pure camera transform for viewing a diagram page in logical viewport coordinates (dp):
 * `screen = world * zoom + (x, y)`.
 */
data class DiagramCameraState(
    val x: Double,
    val y: Double,
    val zoom: Double,
) {
    /**
     * Zooms by [zoomFactor] keeping the world point under `(anchorX, anchorY)` anchored while
     * applying simultaneous gesture pan `(panDeltaX, panDeltaY)`.
     */
    fun zoomAroundAnchor(
        zoomFactor: Double,
        anchorX: Double,
        anchorY: Double,
        panDeltaX: Double = 0.0,
        panDeltaY: Double = 0.0,
        minZoom: Double = MIN_ZOOM,
        maxZoom: Double = MAX_ZOOM,
    ): DiagramCameraState {
        val safeZoom = if (zoom.isFinite() && zoom > 0.0) zoom else 1.0
        val safeFactor = if (zoomFactor.isFinite() && zoomFactor > 0.0) zoomFactor else 1.0
        val safeAx = if (anchorX.isFinite()) anchorX else 0.0
        val safeAy = if (anchorY.isFinite()) anchorY else 0.0
        val safeDx = if (panDeltaX.isFinite()) panDeltaX else 0.0
        val safeDy = if (panDeltaY.isFinite()) panDeltaY else 0.0
        val nextZoom = (safeZoom * safeFactor).coerceIn(minZoom, maxZoom)
        val ratio = nextZoom / safeZoom
        val nextX = safeAx - (safeAx - x) * ratio + safeDx
        val nextY = safeAy - (safeAy - y) * ratio + safeDy
        return DiagramCameraState(
            x = if (nextX.isFinite()) nextX else 0.0,
            y = if (nextY.isFinite()) nextY else 0.0,
            zoom = nextZoom,
        )
    }

    /** Zooms directly to [targetZoom] around `(anchorX, anchorY)`. */
    fun zoomTo(targetZoom: Double, anchorX: Double, anchorY: Double): DiagramCameraState {
        val safeZoom = if (zoom.isFinite() && zoom > 0.0) zoom else 1.0
        val clamped = if (targetZoom.isFinite()) targetZoom.coerceIn(MIN_ZOOM, MAX_ZOOM) else safeZoom
        return zoomAroundAnchor(clamped / safeZoom, anchorX, anchorY)
    }

    /** Steps to the next discrete zoom stop in [ZOOM_STEPS] (+1 zoom in, -1 zoom out). */
    fun stepZoom(direction: Int, anchorX: Double, anchorY: Double): DiagramCameraState {
        val target = if (direction > 0) {
            ZOOM_STEPS.firstOrNull { it > zoom * 1.01 } ?: MAX_ZOOM
        } else {
            ZOOM_STEPS.lastOrNull { it < zoom / 1.01 } ?: MIN_ZOOM
        }
        return zoomTo(target, anchorX, anchorY)
    }

    /** Returns the world-space rectangle currently visible in the viewport, padded by [marginDp]. */
    fun visibleWorldBounds(
        viewportWidth: Double,
        viewportHeight: Double,
        marginDp: Double = 32.0,
    ): DiagramBox {
        val safeZoom = if (zoom.isFinite() && zoom > 0.0) zoom else 1.0
        val safeW = max(1.0, if (viewportWidth.isFinite()) viewportWidth else 1.0)
        val safeH = max(1.0, if (viewportHeight.isFinite()) viewportHeight else 1.0)
        val pad = max(0.0, marginDp) / safeZoom
        return DiagramBox(
            x = -x / safeZoom - pad,
            y = -y / safeZoom - pad,
            w = safeW / safeZoom + 2.0 * pad,
            h = safeH / safeZoom + 2.0 * pad,
        )
    }

    /** Maps a world coordinate to viewport coordinates (dp). */
    fun worldToScreen(point: DiagramPoint): DiagramPoint =
        DiagramPoint(point.x * zoom + x, point.y * zoom + y)

    /** Maps a viewport coordinate (dp) to world coordinates. */
    fun screenToWorld(sx: Double, sy: Double): DiagramPoint {
        val safeZoom = if (zoom.isFinite() && zoom > 0.0) zoom else 1.0
        return DiagramPoint((sx - x) / safeZoom, (sy - y) / safeZoom)
    }

    companion object {
        const val MIN_ZOOM: Double = 0.05
        const val MAX_ZOOM: Double = 4.0
        val ZOOM_STEPS: List<Double> = listOf(0.05, 0.1, 0.25, 0.5, 1.0, 2.0, 4.0)

        /**
         * Computes the camera that fits [bounds] centered inside the usable viewport area,
         * never exceeding 100% zoom so small diagrams stay crisp and natural-sized.
         */
        fun fitToViewport(
            bounds: DiagramBox,
            viewportWidth: Double,
            viewportHeight: Double,
            insetTop: Double = 0.0,
            insetBottom: Double = 0.0,
            insetLeft: Double = 0.0,
            insetRight: Double = 0.0,
            padding: Double = 24.0,
        ): DiagramCameraState {
            val safeW = max(1.0, if (viewportWidth.isFinite()) viewportWidth else 1.0)
            val safeH = max(1.0, if (viewportHeight.isFinite()) viewportHeight else 1.0)
            if (!bounds.w.isFinite() || !bounds.h.isFinite() || bounds.w <= 0.0 || bounds.h <= 0.0) {
                return DiagramCameraState(x = safeW / 2.0, y = safeH / 2.0, zoom = 1.0)
            }
            val roomW = max(1.0, safeW - insetLeft - insetRight - 2.0 * padding)
            val roomH = max(1.0, safeH - insetTop - insetBottom - 2.0 * padding)
            val z = min(1.0, min(roomW / bounds.w, roomH / bounds.h)).coerceIn(MIN_ZOOM, MAX_ZOOM)
            val x = insetLeft + padding + (roomW - bounds.w * z) / 2.0 - bounds.x * z
            val y = insetTop + padding + (roomH - bounds.h * z) / 2.0 - bounds.y * z
            return DiagramCameraState(
                x = if (x.isFinite()) x else 0.0,
                y = if (y.isFinite()) y else 0.0,
                zoom = z,
            )
        }
    }
}
