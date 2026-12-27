package cn.sparkon.tutti.ui.live

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import kotlin.math.roundToInt

class DeviceSurfaceLayoutTest {

    @Test
    fun `portrait container with landscape stream fits width first without horizontal clipping`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 1920, screenHeight = 1080)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 360f,
            containerHeight = 640f,
            streamAspect = aspect,
        )

        assertFalse(fit.matchHeightConstraintsFirst)
        assertEquals(360f, fit.fittedWidth, 0.01f)
        assertEquals(202.5f, fit.fittedHeight, 0.01f)
        assertTrue(fit.fittedWidth <= 360f)
        assertTrue(fit.fittedHeight <= 640f)
        assertEquals(16f / 9f, fit.fittedWidth / fit.fittedHeight, 0.001f)
    }

    @Test
    fun `portrait container with taller portrait stream fits height first and centers horizontally`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 1080, screenHeight = 2400)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 360f,
            containerHeight = 640f,
            streamAspect = aspect,
        )

        assertTrue(fit.matchHeightConstraintsFirst)
        assertEquals(640f, fit.fittedHeight, 0.01f)
        assertEquals(288f, fit.fittedWidth, 0.01f)
        assertTrue(fit.fittedWidth <= 360f)
        assertEquals(0.45f, fit.fittedWidth / fit.fittedHeight, 0.001f)
    }

    @Test
    fun `portrait container with wider portrait tablet stream fits width first`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 768, screenHeight = 1024)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 360f,
            containerHeight = 640f,
            streamAspect = aspect,
        )

        assertFalse(fit.matchHeightConstraintsFirst)
        assertEquals(360f, fit.fittedWidth, 0.01f)
        assertEquals(480f, fit.fittedHeight, 0.01f)
        assertTrue(fit.fittedHeight <= 640f)
        assertEquals(0.75f, fit.fittedWidth / fit.fittedHeight, 0.001f)
    }

    @Test
    fun `landscape container with standard landscape stream fits height first`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 1920, screenHeight = 1080)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 780f,
            containerHeight = 320f,
            streamAspect = aspect,
        )

        assertTrue(fit.matchHeightConstraintsFirst)
        assertEquals(320f, fit.fittedHeight, 0.01f)
        assertEquals(568.89f, fit.fittedWidth, 0.05f)
        assertTrue(fit.fittedWidth <= 780f)
        assertEquals(16f / 9f, fit.fittedWidth / fit.fittedHeight, 0.001f)
    }

    @Test
    fun `landscape container with ultra-wide landscape stream fits width first`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 2400, screenHeight = 1080)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 640f,
            containerHeight = 360f,
            streamAspect = aspect,
        )

        assertFalse(fit.matchHeightConstraintsFirst)
        assertEquals(640f, fit.fittedWidth, 0.01f)
        assertEquals(288f, fit.fittedHeight, 0.01f)
        assertTrue(fit.fittedHeight <= 360f)
        assertEquals(2400f / 1080f, fit.fittedWidth / fit.fittedHeight, 0.001f)
    }

    @Test
    fun `landscape container with portrait stream fits height first`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 1080, screenHeight = 1920)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 780f,
            containerHeight = 320f,
            streamAspect = aspect,
        )

        assertTrue(fit.matchHeightConstraintsFirst)
        assertEquals(320f, fit.fittedHeight, 0.01f)
        assertEquals(180f, fit.fittedWidth, 0.01f)
        assertTrue(fit.fittedWidth <= 780f)
    }

    @Test
    fun `exact aspect ratio match fills entire container without overflow`() {
        val aspect = resolveDeviceSurfaceAspect(screenWidth = 1080, screenHeight = 1920)
        val fit = computeDeviceSurfaceFit(
            containerWidth = 360f,
            containerHeight = 640f,
            streamAspect = aspect,
        )

        assertFalse(fit.matchHeightConstraintsFirst)
        assertEquals(360f, fit.fittedWidth, 0.01f)
        assertEquals(640f, fit.fittedHeight, 0.01f)
    }

    @Test
    fun `stream aspect resolution clamps extremes and handles fallback dimensions`() {
        assertEquals(
            MIN_DEVICE_SURFACE_ASPECT,
            resolveDeviceSurfaceAspect(screenWidth = 100, screenHeight = 1000),
            0.0001f,
        )
        assertEquals(
            MAX_DEVICE_SURFACE_ASPECT,
            resolveDeviceSurfaceAspect(screenWidth = 4000, screenHeight = 1000),
            0.0001f,
        )
        // Ultra-tall phone rotated to landscape (2640x1080 = 2.444) stays unclamped.
        assertEquals(
            2640f / 1080f,
            resolveDeviceSurfaceAspect(screenWidth = 2640, screenHeight = 1080),
            0.0001f,
        )
        // Missing screen metadata falls back to decoded screenshot dimensions.
        assertEquals(
            1920f / 1080f,
            resolveDeviceSurfaceAspect(screenWidth = 0, screenHeight = 0, fallbackWidth = 1920, fallbackHeight = 1080),
            0.0001f,
        )
        // Missing both screen and bitmap dimensions falls back to default phone aspect.
        assertEquals(
            DEFAULT_DEVICE_SURFACE_ASPECT,
            resolveDeviceSurfaceAspect(screenWidth = 0, screenHeight = 0, fallbackWidth = 0, fallbackHeight = 0),
            0.0001f,
        )
    }

    @Test
    fun `boundary and invalid container or aspect inputs never produce NaN or negative sizes`() {
        val zeroWidth = computeDeviceSurfaceFit(0f, 640f, 16f / 9f)
        assertEquals(0f, zeroWidth.fittedWidth)
        assertEquals(0f, zeroWidth.fittedHeight)
        assertFalse(zeroWidth.matchHeightConstraintsFirst)

        val zeroHeight = computeDeviceSurfaceFit(360f, 0f, 9f / 16f)
        assertEquals(0f, zeroHeight.fittedWidth)
        assertEquals(0f, zeroHeight.fittedHeight)
        assertTrue(zeroHeight.matchHeightConstraintsFirst)

        val nanAspect = computeDeviceSurfaceFit(360f, 640f, Float.NaN)
        assertEquals(DEFAULT_DEVICE_SURFACE_ASPECT, nanAspect.aspect, 0.0001f)
        assertTrue(nanAspect.matchHeightConstraintsFirst)
        assertEquals(640f, nanAspect.fittedHeight, 0.01f)

        val infContainer = computeDeviceSurfaceFit(Float.POSITIVE_INFINITY, 640f, 1.5f)
        assertEquals(0f, infContainer.fittedWidth)
        assertEquals(0f, infContainer.fittedHeight)
    }

    @Test
    fun `touch coordinate mapping aligns with fitted canvas in both portrait and landscape streams`() {
        // Portrait phone container (1080x1920 px) showing a 16:9 landscape emulator stream -> 1080x608 px canvas.
        val landscapeFit = computeDeviceSurfaceFit(
            containerWidth = 1080f,
            containerHeight = 1920f,
            streamAspect = resolveDeviceSurfaceAspect(1920, 1080),
        )
        val surfaceW = landscapeFit.fittedWidth.roundToInt()
        val surfaceH = landscapeFit.fittedHeight.roundToInt()

        val topLeft = mapDeviceSurfaceTouch(0f, 0f, surfaceW, surfaceH)
        assertNotNull(topLeft)
        assertEquals(0.0, topLeft!!.x, 1e-6)
        assertEquals(0.0, topLeft.y, 1e-6)

        val center = mapDeviceSurfaceTouch(surfaceW / 2f, surfaceH / 2f, surfaceW, surfaceH)
        assertNotNull(center)
        assertEquals(0.5, center!!.x, 1e-3)
        assertEquals(0.5, center.y, 1e-3)

        val bottomRight = mapDeviceSurfaceTouch(surfaceW.toFloat(), surfaceH.toFloat(), surfaceW, surfaceH)
        assertNotNull(bottomRight)
        assertEquals(1.0, bottomRight!!.x, 1e-6)
        assertEquals(1.0, bottomRight.y, 1e-6)

        // Out-of-bounds drag clamps cleanly to [0.0, 1.0].
        val clampedNeg = mapDeviceSurfaceTouch(-40f, -15f, surfaceW, surfaceH)
        assertEquals(NormalizedDeviceTouch(0.0, 0.0), clampedNeg)

        val clampedOver = mapDeviceSurfaceTouch(surfaceW + 90f, surfaceH + 50f, surfaceW, surfaceH)
        assertEquals(NormalizedDeviceTouch(1.0, 1.0), clampedOver)

        // Unmeasured surface or non-finite pointer returns null instead of bogus corner touch.
        assertNull(mapDeviceSurfaceTouch(100f, 100f, 0, surfaceH))
        assertNull(mapDeviceSurfaceTouch(100f, 100f, surfaceW, 0))
        assertNull(mapDeviceSurfaceTouch(Float.NaN, 100f, surfaceW, surfaceH))
        assertNull(mapDeviceSurfaceTouch(100f, Float.POSITIVE_INFINITY, surfaceW, surfaceH))
    }
}
