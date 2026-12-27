package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertArrayEquals
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import java.io.ByteArrayOutputStream

class AvccConverterTest {
    private val sampleSps1 = byteArrayOf(0x67, 0x64, 0x00, 0x28, 0xAC.toByte(), 0xD9.toByte())
    private val sampleSps2 = byteArrayOf(0x67, 0x42, 0x00, 0x1E, 0x9A.toByte())
    private val samplePps1 = byteArrayOf(0x68, 0xEE.toByte(), 0x3C, 0x80.toByte())
    private val samplePps2 = byteArrayOf(0x68, 0xCE.toByte(), 0x06, 0xE2.toByte())
    private val startCode = byteArrayOf(0x00, 0x00, 0x00, 0x01)

    private fun buildAvcC(
        nalLengthSize: Int = 4,
        spsList: List<ByteArray> = listOf(sampleSps1),
        ppsList: List<ByteArray> = listOf(samplePps1),
        version: Int = 1,
    ): ByteArray {
        val out = ByteArrayOutputStream()
        out.write(version)
        out.write(0x64) // profile
        out.write(0x00) // compatibility
        out.write(0x28) // level
        out.write(0xFC or ((nalLengthSize - 1) and 0x03))
        out.write(0xE0 or (spsList.size and 0x1F))
        for (sps in spsList) {
            out.write((sps.size ushr 8) and 0xFF)
            out.write(sps.size and 0xFF)
            out.write(sps)
        }
        out.write(ppsList.size and 0xFF)
        for (pps in ppsList) {
            out.write((pps.size ushr 8) and 0xFF)
            out.write(pps.size and 0xFF)
            out.write(pps)
        }
        return out.toByteArray()
    }

    private fun buildAvccAccessUnit(nalLengthSize: Int, vararg nals: ByteArray): ByteArray {
        val out = ByteArrayOutputStream()
        for (nal in nals) {
            for (shift in (nalLengthSize - 1) downTo 0) {
                out.write((nal.size ushr (shift * 8)) and 0xFF)
            }
            out.write(nal)
        }
        return out.toByteArray()
    }

    @Test
    fun `parseAvcC extracts SPS, PPS, nalLengthSize, and Annex-B CSD buffers`() {
        val avcc = buildAvcC(
            nalLengthSize = 4,
            spsList = listOf(sampleSps1, sampleSps2),
            ppsList = listOf(samplePps1, samplePps2),
        )
        val parsed = AvccConverter.parseAvcC(avcc)
        assertNotNull(parsed)
        parsed!!

        assertEquals(4, parsed.nalLengthSize)
        assertEquals(0x64, parsed.profileIndication)
        assertEquals(0x28, parsed.levelIndication)
        assertEquals(2, parsed.spsList.size)
        assertEquals(2, parsed.ppsList.size)
        assertArrayEquals(sampleSps1, parsed.spsList[0])
        assertArrayEquals(sampleSps2, parsed.spsList[1])
        assertArrayEquals(samplePps1, parsed.ppsList[0])
        assertArrayEquals(samplePps2, parsed.ppsList[1])

        assertArrayEquals(startCode + sampleSps1 + startCode + sampleSps2, parsed.csd0)
        assertArrayEquals(startCode + samplePps1 + startCode + samplePps2, parsed.csd1)
    }

    @Test
    fun `parseAvcC supports 1, 2, 3, and 4-byte NAL length sizes`() {
        for (lengthSize in 1..4) {
            val parsed = AvccConverter.parseAvcC(buildAvcC(nalLengthSize = lengthSize))
            assertNotNull(parsed, "Expected nalLengthSize=$lengthSize to parse")
            assertEquals(lengthSize, parsed!!.nalLengthSize)
        }
    }

    @Test
    fun `avccAccessUnitToAnnexB converts multi-NAL access units for 1, 2, and 4-byte length prefixes`() {
        val seiNal = byteArrayOf(0x06, 0x05, 0x02, 0xAA.toByte(), 0xBB.toByte())
        val idrNal = byteArrayOf(0x65, 0x88.toByte(), 0x84.toByte(), 0x21, 0x43, 0x65, 0x87.toByte())
        val expected = startCode + seiNal + startCode + idrNal

        for (lengthSize in listOf(1, 2, 4)) {
            val avccUnit = buildAvccAccessUnit(lengthSize, seiNal, idrNal)
            val annexB = AvccConverter.avccAccessUnitToAnnexB(avccUnit, nalLengthSize = lengthSize)
            assertNotNull(annexB, "Expected conversion to succeed for lengthSize=$lengthSize")
            assertArrayEquals(expected, annexB)
        }
    }

    @Test
    fun `parseAvcC safely rejects malformed, empty, truncated, and invalid-type records`() {
        assertNull(AvccConverter.parseAvcC(ByteArray(0)))
        assertNull(AvccConverter.parseAvcC(byteArrayOf(1, 2, 3)))
        assertNull(AvccConverter.parseAvcC(buildAvcC(version = 2)))
        assertNull(AvccConverter.parseAvcC(buildAvcC(spsList = emptyList())))
        assertNull(AvccConverter.parseAvcC(buildAvcC(ppsList = emptyList())))

        // Truncate valid record at every single cut point: must never throw.
        val valid = buildAvcC()
        for (cut in 0 until valid.size) {
            assertNull(
                AvccConverter.parseAvcC(valid.copyOf(cut)),
                "Truncated avcC of length $cut must return null",
            )
        }

        // Wrong NAL type (non-SPS byte 0x65 in SPS slot, non-PPS byte 0x65 in PPS slot).
        assertNull(AvccConverter.parseAvcC(buildAvcC(spsList = listOf(byteArrayOf(0x65, 0x01, 0x02)))))
        assertNull(AvccConverter.parseAvcC(buildAvcC(ppsList = listOf(byteArrayOf(0x65, 0x01, 0x02)))))
    }

    @Test
    fun `avccAccessUnitToAnnexB safely rejects malformed, truncated, zero-length, and overflowing lengths`() {
        assertNull(AvccConverter.avccAccessUnitToAnnexB(ByteArray(0), 4))
        assertNull(AvccConverter.avccAccessUnitToAnnexB(byteArrayOf(0, 0, 0, 1, 0x65), 0))
        assertNull(AvccConverter.avccAccessUnitToAnnexB(byteArrayOf(0, 0, 0, 1, 0x65), 5))

        // Zero-length NAL header
        assertNull(AvccConverter.avccAccessUnitToAnnexB(byteArrayOf(0, 0, 0, 0), 4))

        // Declared NAL length exceeds buffer size
        assertNull(AvccConverter.avccAccessUnitToAnnexB(byteArrayOf(0, 0, 0, 10, 0x65, 0x01), 4))

        // High-bit set (0x80000001 / 0xFFFFFFFF) must not overflow signed Int arithmetic
        assertNull(
            AvccConverter.avccAccessUnitToAnnexB(
                byteArrayOf(0x80.toByte(), 0x00, 0x00, 0x01, 0x65, 0x01),
                4,
            ),
        )
        assertNull(
            AvccConverter.avccAccessUnitToAnnexB(
                byteArrayOf(0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(), 0xFF.toByte(), 0x65),
                4,
            ),
        )

        // Trailing partial header after a valid first NAL
        assertNull(
            AvccConverter.avccAccessUnitToAnnexB(
                byteArrayOf(0x00, 0x00, 0x00, 0x02, 0x65, 0x88.toByte(), 0x00, 0x01),
                4,
            ),
        )
    }
}
