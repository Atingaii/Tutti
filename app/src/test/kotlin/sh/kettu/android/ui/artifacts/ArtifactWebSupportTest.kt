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
    fun artifactSandboxHostIsDeterministicPerHostAndArtifactAndUsesFlatLocalTld() {
        val hostA1 = artifactSandboxHost("host-1", "art_01AAA")
        val hostA1Again = artifactSandboxHost("host-1", "art_01AAA")
        val hostA2 = artifactSandboxHost("host-1", "art_01BBB")
        val hostB1 = artifactSandboxHost("host-2", "art_01AAA")

        // Deterministic per (hostId, artifactId) so reopening the same artifact retains its own DOM storage.
        assertEquals(hostA1, hostA1Again)
        // Distinct artifacts and distinct hosts always receive separate origins.
        assertFalse(hostA1 == hostA2)
        assertFalse(hostA1 == hostB1)
        assertFalse(hostA2 == hostB1)

        // Single-label `.local` TLD ensures artifacts do not share a registrable parent domain.
        assertTrue(hostA1.matches(Regex("^kettu-art-[0-9a-f]{26}\\.local$")))
        assertEquals(1, hostA1.count { it == '.' })
        assertEquals(
            "https://$hostA1/_kettu/v/2/index.html",
            buildArtifactSandboxUrl("host-1", "art_01AAA", 2, "index.html"),
        )
    }

    @Test
    fun interceptPlanHandlesMainDocumentAssetsFaviconCdnAllowlistAndOriginIsolation() {
        val ownHost = artifactSandboxHost("host-1", "art_01AAA")
        val otherArtifactHost = artifactSandboxHost("host-1", "art_01BBB")

        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("file", "", "/etc/passwd", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("content", "media", "/1", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.MainDocument,
            planArtifactIntercept("https", ownHost, "/_kettu/v/1/notes.html", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(1, "kit.css"),
            planArtifactIntercept("https", ownHost, "/_kettu/v/1/kit.css", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.StaticFile(1, "assets/icon name.svg"),
            planArtifactIntercept("https", ownHost, "/_kettu/v/1/assets/icon%20name.svg", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(204, "No Content"),
            planArtifactIntercept("https", ownHost, "/favicon.ico", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.LocalEmpty(404, "Not Found"),
            planArtifactIntercept("https", ownHost, "/robots.txt", ownHost, 1, "notes.html"),
        )
        // Official allowlisted HTTPS CDNs and inline schemes pass through.
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactIntercept("https", "fonts.googleapis.com", "/css2", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactIntercept("https", "cdn.jsdelivr.net", "/npm/chart.js", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactIntercept("data", null, null, ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.PassThrough,
            planArtifactIntercept("blob", null, null, ownHost, 1, "notes.html"),
        )
        // Another artifact's origin, non-CDN hosts, cleartext HTTP, non-443 ports, and userinfo are blocked.
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("https", otherArtifactHost, "/_kettu/v/1/index.html", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("https", "example.com", "/pixel.png", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("http", "fonts.googleapis.com", "/css2", ownHost, 1, "notes.html"),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("https", "fonts.googleapis.com", "/css2", ownHost, 1, "notes.html", port = 8443),
        )
        assertEquals(
            ArtifactInterceptPlan.Forbidden,
            planArtifactIntercept("https", "fonts.googleapis.com", "/css2", ownHost, 1, "notes.html", userInfo = "user:pass"),
        )

        assertTrue(isSameArtifactOriginUri("https", ownHost, -1, null, ownHost))
        assertTrue(isSameArtifactOriginUri("https", ownHost, 443, "", ownHost))
        assertFalse(isSameArtifactOriginUri("https", otherArtifactHost, -1, null, ownHost))
        assertFalse(isSameArtifactOriginUri("https", ownHost, 8443, null, ownHost))
        assertFalse(isSameArtifactOriginUri("http", ownHost, -1, null, ownHost))
    }

    @Test
    fun sandboxedLoadKeyExcludesContainerWidthAndUpdatesScaleWithoutReload() {
        val sandboxHost = artifactSandboxHost("host-1", "art_01AAA")
        val initialKey = buildSandboxedArtifactLoadKey(
            renderRecoveryNonce = 0,
            sandboxHost = sandboxHost,
            version = 1,
            entryPath = "index.html",
            targetViewportWidth = 1024,
            preparedHtml = "<html><body>hello</body></html>",
        )
        val portraitScale = computeSandboxedArtifactInitialScale(containerWidthPx = 1080, targetViewportWidth = 1024)
        assertEquals(105, portraitScale)

        val firstPlan = planSandboxedArtifactWebUpdate(
            lastLoadedKey = null,
            lastAppliedScale = null,
            nextLoadKey = initialKey,
            nextScalePct = portraitScale,
        )
        assertTrue(firstPlan.shouldReload)
        assertTrue(firstPlan.shouldUpdateScale)

        // Rotation or split-screen resize changes width only: keep document loaded, update scale only.
        val landscapeScale = computeSandboxedArtifactInitialScale(containerWidthPx = 2400, targetViewportWidth = 1024)
        assertEquals(234, landscapeScale)
        val resizePlan = planSandboxedArtifactWebUpdate(
            lastLoadedKey = initialKey,
            lastAppliedScale = portraitScale,
            nextLoadKey = buildSandboxedArtifactLoadKey(
                renderRecoveryNonce = 0,
                sandboxHost = sandboxHost,
                version = 1,
                entryPath = "/index.html",
                targetViewportWidth = 1024,
                preparedHtml = "<html><body>hello</body></html>",
            ),
            nextScalePct = landscapeScale,
        )
        assertFalse(resizePlan.shouldReload)
        assertTrue(resizePlan.shouldUpdateScale)

        // Unrelated recomposition with identical width neither reloads nor resets scale.
        val noopPlan = planSandboxedArtifactWebUpdate(
            lastLoadedKey = initialKey,
            lastAppliedScale = landscapeScale,
            nextLoadKey = initialKey,
            nextScalePct = landscapeScale,
        )
        assertFalse(noopPlan.shouldReload)
        assertFalse(noopPlan.shouldUpdateScale)

        // Responsive mobile mode keeps scale at 0 across width changes without reloading.
        val mobileKey = buildSandboxedArtifactLoadKey(
            renderRecoveryNonce = 0,
            sandboxHost = sandboxHost,
            version = 1,
            entryPath = "index.html",
            targetViewportWidth = null,
            preparedHtml = "<html><body>mobile</body></html>",
        )
        assertEquals(0, computeSandboxedArtifactInitialScale(containerWidthPx = 1080, targetViewportWidth = null))
        assertEquals(0, computeSandboxedArtifactInitialScale(containerWidthPx = 1920, targetViewportWidth = null))
        val mobileResize = planSandboxedArtifactWebUpdate(
            lastLoadedKey = mobileKey,
            lastAppliedScale = 0,
            nextLoadKey = mobileKey,
            nextScalePct = 0,
        )
        assertFalse(mobileResize.shouldReload)
        assertFalse(mobileResize.shouldUpdateScale)
    }

    @Test
    fun sandboxedLoadKeyReloadsOnContentVersionEntryPathViewportOrRecoveryChange() {
        val sandboxHost = artifactSandboxHost("host-1", "art_01AAA")
        val base = buildSandboxedArtifactLoadKey(
            renderRecoveryNonce = 0,
            sandboxHost = sandboxHost,
            version = 1,
            entryPath = "index.html",
            targetViewportWidth = null,
            preparedHtml = "<html><body>v1</body></html>",
        )

        val desktopToggle = base.copy(targetViewportWidth = 1024)
        val nextVersion = base.copy(version = 2)
        val nextPage = base.copy(entryPath = "page2.html")
        val updatedContent = base.copy(preparedHtml = "<html><body>v1-updated</body></html>")
        val recoveredRenderer = base.copy(renderRecoveryNonce = 1)

        listOf(desktopToggle, nextVersion, nextPage, updatedContent, recoveredRenderer).forEach { next ->
            val plan = planSandboxedArtifactWebUpdate(
                lastLoadedKey = base,
                lastAppliedScale = 0,
                nextLoadKey = next,
                nextScalePct = computeSandboxedArtifactInitialScale(1080, next.targetViewportWidth),
            )
            assertTrue(plan.shouldReload, "Expected reload when load key changed to $next")
            assertTrue(plan.shouldUpdateScale)
        }
    }
}
