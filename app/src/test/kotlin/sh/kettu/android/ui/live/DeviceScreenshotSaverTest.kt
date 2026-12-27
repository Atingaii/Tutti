package cn.sparkon.tutti.ui.live

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.io.TempDir
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.IOException
import java.io.OutputStream

class DeviceScreenshotSaverTest {

    private class FakeScreenshotPlatform(
        override val sdkInt: Int,
        override val cacheDir: File,
        override val publicPicturesDir: File? = null,
        private val legacyGranted: Boolean = false,
        private val insertReturnsUri: String? = "content://media/external/images/42",
        private val streamFactory: (String) -> OutputStream? = { ByteArrayOutputStream() },
        private val markReadyResult: Boolean = true,
    ) : ScreenshotPlatform {
        val inserted = mutableListOf<ScreenshotMediaStoreEntry>()
        val markedReady = mutableListOf<String>()
        val deleted = mutableListOf<String>()
        val scanned = mutableListOf<Pair<File, String>>()
        val writtenStreams = mutableMapOf<String, ByteArrayOutputStream>()

        override fun hasLegacyWritePermission(): Boolean = legacyGranted

        override fun insertMediaStoreImage(entry: ScreenshotMediaStoreEntry): String? {
            inserted.add(entry)
            return insertReturnsUri
        }

        override fun openMediaStoreOutputStream(uri: String): OutputStream? {
            val s = streamFactory(uri)
            if (s is ByteArrayOutputStream) writtenStreams[uri] = s
            return s
        }

        override fun markMediaStoreReady(uri: String): Boolean {
            markedReady.add(uri)
            return markReadyResult
        }

        override fun deleteMediaStoreImage(uri: String) {
            deleted.add(uri)
        }

        override fun scanPublicImageFile(file: File, mimeType: String) {
            scanned.add(file to mimeType)
        }
    }

    @Test
    fun `Android 10+ inserts with IS_PENDING, writes bytes, and clears IS_PENDING on success`(@TempDir tempDir: File) {
        val cache = File(tempDir, "cache").apply { mkdirs() }
        val platform = FakeScreenshotPlatform(sdkInt = 29, cacheDir = cache)
        val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 1, 2, 3)

        val result = saveDeviceScreenshotWithPlatform(platform, "Pixel 9", png, "20261225-120000")

        assertEquals(ScreenshotSaveResult.Saved, result)
        assertEquals(1, platform.inserted.size)
        assertTrue(platform.inserted[0].isPending, "IS_PENDING must be set during write on API 29+")
        assertEquals(listOf("content://media/external/images/42"), platform.markedReady)
        assertTrue(platform.deleted.isEmpty())
        assertEquals(png.toList(), platform.writtenStreams["content://media/external/images/42"]!!.toByteArray().toList())
        assertEquals(0, cache.listFiles().orEmpty().size, "Must not dump screenshot into app cache")
    }

    @Test
    fun `Android 10+ deletes pending MediaStore row and reports failure when stream is null or write throws`(@TempDir tempDir: File) {
        val cache = File(tempDir, "cache").apply { mkdirs() }
        val nullStreamPlatform = FakeScreenshotPlatform(
            sdkInt = 34,
            cacheDir = cache,
            streamFactory = { null },
        )
        val res1 = saveDeviceScreenshotWithPlatform(nullStreamPlatform, "iPhone", byteArrayOf(1, 2, 3), "20261225-120001")
        assertTrue(res1 is ScreenshotSaveResult.Failed)
        assertEquals(listOf("content://media/external/images/42"), nullStreamPlatform.deleted)
        assertTrue(nullStreamPlatform.markedReady.isEmpty())

        val throwingStreamPlatform = FakeScreenshotPlatform(
            sdkInt = 34,
            cacheDir = cache,
            streamFactory = {
                object : OutputStream() {
                    override fun write(b: Int) {
                        throw IOException("Disk full")
                    }
                }
            },
        )
        val res2 = saveDeviceScreenshotWithPlatform(throwingStreamPlatform, "iPhone", byteArrayOf(1, 2, 3), "20261225-120002")
        assertTrue(res2 is ScreenshotSaveResult.Failed)
        assertEquals(listOf("content://media/external/images/42"), throwingStreamPlatform.deleted)
        assertTrue(throwingStreamPlatform.markedReady.isEmpty())

        val nullInsertPlatform = FakeScreenshotPlatform(
            sdkInt = 34,
            cacheDir = cache,
            insertReturnsUri = null,
        )
        val res3 = saveDeviceScreenshotWithPlatform(nullInsertPlatform, "iPhone", byteArrayOf(1, 2, 3), "20261225-120003")
        assertTrue(res3 is ScreenshotSaveResult.Failed, "Insert failure must report error instead of silently writing to cache")
        assertEquals(0, cache.listFiles().orEmpty().size)
    }

    @Test
    fun `Android 8-9 requests WRITE_EXTERNAL_STORAGE when missing, and writes to public Pictures with MediaScanner when granted`(@TempDir tempDir: File) {
        val cache = File(tempDir, "cache").apply { mkdirs() }
        val pictures = File(tempDir, "Pictures").apply { mkdirs() }
        val png = byteArrayOf(0x89.toByte(), 0x50, 0x4E, 0x47, 9, 8, 7)

        val deniedPlatform = FakeScreenshotPlatform(
            sdkInt = 28,
            cacheDir = cache,
            publicPicturesDir = pictures,
            legacyGranted = false,
        )
        val deniedResult = saveDeviceScreenshotWithPlatform(deniedPlatform, "Simulator", png, "20261225-120004")
        assertEquals(ScreenshotSaveResult.NeedsLegacyStoragePermission, deniedResult)
        assertEquals(0, cache.listFiles().orEmpty().size)
        assertFalse(File(pictures, "Kettu").exists())

        val grantedPlatform = FakeScreenshotPlatform(
            sdkInt = 26,
            cacheDir = cache,
            publicPicturesDir = pictures,
            legacyGranted = true,
        )
        val grantedResult = saveDeviceScreenshotWithPlatform(grantedPlatform, "Simulator", png, "20261225-120005")
        assertEquals(ScreenshotSaveResult.Saved, grantedResult)
        assertEquals(0, cache.listFiles().orEmpty().size)
        val kettuDir = File(pictures, "Kettu")
        val savedFiles = kettuDir.listFiles().orEmpty()
        assertEquals(1, savedFiles.size)
        assertEquals(png.toList(), savedFiles[0].readBytes().toList())
        assertEquals(1, grantedPlatform.scanned.size)
        assertEquals(savedFiles[0].canonicalFile, grantedPlatform.scanned[0].first.canonicalFile)
        assertEquals("image/png", grantedPlatform.scanned[0].second)
    }
}
