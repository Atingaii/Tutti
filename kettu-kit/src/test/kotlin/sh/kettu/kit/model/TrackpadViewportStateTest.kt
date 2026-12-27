package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.math.abs

class TrackpadViewportStateTest {

    @Test
    fun `nonlinear acceleration scales fast swipes higher than slow precision movements`() {
        val (slowDx, _) = TrackpadViewportState.accelerateDelta(rawDx = 1.0f, rawDy = 0f)
        val (fastDx, _) = TrackpadViewportState.accelerateDelta(rawDx = 24.0f, rawDy = 0f)

        val slowGain = slowDx / 1.0f
        val fastGain = fastDx / 24.0f

        assertTrue(slowGain in 0.7f..1.1f, "Expected slow precision gain near 1x, got $slowGain")
        assertTrue(fastGain > slowGain * 1.5f, "Expected fast swipe gain ($fastGain) >> slow gain ($slowGain)")
        assertTrue(fastGain <= 2.9f, "Expected fast gain to stay capped, got $fastGain")

        // Non-finite inputs return zero cleanly.
        assertEquals(0f to 0f, TrackpadViewportState.accelerateDelta(Float.NaN, 10f))
        assertEquals(0f to 0f, TrackpadViewportState.accelerateDelta(0f, 0f))
    }

    @Test
    fun `trackpad cursor movement clamps strictly to unit range 0 to 1`() {
        val start = TrackpadViewportState(cursorX = 0.95f, cursorY = 0.05f)

        val moveRightUp = start.applyTrackpadDelta(
            rawDxPx = 600f,
            rawDyPx = -600f,
            surfaceWidthPx = 1000f,
            surfaceHeightPx = 1000f,
        )
        assertEquals(1.0f, moveRightUp.cursorX, 1e-5f)
        assertEquals(0.0f, moveRightUp.cursorY, 1e-5f)

        val moveLeftDown = moveRightUp.applyTrackpadDelta(
            rawDxPx = -5000f,
            rawDyPx = 5000f,
            surfaceWidthPx = 1000f,
            surfaceHeightPx = 1000f,
        )
        assertEquals(0.0f, moveLeftDown.cursorX, 1e-5f)
        assertEquals(1.0f, moveLeftDown.cursorY, 1e-5f)
    }

    @Test
    fun `pinch zoom clamps to 1x through 4x and keeps focal point anchored`() {
        val initial = TrackpadViewportState(cursorX = 0.5f, cursorY = 0.5f, zoom = 1.0f, panX = 0.5f, panY = 0.5f)

        // Zoom in 2x around viewport point (0.75, 0.25) -> desktop (0.75, 0.25) should stay under (0.75, 0.25).
        val zoomed = initial.applyPinchZoom(
            zoomFactor = 2.0f,
            focusViewportX = 0.75f,
            focusViewportY = 0.25f,
        )
        assertEquals(2.0f, zoomed.zoom, 1e-4f)
        val (mappedX, mappedY) = zoomed.screenToDesktopNormalized(
            viewX = 750f,
            viewY = 250f,
            videoLeft = 0f,
            videoTop = 0f,
            videoWidth = 1000f,
            videoHeight = 1000f,
        )
        assertEquals(0.75f, mappedX, 1e-3f)
        assertEquals(0.25f, mappedY, 1e-3f)

        // Clamped upper bound at 4.0x
        val overZoomed = zoomed.applyPinchZoom(zoomFactor = 10.0f)
        assertEquals(TrackpadViewportState.MAX_ZOOM, overZoomed.zoom, 1e-5f)

        // Clamped lower bound at 1.0x resets pan center to (0.5, 0.5)
        val underZoomed = overZoomed.applyPinchZoom(zoomFactor = 0.1f)
        assertEquals(TrackpadViewportState.MIN_ZOOM, underZoomed.zoom, 1e-5f)
        assertEquals(0.5f, underZoomed.panX, 1e-5f)
        assertEquals(0.5f, underZoomed.panY, 1e-5f)
    }

    @Test
    fun `edge-follow auto-pan shifts zoomed viewport to keep cursor visible`() {
        // At zoom 2.0x centered at 0.5, visible X span is [0.25, 0.75].
        val zoomed = TrackpadViewportState(cursorX = 0.5f, cursorY = 0.5f, zoom = 2.0f, panX = 0.5f, panY = 0.5f)

        // Move cursor near right edge (0.74) -> viewport should pan right so cursor stays inside margin.
        val panned = zoomed.withRemoteCursor(x = 0.74f, y = 0.5f, edgeFollow = true)
        assertTrue(panned.panX > 0.5f, "Expected panX to shift right, got ${panned.panX}")
        assertTrue(panned.panX <= 0.75f, "Expected panX clamped to <= 0.75 at 2x zoom, got ${panned.panX}")

        val (vx, _) = panned.desktopToViewportNormalized(panned.cursorX, panned.cursorY)
        assertTrue(vx in 0f..1f, "Cursor must remain inside visible viewport [0..1], got $vx")
    }

    @Test
    fun `direct touch coordinate transform maps letterboxed canvas accurately`() {
        val state = TrackpadViewportState(zoom = 2.0f, panX = 0.5f, panY = 0.5f)
        // Video letterboxed horizontally: left=100, width=800, top=0, height=600.
        val (cx, cy) = state.screenToDesktopNormalized(
            viewX = 500f,
            viewY = 300f,
            videoLeft = 100f,
            videoTop = 0f,
            videoWidth = 800f,
            videoHeight = 600f,
        )
        assertEquals(0.5f, cx, 1e-4f)
        assertEquals(0.5f, cy, 1e-4f)

        // Left edge of letterboxed video at 2x zoom centered at 0.5 maps to desktop X = 0.25.
        val (lx, ty) = state.screenToDesktopNormalized(
            viewX = 100f,
            viewY = 0f,
            videoLeft = 100f,
            videoTop = 0f,
            videoWidth = 800f,
            videoHeight = 600f,
        )
        assertEquals(0.25f, lx, 1e-4f)
        assertEquals(0.25f, ty, 1e-4f)

        // Round-trip back to viewport space
        val (vx, vy) = state.desktopToViewportNormalized(lx, ty)
        assertTrue(abs(vx - 0f) < 1e-4f && abs(vy - 0f) < 1e-4f)
    }

    @Test
    fun `sticky modifier state machine supports single-tap one-shot, double-tap lock, and consumeOneShot`() {
        var state = StickyModifierState()
        assertEquals(StickyModifierMode.OFF, state.modeOf(RemoteDesktopModifier.META))
        assertTrue(state.activeModifiers().isEmpty())

        // Single tap -> ONE_SHOT
        state = state.onTap(RemoteDesktopModifier.META)
        assertEquals(StickyModifierMode.ONE_SHOT, state.modeOf(RemoteDesktopModifier.META))
        assertTrue(state.isActive(RemoteDesktopModifier.META))
        assertFalse(state.isLocked(RemoteDesktopModifier.META))

        // Timed second tap within double-tap window -> LOCKED
        val (lockedState, wasLocked) = state.onTimedTap(
            modifier = RemoteDesktopModifier.META,
            nowMs = 1200L,
            previousTapMs = 1000L,
        )
        assertTrue(wasLocked)
        state = lockedState
        assertEquals(StickyModifierMode.LOCKED, state.modeOf(RemoteDesktopModifier.META))
        assertTrue(state.isLocked(RemoteDesktopModifier.META))

        // Arm SHIFT as ONE_SHOT alongside locked META
        state = state.onTap(RemoteDesktopModifier.SHIFT)
        assertEquals(listOf(RemoteDesktopModifier.META, RemoteDesktopModifier.SHIFT), state.activeModifiers())

        // Consuming one-shot clears SHIFT while keeping META locked
        state = state.consumeOneShot()
        assertEquals(listOf(RemoteDesktopModifier.META), state.activeModifiers())
        assertEquals(StickyModifierMode.LOCKED, state.modeOf(RemoteDesktopModifier.META))
        assertEquals(StickyModifierMode.OFF, state.modeOf(RemoteDesktopModifier.SHIFT))

        // Tapping a LOCKED modifier turns it OFF
        state = state.onTap(RemoteDesktopModifier.META)
        assertEquals(StickyModifierMode.OFF, state.modeOf(RemoteDesktopModifier.META))
        assertTrue(state.activeModifiers().isEmpty())

        // Explicit double-tap on OFF locks directly; explicit double-tap on LOCKED unlocks
        state = state.onTap(RemoteDesktopModifier.CTRL, isDoubleTap = true)
        assertEquals(StickyModifierMode.LOCKED, state.modeOf(RemoteDesktopModifier.CTRL))
        state = state.onTap(RemoteDesktopModifier.CTRL, isDoubleTap = true)
        assertEquals(StickyModifierMode.OFF, state.modeOf(RemoteDesktopModifier.CTRL))
    }
}
