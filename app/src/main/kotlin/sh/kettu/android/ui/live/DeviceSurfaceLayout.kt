package cn.sparkon.tutti.ui.live

/** Default portrait phone ratio used before the remote device reports its screen dimensions. */
internal const val DEFAULT_DEVICE_SURFACE_ASPECT: Float = 9f / 19.5f

/** Minimum allowed stream aspect ratio (guards against malformed telemetry). */
internal const val MIN_DEVICE_SURFACE_ASPECT: Float = 0.35f

/** Maximum allowed stream aspect ratio (symmetric for ultra-tall portrait phones rotated to landscape). */
internal const val MAX_DEVICE_SURFACE_ASPECT: Float = 2.85f

/**
 * Aspect-preserving fit parameters for centering a remote device stream inside a viewport container
 * without cropping or stretching.
 */
internal data class DeviceSurfaceFit(
    /** Effective clamped stream width / height ratio. */
    val aspect: Float,
    /**
     * `true` when the stream is narrower than the container (`aspect < containerAspect`), so the
     * surface matches height constraints first; `false` when wider or equal, so it matches width
     * constraints first.
     */
    val matchHeightConstraintsFirst: Boolean,
    /** Fitted rendered canvas width in the same unit as the input container dimensions. */
    val fittedWidth: Float,
    /** Fitted rendered canvas height in the same unit as the input container dimensions. */
    val fittedHeight: Float,
)

/** Normalized `[0.0, 1.0]` pointer coordinates mapped onto the rendered device screen. */
internal data class NormalizedDeviceTouch(
    val x: Double,
    val y: Double,
)

/**
 * Resolves the effective stream aspect ratio from reported device screen dimensions, falling back
 * to decoded screenshot dimensions when screen metadata has not arrived yet, and finally to
 * [DEFAULT_DEVICE_SURFACE_ASPECT].
 */
internal fun resolveDeviceSurfaceAspect(
    screenWidth: Int,
    screenHeight: Int,
    fallbackWidth: Int = 0,
    fallbackHeight: Int = 0,
): Float = when {
    screenWidth > 0 && screenHeight > 0 ->
        (screenWidth.toFloat() / screenHeight.toFloat())
            .coerceIn(MIN_DEVICE_SURFACE_ASPECT, MAX_DEVICE_SURFACE_ASPECT)
    fallbackWidth > 0 && fallbackHeight > 0 ->
        (fallbackWidth.toFloat() / fallbackHeight.toFloat())
            .coerceIn(MIN_DEVICE_SURFACE_ASPECT, MAX_DEVICE_SURFACE_ASPECT)
    else -> DEFAULT_DEVICE_SURFACE_ASPECT
}

/**
 * Computes the maximal aspect-preserving fit of a device stream inside `[containerWidth] x [containerHeight]`.
 *
 * Comparing `streamAspect` against `containerAspect = containerWidth / containerHeight`:
 * - `streamAspect < containerAspect` -> height-constrained (`matchHeightConstraintsFirst = true`)
 * - `streamAspect >= containerAspect` -> width-constrained (`matchHeightConstraintsFirst = false`)
 */
internal fun computeDeviceSurfaceFit(
    containerWidth: Float,
    containerHeight: Float,
    streamAspect: Float,
): DeviceSurfaceFit {
    val safeAspect = if (streamAspect.isFinite() && streamAspect > 0f) {
        streamAspect.coerceIn(MIN_DEVICE_SURFACE_ASPECT, MAX_DEVICE_SURFACE_ASPECT)
    } else {
        DEFAULT_DEVICE_SURFACE_ASPECT
    }
    if (!containerWidth.isFinite() || !containerHeight.isFinite() || containerWidth <= 0f || containerHeight <= 0f) {
        return DeviceSurfaceFit(
            aspect = safeAspect,
            matchHeightConstraintsFirst = safeAspect < 1f,
            fittedWidth = 0f,
            fittedHeight = 0f,
        )
    }
    val containerAspect = containerWidth / containerHeight
    val matchHeightFirst = safeAspect < containerAspect
    val fittedWidth: Float
    val fittedHeight: Float
    if (matchHeightFirst) {
        fittedHeight = containerHeight
        fittedWidth = (containerHeight * safeAspect).coerceAtMost(containerWidth)
    } else {
        fittedWidth = containerWidth
        fittedHeight = (containerWidth / safeAspect).coerceAtMost(containerHeight)
    }
    return DeviceSurfaceFit(
        aspect = safeAspect,
        matchHeightConstraintsFirst = matchHeightFirst,
        fittedWidth = fittedWidth,
        fittedHeight = fittedHeight,
    )
}

/**
 * Maps surface-local pointer coordinates `(positionX, positionY)` to normalized `[0.0, 1.0]` device
 * touch coordinates against the actual rendered canvas dimensions `(surfaceWidth, surfaceHeight)`.
 *
 * Returns `null` when the surface has not been laid out yet or pointer coordinates are non-finite.
 */
internal fun mapDeviceSurfaceTouch(
    positionX: Float,
    positionY: Float,
    surfaceWidth: Int,
    surfaceHeight: Int,
): NormalizedDeviceTouch? {
    if (surfaceWidth <= 0 || surfaceHeight <= 0) return null
    if (!positionX.isFinite() || !positionY.isFinite()) return null
    return NormalizedDeviceTouch(
        x = (positionX.toDouble() / surfaceWidth.toDouble()).coerceIn(0.0, 1.0),
        y = (positionY.toDouble() / surfaceHeight.toDouble()).coerceIn(0.0, 1.0),
    )
}
