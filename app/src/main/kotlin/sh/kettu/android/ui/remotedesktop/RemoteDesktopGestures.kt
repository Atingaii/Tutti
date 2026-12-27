package cn.sparkon.tutti.ui.remotedesktop

import android.os.SystemClock
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.input.pointer.PointerInputScope
import androidx.compose.ui.input.pointer.positionChanged
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import sh.kettu.kit.model.RemoteDesktopInputEvent
import sh.kettu.kit.model.RemoteDesktopModifier
import sh.kettu.kit.model.RemoteDesktopMouseAction
import sh.kettu.kit.model.RemoteDesktopMouseButton
import sh.kettu.kit.model.TrackpadViewportState
import kotlin.math.abs
import kotlin.math.hypot

/** Touch interaction mode for the mobile remote desktop surface. */
enum class RemoteDesktopTouchMode {
    TRACKPAD,
    DIRECT,
}

/** Letterboxed video rectangle inside the viewer canvas in pixels. */
internal data class VideoCanvasRect(
    val left: Float,
    val top: Float,
    val width: Float,
    val height: Float,
)

/** Computes the aspect-fit rectangle for a `[videoWidth x videoHeight]` stream inside `[containerWidth x containerHeight]`. */
internal fun computeLetterboxRect(
    containerWidth: Float,
    containerHeight: Float,
    videoWidth: Int,
    videoHeight: Int,
): VideoCanvasRect {
    if (containerWidth <= 0f || containerHeight <= 0f) {
        return VideoCanvasRect(0f, 0f, 0f, 0f)
    }
    val safeW = videoWidth.coerceAtLeast(1).toFloat()
    val safeH = videoHeight.coerceAtLeast(1).toFloat()
    val containerAspect = containerWidth / containerHeight
    val videoAspect = safeW / safeH
    return if (videoAspect > containerAspect) {
        val w = containerWidth
        val h = w / videoAspect
        VideoCanvasRect(left = 0f, top = (containerHeight - h) * 0.5f, width = w, height = h)
    } else {
        val h = containerHeight
        val w = h * videoAspect
        VideoCanvasRect(left = (containerWidth - w) * 0.5f, top = 0f, width = w, height = h)
    }
}

/**
 * Full-surface pointer gesture processor supporting both Trackpad and Direct Touch modes:
 *
 * - **Trackpad mode**:
 *   - 1-finger drag: accelerated `mouseMove` + edge-follow viewport pan when zoomed.
 *   - Single tap: left click (with active sticky modifiers).
 *   - Double tap: double click.
 *   - Double tap & hold drag: left-button press + drag + release.
 *   - 2-finger tap: right click.
 *   - 2-finger drag: smooth wheel scroll (or viewport pan in read-only mode).
 *   - 2-finger pinch: `1.0x..4.0x` focal-point zoom + pan.
 * - **Direct touch mode**:
 *   - Single tap: normalized `[0..1]` left click.
 *   - Double tap: normalized `[0..1]` double click.
 *   - Long press: right click with haptic feedback.
 *   - 1-finger drag: left-button press + drag + release.
 *   - 2-finger pinch & drag: `1.0x..4.0x` zoom & viewport pan.
 */
internal suspend fun PointerInputScope.detectRemoteDesktopGestures(
    coroutineScope: CoroutineScope,
    getTouchMode: () -> RemoteDesktopTouchMode,
    getCanControl: () -> Boolean,
    getViewport: () -> TrackpadViewportState,
    setViewport: (TrackpadViewportState) -> Unit,
    getVideoRect: () -> VideoCanvasRect,
    getActiveModifiers: () -> List<RemoteDesktopModifier>,
    onConsumeOneShotModifiers: () -> Unit,
    onSendInput: (RemoteDesktopInputEvent) -> Unit,
    onSetLocalDragging: (Boolean) -> Unit,
    onHapticTick: () -> Unit,
    onReadOnlyTouchAttempt: () -> Unit,
) {
    val touchSlop = viewConfiguration.touchSlop
    val doubleTapWindowMs = 240L
    val singleTapCommitDelayMs = 190L
    val longPressTimeoutMs = 420L

    // On the trackpad a button goes where the phone shows the pointer, not to wherever it is there.
    fun trackpadButton(
        button: RemoteDesktopMouseButton,
        action: RemoteDesktopMouseAction,
        modifiers: List<RemoteDesktopModifier> = emptyList(),
    ) {
        val pointer = getViewport()
        onSendInput(
            RemoteDesktopInputEvent.MouseButton(
                button = button,
                action = action,
                x = pointer.cursorX.toDouble(),
                y = pointer.cursorY.toDouble(),
                modifiers = modifiers,
            ),
        )
    }

    var lastTapTimeMs = 0L
    var lastTapPosition = Offset.Zero
    var pendingSingleTapJob: Job? = null

    awaitEachGesture {
        val firstDown = awaitFirstDown(requireUnconsumed = false)
        val downTimeMs = SystemClock.uptimeMillis()
        val downPosition = firstDown.position
        val mode = getTouchMode()
        val canControl = getCanControl()

        val timeSinceLastTap = downTimeMs - lastTapTimeMs
        val distFromLastTap = (downPosition - lastTapPosition).getDistance()
        val isSecondTapCandidate = timeSinceLastTap in 1L..doubleTapWindowMs &&
            (mode == RemoteDesktopTouchMode.TRACKPAD || distFromLastTap < touchSlop * 4f)

        var movedPastSlop = false
        var multiTouchEntered = false
        var pinchActive = false
        var longPressTriggered = false
        var buttonHeldDown = false
        var multiTouchStartTimeMs = 0L
        var multiTouchMaxMove = 0f

        var prevSinglePos = downPosition
        var prevTwoCentroid = Offset.Zero
        var prevTwoSpan = 0f

        // Direct mode long-press -> right click.
        var longPressJob: Job? = null
        if (mode == RemoteDesktopTouchMode.DIRECT && canControl && !isSecondTapCandidate) {
            longPressJob = coroutineScope.launch {
                delay(longPressTimeoutMs)
                if (!movedPastSlop && !multiTouchEntered) {
                    longPressTriggered = true
                    onHapticTick()
                    val rect = getVideoRect()
                    val (nx, ny) = getViewport().screenToDesktopNormalized(
                        viewX = downPosition.x,
                        viewY = downPosition.y,
                        videoLeft = rect.left,
                        videoTop = rect.top,
                        videoWidth = rect.width,
                        videoHeight = rect.height,
                    )
                    val mods = getActiveModifiers()
                    onSendInput(RemoteDesktopInputEvent.MouseMove(nx.toDouble(), ny.toDouble()))
                    onSendInput(
                        RemoteDesktopInputEvent.MouseButton(
                            button = RemoteDesktopMouseButton.RIGHT,
                            action = RemoteDesktopMouseAction.CLICK,
                            x = nx.toDouble(),
                            y = ny.toDouble(),
                            modifiers = mods,
                        ),
                    )
                    if (mods.isNotEmpty()) onConsumeOneShotModifiers()
                }
            }
        }

        try {
            while (true) {
                val event = awaitPointerEvent()
                val pressed = event.changes.filter { it.pressed }

                if (pressed.isEmpty()) {
                    longPressJob?.cancel()
                    if (buttonHeldDown) {
                        val vp = getViewport()
                        if (mode == RemoteDesktopTouchMode.DIRECT) {
                            onSendInput(
                                RemoteDesktopInputEvent.MouseButton(
                                    button = RemoteDesktopMouseButton.LEFT,
                                    action = RemoteDesktopMouseAction.UP,
                                    x = vp.cursorX.toDouble(),
                                    y = vp.cursorY.toDouble(),
                                ),
                            )
                        } else {
                            trackpadButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.UP)
                        }
                        buttonHeldDown = false
                        onSetLocalDragging(false)
                        break
                    }
                    onSetLocalDragging(false)

                    val upTimeMs = SystemClock.uptimeMillis()
                    if (multiTouchEntered) {
                        // Two-finger tap -> right click in trackpad mode.
                        val elapsed = upTimeMs - multiTouchStartTimeMs
                        if (elapsed <= 260L && multiTouchMaxMove < touchSlop * 1.8f && !pinchActive) {
                            if (canControl) {
                                onHapticTick()
                                val mods = getActiveModifiers()
                                trackpadButton(RemoteDesktopMouseButton.RIGHT, RemoteDesktopMouseAction.CLICK, mods)
                                if (mods.isNotEmpty()) onConsumeOneShotModifiers()
                            } else {
                                onReadOnlyTouchAttempt()
                            }
                        }
                    } else if (!movedPastSlop && !longPressTriggered) {
                        if (!canControl) {
                            onReadOnlyTouchAttempt()
                        } else if (isSecondTapCandidate) {
                            pendingSingleTapJob?.cancel()
                            pendingSingleTapJob = null
                            lastTapTimeMs = 0L
                            val mods = getActiveModifiers()
                            if (mode == RemoteDesktopTouchMode.DIRECT) {
                                val rect = getVideoRect()
                                val (nx, ny) = getViewport().screenToDesktopNormalized(
                                    viewX = downPosition.x,
                                    viewY = downPosition.y,
                                    videoLeft = rect.left,
                                    videoTop = rect.top,
                                    videoWidth = rect.width,
                                    videoHeight = rect.height,
                                )
                                setViewport(getViewport().withRemoteCursor(nx, ny, edgeFollow = false))
                                onSendInput(RemoteDesktopInputEvent.MouseMove(nx.toDouble(), ny.toDouble()))
                                onSendInput(
                                    RemoteDesktopInputEvent.MouseButton(
                                        button = RemoteDesktopMouseButton.LEFT,
                                        action = RemoteDesktopMouseAction.DOUBLE_CLICK,
                                        x = nx.toDouble(),
                                        y = ny.toDouble(),
                                        modifiers = mods,
                                    ),
                                )
                            } else {
                                trackpadButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.DOUBLE_CLICK, mods)
                            }
                            if (mods.isNotEmpty()) onConsumeOneShotModifiers()
                        } else {
                            lastTapTimeMs = upTimeMs
                            lastTapPosition = downPosition
                            val capturedMods = getActiveModifiers()
                            val capturedMode = mode
                            val capturedPos = downPosition
                            pendingSingleTapJob?.cancel()
                            pendingSingleTapJob = coroutineScope.launch {
                                delay(singleTapCommitDelayMs)
                                if (capturedMode == RemoteDesktopTouchMode.DIRECT) {
                                    val rect = getVideoRect()
                                    val (nx, ny) = getViewport().screenToDesktopNormalized(
                                        viewX = capturedPos.x,
                                        viewY = capturedPos.y,
                                        videoLeft = rect.left,
                                        videoTop = rect.top,
                                        videoWidth = rect.width,
                                        videoHeight = rect.height,
                                    )
                                    setViewport(getViewport().withRemoteCursor(nx, ny, edgeFollow = false))
                                    onSendInput(RemoteDesktopInputEvent.MouseMove(nx.toDouble(), ny.toDouble()))
                                    onSendInput(
                                        RemoteDesktopInputEvent.MouseButton(
                                            button = RemoteDesktopMouseButton.LEFT,
                                            action = RemoteDesktopMouseAction.CLICK,
                                            x = nx.toDouble(),
                                            y = ny.toDouble(),
                                            modifiers = capturedMods,
                                        ),
                                    )
                                } else {
                                    trackpadButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.CLICK, capturedMods)
                                }
                                if (capturedMods.isNotEmpty()) onConsumeOneShotModifiers()
                            }
                        }
                    }
                    break
                }

                if (pressed.size >= 2) {
                    longPressJob?.cancel()
                    pendingSingleTapJob?.cancel()
                    pendingSingleTapJob = null

                    val p0 = pressed[0].position
                    val p1 = pressed[1].position
                    val centroid = Offset((p0.x + p1.x) * 0.5f, (p0.y + p1.y) * 0.5f)
                    val span = hypot((p1.x - p0.x).toDouble(), (p1.y - p0.y).toDouble()).toFloat()

                    if (!multiTouchEntered) {
                        multiTouchEntered = true
                        multiTouchStartTimeMs = SystemClock.uptimeMillis()
                        prevTwoCentroid = centroid
                        prevTwoSpan = span.coerceAtLeast(1f)
                        if (buttonHeldDown) {
                            trackpadButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.UP)
                            buttonHeldDown = false
                        }
                        onSetLocalDragging(false)
                    } else {
                        val panDelta = centroid - prevTwoCentroid
                        val panDist = panDelta.getDistance()
                        multiTouchMaxMove += panDist
                        val zoomChange = if (prevTwoSpan > 8f && span > 8f) span / prevTwoSpan else 1f
                        val rect = getVideoRect()
                        val safeRectW = rect.width.coerceAtLeast(1f)
                        val safeRectH = rect.height.coerceAtLeast(1f)

                        val isZoomIntent = pinchActive ||
                            abs(zoomChange - 1f) > 0.032f ||
                            (mode == RemoteDesktopTouchMode.DIRECT && getViewport().zoom > 1.02f)

                        if (isZoomIntent) {
                            pinchActive = true
                            val focusX = ((centroid.x - rect.left) / safeRectW).coerceIn(0f, 1f)
                            val focusY = ((centroid.y - rect.top) / safeRectH).coerceIn(0f, 1f)
                            val nextVp = getViewport().applyPinchZoom(
                                zoomFactor = zoomChange,
                                focusViewportX = focusX,
                                focusViewportY = focusY,
                                panDeltaViewportX = panDelta.x / safeRectW,
                                panDeltaViewportY = panDelta.y / safeRectH,
                            )
                            setViewport(nextVp)
                        } else if (panDist > 1.2f) {
                            if (mode == RemoteDesktopTouchMode.TRACKPAD && canControl) {
                                // Smooth natural scroll: convert screen pixel delta to wheel ticks.
                                onSendInput(
                                    RemoteDesktopInputEvent.Wheel(
                                        deltaX = (panDelta.x * 0.75).toDouble(),
                                        deltaY = (panDelta.y * 0.95).toDouble(),
                                        x = getViewport().cursorX.toDouble(),
                                        y = getViewport().cursorY.toDouble(),
                                    ),
                                )
                            } else if (getViewport().zoom > 1.02f) {
                                setViewport(
                                    getViewport().applyDirectPan(
                                        deltaViewportX = panDelta.x / safeRectW,
                                        deltaViewportY = panDelta.y / safeRectH,
                                    ),
                                )
                            }
                        }

                        prevTwoCentroid = centroid
                        if (span > 8f) prevTwoSpan = span
                    }
                    event.changes.forEach { if (it.positionChanged()) it.consume() }
                    continue
                }

                // Single pointer active
                if (multiTouchEntered) {
                    // Wait for remaining finger to lift cleanly after a multi-touch gesture.
                    event.changes.forEach { if (it.positionChanged()) it.consume() }
                    continue
                }

                val change = pressed[0]
                val currentPos = change.position
                val delta = currentPos - prevSinglePos
                prevSinglePos = currentPos

                if (longPressTriggered) {
                    change.consume()
                    continue
                }

                val distFromDown = (currentPos - downPosition).getDistance()
                if (!movedPastSlop && distFromDown >= touchSlop) {
                    movedPastSlop = true
                    longPressJob?.cancel()

                    if (canControl) {
                        if (mode == RemoteDesktopTouchMode.TRACKPAD && isSecondTapCandidate) {
                            // Double-tap & hold drag -> left button down.
                            pendingSingleTapJob?.cancel()
                            pendingSingleTapJob = null
                            lastTapTimeMs = 0L
                            val mods = getActiveModifiers()
                            trackpadButton(RemoteDesktopMouseButton.LEFT, RemoteDesktopMouseAction.DOWN, mods)
                            if (mods.isNotEmpty()) onConsumeOneShotModifiers()
                            buttonHeldDown = true
                            onHapticTick()
                        } else if (mode == RemoteDesktopTouchMode.DIRECT) {
                            pendingSingleTapJob?.cancel()
                            pendingSingleTapJob = null
                            val rect = getVideoRect()
                            val (nx, ny) = getViewport().screenToDesktopNormalized(
                                viewX = downPosition.x,
                                viewY = downPosition.y,
                                videoLeft = rect.left,
                                videoTop = rect.top,
                                videoWidth = rect.width,
                                videoHeight = rect.height,
                            )
                            setViewport(getViewport().withRemoteCursor(nx, ny, edgeFollow = false))
                            val mods = getActiveModifiers()
                            onSendInput(RemoteDesktopInputEvent.MouseMove(nx.toDouble(), ny.toDouble()))
                            onSendInput(
                                RemoteDesktopInputEvent.MouseButton(
                                    button = RemoteDesktopMouseButton.LEFT,
                                    action = RemoteDesktopMouseAction.DOWN,
                                    x = nx.toDouble(),
                                    y = ny.toDouble(),
                                    modifiers = mods,
                                ),
                            )
                            if (mods.isNotEmpty()) onConsumeOneShotModifiers()
                            buttonHeldDown = true
                        }
                        onSetLocalDragging(true)
                    }
                }

                if (movedPastSlop && (delta.x != 0f || delta.y != 0f)) {
                    val rect = getVideoRect()
                    if (!canControl) {
                        // In read-only mode, single-finger drag pans when zoomed in.
                        if (getViewport().zoom > 1.02f && rect.width > 1f && rect.height > 1f) {
                            setViewport(
                                getViewport().applyDirectPan(
                                    deltaViewportX = delta.x / rect.width,
                                    deltaViewportY = delta.y / rect.height,
                                ),
                            )
                        }
                    } else if (mode == RemoteDesktopTouchMode.TRACKPAD) {
                        val moved = getViewport().applyTrackpadDelta(
                            rawDxPx = delta.x,
                            rawDyPx = delta.y,
                            surfaceWidthPx = rect.width.coerceAtLeast(size.width.toFloat()),
                            surfaceHeightPx = rect.height.coerceAtLeast(size.height.toFloat()),
                        )
                        setViewport(moved)
                        onSendInput(
                            RemoteDesktopInputEvent.MouseMove(moved.cursorX.toDouble(), moved.cursorY.toDouble()),
                        )
                    } else {
                        val (nx, ny) = getViewport().screenToDesktopNormalized(
                            viewX = currentPos.x,
                            viewY = currentPos.y,
                            videoLeft = rect.left,
                            videoTop = rect.top,
                            videoWidth = rect.width,
                            videoHeight = rect.height,
                        )
                        setViewport(getViewport().withRemoteCursor(nx, ny, edgeFollow = false))
                        onSendInput(RemoteDesktopInputEvent.MouseMove(nx.toDouble(), ny.toDouble()))
                    }
                    change.consume()
                }
            }
        } finally {
            longPressJob?.cancel()
        }
    }
}

/**
 * High-contrast local cursor overlay rendered in Trackpad mode so the user always has instant
 * 1:1 visual pointer feedback over both light and dark host windows.
 */
@Composable
internal fun RemoteDesktopCursorOverlay(
    viewport: TrackpadViewportState,
    videoRect: VideoCanvasRect,
    shape: String,
    visible: Boolean,
    modifier: Modifier = Modifier,
) {
    if (!visible || videoRect.width <= 0f || videoRect.height <= 0f) return
    val (vx, vy) = viewport.desktopToViewportNormalized(viewport.cursorX, viewport.cursorY)
    val px = videoRect.left + vx * videoRect.width
    val py = videoRect.top + vy * videoRect.height

    Canvas(modifier = modifier.fillMaxSize()) {
        val densityScale = density
        when (shape) {
            "ibeam" -> {
                val halfH = 10f * densityScale
                val serif = 3.5f * densityScale
                val outline = Stroke(width = 3.2f * densityScale, cap = StrokeCap.Round)
                val inner = Stroke(width = 1.5f * densityScale, cap = StrokeCap.Round)
                // Dark halo + bright core
                drawLine(Color.Black.copy(alpha = 0.72f), Offset(px, py - halfH), Offset(px, py + halfH), strokeWidth = outline.width, cap = StrokeCap.Round)
                drawLine(Color.Black.copy(alpha = 0.72f), Offset(px - serif, py - halfH), Offset(px + serif, py - halfH), strokeWidth = outline.width, cap = StrokeCap.Round)
                drawLine(Color.Black.copy(alpha = 0.72f), Offset(px - serif, py + halfH), Offset(px + serif, py + halfH), strokeWidth = outline.width, cap = StrokeCap.Round)
                drawLine(Color.White, Offset(px, py - halfH), Offset(px, py + halfH), strokeWidth = inner.width, cap = StrokeCap.Round)
                drawLine(Color.White, Offset(px - serif, py - halfH), Offset(px + serif, py - halfH), strokeWidth = inner.width, cap = StrokeCap.Round)
                drawLine(Color.White, Offset(px - serif, py + halfH), Offset(px + serif, py + halfH), strokeWidth = inner.width, cap = StrokeCap.Round)
            }

            "crosshair" -> {
                val arm = 8.5f * densityScale
                drawLine(Color.Black.copy(alpha = 0.7f), Offset(px - arm, py), Offset(px + arm, py), strokeWidth = 3f * densityScale, cap = StrokeCap.Round)
                drawLine(Color.Black.copy(alpha = 0.7f), Offset(px, py - arm), Offset(px, py + arm), strokeWidth = 3f * densityScale, cap = StrokeCap.Round)
                drawLine(Color.White, Offset(px - arm, py), Offset(px + arm, py), strokeWidth = 1.4f * densityScale, cap = StrokeCap.Round)
                drawLine(Color.White, Offset(px, py - arm), Offset(px, py + arm), strokeWidth = 1.4f * densityScale, cap = StrokeCap.Round)
            }

            "pointingHand", "pointer", "hand" -> {
                val s = densityScale
                val handPath = Path().apply {
                    moveTo(px, py)
                    lineTo(px, py + 11f * s)
                    lineTo(px - 3.2f * s, py + 9.2f * s)
                    lineTo(px - 4.4f * s, py + 11.4f * s)
                    lineTo(px + 1.8f * s, py + 17.5f * s)
                    lineTo(px + 9.6f * s, py + 17.5f * s)
                    lineTo(px + 11f * s, py + 10.2f * s)
                    lineTo(px + 8.5f * s, py + 8.5f * s)
                    lineTo(px + 6.2f * s, py + 9.5f * s)
                    lineTo(px + 6.2f * s, py + 7.2f * s)
                    lineTo(px + 3.4f * s, py + 7.2f * s)
                    lineTo(px + 3.4f * s, py + 0f)
                    close()
                }
                drawPath(handPath, color = Color.White)
                drawPath(
                    path = handPath,
                    color = Color(0xFF111318),
                    style = Stroke(width = 1.5f * s, join = StrokeJoin.Round, cap = StrokeCap.Round),
                )
            }

            "resizeHorizontal", "ew-resize" -> {
                val s = densityScale
                val arm = 9f * s
                val tip = 3.5f * s
                val path = Path().apply {
                    moveTo(px - arm, py)
                    lineTo(px - arm + tip, py - tip)
                    moveTo(px - arm, py)
                    lineTo(px - arm + tip, py + tip)
                    moveTo(px - arm, py)
                    lineTo(px + arm, py)
                    lineTo(px + arm - tip, py - tip)
                    moveTo(px + arm, py)
                    lineTo(px + arm - tip, py + tip)
                }
                drawPath(path, color = Color.Black.copy(alpha = 0.72f), style = Stroke(width = 3.2f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
                drawPath(path, color = Color.White, style = Stroke(width = 1.5f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }

            "resizeVertical", "ns-resize" -> {
                val s = densityScale
                val arm = 9f * s
                val tip = 3.5f * s
                val path = Path().apply {
                    moveTo(px, py - arm)
                    lineTo(px - tip, py - arm + tip)
                    moveTo(px, py - arm)
                    lineTo(px + tip, py - arm + tip)
                    moveTo(px, py - arm)
                    lineTo(px, py + arm)
                    lineTo(px - tip, py + arm - tip)
                    moveTo(px, py + arm)
                    lineTo(px + tip, py + arm - tip)
                }
                drawPath(path, color = Color.Black.copy(alpha = 0.72f), style = Stroke(width = 3.2f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
                drawPath(path, color = Color.White, style = Stroke(width = 1.5f * s, cap = StrokeCap.Round, join = StrokeJoin.Round))
            }

            else -> {
                // Crisp desktop arrow cursor anchored at tip (px, py).
                val s = densityScale
                val shadowPath = Path().apply {
                    moveTo(px + 1f * s, py + 1.5f * s)
                    lineTo(px + 1f * s, py + 18.5f * s)
                    lineTo(px + 5.6f * s, py + 14.3f * s)
                    lineTo(px + 8.9f * s, py + 21f * s)
                    lineTo(px + 11.4f * s, py + 19.7f * s)
                    lineTo(px + 8.1f * s, py + 13.1f * s)
                    lineTo(px + 14.1f * s, py + 13.1f * s)
                    close()
                }
                val arrowPath = Path().apply {
                    moveTo(px, py)
                    lineTo(px, py + 17.5f * s)
                    lineTo(px + 4.8f * s, py + 13.2f * s)
                    lineTo(px + 8.1f * s, py + 19.9f * s)
                    lineTo(px + 10.6f * s, py + 18.6f * s)
                    lineTo(px + 7.3f * s, py + 12f * s)
                    lineTo(px + 13.3f * s, py + 12f * s)
                    close()
                }
                drawPath(shadowPath, color = Color.Black.copy(alpha = 0.35f))
                drawPath(arrowPath, color = Color(0xFF111318))
                drawPath(
                    path = arrowPath,
                    color = Color.White,
                    style = Stroke(width = 1.6f * s, join = StrokeJoin.Round, cap = StrokeCap.Round),
                )
            }
        }
    }
}
