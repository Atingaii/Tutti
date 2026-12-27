package sh.kettu.kit.model

/**
 * Parsed ISO/IEC 14496-15 `AVCDecoderConfigurationRecord` (`avcC`) together with
 * Annex-B `csd-0` (SPS) and `csd-1` (PPS) buffers ready for Android `MediaFormat`.
 */
data class AvccConfig(
    val spsList: List<ByteArray>,
    val ppsList: List<ByteArray>,
    /** Length prefix byte width (`1..4`) for AVCC access unit NAL headers. */
    val nalLengthSize: Int,
    /** Annex-B formatted SPS buffer (`00 00 00 01 + SPS...`) for `MediaFormat` `csd-0`. */
    val csd0: ByteArray,
    /** Annex-B formatted PPS buffer (`00 00 00 01 + PPS...`) for `MediaFormat` `csd-1`. */
    val csd1: ByteArray,
    val profileIndication: Int = 0,
    val profileCompatibility: Int = 0,
    val levelIndication: Int = 0,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is AvccConfig) return false
        if (nalLengthSize != other.nalLengthSize) return false
        if (profileIndication != other.profileIndication) return false
        if (profileCompatibility != other.profileCompatibility) return false
        if (levelIndication != other.levelIndication) return false
        if (spsList.size != other.spsList.size || ppsList.size != other.ppsList.size) return false
        if (!spsList.indices.all { spsList[it].contentEquals(other.spsList[it]) }) return false
        if (!ppsList.indices.all { ppsList[it].contentEquals(other.ppsList[it]) }) return false
        return csd0.contentEquals(other.csd0) && csd1.contentEquals(other.csd1)
    }

    override fun hashCode(): Int {
        var r = nalLengthSize
        r = 31 * r + profileIndication
        r = 31 * r + profileCompatibility
        r = 31 * r + levelIndication
        for (sps in spsList) r = 31 * r + sps.contentHashCode()
        for (pps in ppsList) r = 31 * r + pps.contentHashCode()
        r = 31 * r + csd0.contentHashCode()
        r = 31 * r + csd1.contentHashCode()
        return r
    }
}

/**
 * Pure JVM helper for parsing ISO/IEC 14496-15 `avcC` configuration records and converting
 * length-prefixed AVCC access units into Annex-B (`00 00 00 01`) bitstreams for `MediaCodec`.
 *
 * All operations perform strict bounds checking and return `null` on truncated or malformed input
 * instead of throwing unchecked indexing exceptions.
 */
object AvccConverter {
    private val START_CODE = byteArrayOf(0x00, 0x00, 0x00, 0x01)
    private const val NAL_TYPE_SPS = 7
    private const val NAL_TYPE_PPS = 8

    /**
     * Parses an `avcC` (`AVCDecoderConfigurationRecord`) byte array.
     *
     * Returns `null` if the buffer is truncated, has an invalid version, lacks SPS/PPS units,
     * contains invalid NAL types, or declares an out-of-bounds parameter-set length.
     */
    fun parseAvcC(avcc: ByteArray): AvccConfig? {
        // Minimum avcC header: version(1) + profile(1) + compat(1) + level(1) + lengthSize(1) + numSps(1) + numPps(1)
        if (avcc.size < 7) return null
        val version = avcc[0].toInt() and 0xFF
        if (version != 1) return null

        val profileIndication = avcc[1].toInt() and 0xFF
        val profileCompatibility = avcc[2].toInt() and 0xFF
        val levelIndication = avcc[3].toInt() and 0xFF
        val nalLengthSize = (avcc[4].toInt() and 0x03) + 1
        if (nalLengthSize !in 1..4) return null

        var offset = 5
        if (offset >= avcc.size) return null
        val spsCount = avcc[offset++].toInt() and 0x1F
        val spsList = ArrayList<ByteArray>(spsCount)
        for (i in 0 until spsCount) {
            if (offset + 2 > avcc.size) return null
            val len = ((avcc[offset].toInt() and 0xFF) shl 8) or (avcc[offset + 1].toInt() and 0xFF)
            offset += 2
            if (len <= 0 || len > avcc.size - offset) return null
            val nal = avcc.copyOfRange(offset, offset + len)
            if ((nal[0].toInt() and 0x1F) != NAL_TYPE_SPS) return null
            spsList.add(nal)
            offset += len
        }

        if (offset >= avcc.size) return null
        val ppsCount = avcc[offset++].toInt() and 0xFF
        val ppsList = ArrayList<ByteArray>(ppsCount)
        for (i in 0 until ppsCount) {
            if (offset + 2 > avcc.size) return null
            val len = ((avcc[offset].toInt() and 0xFF) shl 8) or (avcc[offset + 1].toInt() and 0xFF)
            offset += 2
            if (len <= 0 || len > avcc.size - offset) return null
            val nal = avcc.copyOfRange(offset, offset + len)
            if ((nal[0].toInt() and 0x1F) != NAL_TYPE_PPS) return null
            ppsList.add(nal)
            offset += len
        }

        if (spsList.isEmpty() || ppsList.isEmpty()) return null

        return AvccConfig(
            spsList = spsList,
            ppsList = ppsList,
            nalLengthSize = nalLengthSize,
            csd0 = buildAnnexB(spsList),
            csd1 = buildAnnexB(ppsList),
            profileIndication = profileIndication,
            profileCompatibility = profileCompatibility,
            levelIndication = levelIndication,
        )
    }

    /**
     * Converts a length-prefixed AVCC access unit (`[length][NAL]...`) into an Annex-B
     * (`00 00 00 01 + NAL...`) buffer using [nalLengthSize] (`1..4`).
     *
     * Performs a strict validation pass with 64-bit bounds arithmetic before allocating output,
     * returning `null` if the buffer is empty, malformed, truncated, or contains zero-length NALs.
     */
    fun avccAccessUnitToAnnexB(accessUnit: ByteArray, nalLengthSize: Int = 4): ByteArray? {
        if (nalLengthSize !in 1..4 || accessUnit.isEmpty()) return null

        var offset = 0
        var nalCount = 0
        var totalPayloadBytes = 0L

        while (offset < accessUnit.size) {
            if (nalLengthSize > accessUnit.size - offset) return null
            val nalLen = readUnsignedBigEndian(accessUnit, offset, nalLengthSize)
            offset += nalLengthSize
            val remaining = (accessUnit.size - offset).toLong()
            if (nalLen <= 0L || nalLen > remaining) return null
            offset += nalLen.toInt()
            totalPayloadBytes += nalLen
            nalCount++
        }

        if (nalCount == 0) return null

        val outputSizeLong = totalPayloadBytes + nalCount.toLong() * START_CODE.size
        if (outputSizeLong > Int.MAX_VALUE.toLong()) return null

        val output = ByteArray(outputSizeLong.toInt())
        var readPos = 0
        var writePos = 0
        while (readPos < accessUnit.size) {
            val nalLen = readUnsignedBigEndian(accessUnit, readPos, nalLengthSize).toInt()
            readPos += nalLengthSize
            System.arraycopy(START_CODE, 0, output, writePos, START_CODE.size)
            writePos += START_CODE.size
            System.arraycopy(accessUnit, readPos, output, writePos, nalLen)
            readPos += nalLen
            writePos += nalLen
        }
        return output
    }

    private fun buildAnnexB(units: List<ByteArray>): ByteArray {
        var total = 0
        for (unit in units) {
            total += START_CODE.size + unit.size
        }
        val out = ByteArray(total)
        var pos = 0
        for (unit in units) {
            System.arraycopy(START_CODE, 0, out, pos, START_CODE.size)
            pos += START_CODE.size
            System.arraycopy(unit, 0, out, pos, unit.size)
            pos += unit.size
        }
        return out
    }

    private fun readUnsignedBigEndian(bytes: ByteArray, offset: Int, length: Int): Long {
        var value = 0L
        for (i in 0 until length) {
            value = (value shl 8) or (bytes[offset + i].toLong() and 0xFFL)
        }
        return value
    }
}
