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
import java.util.Base64
import java.util.concurrent.atomic.AtomicInteger

class BoundedDataUrlImageCacheTest {

    private class FakeImageBitmap(
        val tag: String,
        override val width: Int,
        override val height: Int,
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

    private fun pngDataUrl(sizeBytes: Int = 32, seed: Byte = 1): String {
        val raw = ByteArray(sizeBytes) { seed }
        return "data:image/png;base64," + Base64.getEncoder().encodeToString(raw)
    }

    @Test
    fun `decodeBase64ImageDataUrl enforces byte cap and rejects svg or malformed urls`() {
        val withinIcon = pngDataUrl(DataUrlImageProfile.ICON.maxRawBytes)
        assertNotNull(decodeBase64ImageDataUrl(withinIcon, DataUrlImageProfile.ICON.maxRawBytes))

        val overIcon = pngDataUrl(DataUrlImageProfile.ICON.maxRawBytes + 1)
        assertNull(decodeBase64ImageDataUrl(overIcon, DataUrlImageProfile.ICON.maxRawBytes))

        val svgUrl = "data:image/svg+xml;base64," + Base64.getEncoder().encodeToString("<svg/>".toByteArray())
        assertNull(decodeBase64ImageDataUrl(svgUrl, DataUrlImageProfile.ICON.maxRawBytes))
        assertNull(decodeBase64ImageDataUrl("data:image/png,not-base64", DataUrlImageProfile.ICON.maxRawBytes))
    }

    @Test
    fun `computeDownsampleFactor picks power-of-two sample sizes for target display size`() {
        assertEquals(1, computeDownsampleFactor(128, 128, targetMaxSidePx = 256))
        assertEquals(1, computeDownsampleFactor(256, 256, targetMaxSidePx = 256))
        assertEquals(2, computeDownsampleFactor(512, 512, targetMaxSidePx = 256))
        assertEquals(4, computeDownsampleFactor(1024, 1024, targetMaxSidePx = 256))
        assertEquals(16, computeDownsampleFactor(4096, 4096, targetMaxSidePx = 256))
        assertEquals(4, computeDownsampleFactor(4096, 2048, targetMaxSidePx = 1024))
    }

    @Test
    fun `decodeBoundedRasterBitmap rejects oversized dimensions on bounds pass without pixel decode`() {
        val pixelDecodeCalls = AtomicInteger(0)
        val rejected = decodeBoundedRasterBitmap(
            bytes = ByteArray(16),
            profile = DataUrlImageProfile.ICON,
            decodeBounds = { 20_000 to 20_000 },
            decodePixels = { _, _ ->
                pixelDecodeCalls.incrementAndGet()
                FakeImageBitmap("bad", 20_000, 20_000)
            },
        )
        assertNull(rejected)
        assertEquals(0, pixelDecodeCalls.get())

        val rejectedOverIcon = decodeBoundedRasterBitmap(
            bytes = ByteArray(16),
            profile = DataUrlImageProfile.ICON,
            decodeBounds = { 1025 to 512 },
            decodePixels = { _, _ ->
                pixelDecodeCalls.incrementAndGet()
                FakeImageBitmap("over", 512, 256)
            },
        )
        assertNull(rejectedOverIcon)
        assertEquals(0, pixelDecodeCalls.get())

        var observedSample = 0
        val accepted = decodeBoundedRasterBitmap(
            bytes = ByteArray(16),
            profile = DataUrlImageProfile.ICON,
            decodeBounds = { 1024 to 1024 },
            decodePixels = { _, sample ->
                observedSample = sample
                FakeImageBitmap("ok", 256, 256)
            },
        )
        assertNotNull(accepted)
        assertEquals(4, observedSample)
    }

    @Test
    fun `cache evicts oldest entries to stay under byte budget and caches failures negatively`() = runBlocking {
        val decodeCalls = AtomicInteger(0)
        // Each 64x64 bitmap costs 16,384 bytes; budget of 36,000 bytes holds at most 2 bitmaps.
        val cache = BoundedDataUrlImageCache(
            maxEntries = 10,
            maxBytes = 36_000L,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { bytes, _ ->
                decodeCalls.incrementAndGet()
                if (bytes[0] == 99.toByte()) null else FakeImageBitmap("b${bytes[0]}", 64, 64)
            },
        )

        val u1 = pngDataUrl(16, seed = 1)
        val u2 = pngDataUrl(16, seed = 2)
        val u3 = pngDataUrl(16, seed = 3)
        val bad = pngDataUrl(16, seed = 99)

        val b1 = cache.decode(u1, DataUrlImageProfile.ICON)
        assertSame(b1, cache.decode(u1, DataUrlImageProfile.ICON))
        assertEquals(1, decodeCalls.get())

        val b2 = cache.decode(u2, DataUrlImageProfile.ICON)
        assertNotNull(b2)
        assertEquals(2 * 16_384L + u1.length + u2.length, cache.currentBytes())

        // Adding a third bitmap exceeds 36,000 bytes and evicts the eldest (u1).
        val b3 = cache.decode(u3, DataUrlImageProfile.ICON)
        assertNotNull(b3)
        assertNull(cache.peek(u1, DataUrlImageProfile.ICON))
        assertSame(b2, cache.peek(u2, DataUrlImageProfile.ICON))
        assertSame(b3, cache.peek(u3, DataUrlImageProfile.ICON))
        assertTrue(cache.currentBytes() <= 36_000L)

        // Failed decodes are cached negatively so repeat calls do not decode again.
        assertNull(cache.decode(bad, DataUrlImageProfile.ICON))
        assertNull(cache.decode(bad, DataUrlImageProfile.ICON))
        assertEquals(4, decodeCalls.get())
    }

    @Test
    fun `oversized rejected URLs are not cached and never grow cache usage`() = runBlocking {
        val decodeCalls = AtomicInteger(0)
        val cache = BoundedDataUrlImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { _, _ ->
                decodeCalls.incrementAndGet()
                FakeImageBitmap("never", 16, 16)
            },
        )

        // Both strings past the encoded pre-check and strings just past maxRawBytes are rejected without caching.
        for (i in 0 until 20) {
            val hugeEncoded = "data:image/png;base64," + "A".repeat(DataUrlImageProfile.ICON.maxRawBytes * 2) + i
            assertNull(cache.decode(hugeEncoded, DataUrlImageProfile.ICON))

            val justOverRaw = pngDataUrl(DataUrlImageProfile.ICON.maxRawBytes + 1, seed = i.toByte())
            assertNull(cache.decode(justOverRaw, DataUrlImageProfile.ICON))
        }

        assertEquals(0, decodeCalls.get())
        assertEquals(0, cache.size())
        assertEquals(0L, cache.currentBytes())
    }

    @Test
    fun `many icons with long data URL keys stay within maxBytes for both ready and failed entries`() = runBlocking {
        val maxBytes = 2L * 1024L * 1024L
        val readyCache = BoundedDataUrlImageCache(
            maxEntries = 96,
            maxBytes = maxBytes,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { _, _ -> FakeImageBitmap("small-pixels", 16, 16) },
        )

        // Each 400 KiB raw icon has a ~546 KB key, so 16 entries (~8.7 MB of keys) must evict to stay <= 2 MiB.
        for (i in 0 until 16) {
            val url = pngDataUrl(400 * 1024, seed = i.toByte())
            assertNotNull(readyCache.decode(url, DataUrlImageProfile.ICON))
            assertTrue(readyCache.currentBytes() <= maxBytes, "ready bytes=${readyCache.currentBytes()}")
        }
        assertTrue(readyCache.size() in 1..4, "expected eviction by key weight, size=${readyCache.size()}")

        val failedCache = BoundedDataUrlImageCache(
            maxEntries = 96,
            maxBytes = maxBytes,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { _, _ -> null },
        )
        for (i in 0 until 16) {
            val url = pngDataUrl(400 * 1024, seed = (i + 32).toByte())
            assertNull(failedCache.decode(url, DataUrlImageProfile.ICON))
            assertTrue(failedCache.currentBytes() <= maxBytes, "failed bytes=${failedCache.currentBytes()}")
        }
        assertTrue(failedCache.size() in 1..4, "expected failed eviction by key weight, size=${failedCache.size()}")
    }

    @Test
    fun `single entry over maxBytes is not stored for ready or failed outcomes while small failures stay remembered`() = runBlocking {
        val decodeCalls = AtomicInteger(0)
        val tinyBudget = 512L
        val cache = BoundedDataUrlImageCache(
            maxEntries = 10,
            maxBytes = tinyBudget,
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { bytes, _ ->
                decodeCalls.incrementAndGet()
                if (bytes[0] == 99.toByte()) null else FakeImageBitmap("ok", 4, 4)
            },
        )

        // Small undecodable icon fits in budget and is remembered on repeat calls.
        val smallBad = pngDataUrl(16, seed = 99)
        assertNull(cache.decode(smallBad, DataUrlImageProfile.ICON))
        assertNull(cache.decode(smallBad, DataUrlImageProfile.ICON))
        assertEquals(1, decodeCalls.get())
        assertEquals(1, cache.size())
        assertTrue(cache.currentBytes() <= tinyBudget)

        // A ready entry whose key alone exceeds tinyBudget is returned to caller without storing or evicting smallBad.
        val longGood = pngDataUrl(600, seed = 1)
        assertNotNull(cache.decode(longGood, DataUrlImageProfile.ICON))
        assertNull(cache.peek(longGood, DataUrlImageProfile.ICON))
        assertEquals(1, cache.size())
        assertTrue(cache.currentBytes() <= tinyBudget)

        // A failed entry whose key alone exceeds tinyBudget is also not stored and does not evict smallBad.
        val longBad = pngDataUrl(600, seed = 99)
        assertNull(cache.decode(longBad, DataUrlImageProfile.ICON))
        assertNull(cache.decode(longBad, DataUrlImageProfile.ICON))
        assertEquals(4, decodeCalls.get())
        assertEquals(1, cache.size())
        assertTrue(cache.currentBytes() <= tinyBudget)

        // Confirm smallBad is still negatively cached (no extra decode call).
        assertNull(cache.decode(smallBad, DataUrlImageProfile.ICON))
        assertEquals(4, decodeCalls.get())
    }

    @Test
    fun `cache propagates cancellation without poisoning negative cache`() = runBlocking {
        var cancelNext = true
        val expected = FakeImageBitmap("recovered", 32, 32)
        val cache = BoundedDataUrlImageCache(
            decodeDispatcher = Dispatchers.Unconfined,
            rasterDecoder = { _, _ ->
                if (cancelNext) {
                    cancelNext = false
                    throw CancellationException("cancelled")
                }
                expected
            },
        )
        val url = pngDataUrl(16, seed = 7)

        assertThrows(CancellationException::class.java) {
            runBlocking { cache.decode(url, DataUrlImageProfile.ICON) }
        }
        assertSame(expected, cache.decode(url, DataUrlImageProfile.ICON))
    }
}
