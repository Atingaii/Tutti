package cn.sparkon.tutti.ui.common

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageBitmapConfig
import androidx.compose.ui.graphics.colorspace.ColorSpace
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.PROJECT_ICON_IMAGE_MAX_BYTES
import sh.kettu.kit.model.PROJECT_ICON_SVG_MAX_BYTES
import java.util.Base64
import java.util.concurrent.atomic.AtomicInteger

class ProjectIconImageLoaderTest {

    private class FakeImageBitmap(
        val tag: String,
        override val width: Int = 64,
        override val height: Int = 64,
    ) : ImageBitmap {
        override val config: ImageBitmapConfig = ImageBitmapConfig.Argb8888
        override val colorSpace: ColorSpace = ColorSpaces.Srgb
        override val hasAlpha: Boolean = true
        override fun readPixels(
            buffer: IntArray,
            startX: Int,
            startY: Int,
            width: Int,
            height: Int,
            bufferOffset: Int,
            stride: Int,
        ) = Unit

        override fun prepareToDraw() = Unit
    }

    private fun pngDataUrl(width: Int, height: Int, seed: Byte = 0): String {
        val bytes = ByteArray(28)
        byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A).copyInto(bytes, 0)
        bytes[11] = 13
        "IHDR".toByteArray(Charsets.US_ASCII).copyInto(bytes, 12)
        bytes[16] = ((width ushr 24) and 0xFF).toByte()
        bytes[17] = ((width ushr 16) and 0xFF).toByte()
        bytes[18] = ((width ushr 8) and 0xFF).toByte()
        bytes[19] = (width and 0xFF).toByte()
        bytes[20] = ((height ushr 24) and 0xFF).toByte()
        bytes[21] = ((height ushr 16) and 0xFF).toByte()
        bytes[22] = ((height ushr 8) and 0xFF).toByte()
        bytes[23] = (height and 0xFF).toByte()
        bytes[24] = seed
        return "data:image/png;base64," + Base64.getEncoder().encodeToString(bytes)
    }

    private fun webpVp8lDataUrl(width: Int, height: Int, seed: Byte = 0): String {
        val bytes = ByteArray(32)
        "RIFF".toByteArray(Charsets.US_ASCII).copyInto(bytes, 0)
        "WEBP".toByteArray(Charsets.US_ASCII).copyInto(bytes, 8)
        "VP8L".toByteArray(Charsets.US_ASCII).copyInto(bytes, 12)
        bytes[20] = 0x2F
        val w = width - 1
        val h = height - 1
        val bits = (w and 0x3FFF) or ((h and 0x3FFF) shl 14)
        bytes[21] = (bits and 0xFF).toByte()
        bytes[22] = ((bits ushr 8) and 0xFF).toByte()
        bytes[23] = ((bits ushr 16) and 0xFF).toByte()
        bytes[24] = ((bits ushr 24) and 0xFF).toByte()
        bytes[25] = seed
        return "data:image/webp;base64," + Base64.getEncoder().encodeToString(bytes)
    }

    private fun svgDataUrl(svg: String): String =
        "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(svg.toByteArray(Charsets.UTF_8))

    @Test
    fun `cache decodes valid PNG, WebP, and SVG icons once and serves subsequent hits from memory`() = runBlocking {
        val rasterCalls = AtomicInteger(0)
        val svgCalls = AtomicInteger(0)
        val pngBitmap = FakeImageBitmap("png", width = 64, height = 64)
        val webpBitmap = FakeImageBitmap("webp", width = 48, height = 48)
        val svgBitmap = FakeImageBitmap("svg", width = 128, height = 128)

        val cache = ProjectIconImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { bytes ->
                rasterCalls.incrementAndGet()
                if (bytes[0] == 0x89.toByte()) pngBitmap else webpBitmap
            },
            svgDecoder = {
                svgCalls.incrementAndGet()
                svgBitmap
            },
        )

        val pngUrl = pngDataUrl(64, 64)
        val webpUrl = webpVp8lDataUrl(48, 48)
        val svgUrl = svgDataUrl(
            """<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24" width="64" height="64"><circle cx="12" cy="12" r="10" fill="#2563eb"/></svg>""",
        )

        assertNull(cache.peek(pngUrl))
        assertSame(pngBitmap, cache.load(pngUrl))
        assertSame(pngBitmap, cache.load(pngUrl))
        assertTrue(cache.peek(pngUrl) is ProjectIconDecodeEntry.Ready)

        assertSame(webpBitmap, cache.load(webpUrl))
        assertSame(webpBitmap, cache.load(webpUrl))
        assertEquals(2, rasterCalls.get())

        assertSame(svgBitmap, cache.load(svgUrl))
        assertSame(svgBitmap, cache.load(svgUrl))
        assertEquals(1, svgCalls.get())
    }

    @Test
    fun `cache rejects MIME mismatches, oversized dimensions, oversize payloads, and caches failures`() = runBlocking {
        val rasterCalls = AtomicInteger(0)
        val svgCalls = AtomicInteger(0)
        val cache = ProjectIconImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = {
                rasterCalls.incrementAndGet()
                FakeImageBitmap("bad", width = 64, height = 64)
            },
            svgDecoder = {
                svgCalls.incrementAndGet()
                FakeImageBitmap("bad-svg", width = 64, height = 64)
            },
        )

        // PNG bytes masquerading as WebP must be rejected before decoder runs.
        val pngBytesAsWebp = "data:image/webp;base64," + pngDataUrl(32, 32).substringAfter("base64,")
        assertNull(cache.load(pngBytesAsWebp))
        assertEquals(ProjectIconDecodeEntry.Failed, cache.peek(pngBytesAsWebp))
        assertNull(cache.load(pngBytesAsWebp))

        // Oversized 65x64 header must be rejected before decoder runs.
        val oversizedPng = pngDataUrl(65, 64)
        assertNull(cache.load(oversizedPng))
        assertEquals(ProjectIconDecodeEntry.Failed, cache.peek(oversizedPng))

        // Raw byte limit exceeded must be rejected before decoder runs.
        val tooLargeRaster = "data:image/png;base64," + Base64.getEncoder().encodeToString(
            ByteArray(PROJECT_ICON_IMAGE_MAX_BYTES + 1),
        )
        assertNull(cache.load(tooLargeRaster))

        val tooLargeSvg = "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString(
            ByteArray(PROJECT_ICON_SVG_MAX_BYTES + 1),
        )
        assertNull(cache.load(tooLargeSvg))

        // Unsupported MIME must fail cleanly.
        assertNull(cache.load("data:image/jpeg;base64,/9j/4AAQ"))

        assertEquals(0, rasterCalls.get())
        assertEquals(0, svgCalls.get())

        // Misbehaving decoder returning an oversized raster bitmap (>64px) is also rejected.
        val oversizedDecoderCache = ProjectIconImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { FakeImageBitmap("too-big", width = 128, height = 128) },
        )
        val validPngUrl = pngDataUrl(32, 32, seed = 9)
        assertNull(oversizedDecoderCache.load(validPngUrl))
        assertEquals(ProjectIconDecodeEntry.Failed, oversizedDecoderCache.peek(validPngUrl))
    }

    @Test
    fun `cache enforces LRU maxEntries and maxBytes budgets with access-order promotion`() = runBlocking {
        val decodedCount = AtomicInteger(0)
        // Each 16x16 ARGB_8888 bitmap weighs 1024 bytes; budget of 2048 bytes holds at most 2 bitmaps.
        val cache = ProjectIconImageCache(
            maxEntries = 10,
            maxBytes = 2048,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { bytes ->
                decodedCount.incrementAndGet()
                FakeImageBitmap("b-${bytes[24]}", width = 16, height = 16)
            },
        )

        val u1 = pngDataUrl(16, 16, seed = 1)
        val u2 = pngDataUrl(16, 16, seed = 2)
        val u3 = pngDataUrl(16, 16, seed = 3)

        assertNotNull(cache.load(u1))
        assertNotNull(cache.load(u2))
        assertEquals(2, cache.size())
        assertEquals(2048, cache.currentBytes())

        // Promote u1 to most-recently-used before inserting u3.
        assertNotNull(cache.peek(u1))
        assertNotNull(cache.load(u3))

        assertEquals(2, cache.size())
        assertEquals(2048, cache.currentBytes())
        assertNotNull(cache.peek(u1), "Recently accessed entry must remain cached")
        assertNull(cache.peek(u2), "Least recently used entry must be evicted")
        assertNotNull(cache.peek(u3))
        assertEquals(3, decodedCount.get())

        // Also verify maxEntries cap even when byte budget is generous.
        val entryCapped = ProjectIconImageCache(
            maxEntries = 2,
            maxBytes = 1024 * 1024,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { FakeImageBitmap("small", width = 8, height = 8) },
        )
        assertNotNull(entryCapped.load(u1))
        assertNotNull(entryCapped.load(u2))
        assertNotNull(entryCapped.load(u3))
        assertEquals(2, entryCapped.size())
        assertNull(entryCapped.peek(u1))
    }

    @Test
    fun `cache propagates CancellationException without poisoning negative cache`() {
        var shouldCancel = true
        val bitmap = FakeImageBitmap("ok", width = 32, height = 32)
        val cache = ProjectIconImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = {
                if (shouldCancel) throw CancellationException("cancelled mid-decode")
                bitmap
            },
        )
        val url = pngDataUrl(32, 32, seed = 7)

        assertThrows(CancellationException::class.java) {
            runBlocking { cache.load(url) }
        }
        assertNull(cache.peek(url), "Cancelled decode must not poison negative cache")

        shouldCancel = false
        val recovered = runBlocking { cache.load(url) }
        assertSame(bitmap, recovered)
    }

    @Test
    fun `SVG parser handles valid vector icons, gradients, styles, transforms, and rejects hostile SVGs`() {
        val validSvg = """
            <svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 64 32" width="64" height="32">
              <defs>
                <linearGradient id="g1" x1="0%" y1="0%" x2="100%" y2="100%">
                  <stop offset="0%" stop-color="#ff6600"/>
                  <stop offset="100%" stop-color="rgb(204, 51, 0)"/>
                </linearGradient>
                <style>.brand { fill: url(#g1); }</style>
              </defs>
              <g transform="translate(4, 2) scale(0.9) rotate(15 16 16)">
                <rect class="brand" width="64" height="32" rx="8"/>
              </g>
            </svg>
        """.trimIndent()

        val parsed = ProjectIconSvgParser.parse(validSvg.toByteArray(Charsets.UTF_8))
        assertNotNull(parsed)
        assertEquals(SvgViewBox(0f, 0f, 64f, 32f), parsed!!.viewBox)
        assertEquals(64f, parsed.aspectWidth)
        assertEquals(32f, parsed.aspectHeight)
        assertTrue(parsed.gradients["g1"] is SvgGradientDef.Linear)
        assertEquals("url(#g1)", parsed.cssRules[".brand"]?.get("fill"))

        val transforms = ProjectIconSvgParser.parseTransforms("translate(4, 2) scale(0.9) rotate(15 16 16)")
        assertEquals(
            listOf(
                SvgTransform.Translate(4f, 2f),
                SvgTransform.Scale(0.9f, 0.9f),
                SvgTransform.Rotate(15f, 16f, 16f),
            ),
            transforms,
        )

        assertEquals(SvgPaint.Solid(0xFFFF6600.toInt()), ProjectIconSvgParser.parsePaint("#f60"))
        assertEquals(SvgPaint.Solid(0x80FF0000.toInt()), ProjectIconSvgParser.parsePaint("#ff000080"))
        assertEquals(SvgPaint.Solid(0x8000FF00.toInt()), ProjectIconSvgParser.parsePaint("rgba(0, 255, 0, 0.5)"))
        assertEquals(SvgPaint.UrlRef("g1"), ProjectIconSvgParser.parsePaint("url('#g1')"))
        assertNull(ProjectIconSvgParser.parsePaint("url(https://evil.example/a.svg#g1)"))

        // Hostile / invalid SVGs must fail closed.
        val rejected = listOf(
            """<!DOCTYPE svg [ <!ENTITY lol "lol"> ]><svg><path d="M0 0L1 1"/></svg>""",
            """<?xml-stylesheet type="text/xsl" href="https://evil.example/x.xsl"?><svg><circle cx="5" cy="5" r="4"/></svg>""",
            """<svg xmlns="http://www.w3.org/2000/svg"><script>alert(1)</script><circle cx="5" cy="5" r="4"/></svg>""",
            """<svg xmlns="http://www.w3.org/2000/svg"><foreignObject width="10" height="10"><div/></foreignObject></svg>""",
            """<svg xmlns="http://www.w3.org/2000/svg"><title>No drawable primitives</title></svg>""",
            """<svg xmlns="http://www.w3.org/2000/svg"><use id="a" href="#a"/></svg>""",
            """<html><body><svg><rect width="10" height="10"/></svg></body></html>""",
        )
        for (bad in rejected) {
            assertNull(
                ProjectIconSvgParser.parse(bad.toByteArray(Charsets.UTF_8)),
                "Expected SVG rejection for: $bad",
            )
        }

        // NUL byte and invalid UTF-8 rejected.
        assertNull(ProjectIconSvgParser.parse(byteArrayOf('<'.code.toByte(), 's'.code.toByte(), 0)))
        assertNull(ProjectIconSvgParser.parse(byteArrayOf(0xFF.toByte(), 0xFE.toByte(), 0xFD.toByte())))
    }
}
