package sh.kettu.kit.model

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.channels.Channel
import kotlinx.coroutines.channels.ReceiveChannel
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.arr
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.double
import sh.kettu.kit.core.int
import sh.kettu.kit.core.long
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.remote.ClientDataLane
import sh.kettu.kit.remote.CryptoPrimitives
import sh.kettu.kit.remote.DataLaneRelayPolicy
import sh.kettu.kit.remote.HexCodec
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.LaneTarget
import sh.kettu.kit.remote.MuxStream
import sh.kettu.kit.remote.MuxStreamEvent
import sh.kettu.kit.remote.P2pFailureReason
import sh.kettu.kit.remote.RemoteChannel
import sh.kettu.kit.remote.isPrivateDirectHost
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction

// Binary Data Lane protocol codecs (`rd/control` 4-byte BE length-prefixed UTF-8 JSON and
// `rd/video` 24-byte BE header + raw H.264/JPEG payload), immediate receive-ack backpressure
// scheduling, and `RemoteDesktopBinarySession` managing `rd/control` + `rd/video` over `ClientDataLane`.

/** Wire constants for the binary Remote Desktop Data Lane protocol (`sh.kettu.remote-desktop`). */
object RemoteDesktopBinaryConstants {
    const val PLUGIN_ID: String = "sh.kettu.remote-desktop"
    const val CONTROL_CHANNEL: String = "rd/control"
    const val VIDEO_CHANNEL: String = "rd/video"

    const val CONTROL_INIT_WINDOW: Int = 262_144
    const val VIDEO_INIT_WINDOW: Int = 1_048_576

    const val CONTROL_HEADER_BYTES: Int = 4
    const val MAX_CONTROL_MESSAGE_BYTES: Int = 65_536
    const val MAX_CONTROL_BUFFER_BYTES: Int = 524_288

    const val VIDEO_HEADER_BYTES: Int = 24
    const val VIDEO_PROTOCOL_VERSION: Int = 1
    const val MAX_VIDEO_PAYLOAD_BYTES: Int = 4_194_304
    const val MAX_VIDEO_BUFFER_BYTES: Int = VIDEO_INIT_WINDOW + VIDEO_HEADER_BYTES + MAX_VIDEO_PAYLOAD_BYTES
    const val MAX_DISPLAY_INDEX: Int = 15

    const val FLAG_CURSOR_INCLUDED: Int = 0x01
    const val FLAG_HARDWARE_ENCODED: Int = 0x02

    const val FRAME_KIND_H264_CONFIG: Int = 0x01
    const val FRAME_KIND_H264_KEY: Int = 0x02
    const val FRAME_KIND_H264_DELTA: Int = 0x03
    const val FRAME_KIND_JPEG: Int = 0x10

    /** Minimum interval between `video.requestKeyframe` recovery requests (300 ms). */
    const val KEYFRAME_RECOVERY_MIN_GAP_MS: Long = 300L

    /** Maximum queued frames in the decoder before deferring immediate receive-acks. */
    const val MAX_DECODER_QUEUE_BEFORE_ACK_DEFER: Int = 2
}

// ==================== Binary `rd/video` Packet Framing (24-byte BE Header) ====================

/** Decoded `rd/video` packet with its 24-byte Big-Endian header fields and raw payload (zero base64). */
data class RemoteDesktopVideoPacket(
    val kind: RemoteDesktopFrameKind,
    val displayIndex: Int,
    val cursorIncluded: Boolean,
    val hardwareEncoded: Boolean,
    val seq: UInt,
    val timestampUs: ULong,
    val width: Int,
    val height: Int,
    val payload: ByteArray,
) {
    /** Total wire byte size (24-byte header + raw payload length), reported in `video.ack.bytes`. */
    val wireByteCount: Int
        get() = RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES + payload.size

    /** Converts this binary packet into a [RemoteDesktopFrame] for the shared decoder pipeline. */
    fun asFrame(viewerId: String): RemoteDesktopFrame = RemoteDesktopFrame(
        viewerId = viewerId,
        kind = kind,
        displayIndex = displayIndex,
        seq = seq.toInt(),
        timestampUs = timestampUs.toLong(),
        width = width,
        height = height,
        cursorIncluded = cursorIncluded,
        hardwareEncoded = hardwareEncoded,
        data = payload,
    )

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is RemoteDesktopVideoPacket) return false
        return kind == other.kind &&
            displayIndex == other.displayIndex &&
            cursorIncluded == other.cursorIncluded &&
            hardwareEncoded == other.hardwareEncoded &&
            seq == other.seq &&
            timestampUs == other.timestampUs &&
            width == other.width &&
            height == other.height &&
            payload.contentEquals(other.payload)
    }

    override fun hashCode(): Int {
        var r = kind.hashCode()
        r = 31 * r + displayIndex
        r = 31 * r + cursorIncluded.hashCode()
        r = 31 * r + hardwareEncoded.hashCode()
        r = 31 * r + seq.hashCode()
        r = 31 * r + timestampUs.hashCode()
        r = 31 * r + width
        r = 31 * r + height
        r = 31 * r + payload.contentHashCode()
        return r
    }
}

/** Errors thrown when encoding or decoding binary `rd/video` or `rd/control` frames. */
class RemoteDesktopBinaryException(
    val reason: Reason,
    override val message: String,
) : Exception(message) {
    enum class Reason {
        INVALID_VERSION,
        INVALID_FRAME_KIND,
        INVALID_DISPLAY_INDEX,
        INVALID_DIMENSIONS,
        PAYLOAD_TOO_LARGE,
        INVALID_CONTROL_LENGTH,
        INVALID_CONTROL_JSON,
        TRUNCATED_FRAME,
    }
}

/** Stateless 24-byte Big-Endian `rd/video` and 4-byte Big-Endian `rd/control` wire codecs. */
object RemoteDesktopBinaryCodec {
    fun frameKindByte(kind: RemoteDesktopFrameKind): Int = when (kind) {
        RemoteDesktopFrameKind.CONFIG -> RemoteDesktopBinaryConstants.FRAME_KIND_H264_CONFIG
        RemoteDesktopFrameKind.KEY -> RemoteDesktopBinaryConstants.FRAME_KIND_H264_KEY
        RemoteDesktopFrameKind.DELTA -> RemoteDesktopBinaryConstants.FRAME_KIND_H264_DELTA
        RemoteDesktopFrameKind.JPEG -> RemoteDesktopBinaryConstants.FRAME_KIND_JPEG
    }

    fun frameKindFromByte(byte: Int): RemoteDesktopFrameKind? = when (byte and 0xff) {
        RemoteDesktopBinaryConstants.FRAME_KIND_H264_CONFIG -> RemoteDesktopFrameKind.CONFIG
        RemoteDesktopBinaryConstants.FRAME_KIND_H264_KEY -> RemoteDesktopFrameKind.KEY
        RemoteDesktopBinaryConstants.FRAME_KIND_H264_DELTA -> RemoteDesktopFrameKind.DELTA
        RemoteDesktopBinaryConstants.FRAME_KIND_JPEG -> RemoteDesktopFrameKind.JPEG
        else -> null
    }

    /** Encodes one `rd/video` packet into its exact 24-byte Big-Endian header + raw payload. */
    fun encodeVideoPacket(packet: RemoteDesktopVideoPacket): ByteArray {
        if (packet.displayIndex !in 0..RemoteDesktopBinaryConstants.MAX_DISPLAY_INDEX) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.INVALID_DISPLAY_INDEX,
                "Invalid rd/video displayIndex ${packet.displayIndex}",
            )
        }
        if (packet.width !in 0..0xffff || packet.height !in 0..0xffff) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.INVALID_DIMENSIONS,
                "Invalid rd/video dimensions ${packet.width}x${packet.height}",
            )
        }
        if (packet.payload.size > RemoteDesktopBinaryConstants.MAX_VIDEO_PAYLOAD_BYTES) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE,
                "rd/video payload length ${packet.payload.size} exceeds limit",
            )
        }

        val out = ByteArray(RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES + packet.payload.size)
        out[0] = RemoteDesktopBinaryConstants.VIDEO_PROTOCOL_VERSION.toByte()
        out[1] = frameKindByte(packet.kind).toByte()
        out[2] = packet.displayIndex.toByte()
        var flags = 0
        if (packet.cursorIncluded) flags = flags or RemoteDesktopBinaryConstants.FLAG_CURSOR_INCLUDED
        if (packet.hardwareEncoded) flags = flags or RemoteDesktopBinaryConstants.FLAG_HARDWARE_ENCODED
        out[3] = flags.toByte()
        writeUInt32BE(out, 4, packet.seq)
        writeUInt64BE(out, 8, packet.timestampUs)
        writeUInt16BE(out, 16, packet.width)
        writeUInt16BE(out, 18, packet.height)
        writeUInt32BE(out, 20, packet.payload.size.toUInt())
        if (packet.payload.isNotEmpty()) {
            packet.payload.copyInto(out, destinationOffset = RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES)
        }
        return out
    }

    /** Decodes a complete single `rd/video` frame buffer. */
    fun decodeVideoPacket(data: ByteArray): RemoteDesktopVideoPacket {
        if (data.size < RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.TRUNCATED_FRAME,
                "Truncated rd/video frame",
            )
        }
        val header = parseVideoHeader(data, offset = 0, limit = data.size)
        val total = RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES + header.payloadLen
        if (data.size != total) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.TRUNCATED_FRAME,
                "Truncated rd/video frame: expected $total bytes, got ${data.size}",
            )
        }
        val payload = if (header.payloadLen == 0) {
            ByteArray(0)
        } else {
            data.copyOfRange(RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES, total)
        }
        return RemoteDesktopVideoPacket(
            kind = header.kind,
            displayIndex = header.displayIndex,
            cursorIncluded = header.cursorIncluded,
            hardwareEncoded = header.hardwareEncoded,
            seq = header.seq,
            timestampUs = header.timestampUs,
            width = header.width,
            height = header.height,
            payload = payload,
        )
    }

    internal data class ParsedVideoHeader(
        val kind: RemoteDesktopFrameKind,
        val displayIndex: Int,
        val cursorIncluded: Boolean,
        val hardwareEncoded: Boolean,
        val seq: UInt,
        val timestampUs: ULong,
        val width: Int,
        val height: Int,
        val payloadLen: Int,
    )

    internal fun parseVideoHeader(buffer: ByteArray, offset: Int, limit: Int): ParsedVideoHeader {
        if (limit - offset < RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.TRUNCATED_FRAME,
                "Truncated rd/video header",
            )
        }
        val version = buffer[offset].toInt() and 0xff
        if (version != RemoteDesktopBinaryConstants.VIDEO_PROTOCOL_VERSION) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.INVALID_VERSION,
                "Unsupported rd/video header version $version",
            )
        }
        val kindByte = buffer[offset + 1].toInt() and 0xff
        val kind = frameKindFromByte(kindByte) ?: throw RemoteDesktopBinaryException(
            RemoteDesktopBinaryException.Reason.INVALID_FRAME_KIND,
            "Unknown rd/video frameKind 0x${kindByte.toString(16)}",
        )
        val displayIndex = buffer[offset + 2].toInt() and 0xff
        if (displayIndex > RemoteDesktopBinaryConstants.MAX_DISPLAY_INDEX) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.INVALID_DISPLAY_INDEX,
                "Invalid rd/video displayIndex $displayIndex",
            )
        }
        val flags = buffer[offset + 3].toInt() and 0xff
        val seq = readUInt32BE(buffer, offset + 4)
        val timestampUs = readUInt64BE(buffer, offset + 8)
        val width = readUInt16BE(buffer, offset + 16)
        val height = readUInt16BE(buffer, offset + 18)
        val payloadLenU = readUInt32BE(buffer, offset + 20)
        if (payloadLenU > RemoteDesktopBinaryConstants.MAX_VIDEO_PAYLOAD_BYTES.toUInt()) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE,
                "rd/video payload length $payloadLenU exceeds limit",
            )
        }
        return ParsedVideoHeader(
            kind = kind,
            displayIndex = displayIndex,
            cursorIncluded = (flags and RemoteDesktopBinaryConstants.FLAG_CURSOR_INCLUDED) != 0,
            hardwareEncoded = (flags and RemoteDesktopBinaryConstants.FLAG_HARDWARE_ENCODED) != 0,
            seq = seq,
            timestampUs = timestampUs,
            width = width,
            height = height,
            payloadLen = payloadLenU.toInt(),
        )
    }

    /** Encodes one JSON object into `uint32 BE` length (`1..65_536`) + UTF-8 JSON bytes for `rd/control`. */
    fun encodeControlMessage(value: JsonElement): ByteArray {
        val obj = value as? JsonObject ?: throw RemoteDesktopBinaryException(
            RemoteDesktopBinaryException.Reason.INVALID_CONTROL_JSON,
            "rd/control message must be a JSON object",
        )
        val body = KettuJson.encodeToString(JsonObject.serializer(), obj).toByteArray(Charsets.UTF_8)
        if (body.isEmpty() || body.size > RemoteDesktopBinaryConstants.MAX_CONTROL_MESSAGE_BYTES) {
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.INVALID_CONTROL_LENGTH,
                "Invalid rd/control frame length ${body.size}",
            )
        }
        val out = ByteArray(RemoteDesktopBinaryConstants.CONTROL_HEADER_BYTES + body.size)
        writeUInt32BE(out, 0, body.size.toUInt())
        body.copyInto(out, destinationOffset = RemoteDesktopBinaryConstants.CONTROL_HEADER_BYTES)
        return out
    }

    internal fun writeUInt16BE(out: ByteArray, offset: Int, value: Int) {
        out[offset] = ((value ushr 8) and 0xff).toByte()
        out[offset + 1] = (value and 0xff).toByte()
    }

    internal fun writeUInt32BE(out: ByteArray, offset: Int, value: UInt) {
        out[offset] = ((value shr 24) and 0xffu).toByte()
        out[offset + 1] = ((value shr 16) and 0xffu).toByte()
        out[offset + 2] = ((value shr 8) and 0xffu).toByte()
        out[offset + 3] = (value and 0xffu).toByte()
    }

    internal fun writeUInt64BE(out: ByteArray, offset: Int, value: ULong) {
        writeUInt32BE(out, offset, (value shr 32).toUInt())
        writeUInt32BE(out, offset + 4, value.toUInt())
    }

    internal fun readUInt16BE(data: ByteArray, offset: Int): Int =
        ((data[offset].toInt() and 0xff) shl 8) or (data[offset + 1].toInt() and 0xff)

    internal fun readUInt32BE(data: ByteArray, offset: Int): UInt =
        ((data[offset].toInt() and 0xff).toUInt() shl 24) or
            ((data[offset + 1].toInt() and 0xff).toUInt() shl 16) or
            ((data[offset + 2].toInt() and 0xff).toUInt() shl 8) or
            (data[offset + 3].toInt() and 0xff).toUInt()

    internal fun readUInt64BE(data: ByteArray, offset: Int): ULong =
        (readUInt32BE(data, offset).toULong() shl 32) or readUInt32BE(data, offset + 4).toULong()
}

/** Streaming reassembler for arbitrary byte chunks arriving over `rd/video`. */
class RemoteDesktopVideoStreamDecoder(
    private val maxBufferBytes: Int = RemoteDesktopBinaryConstants.MAX_VIDEO_BUFFER_BYTES,
) {
    private var buffer = ByteArray(0)
    private var size = 0
    private var readOffset = 0

    fun push(chunk: ByteArray): List<RemoteDesktopVideoPacket> {
        if (chunk.isNotEmpty()) {
            append(chunk)
        }
        val packets = ArrayList<RemoteDesktopVideoPacket>()
        try {
            while (size - readOffset >= RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES) {
                val header = try {
                    RemoteDesktopBinaryCodec.parseVideoHeader(buffer, offset = readOffset, limit = size)
                } catch (e: RemoteDesktopBinaryException) {
                    reset()
                    throw e
                }
                val frameBytes = RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES + header.payloadLen
                if (size - readOffset < frameBytes) break

                val payloadStart = readOffset + RemoteDesktopBinaryConstants.VIDEO_HEADER_BYTES
                val payloadEnd = payloadStart + header.payloadLen
                val payload = if (header.payloadLen == 0) {
                    ByteArray(0)
                } else {
                    buffer.copyOfRange(payloadStart, payloadEnd)
                }
                readOffset += frameBytes
                packets.add(
                    RemoteDesktopVideoPacket(
                        kind = header.kind,
                        displayIndex = header.displayIndex,
                        cursorIncluded = header.cursorIncluded,
                        hardwareEncoded = header.hardwareEncoded,
                        seq = header.seq,
                        timestampUs = header.timestampUs,
                        width = header.width,
                        height = header.height,
                        payload = payload,
                    ),
                )
            }
        } finally {
            compactIfNeeded()
        }
        return packets
    }

    fun reset() {
        buffer = ByteArray(0)
        size = 0
        readOffset = 0
    }

    private fun append(chunk: ByteArray) {
        if (readOffset == size) {
            readOffset = 0
            size = 0
        }
        val remaining = size - readOffset
        val nextTotal = remaining.toLong() + chunk.size.toLong()
        if (nextTotal > maxBufferBytes.toLong()) {
            reset()
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE,
                "rd/video buffer size $nextTotal exceeds limit $maxBufferBytes",
            )
        }
        val nextTotalInt = nextTotal.toInt()
        if (size.toLong() + chunk.size.toLong() > buffer.size.toLong()) {
            if (nextTotalInt <= buffer.size) {
                if (remaining > 0) {
                    buffer.copyInto(buffer, destinationOffset = 0, startIndex = readOffset, endIndex = size)
                }
                size = remaining
                readOffset = 0
            } else {
                val doubled = (buffer.size.toLong() * 2L).coerceAtLeast(4096L)
                val targetCap = minOf(maxBufferBytes.toLong(), maxOf(nextTotal, doubled)).toInt()
                val next = ByteArray(targetCap)
                if (remaining > 0) {
                    buffer.copyInto(next, destinationOffset = 0, startIndex = readOffset, endIndex = size)
                }
                buffer = next
                size = remaining
                readOffset = 0
            }
        }
        chunk.copyInto(buffer, destinationOffset = size)
        size += chunk.size
    }

    private fun compactIfNeeded() {
        if (readOffset == size) {
            if (buffer.size > 256 * 1024) {
                buffer = ByteArray(0)
            }
            size = 0
            readOffset = 0
        } else if (readOffset >= 65_536 && readOffset * 2 >= size) {
            val remaining = size - readOffset
            buffer.copyInto(buffer, destinationOffset = 0, startIndex = readOffset, endIndex = size)
            size = remaining
            readOffset = 0
        }
    }
}

/** Streaming reassembler for 4-byte Big-Endian length-prefixed UTF-8 JSON objects over `rd/control`. */
class RemoteDesktopControlDecoder(
    private val maxBufferBytes: Int = RemoteDesktopBinaryConstants.MAX_CONTROL_BUFFER_BYTES,
) {
    private var buffer = ByteArray(0)
    private var size = 0
    private var readOffset = 0

    internal val bufferedBytes: Int
        get() = size - readOffset

    internal val bufferCapacity: Int
        get() = buffer.size

    fun push(chunk: ByteArray): List<JsonObject> {
        if (chunk.isNotEmpty()) {
            append(chunk)
        }
        val messages = ArrayList<JsonObject>()
        try {
            while (size - readOffset >= RemoteDesktopBinaryConstants.CONTROL_HEADER_BYTES) {
                val lengthU = RemoteDesktopBinaryCodec.readUInt32BE(buffer, readOffset)
                if (lengthU < 1u || lengthU > RemoteDesktopBinaryConstants.MAX_CONTROL_MESSAGE_BYTES.toUInt()) {
                    reset()
                    throw RemoteDesktopBinaryException(
                        RemoteDesktopBinaryException.Reason.INVALID_CONTROL_LENGTH,
                        "Invalid rd/control frame length $lengthU",
                    )
                }
                val length = lengthU.toInt()
                val frameBytes = RemoteDesktopBinaryConstants.CONTROL_HEADER_BYTES + length
                if (size - readOffset < frameBytes) break

                val bodyStart = readOffset + RemoteDesktopBinaryConstants.CONTROL_HEADER_BYTES
                // Advance past the framed slice before decoding so malformed payloads cannot wedge readOffset.
                readOffset += frameBytes
                val text = try {
                    Charsets.UTF_8.newDecoder()
                        .onMalformedInput(CodingErrorAction.REPORT)
                        .onUnmappableCharacter(CodingErrorAction.REPORT)
                        .decode(ByteBuffer.wrap(buffer, bodyStart, length))
                        .toString()
                } catch (_: Throwable) {
                    throw RemoteDesktopBinaryException(
                        RemoteDesktopBinaryException.Reason.INVALID_CONTROL_JSON,
                        "Invalid UTF-8 on rd/control",
                    )
                }
                val decoded = try {
                    KettuJson.parseToJsonElement(text) as? JsonObject
                } catch (_: Throwable) {
                    null
                } ?: throw RemoteDesktopBinaryException(
                    RemoteDesktopBinaryException.Reason.INVALID_CONTROL_JSON,
                    "Invalid JSON object on rd/control",
                )
                messages.add(decoded)
            }
        } finally {
            compactIfNeeded()
        }
        return messages
    }

    fun reset() {
        buffer = ByteArray(0)
        size = 0
        readOffset = 0
    }

    private fun append(chunk: ByteArray) {
        if (readOffset == size) {
            readOffset = 0
            size = 0
        }
        val remaining = size - readOffset
        val nextTotal = remaining.toLong() + chunk.size.toLong()
        if (nextTotal > maxBufferBytes.toLong()) {
            reset()
            throw RemoteDesktopBinaryException(
                RemoteDesktopBinaryException.Reason.PAYLOAD_TOO_LARGE,
                "rd/control buffer size $nextTotal exceeds limit $maxBufferBytes",
            )
        }
        val nextTotalInt = nextTotal.toInt()
        if (size.toLong() + chunk.size.toLong() > buffer.size.toLong()) {
            if (nextTotalInt <= buffer.size) {
                if (remaining > 0) {
                    buffer.copyInto(buffer, destinationOffset = 0, startIndex = readOffset, endIndex = size)
                }
                size = remaining
                readOffset = 0
            } else {
                val doubled = (buffer.size.toLong() * 2L).coerceAtLeast(1024L)
                val targetCap = minOf(maxBufferBytes.toLong(), maxOf(nextTotal, doubled)).toInt()
                val next = ByteArray(targetCap)
                if (remaining > 0) {
                    buffer.copyInto(next, destinationOffset = 0, startIndex = readOffset, endIndex = size)
                }
                buffer = next
                size = remaining
                readOffset = 0
            }
        }
        chunk.copyInto(buffer, destinationOffset = size)
        size += chunk.size
    }

    private fun compactIfNeeded() {
        if (readOffset == size) {
            if (buffer.size > 65_536) {
                buffer = ByteArray(0)
            }
            size = 0
            readOffset = 0
        } else if (readOffset >= 16_384 && readOffset * 2 >= size) {
            val remaining = size - readOffset
            buffer.copyInto(buffer, destinationOffset = 0, startIndex = readOffset, endIndex = size)
            size = remaining
            readOffset = 0
        }
    }
}

// ==================== Typed `rd/control` Messages ====================

/** Control messages sent from viewer to host over the binary Data Lane `rd/control` stream. */
sealed class RemoteDesktopViewerToHostControl {
    data class Input(val event: RemoteDesktopInputEvent) : RemoteDesktopViewerToHostControl()
    data class VideoAck(
        val seq: Int,
        val recvAtUs: Long? = null,
        val bytes: Int? = null,
        val decodeMs: Double? = null,
    ) : RemoteDesktopViewerToHostControl()
    data class VideoPause(val paused: Boolean) : RemoteDesktopViewerToHostControl()
    data object VideoRequestKeyframe : RemoteDesktopViewerToHostControl()
    data class SessionSetQuality(val quality: RemoteDesktopQuality) : RemoteDesktopViewerToHostControl()
    data class SessionSelectDisplay(val displayIndex: Int) : RemoteDesktopViewerToHostControl()
    data class SessionSetMode(val mode: RemoteDesktopMode) : RemoteDesktopViewerToHostControl()
    data class SessionSetLocalCursor(val localCursor: Boolean) : RemoteDesktopViewerToHostControl()
    data object SessionTakeOver : RemoteDesktopViewerToHostControl()
    data class SessionPing(val id: Int, val sentAtMs: Long) : RemoteDesktopViewerToHostControl()
    data class Clipboard(val part: RemoteDesktopClipboardPart) : RemoteDesktopViewerToHostControl()

    fun toJson(): JsonObject = when (this) {
        is Input -> buildJsonObject {
            put("type", "input")
            put("event", event.toJson())
        }
        is VideoAck -> buildJsonObject {
            put("type", "video.ack")
            put("seq", seq)
            if (recvAtUs != null && recvAtUs >= 0L) put("recvAtUs", recvAtUs)
            if (bytes != null && bytes > 0) put("bytes", bytes)
            if (decodeMs != null && decodeMs.isFinite() && decodeMs >= 0.0) put("decodeMs", decodeMs)
        }
        is VideoPause -> buildJsonObject {
            put("type", "video.pause")
            put("paused", paused)
        }
        VideoRequestKeyframe -> buildJsonObject {
            put("type", "video.requestKeyframe")
        }
        is SessionSetQuality -> buildJsonObject {
            put("type", "session.setQuality")
            put("quality", quality.rawValue)
        }
        is SessionSelectDisplay -> buildJsonObject {
            put("type", "session.selectDisplay")
            put("displayIndex", displayIndex)
        }
        is SessionSetMode -> buildJsonObject {
            put("type", "session.setMode")
            put("mode", mode.rawValue)
        }
        is SessionSetLocalCursor -> buildJsonObject {
            put("type", "session.setLocalCursor")
            put("localCursor", localCursor)
        }
        SessionTakeOver -> buildJsonObject {
            put("type", "session.takeOver")
        }
        is SessionPing -> buildJsonObject {
            put("type", "session.ping")
            put("id", id)
            put("sentAtMs", sentAtMs)
        }
        is Clipboard -> part.toJson()
    }
}

/** Control messages sent from host to viewer over the binary Data Lane `rd/control` stream. */
sealed class RemoteDesktopHostToViewerControl {
    data class SessionReady(
        val viewerId: String,
        val mode: RemoteDesktopMode?,
        val displays: List<RemoteDesktopDisplay>,
        val activeDisplayIndex: Int,
        val codec: RemoteDesktopCodec,
        val hardware: Boolean,
        val width: Int,
        val height: Int,
        val activeController: RemoteDesktopControllerInfo?,
        val agentOperator: RemoteDesktopAgentOperator?,
        /** The computer shares its clipboard with the device that controls it. */
        val clipboard: Boolean = false,
    ) : RemoteDesktopHostToViewerControl()

    data class DisplaysChanged(
        val displays: List<RemoteDesktopDisplay>,
        val activeDisplayIndex: Int,
    ) : RemoteDesktopHostToViewerControl()

    data class CursorState(val cursor: RemoteDesktopCursorState) : RemoteDesktopHostToViewerControl()

    data class ModeChanged(
        val viewerId: String,
        val mode: RemoteDesktopMode,
        val activeController: RemoteDesktopControllerInfo?,
    ) : RemoteDesktopHostToViewerControl()

    data class Notice(
        val code: String,
        val message: String,
    ) : RemoteDesktopHostToViewerControl()

    data class SessionStats(val stats: RemoteDesktopSessionStats) : RemoteDesktopHostToViewerControl()

    data class SessionClosed(
        val viewerId: String,
        val reason: String,
    ) : RemoteDesktopHostToViewerControl()

    data class SessionPong(
        val id: Int,
        val sentAtMs: Long,
        val hostTimeMs: Long,
    ) : RemoteDesktopHostToViewerControl()

    data class Clipboard(val part: RemoteDesktopClipboardPart) : RemoteDesktopHostToViewerControl()

    /** Something was copied there that is too long to be carried over. */
    data object ClipboardLong : RemoteDesktopHostToViewerControl()

    data class Unknown(val type: String) : RemoteDesktopHostToViewerControl()

    companion object {
        fun fromJson(obj: JsonObject): RemoteDesktopHostToViewerControl? {
            val type = obj.str("type") ?: return null
            return when (type) {
                "session.ready" -> {
                    val viewerId = obj.str("viewerId") ?: return null
                    val mode = obj.str("mode")?.let { raw ->
                        RemoteDesktopMode.entries.firstOrNull { it.rawValue == raw }
                    }
                    val displays = RemoteDesktopDisplay.listFromJson(obj.arr("displays"))
                    val activeDisplayIndex = obj.int("activeDisplayIndex") ?: 0
                    val codec = RemoteDesktopCodec.fromRaw(obj.str("codec"))
                    val hardware = obj.bool("hardware") ?: obj.bool("hardwareEncoder") ?: false
                    val width = obj.int("width") ?: 0
                    val height = obj.int("height") ?: 0
                    val activeController = obj["activeController"]?.takeIf { it !is JsonNull }?.let {
                        RemoteDesktopControllerInfo.fromJson(it as? JsonObject)
                    }
                    val agentOperator = obj["agentOperator"]?.takeIf { it !is JsonNull }?.let {
                        RemoteDesktopAgentOperator.fromJson(it as? JsonObject)
                    }
                    SessionReady(
                        viewerId = viewerId,
                        mode = mode,
                        displays = displays,
                        activeDisplayIndex = activeDisplayIndex,
                        codec = codec,
                        hardware = hardware,
                        width = width,
                        height = height,
                        activeController = activeController,
                        agentOperator = agentOperator,
                        clipboard = obj.bool("clipboard") == true,
                    )
                }
                "displays.changed" -> {
                    val arr = obj.arr("displays") ?: return null
                    DisplaysChanged(
                        displays = RemoteDesktopDisplay.listFromJson(arr),
                        activeDisplayIndex = obj.int("activeDisplayIndex") ?: 0,
                    )
                }
                "cursor.state" -> {
                    val x = obj.double("x") ?: return null
                    val y = obj.double("y") ?: return null
                    CursorState(
                        RemoteDesktopCursorState(
                            x = x.coerceIn(0.0, 1.0),
                            y = y.coerceIn(0.0, 1.0),
                            visible = obj.bool("visible") ?: true,
                            shape = obj.str("shape") ?: "arrow",
                        ),
                    )
                }
                "mode.changed" -> {
                    val viewerId = obj.str("viewerId") ?: return null
                    val modeRaw = obj.str("mode") ?: return null
                    val mode = RemoteDesktopMode.entries.firstOrNull { it.rawValue == modeRaw } ?: return null
                    val controller = obj["activeController"]?.takeIf { it !is JsonNull }?.let {
                        RemoteDesktopControllerInfo.fromJson(it as? JsonObject)
                    }
                    ModeChanged(viewerId = viewerId, mode = mode, activeController = controller)
                }
                "notice" -> {
                    val code = obj.str("code") ?: return null
                    Notice(code = code, message = obj.str("message") ?: "")
                }
                "session.stats" -> SessionStats(RemoteDesktopSessionStats.fromJson(obj))
                "session.closed" -> SessionClosed(
                    viewerId = obj.str("viewerId") ?: "",
                    reason = obj.str("reason") ?: "host_disconnected",
                )
                "session.pong" -> {
                    val id = obj.int("id") ?: return null
                    val sentAtMs = obj.long("sentAtMs") ?: obj.double("sentAtMs")?.toLong() ?: 0L
                    val hostTimeMs = obj.long("hostTimeMs") ?: obj.double("hostTimeMs")?.toLong() ?: 0L
                    SessionPong(id = id, sentAtMs = sentAtMs, hostTimeMs = hostTimeMs)
                }
                "clipboard" -> RemoteDesktopClipboardPart.fromJson(obj)?.let(::Clipboard)
                "clipboard.long" -> ClipboardLong
                else -> Unknown(type = type)
            }
        }
    }
}

// ==================== Immediate Receive-Ack Backpressure Scheduler ====================

/**
 * Schedules immediate monotonic receive-acks on video packet arrival and defers only when
 * decoder queue backlog exceeds [maxQueueDepth] (default 2 frames).
 */
class RemoteDesktopReceiveAckScheduler(
    val maxQueueDepth: Int = RemoteDesktopBinaryConstants.MAX_DECODER_QUEUE_BEFORE_ACK_DEFER,
) {
    data class Ack(
        val seq: Int,
        val recvAtUs: Long,
        val bytes: Int,
    )

    private val effectiveMax: Int = maxQueueDepth.coerceAtLeast(0)
    private val lock = Any()
    private val deferred = ArrayDeque<Ack>()

    val deferredCount: Int
        get() = synchronized(lock) { deferred.size }

    /**
     * Handles a newly received video packet. Returns acks to transmit immediately (typically `[ack]`,
     * or empty if [decoderQueueDepth] > [maxQueueDepth] so ack is deferred as gentle backpressure).
     */
    fun onPacketReceived(
        seq: Int,
        recvAtUs: Long,
        bytes: Int,
        decoderQueueDepth: Int,
    ): List<Ack> = synchronized(lock) {
        val ack = Ack(seq = seq, recvAtUs = recvAtUs, bytes = bytes)
        if (decoderQueueDepth <= effectiveMax) {
            if (deferred.isEmpty()) {
                return@synchronized listOf(ack)
            }
            val ready = ArrayList<Ack>(deferred.size + 1)
            ready.addAll(deferred)
            deferred.clear()
            ready.add(ack)
            return@synchronized ready
        }
        if (deferred.size >= 64) {
            deferred.removeFirst()
        }
        deferred.addLast(ack)
        emptyList()
    }

    /** Flushes deferred receive-acks once [decoderQueueDepth] drops back to `<= maxQueueDepth`. */
    fun onDecoderQueueDrained(decoderQueueDepth: Int): List<Ack> = synchronized(lock) {
        if (decoderQueueDepth > effectiveMax || deferred.isEmpty()) return@synchronized emptyList()
        val ready = deferred.toList()
        deferred.clear()
        ready
    }

    fun reset() = synchronized(lock) {
        deferred.clear()
    }
}

// ==================== Binary Viewer Session (`rd/control` + `rd/video`) ====================

/** Parameters passed when opening a binary Data Lane Remote Desktop viewer session. */
data class RemoteDesktopBinaryOpenParams(
    val mode: RemoteDesktopMode = RemoteDesktopMode.CONTROL,
    val takeOver: Boolean = false,
    val quality: RemoteDesktopQuality? = null,
    val codec: RemoteDesktopCodec? = null,
    val displayIndex: Int? = null,
    val mapPrimaryModifier: Boolean? = null,
    val localCursor: Boolean? = true,
    /** This device can take part in sharing the clipboard. */
    val clipboard: Boolean = false,
    val bypassP2pBackoff: Boolean = false,
)

/** Inbound lifecycle, control, and binary video events emitted by [RemoteDesktopBinarySession]. */
sealed class RemoteDesktopBinaryInbound {
    enum class Phase {
        CONNECTING,
        P2P,
        LIVE,
    }

    data class PhaseChanged(val phase: Phase, val routeKind: RemoteDesktopRouteKind?) : RemoteDesktopBinaryInbound()
    data class Control(val message: RemoteDesktopHostToViewerControl) : RemoteDesktopBinaryInbound()
    data class Video(val packet: RemoteDesktopVideoPacket) : RemoteDesktopBinaryInbound()
    /** Older host without `"data-lane"` on a non-official-relay route; caller may fall back to legacy RPC. */
    data class FallbackRpc(val routeKind: RemoteDesktopRouteKind) : RemoteDesktopBinaryInbound()
    data class Error(val error: HostRpcException) : RemoteDesktopBinaryInbound()
    data class Closed(
        val reason: String?,
        val transportDropped: Boolean,
        val routeKind: RemoteDesktopRouteKind?,
    ) : RemoteDesktopBinaryInbound()
}

/**
 * Manages one binary Remote Desktop viewer session (`rd/control` + `rd/video`) over an encrypted
 * [ClientDataLane], enforcing strict [DataLaneRelayPolicy.NO_OFFICIAL] with zero official-relay fallback.
 */
class RemoteDesktopBinarySession private constructor(
    val viewerId: String,
) {
    private val lock = Any()
    private var _closed: Boolean = false
    private var receivedServerClose: Boolean = false
    private var _routeKind: RemoteDesktopRouteKind? = null
    private var lane: ClientDataLane? = null
    private var ownsLane: Boolean = false
    private var controlStream: MuxStream? = null
    private var videoStream: MuxStream? = null
    private val jobs = ArrayList<Job>()

    private val eventChannel = Channel<RemoteDesktopBinaryInbound>(Channel.UNLIMITED)
    private val outboundChannel = Channel<RemoteDesktopViewerToHostControl>(Channel.UNLIMITED)

    val events: ReceiveChannel<RemoteDesktopBinaryInbound>
        get() = eventChannel

    val routeKind: RemoteDesktopRouteKind?
        get() = synchronized(lock) { _routeKind }

    val isClosed: Boolean
        get() = synchronized(lock) { _closed }

    /** Queues a fire-and-forget `rd/control` message to be written in strict FIFO order. */
    fun send(message: RemoteDesktopViewerToHostControl) {
        if (isClosed) return
        outboundChannel.trySend(message)
    }

    /** Closes both streams, cancels pending jobs, and tears down the owned Data Lane. */
    fun close() {
        closeWithEvent(null)
    }

    private fun closeWithEvent(event: RemoteDesktopBinaryInbound?) {
        val teardown = synchronized(lock) {
            if (_closed) return@synchronized null
            _closed = true
            captureTeardownLocked()
        } ?: return

        if (event != null) {
            eventChannel.trySend(event)
        }
        teardownResources(teardown)
    }

    private fun closeOnStreamClosed(error: HostRpcException?, routeKind: RemoteDesktopRouteKind) {
        val (teardown, terminalEvent) = synchronized(lock) {
            if (_closed) return@synchronized null
            _closed = true
            val event = if (receivedServerClose) {
                null
            } else if (error != null && error.isOfficialRelayRestricted) {
                RemoteDesktopBinaryInbound.Error(error)
            } else {
                RemoteDesktopBinaryInbound.Closed(
                    reason = null,
                    transportDropped = true,
                    routeKind = routeKind,
                )
            }
            captureTeardownLocked() to event
        } ?: return

        if (terminalEvent != null) {
            eventChannel.trySend(terminalEvent)
        }
        teardownResources(teardown)
    }

    private fun captureTeardownLocked(): Teardown {
        val info = Teardown(jobs.toList(), controlStream, videoStream, lane, ownsLane)
        jobs.clear()
        controlStream = null
        videoStream = null
        lane = null
        ownsLane = false
        return info
    }

    private fun teardownResources(teardown: Teardown) {
        outboundChannel.close()
        for (job in teardown.jobs) job.cancel()
        teardown.video?.cancel()
        teardown.control?.cancel()
        if (teardown.ownsLane) {
            teardown.lane?.close()
        }
        eventChannel.close()
    }

    private suspend fun runDial(remote: RemoteChannel, params: RemoteDesktopBinaryOpenParams) {
        val ctx = remote.dataLaneContext()
        if (isClosed) return

        // Legacy host without `"data-lane"`: ONLY permit RPC fallback when not on a blocked RD relay tier.
        if (ctx.isConnected && !ctx.supportsDataLane && !ctx.isOnBlockedRdRelay) {
            closeWithEvent(RemoteDesktopBinaryInbound.FallbackRpc(allowedRouteFor(ctx.currentReach, ctx.isOnOfficialRelay)))
            return
        }

        val initialPhase = if (ctx.isOnBlockedRdRelay) {
            RemoteDesktopBinaryInbound.Phase.P2P
        } else {
            RemoteDesktopBinaryInbound.Phase.CONNECTING
        }
        emit(RemoteDesktopBinaryInbound.PhaseChanged(initialPhase, routeKind = null))

        val dialedLane = try {
            ClientDataLane.dial(
                via = remote,
                policy = DataLaneRelayPolicy.NO_COMMUNITY,
                bypassP2pBackoff = params.bypassP2pBackoff,
                onStage = { stage ->
                    when (stage) {
                        ClientDataLane.DialStage.DIALING_DIRECT,
                        ClientDataLane.DialStage.DIALING_RELAY,
                        ->
                            emit(RemoteDesktopBinaryInbound.PhaseChanged(RemoteDesktopBinaryInbound.Phase.CONNECTING, null))
                        ClientDataLane.DialStage.PUNCHING_P2P ->
                            emit(RemoteDesktopBinaryInbound.PhaseChanged(RemoteDesktopBinaryInbound.Phase.P2P, null))
                    }
                },
            )
        } catch (_: CancellationException) {
            close()
            return
        } catch (e: HostRpcException) {
            if (e.code == "unavailable" && !ctx.isOnBlockedRdRelay) {
                closeWithEvent(RemoteDesktopBinaryInbound.FallbackRpc(allowedRouteFor(ctx.currentReach, ctx.isOnOfficialRelay)))
                return
            }
            closeWithEvent(RemoteDesktopBinaryInbound.Error(e))
            return
        } catch (e: Throwable) {
            closeWithEvent(
                RemoteDesktopBinaryInbound.Error(
                    HostRpcException("unavailable", e.message ?: "Data lane dial failed"),
                ),
            )
            return
        }

        runAttached(dialedLane, params, ownsLane = true)
    }

    private suspend fun runAttached(
        attachedLane: ClientDataLane,
        params: RemoteDesktopBinaryOpenParams,
        ownsLane: Boolean,
    ) {
        // Defense-in-depth fail-closed check: NEVER stream Remote Desktop over community pool or main relay.
        if (!attachedLane.routeKind.satisfies(DataLaneRelayPolicy.NO_COMMUNITY)) {
            if (ownsLane) attachedLane.close()
            closeWithEvent(
                RemoteDesktopBinaryInbound.Error(
                    ClientDataLane.officialRelayRestrictedError(p2pReason = P2pFailureReason.UNSUPPORTED),
                ),
            )
            return
        }

        val viewerRoute = RemoteDesktopRouteKind.fromDataLaneRoute(attachedLane.routeKind)
        val laneClosed = synchronized(lock) {
            if (_closed) {
                true
            } else {
                lane = attachedLane
                this.ownsLane = ownsLane
                _routeKind = viewerRoute
                false
            }
        }
        if (laneClosed) {
            if (ownsLane) attachedLane.close()
            return
        }

        val controlMeta = buildControlMeta(viewerId, params)

        // 1. Open `rd/control` FIRST (`initWindow = 262_144`).
        val openedControl = try {
            attachedLane.openStream(
                target = LaneTarget.Plugin(
                    pluginId = RemoteDesktopBinaryConstants.PLUGIN_ID,
                    channel = RemoteDesktopBinaryConstants.CONTROL_CHANNEL,
                ),
                initWindow = RemoteDesktopBinaryConstants.CONTROL_INIT_WINDOW,
                meta = controlMeta,
            )
        } catch (_: CancellationException) {
            close()
            return
        } catch (e: HostRpcException) {
            closeWithEvent(RemoteDesktopBinaryInbound.Error(e))
            return
        } catch (e: Throwable) {
            closeWithEvent(
                RemoteDesktopBinaryInbound.Error(
                    HostRpcException("unavailable", e.message ?: "Failed to open rd/control"),
                ),
            )
            return
        }

        val controlClosed = synchronized(lock) {
            if (_closed) {
                true
            } else {
                controlStream = openedControl
                false
            }
        }
        if (controlClosed) {
            openedControl.cancel()
            return
        }

        // Start control reader & writer before opening `rd/video` so `session.ready` is processed immediately.
        registerJob(rdBinaryScope.launch { readControlLoop(openedControl, viewerRoute) })
        registerJob(rdBinaryScope.launch { writeControlLoop(openedControl) })

        if (isClosed) return

        // 2. Open `rd/video` SECOND on the exact same Data Lane (`initWindow = 1_048_576`).
        val openedVideo = try {
            attachedLane.openStream(
                target = LaneTarget.Plugin(
                    pluginId = RemoteDesktopBinaryConstants.PLUGIN_ID,
                    channel = RemoteDesktopBinaryConstants.VIDEO_CHANNEL,
                ),
                initWindow = RemoteDesktopBinaryConstants.VIDEO_INIT_WINDOW,
                meta = buildJsonObject { put("viewerId", viewerId) },
            )
        } catch (_: CancellationException) {
            close()
            return
        } catch (e: HostRpcException) {
            closeWithEvent(RemoteDesktopBinaryInbound.Error(e))
            return
        } catch (e: Throwable) {
            closeWithEvent(
                RemoteDesktopBinaryInbound.Error(
                    HostRpcException("unavailable", e.message ?: "Failed to open rd/video"),
                ),
            )
            return
        }

        val videoClosed = synchronized(lock) {
            if (_closed) {
                true
            } else {
                videoStream = openedVideo
                false
            }
        }
        if (videoClosed) {
            openedVideo.cancel()
            return
        }
        emit(RemoteDesktopBinaryInbound.PhaseChanged(RemoteDesktopBinaryInbound.Phase.LIVE, viewerRoute))

        registerJob(rdBinaryScope.launch { readVideoLoop(openedVideo, viewerRoute) })
    }

    private suspend fun readControlLoop(stream: MuxStream, routeKind: RemoteDesktopRouteKind) {
        val decoder = RemoteDesktopControlDecoder()
        for (event in stream.events) {
            if (isClosed) return
            when (event) {
                is MuxStreamEvent.Data -> {
                    val messages = try {
                        decoder.push(event.data)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        closeWithEvent(
                            RemoteDesktopBinaryInbound.Error(
                                HostRpcException(
                                    "internal",
                                    e.message?.ifBlank { null } ?: "Malformed rd/control frame",
                                ),
                            ),
                        )
                        return
                    }
                    stream.consume(event.data.size)
                    for (json in messages) {
                        val msg = RemoteDesktopHostToViewerControl.fromJson(json) ?: continue
                        if (msg is RemoteDesktopHostToViewerControl.SessionClosed) {
                            synchronized(lock) { receivedServerClose = true }
                        }
                        emit(RemoteDesktopBinaryInbound.Control(msg))
                    }
                }
                MuxStreamEvent.End -> continue
                is MuxStreamEvent.Closed -> {
                    closeOnStreamClosed(event.error, routeKind)
                    return
                }
            }
        }
    }

    private suspend fun writeControlLoop(stream: MuxStream) {
        for (message in outboundChannel) {
            if (isClosed || stream.isClosed) return
            val encoded = runCatching { RemoteDesktopBinaryCodec.encodeControlMessage(message.toJson()) }.getOrNull()
                ?: continue
            try {
                stream.write(encoded)
            } catch (_: Throwable) {
                return
            }
        }
    }

    private suspend fun readVideoLoop(stream: MuxStream, routeKind: RemoteDesktopRouteKind) {
        val decoder = RemoteDesktopVideoStreamDecoder()
        for (event in stream.events) {
            if (isClosed) return
            when (event) {
                is MuxStreamEvent.Data -> {
                    val packets = try {
                        decoder.push(event.data)
                    } catch (e: CancellationException) {
                        throw e
                    } catch (e: Throwable) {
                        closeWithEvent(
                            RemoteDesktopBinaryInbound.Error(
                                HostRpcException(
                                    "internal",
                                    e.message?.ifBlank { null } ?: "Malformed rd/video binary packet",
                                ),
                            ),
                        )
                        return
                    }
                    stream.consume(event.data.size)
                    for (packet in packets) {
                        emit(RemoteDesktopBinaryInbound.Video(packet))
                    }
                }
                MuxStreamEvent.End -> continue
                is MuxStreamEvent.Closed -> {
                    closeOnStreamClosed(event.error, routeKind)
                    return
                }
            }
        }
    }

    private fun emit(event: RemoteDesktopBinaryInbound) {
        if (isClosed) return
        eventChannel.trySend(event)
    }

    private fun registerJob(job: Job) {
        val cancelNow = synchronized(lock) {
            if (_closed) true else {
                jobs.add(job)
                false
            }
        }
        if (cancelNow) job.cancel()
    }

    private data class Teardown(
        val jobs: List<Job>,
        val control: MuxStream?,
        val video: MuxStream?,
        val lane: ClientDataLane?,
        val ownsLane: Boolean,
    )

    companion object {
        /** Opens a new binary Remote Desktop session against [via], strictly enforcing [DataLaneRelayPolicy.NO_COMMUNITY]. */
        fun open(
            via: RemoteChannel,
            params: RemoteDesktopBinaryOpenParams = RemoteDesktopBinaryOpenParams(),
        ): RemoteDesktopBinarySession {
            val session = RemoteDesktopBinarySession(generateViewerId())
            session.registerJob(rdBinaryScope.launch { session.runDial(via, params) })
            return session
        }

        /** Attaches a binary Remote Desktop session directly to an already-open [ClientDataLane]. */
        fun attach(
            lane: ClientDataLane,
            params: RemoteDesktopBinaryOpenParams = RemoteDesktopBinaryOpenParams(),
            ownsLane: Boolean = false,
        ): RemoteDesktopBinarySession {
            val session = RemoteDesktopBinarySession(generateViewerId())
            synchronized(session.lock) {
                session.lane = lane
                session.ownsLane = ownsLane
            }
            session.registerJob(rdBinaryScope.launch { session.runAttached(lane, params, ownsLane) })
            return session
        }

        fun buildControlMeta(viewerId: String, params: RemoteDesktopBinaryOpenParams): JsonObject {
            val map = LinkedHashMap<String, JsonElement>(8)
            map["viewerId"] = JsonPrimitive(viewerId)
            map["mode"] = JsonPrimitive(params.mode.rawValue)
            if (params.takeOver) map["takeOver"] = JsonPrimitive(true)
            params.quality?.let { map["quality"] = JsonPrimitive(it.rawValue) }
            params.codec?.let { map["codec"] = JsonPrimitive(it.rawValue) }
            params.displayIndex?.let { map["displayIndex"] = JsonPrimitive(it) }
            params.mapPrimaryModifier?.let { map["mapPrimaryModifier"] = JsonPrimitive(it) }
            params.localCursor?.let { map["localCursor"] = JsonPrimitive(it) }
            if (params.clipboard) map["clipboard"] = JsonPrimitive(true)
            return JsonObject(map)
        }

        /** Generates a 16-hex viewer identifier (`rd_<16 hex>`) matching the host's viewer ID format. */
        fun generateViewerId(): String = "rd_" + HexCodec.encode(CryptoPrimitives.randomBytes(8))

        private fun allowedRouteFor(reach: HostReach?, isOfficial: Boolean): RemoteDesktopRouteKind = when (reach) {
            is HostReach.Direct -> if (isPrivateDirectHost(reach.address.host)) {
                RemoteDesktopRouteKind.LAN_DIRECT
            } else {
                RemoteDesktopRouteKind.DIRECT
            }
            is HostReach.Relay -> when {
                reach.own == true -> RemoteDesktopRouteKind.OWN_RELAY
                isOfficial -> RemoteDesktopRouteKind.OFFICIAL_RELAY
                else -> RemoteDesktopRouteKind.DIRECT
            }
            else -> RemoteDesktopRouteKind.DIRECT
        }
    }
}

private val rdBinaryScope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
