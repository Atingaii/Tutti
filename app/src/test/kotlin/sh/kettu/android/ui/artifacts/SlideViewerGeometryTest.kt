package cn.sparkon.tutti.ui.artifacts

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class SlideViewerGeometryTest {

    @Test
    fun fitSlideSizeFitsBothWidthAndHeightInPortraitAndLandscape() {
        // 360dp portrait phone (14dp horizontal padding -> 332dp available width, 560dp stage height)
        val portrait360 = fitSlideSize(
            availableWidth = 332f,
            availableHeight = 560f,
            slideWidth = 1280f,
            slideHeight = 720f,
        )
        assertEquals(332f, portrait360.width, 0.01f)
        assertEquals(186.75f, portrait360.height, 0.01f)
        assertEquals(332f / 1280f, portrait360.scale, 1e-5f)

        // 800x360 landscape phone with top and bottom chrome visible (~210dp stage height)
        val landscapeChrome = fitSlideSize(
            availableWidth = 776f,
            availableHeight = 210f,
            slideWidth = 1280f,
            slideHeight = 720f,
        )
        assertTrue(landscapeChrome.width <= 776f + 0.01f)
        assertTrue(landscapeChrome.height <= 210f + 0.01f)
        assertEquals(210f, landscapeChrome.height, 0.01f)
        assertEquals(210f * 16f / 9f, landscapeChrome.width, 0.01f)

        // 800x360 landscape phone with chrome hidden (immersive)
        val landscapeImmersive = fitSlideSize(
            availableWidth = 800f,
            availableHeight = 360f,
            slideWidth = 1280f,
            slideHeight = 720f,
        )
        assertEquals(640f, landscapeImmersive.width, 0.01f)
        assertEquals(360f, landscapeImmersive.height, 0.01f)
        assertEquals(0.5f, landscapeImmersive.scale, 1e-5f)

        // 4:3 deck in short portrait split-screen window
        val shortPortrait43 = fitSlideSize(
            availableWidth = 332f,
            availableHeight = 180f,
            slideWidth = 960f,
            slideHeight = 720f,
        )
        assertEquals(240f, shortPortrait43.width, 0.01f)
        assertEquals(180f, shortPortrait43.height, 0.01f)
        assertEquals(0.25f, shortPortrait43.scale, 1e-5f)

        // Non-positive or non-finite inputs stay safely at zero
        assertEquals(SlideFittedSize(0f, 0f, 0f), fitSlideSize(0f, 300f, 1280f, 720f))
        assertEquals(SlideFittedSize(0f, 0f, 0f), fitSlideSize(300f, -10f, 1280f, 720f))
        assertEquals(SlideFittedSize(0f, 0f, 0f), fitSlideSize(Float.NaN, 300f, 1280f, 720f))
    }

    @Test
    fun slideTextScalingHasNoMinimumOrMaximumClampAndMatchesDesktopMetrics() {
        // Repro case: 360dp portrait phone, 1280x720 deck, text size = 18.7px
        val scale360 = fitSlideSize(332f, 560f, 1280f, 720f).scale
        val scaled360 = slideScaledFontDp(18.7f, scale360)
        assertEquals(18.7f * (332f / 1280f), scaled360, 1e-4f)
        assertTrue(scaled360 < 5.0f, "Must not clamp up to a 6sp floor")

        // 411dp portrait phone: 383dp slide width, size = 18.7px -> ~5.595dp (< 6dp)
        val scale411 = fitSlideSize(383f, 650f, 1280f, 720f).scale
        val scaled411 = slideScaledFontDp(18.7f, scale411)
        assertEquals(18.7f * (383f / 1280f), scaled411, 1e-4f)
        assertTrue(scaled411 < 6.0f, "Must not clamp up to a 6sp floor")

        // Large display / stat size on a wide screen must not be capped at 34
        val largeStat = slideScaledFontDp(SlideTypography.LAYOUT_STAT_VALUE_PX, 0.75f)
        assertEquals(58.5f, largeStat, 1e-4f)

        // Desktop defaults & line heights from slides.css and artifact-slides.ts
        assertEquals(28f, slideElementTextFontPx(null), 1e-4f)
        assertEquals(18.7f, slideElementTextFontPx(18.7), 1e-4f)
        assertEquals(1.2f, SlideTypography.ELEMENT_TEXT_LINE_HEIGHT, 1e-5f)
        assertEquals(1.35f, SlideTypography.BULLET_LINE_HEIGHT, 1e-5f)
        assertEquals(1.3f, SlideTypography.TABLE_LINE_HEIGHT, 1e-5f)

        val lineHeight360 = slideScaledLineHeightDp(18.7f, scale360, SlideTypography.ELEMENT_TEXT_LINE_HEIGHT)
        assertEquals(scaled360 * 1.2f, lineHeight360, 1e-4f)
    }

    @Test
    fun slideTableFontScalingMatchesDesktopWithNoFloorOrCap() {
        val scale360 = fitSlideSize(332f, 560f, 1280f, 720f).scale

        // Freeform table element default size matches desktop ELEMENT_TABLE_SIZE = 20
        val defaultElTablePx = slideTableFontPx(explicitSizePx = null, rowCount = 4, isElementTable = true)
        assertEquals(20f, defaultElTablePx, 1e-4f)

        // Must scale below old 5.5sp floor without clamping
        val scaledTable360 = slideScaledTableFontDp(defaultElTablePx, scale360)
        assertEquals(20f * scale360, scaledTable360, 1e-4f)
        assertTrue(scaledTable360 < 5.5f, "Table text must not clamp up to 5.5sp")

        // Explicit small table font scales strictly proportionally
        assertEquals(14f * scale360, slideScaledTableFontDp(14f, scale360), 1e-4f)

        // Wide screen table must not be capped at 14
        val largeTable = slideScaledTableFontDp(25f, 0.8f)
        assertEquals(20f, largeTable, 1e-4f)

        // Layout table uses 25px normally and 20px when rows > 10 (desktop .slide-dense)
        assertEquals(25f, slideTableFontPx(null, rowCount = 10, isElementTable = false), 1e-4f)
        assertEquals(20f, slideTableFontPx(null, rowCount = 11, isElementTable = false), 1e-4f)
    }

    @Test
    fun zoomClampKeepsSlideInsideStageBoundaries() {
        val stageW = 360f
        val stageH = 560f
        val slideW = 332f
        val slideH = 186.75f

        // At 1x zoom, pan is always zero and pager swipe stays enabled
        assertFalse(isSlideZoomed(1f))
        assertEquals(0f to 0f, clampSlidePanOffset(100f, -100f, 1f, slideW, slideH, stageW, stageH))

        // At 2.5x zoom: scaledW = 830 (> 360, maxX = 235), scaledH = 466.875 (< 560, maxY = 0)
        assertTrue(isSlideZoomed(2.5f))
        val clamped25 = clampSlidePanOffset(500f, 200f, 2.5f, slideW, slideH, stageW, stageH)
        assertEquals(235f, clamped25.first, 0.01f)
        assertEquals(0f, clamped25.second, 0.01f)

        val clampedNeg25 = clampSlidePanOffset(-999f, -200f, 2.5f, slideW, slideH, stageW, stageH)
        assertEquals(-235f, clampedNeg25.first, 0.01f)
        assertEquals(0f, clampedNeg25.second, 0.01f)

        // At 4x zoom: scaledW = 1328 (maxX = 484), scaledH = 747 (maxY = 93.5)
        val clamped4 = clampSlidePanOffset(1000f, -500f, 4f, slideW, slideH, stageW, stageH)
        assertEquals(484f, clamped4.first, 0.01f)
        assertEquals(-93.5f, clamped4.second, 0.01f)
    }

    @Test
    fun doubleTapPinchAndStepZoomLockAndRestorePagerCleanly() {
        val stageW = 800f
        val stageH = 360f
        val slideW = 640f
        val slideH = 360f

        // Double tap near top-right zooms in toward tap point and stays within bounds
        val zoomed = toggleSlideDoubleTapZoom(
            current = SlideZoomTransform(),
            tapX = 720f,
            tapY = 60f,
            slideWidth = slideW,
            slideHeight = slideH,
            stageWidth = stageW,
            stageHeight = stageH,
        )
        assertEquals(SLIDE_DOUBLE_TAP_ZOOM, zoomed.scale, 1e-4f)
        assertTrue(isSlideZoomed(zoomed.scale))
        assertTrue(zoomed.offsetX < 0f, "Tapping right of center should pan content left to bring tap into view")
        assertTrue(zoomed.offsetY > 0f, "Tapping above center should pan content down to bring tap into view")
        val maxX = (slideW * zoomed.scale - stageW) / 2f
        val maxY = (slideH * zoomed.scale - stageH) / 2f
        assertTrue(zoomed.offsetX in -maxX..maxX)
        assertTrue(zoomed.offsetY in -maxY..maxY)

        // Second double tap returns cleanly to 1x and re-enables pager swipe
        val reset = toggleSlideDoubleTapZoom(
            current = zoomed,
            tapX = 400f,
            tapY = 180f,
            slideWidth = slideW,
            slideHeight = slideH,
            stageWidth = stageW,
            stageHeight = stageH,
        )
        assertEquals(SlideZoomTransform(1f, 0f, 0f), reset)
        assertFalse(isSlideZoomed(reset.scale))

        // Pinch in, pan beyond bounds, then pinch back out below 1x -> clamps & snaps to 1x
        val pinched = applySlidePinchAndPan(
            current = SlideZoomTransform(),
            zoomFactor = 3f,
            panX = 10_000f,
            panY = -10_000f,
            centroidX = 400f,
            centroidY = 180f,
            slideWidth = slideW,
            slideHeight = slideH,
            stageWidth = stageW,
            stageHeight = stageH,
        )
        assertEquals(3f, pinched.scale, 1e-4f)
        assertEquals((slideW * 3f - stageW) / 2f, pinched.offsetX, 0.01f)
        assertEquals(-(slideH * 3f - stageH) / 2f, pinched.offsetY, 0.01f)

        val pinchedBack = applySlidePinchAndPan(
            current = pinched,
            zoomFactor = 0.2f,
            panX = 20f,
            panY = 20f,
            centroidX = 400f,
            centroidY = 180f,
            slideWidth = slideW,
            slideHeight = slideH,
            stageWidth = stageW,
            stageHeight = stageH,
        )
        assertEquals(SlideZoomTransform(1f, 0f, 0f), pinchedBack)
        assertFalse(isSlideZoomed(pinchedBack.scale))

        // Non-gesture zoom steps work monotonically up to SLIDE_MAX_ZOOM and back to 1f
        var stepped = SlideZoomTransform()
        val seenScales = mutableListOf(stepped.scale)
        repeat(SLIDE_STEP_ZOOM_LEVELS.size) {
            stepped = stepSlideZoom(stepped, zoomIn = true, slideW, slideH, stageW, stageH)
            seenScales.add(stepped.scale)
        }
        assertEquals(SLIDE_MAX_ZOOM, stepped.scale, 1e-4f)
        repeat(SLIDE_STEP_ZOOM_LEVELS.size) {
            stepped = stepSlideZoom(stepped, zoomIn = false, slideW, slideH, stageW, stageH)
        }
        assertEquals(SlideZoomTransform(1f, 0f, 0f), stepped)

        // Viewport change reclamps existing offset within new stage bounds
        val reclamped = reclampSlideTransform(
            current = SlideZoomTransform(scale = 2f, offsetX = 500f, offsetY = 500f),
            slideWidth = 332f,
            slideHeight = 186.75f,
            stageWidth = 360f,
            stageHeight = 560f,
        )
        assertEquals((332f * 2f - 360f) / 2f, reclamped.offsetX, 0.01f)
        assertEquals(0f, reclamped.offsetY, 0.01f)
    }

    @Test
    fun landscapeChromeToggleBackFirstAndRestoreTransitions() {
        // Portrait tap never hides chrome
        assertFalse(slidesChromeHiddenAfterTap(currentHidden = false, isLandscape = false))
        assertFalse(shouldEnableSlidesImmersive(isSlides = true, isLandscape = false, chromeHidden = true, hasModalOverlay = false))

        // Landscape tap toggles chrome hidden/shown
        assertTrue(slidesChromeHiddenAfterTap(currentHidden = false, isLandscape = true))
        assertFalse(slidesChromeHiddenAfterTap(currentHidden = true, isLandscape = true))
        assertTrue(shouldEnableSlidesImmersive(isSlides = true, isLandscape = true, chromeHidden = true, hasModalOverlay = false))

        // Non-slides or modal overlays never enable slides immersive mode
        assertFalse(shouldEnableSlidesImmersive(isSlides = false, isLandscape = true, chromeHidden = true, hasModalOverlay = false))
        assertFalse(shouldEnableSlidesImmersive(isSlides = true, isLandscape = true, chromeHidden = true, hasModalOverlay = true))

        // Back key exits hidden chrome first, then exits the screen on the second press
        val firstBack = slidesChromeHiddenAfterBack(
            currentHidden = true,
            isSlides = true,
            isLandscape = true,
            hasModalOverlay = false,
        )
        assertEquals(false to true, firstBack)

        val secondBack = slidesChromeHiddenAfterBack(
            currentHidden = firstBack.first,
            isSlides = true,
            isLandscape = true,
            hasModalOverlay = false,
        )
        assertEquals(false to false, secondBack)

        // Rotating to portrait, going to background, or leaving slides always restores bars
        assertFalse(
            slidesChromeHiddenAfterEnvironmentChange(
                currentHidden = true,
                isSlides = true,
                isLandscape = false,
                isForeground = true,
            ),
        )
        assertFalse(
            slidesChromeHiddenAfterEnvironmentChange(
                currentHidden = true,
                isSlides = true,
                isLandscape = true,
                isForeground = false,
            ),
        )
        assertFalse(
            slidesChromeHiddenAfterEnvironmentChange(
                currentHidden = true,
                isSlides = false,
                isLandscape = true,
                isForeground = true,
            ),
        )
        assertTrue(
            slidesChromeHiddenAfterEnvironmentChange(
                currentHidden = true,
                isSlides = true,
                isLandscape = true,
                isForeground = true,
            ),
        )
    }

    @Test
    fun findSlideTextLinksExtractsHttpAndKettuLinksCleanly() {
        val text = "Read https://kettu.sh/docs/slides. and kettu://artifact/art-1?slide=2，详情见 (https://example.com/a_(b))."
        val links = findSlideTextLinks(text)
        assertEquals(
            listOf(
                "https://kettu.sh/docs/slides",
                "kettu://artifact/art-1?slide=2",
                "https://example.com/a_(b)",
            ),
            links.map { it.url },
        )
        links.forEach { match ->
            assertEquals(match.url, text.substring(match.start, match.endExclusive))
        }
        assertTrue(findSlideTextLinks("Plain slide bullet with no URL").isEmpty())
    }
}
