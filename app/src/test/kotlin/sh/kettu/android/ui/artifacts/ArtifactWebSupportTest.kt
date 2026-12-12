package cn.sparkon.tutti.ui.artifacts

import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.util.concurrent.atomic.AtomicInteger

class ArtifactWebSupportTest {

    @Test
    fun coalescingCacheSharesSingleInFlightRequestAndRetriesAfterFailure() = runBlocking {
        val calls = AtomicInteger(0)
        val cache = CoalescingArtifactFileCache { _, path ->
            val attempt = calls.incrementAndGet()
            delay(40)
            if (path == "flaky.css" && attempt == 1) {
                throw IllegalStateException("temporary network error")
            }
            "body:$path:$attempt".toByteArray(Charsets.UTF_8)
        }

        // 8 个画框同时请求 kit.css，只应触发 1 次主机 RPC
        val results = (1..8).map {
            async { cache.get(1, "kit.css") }
        }.awaitAll()
        assertEquals(1, calls.get())
        results.forEach { bytes ->
            assertArrayEquals("body:kit.css:1".toByteArray(Charsets.UTF_8), bytes)
        }

        // 命中已完成缓存不再发请求
        assertArrayEquals("body:kit.css:1".toByteArray(Charsets.UTF_8), cache.get(1, "/kit.css"))
        assertEquals(1, calls.get())

        // 失败请求不污染缓存，后续调用可以成功重试
        calls.set(0)
        val firstFailed = runCatching { cache.get(1, "flaky.css") }.isFailure
        assertTrue(firstFailed)
        val recovered = cache.get(1, "flaky.css")
        assertEquals("body:flaky.css:2", String(recovered, Charsets.UTF_8))
        assertEquals(2, calls.get())
    }

    @Test
    fun mimeNormalizationAndEncodingHandlesTextAndBinaryTypes() {
        assertEquals("text/css", normalizeArtifactMimeType("text/css; charset=utf-8"))
        assertEquals("image/svg+xml", normalizeArtifactMimeType("image/svg+xml"))
        assertEquals("application/octet-stream", normalizeArtifactMimeType("  "))

        assertEquals("UTF-8", artifactResponseEncoding("text/css"))
        assertEquals("UTF-8", artifactResponseEncoding("image/svg+xml"))
        assertEquals("UTF-8", artifactResponseEncoding("application/json"))
        assertNull(artifactResponseEncoding("image/png"))
        assertNull(artifactResponseEncoding("font/woff2"))
    }

    @Test
    fun canvasPreviewHtmlOverridesPageViewportWithFrameWidth() {
        val raw = """
            <!doctype html>
            <html>
            <head>
              <meta charset="utf-8">
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <link rel="stylesheet" href="kit.css">
            </head>
            <body><div class="page">Hello</div></body>
            </html>
        """.trimIndent()

        val prepared = prepareCanvasFramePreviewHtml(raw, pageWidthCss = 460)
        assertFalse(prepared.contains("width=device-width"), "原 width=device-width 视口应被移除")
        assertTrue(prepared.contains("""<meta name="viewport" content="width=460"""))
        assertTrue(prepared.indexOf("width=460") < prepared.indexOf("</head>"))
        assertTrue(prepared.contains("pointer-events:none !important"))
    }

    @Test
    fun sandboxedHtmlPreservesMobileViewportAndOverridesDesktopOrFocusViewport() {
        val raw = """
            <!doctype html>
            <html>
            <head>
              <meta name="viewport" content="width=device-width, initial-scale=1">
              <title>Demo</title>
            </head>
            <body><h1>Hi</h1></body>
            </html>
        """.trimIndent()

        val mobile = prepareSandboxedArtifactHtml(
            rawHtml = raw,
            entryPath = "notes.html",
            runtimeScript = "",
            mark = "abc12345",
            targetViewportWidth = null,
        )
        assertTrue(mobile.contains("data-kettu-src=\"abc12345:"))
        assertTrue(mobile.contains("width=device-width"))

        val focused = prepareSandboxedArtifactHtml(
            rawHtml = raw,
            entryPath = "notes.html",
            runtimeScript = "",
            mark = "abc12345",
            targetViewportWidth = 460,
        )
        assertFalse(focused.contains("width=device-width"))
        assertTrue(focused.contains("width=460"))
        assertTrue(focused.indexOf("width=460") < focused.indexOf("</head>"))
    }

    @Test
    fun previewSurfaceSizeClampsLargeFramesWhilePreservingAspectRatio() {
        val mobileFrame = computeCanvasPreviewSurfaceSize(
            pageWidthCss = 460,
            pageHeightCss = 915,
            density = 2.625f,
            maxSurfaceEdgePx = 960,
        )
        assertTrue(mobileFrame.heightPx <= 960)
        assertTrue(mobileFrame.widthPx in 475..490)
        assertTrue(mobileFrame.initialScalePercent in 100..110)

        val desktopFrame = computeCanvasPreviewSurfaceSize(
            pageWidthCss = 1440,
            pageHeightCss = 900,
            density = 3.0f,
            maxSurfaceEdgePx = 960,
        )
        assertEquals(960, desktopFrame.widthPx)
        assertEquals(600, desktopFrame.heightPx)
        assertEquals(67, desktopFrame.initialScalePercent)
    }

    @Test
    fun canvasWorldFrameBoundsPreserveFullScaledSizeBeyondScreenViewport() {
        // 复现 1160x820 画框在 189% 放大并左移场景：尺寸应保持 2192x1550，绝不被 1080px 屏幕宽度截断
        val zoomed = computeCanvasWorldFrameBounds(
            worldX = 0.0,
            worldY = 0.0,
            worldWidth = 1160.0,
            worldHeight = 820.0,
            zoom = 1.89f,
            panX = -250f,
            panY = 609f,
        )
        assertEquals(-250, zoomed.leftPx)
        assertEquals(609, zoomed.topPx)
        assertEquals(2192, zoomed.widthPx)
        assertEquals(1550, zoomed.heightPx)

        // 300% 放大时宽高同时超出典型手机屏（1080x2400），仍完整保留
        val maxZoomed = computeCanvasWorldFrameBounds(
            worldX = 1220.0,
            worldY = 890.0,
            worldWidth = 1160.0,
            worldHeight = 820.0,
            zoom = 3.0f,
            panX = -3200f,
            panY = -1800f,
        )
        assertEquals(460, maxZoomed.leftPx)
        assertEquals(870, maxZoomed.topPx)
        assertEquals(3480, maxZoomed.widthPx)
        assertEquals(2460, maxZoomed.heightPx)

        // 极小缩放时满足最小边长保底，防止画框不可见
        val tiny = computeCanvasWorldFrameBounds(
            worldX = 0.0,
            worldY = 0.0,
            worldWidth = 80.0,
            worldHeight = 60.0,
            zoom = 0.1f,
            panX = 0f,
            panY = 0f,
        )
        assertEquals(24, tiny.widthPx)
        assertEquals(24, tiny.heightPx)
    }

    @Test
    fun canvasZoomAroundAnchorKeepsAnchorWorldPointFixedAndClampsBounds() {
        val anchorX = 540f
        val anchorY = 1100f
        val initialZoom = 1.0f
        val initialPanX = -120f
        val initialPanY = 200f
        val worldXBefore = (anchorX - initialPanX) / initialZoom
        val worldYBefore = (anchorY - initialPanY) / initialZoom

        val zoomedIn = computeCanvasZoomAroundAnchor(
            currentZoom = initialZoom,
            currentPanX = initialPanX,
            currentPanY = initialPanY,
            zoomFactor = 1.89f,
            anchorX = anchorX,
            anchorY = anchorY,
        )
        assertEquals(1.89f, zoomedIn.zoom, 0.0001f)
        val worldXAfter = (anchorX - zoomedIn.panX) / zoomedIn.zoom
        val worldYAfter = (anchorY - zoomedIn.panY) / zoomedIn.zoom
        assertEquals(worldXBefore, worldXAfter, 0.01f)
        assertEquals(worldYBefore, worldYAfter, 0.01f)

        // 超过最大缩放上限时钳制到 3.0f 且仍保持锚点稳定
        val clampedMax = computeCanvasZoomAroundAnchor(
            currentZoom = 2.5f,
            currentPanX = -400f,
            currentPanY = -300f,
            zoomFactor = 2.0f,
            anchorX = anchorX,
            anchorY = anchorY,
        )
        assertEquals(3.0f, clampedMax.zoom, 0.0001f)
        assertEquals(
            (anchorX - (-400f)) / 2.5f,
            (anchorX - clampedMax.panX) / clampedMax.zoom,
            0.01f,
        )
    }

    @Test
    fun canvasPreviewScaleMatchesFullContainerOverFixedWebSurface() {
        val surface = computeCanvasPreviewSurfaceSize(
            pageWidthCss = 1160,
            pageHeightCss = 820,
            density = 3.0f,
            maxSurfaceEdgePx = 960,
        )
        val scale = computeCanvasPreviewScale(
            containerWidthPx = 2192,
            containerHeightPx = 1550,
            surfaceWidthPx = surface.widthPx,
            surfaceHeightPx = surface.heightPx,
        )
        assertEquals(2192f / surface.widthPx.toFloat(), scale.scaleX, 0.0001f)
        assertEquals(1550f / surface.heightPx.toFloat(), scale.scaleY, 0.0001f)
        assertTrue(kotlin.math.abs(scale.scaleX - scale.scaleY) < 0.01f)
    }

    @Test
    fun interceptPlanHandlesMainDocumentAssetsFaviconAndBlockedSchemes() {
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("file", "", "/etc/passwd", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("content", "media", "/1", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.MainDocument,
            planArtifactIntercept("https", ARTIFACT_SANDBOX_HOST, "/_kettu/v/1/notes.html", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(1, "kit.css"),
            planArtifactIntercept("https", ARTIFACT_SANDBOX_HOST, "/_kettu/v/1/kit.css", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(1, "assets/icon name.svg"),
            planArtifactIntercept("https", ARTIFACT_SANDBOX_HOST, "/_kettu/v/1/assets/icon%20name.svg", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(204, "No Content"),
            planArtifactIntercept("https", ARTIFACT_SANDBOX_HOST, "/favicon.ico", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(404, "Not Found"),
            planArtifactIntercept("https", ARTIFACT_SANDBOX_HOST, "/robots.txt", 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactIntercept("https", "fonts.googleapis.com", "/css2", 1, "notes.html"),
        )
    }
}
