package cn.sparkon.tutti.ui.common

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.ui.composer.readBoundedBytes
import cn.sparkon.tutti.ui.marketplace.themeImportMaxBytes
import sh.kettu.kit.model.KettuThemeConstants
import java.io.ByteArrayInputStream
import java.io.InputStream
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicLong

class BoundedFileReaderTest {

    /** Stream that counts how many bytes callers actually pull from it. */
    private class CountingStream(
        private val totalBytes: Long,
        private val chunkSize: Int = 8192,
    ) : InputStream() {
        val bytesRead = AtomicLong(0L)
        private var remaining = totalBytes

        override fun read(): Int {
            if (remaining <= 0L) return -1
            remaining -= 1L
            bytesRead.incrementAndGet()
            return 0x41
        }

        override fun read(b: ByteArray, off: Int, len: Int): Int {
            if (remaining <= 0L) return -1
            val n = minOf(len.toLong(), chunkSize.toLong(), remaining).toInt()
            b.fill(0x41, off, off + n)
            remaining -= n.toLong()
            bytesRead.addAndGet(n.toLong())
            return n
        }
    }

    @Test
    fun `rejects oversized reported size without opening the stream`() {
        val opened = AtomicBoolean(false)
        val result = readPickedFileBounded(
            name = "huge.bin",
            reportedSize = 1025L,
            maxBytes = 1024,
            openStream = {
                opened.set(true)
                ByteArrayInputStream(ByteArray(0))
            },
        )

        assertTrue(result is BoundedFileRead.TooLarge)
        assertEquals("huge.bin", (result as BoundedFileRead.TooLarge).name)
        assertFalse(opened.get())
    }

    @Test
    fun `stops streaming as soon as bytes pass the limit when reported size is missing or understated`() {
        for (reportedSize in listOf<Long?>(null, -1L, 0L, 128L)) {
            val stream = CountingStream(totalBytes = 100L * 1024L * 1024L)
            val result = readPickedFileBounded(
                name = "misreported.zip",
                reportedSize = reportedSize,
                maxBytes = 32 * 1024,
                openStream = { stream },
            )

            assertTrue(result is BoundedFileRead.TooLarge, "reportedSize=$reportedSize")
            // Stops within one buffer chunk past the limit instead of reading the 100 MiB stream.
            assertTrue(stream.bytesRead.get() <= 48L * 1024L, "read=${stream.bytesRead.get()}")
        }
    }

    @Test
    fun `accepts streams up to the exact limit and rejects one byte over`() {
        val exact = ByteArray(1024) { (it % 251).toByte() }
        val ok = readPickedFileBounded(
            name = "exact.bin",
            reportedSize = 1024L,
            maxBytes = 1024,
            openStream = { ByteArrayInputStream(exact) },
        )
        assertTrue(ok is BoundedFileRead.Ok)
        assertArrayEquals(exact, (ok as BoundedFileRead.Ok).bytes)

        assertNull(readStreamAtMost(ByteArrayInputStream(ByteArray(1025)), maxBytes = 1024))
        assertThrows(IllegalStateException::class.java) {
            readBoundedBytes(ByteArrayInputStream(ByteArray(1025)), maxBytes = 1024)
        }
    }

    @Test
    fun `themeImportMaxBytes uses json cap for json manifests and package cap for zips`() {
        assertEquals(KettuThemeConstants.MAX_BYTES, themeImportMaxBytes("custom.json"))
        assertEquals(KettuThemeConstants.MAX_BYTES, themeImportMaxBytes("CUSTOM.JSON"))
        assertEquals(KettuThemeConstants.MAX_PACKAGE_BYTES, themeImportMaxBytes("pack.zip"))
        assertEquals(KettuThemeConstants.MAX_PACKAGE_BYTES, themeImportMaxBytes("document"))
    }
}
