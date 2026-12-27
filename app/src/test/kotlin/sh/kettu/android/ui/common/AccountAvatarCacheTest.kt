package cn.sparkon.tutti.ui.common

import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.ImageBitmapConfig
import androidx.compose.ui.graphics.colorspace.ColorSpace
import androidx.compose.ui.graphics.colorspace.ColorSpaces
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertSame
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import sh.kettu.kit.account.AccountAvatarFetchResult
import sh.kettu.kit.account.AccountAvatarStore
import java.io.File

class AccountAvatarCacheTest {

    private class FakeImageBitmap(val tag: String) : ImageBitmap {
        override val width: Int = 96
        override val height: Int = 96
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

    private val pngV1 = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x01, 0x02, 0x03, 0x04,
    )

    private val pngV2 = byteArrayOf(
        0x89.toByte(), 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A,
        0x05, 0x06, 0x07, 0x08,
    )

    @Test
    fun `calculateAvatarSampleSize keeps small avatars at 1x and bounds large images to 512px`() {
        assertEquals(1, calculateAvatarSampleSize(96, 96))
        assertEquals(1, calculateAvatarSampleSize(256, 256))
        assertEquals(1, calculateAvatarSampleSize(512, 512))
        assertEquals(2, calculateAvatarSampleSize(800, 800))
        assertEquals(2, calculateAvatarSampleSize(1024, 1024))
        assertEquals(4, calculateAvatarSampleSize(2048, 1024))
        assertEquals(8, calculateAvatarSampleSize(4096, 4096))
        assertEquals(1, calculateAvatarSampleSize(0, -1))
    }

    @Test
    fun `controller preserves cached bitmap across failed refresh, applies live revalidation, and clears on sign-out`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val url = "https://lh3.googleusercontent.com/a/ACg8ocController=s96-c"
        val bitmapV1 = FakeImageBitmap("v1")
        val bitmapV2 = FakeImageBitmap("v2")
        var now = 1_700_000_000_000L
        var nextFetchResult: AccountAvatarFetchResult = AccountAvatarFetchResult.Updated(bytes = pngV1)
        var revalidationSignal: CompletableDeferred<Unit>? = null

        val storeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val ctrlScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                nowMs = { now },
                scope = storeScope,
                fetch = { _, _, _ ->
                    val res = nextFetchResult
                    revalidationSignal?.complete(Unit)
                    res
                },
            )
            val controller = AccountAvatarController(
                decode = { bytes ->
                    when {
                        bytes.contentEquals(pngV1) -> bitmapV1
                        bytes.contentEquals(pngV2) -> bitmapV2
                        else -> null
                    }
                },
                mainDispatcher = Dispatchers.Unconfined,
                decodeDispatcher = Dispatchers.Unconfined,
                scope = ctrlScope,
            )
            controller.attach(store)
            assertTrue(controller.isAttached())

            // Initial sync loads and publishes bitmapV1.
            controller.syncForUrl(url)
            assertSame(bitmapV1, controller.bitmaps[url])

            // Forced refresh fails (e.g. Google 429 / offline) -> existing bitmapV1 stays displayed.
            nextFetchResult = AccountAvatarFetchResult.Failed(statusCode = 429)
            controller.refresh(url, force = true, resetRetry = true, cancelInFlight = true)
            assertSame(bitmapV1, controller.bitmaps[url])

            // 48 hours later, background stale-while-revalidate gets v2 -> live-updates bitmaps map.
            now += 48L * 60L * 60L * 1000L
            nextFetchResult = AccountAvatarFetchResult.Updated(bytes = pngV2)
            revalidationSignal = CompletableDeferred()
            controller.load(url)
            revalidationSignal!!.await()
            val deadline = System.nanoTime() + 2_000_000_000L
            while (controller.bitmaps[url] !== bitmapV2 && System.nanoTime() < deadline) {
                delay(10L)
            }
            assertSame(bitmapV2, controller.bitmaps[url])

            // Sign-out clears decoded bitmap and disk cache immediately.
            controller.syncForUrl(null)
            assertNull(controller.bitmaps[url])
            assertTrue(controller.bitmaps.isEmpty())
            assertEquals(0, tempDir.listFiles()?.size ?: 0)
        } finally {
            ctrlScope.cancel()
            storeScope.cancel()
        }
    }

    @Test
    fun `controller recovers automatically when initial fetch fails and retry runs after network recovery`(
        @TempDir tempDir: File,
    ) = runBlocking {
        val url = "https://lh3.googleusercontent.com/a/ACg8ocRecover=s96-c"
        val bitmapV1 = FakeImageBitmap("v1")
        var online = false

        val storeScope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
        val ctrlScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val store = AccountAvatarStore(
                folder = tempDir,
                scope = storeScope,
                fetch = { _, _, _ ->
                    if (online) {
                        AccountAvatarFetchResult.Updated(bytes = pngV1)
                    } else {
                        AccountAvatarFetchResult.Failed(statusCode = null)
                    }
                },
            )
            val controller = AccountAvatarController(
                decode = { bytes -> if (bytes.contentEquals(pngV1)) bitmapV1 else null },
                mainDispatcher = Dispatchers.Unconfined,
                decodeDispatcher = Dispatchers.Unconfined,
                scope = ctrlScope,
            )
            controller.attach(store)

            // Cold start offline -> bitmap absent, placeholder shown.
            controller.syncForUrl(url)
            assertNull(controller.bitmaps[url])

            // Network comes back -> resetRetry triggers immediate recovery without restart.
            online = true
            controller.refresh(url, force = false, resetRetry = true, cancelInFlight = true)
            assertSame(bitmapV1, controller.bitmaps[url])
        } finally {
            ctrlScope.cancel()
            storeScope.cancel()
        }
    }
}
