package cn.sparkon.tutti.ui.composer

import android.Manifest
import android.content.Context
import android.content.pm.PackageManager
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.DocumentsContract
import android.provider.OpenableColumns
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.PickVisualMediaRequest
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.LiveRegionMode
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.liveRegion
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import androidx.core.graphics.scale
import coil.compose.AsyncImage
import coil.request.ImageRequest
import coil.size.Scale
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.session.computeInSampleSize
import cn.sparkon.tutti.ui.session.decodeImageDataUrl
import cn.sparkon.tutti.ui.session.isImageAttachment
import sh.kettu.kit.model.Attachment
import cn.sparkon.tutti.ui.common.readStreamAtMost
import sh.kettu.kit.remote.MAX_UPLOAD_BYTES
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.io.File
import java.io.InputStream
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID
import kotlin.math.floor
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

/** 单条消息允许携带的最大附件数，与桌面端和 iOS 端一致。 */
const val MAX_ATTACHMENTS_PER_MESSAGE: Int = 20

/** 单个上传附件的最大字节数（20 MB）。 */
const val MAX_ATTACHMENT_BYTES: Int = MAX_UPLOAD_BYTES

/** 单张图片长边上限（像素），与桌面端、iOS、HarmonyOS 一致。 */
internal const val IMAGE_MAX_SIDE_PX: Int = 2000

/** 单张图片上传前体积上限（3.75 MB，base64 后不超过 5 MB，兼容主流模型单图限制）。 */
internal const val IMAGE_MAX_BYTES: Int = 3_932_160

/** 图片循环缩小时允许的最小长边（像素），对齐缩略图尺寸。 */
private const val IMAGE_MIN_SIDE_PX: Int = 224

/** 文本文件内联阈值（256 KB），超过此大小主机端会以 resource_link 链接发送，不占 prompt 体积。 */
internal const val EMBED_TEXT_MAX_BYTES: Int = 256 * 1024

/** 单条消息内联正文与附件合计字节上限（20 MB），与主机端 PROMPT_BYTES 一致。 */
internal const val MAX_PROMPT_BYTES: Long = 20L * 1024L * 1024L

/** 除 `text/` 前缀外，主机端同样视为文本的 MIME 类型集合。 */
private val EXTRA_TEXT_MIME_TYPES: Set<String> = setOf(
    "application/json",
    "application/xml",
    "application/yaml",
    "application/toml",
    "application/sql",
    "application/x-sh",
    "image/svg+xml",
)

/** 模型可直接读取的原生图片 MIME 类型集合；其余栅格格式需先重编码。 */
internal val MODEL_IMAGE_MIME_TYPES: Set<String> = setOf(
    "image/png",
    "image/jpeg",
    "image/gif",
    "image/webp",
)

private const val DOCUMENT_DIRECTORY_MIME = "vnd.android.document/directory"
private const val IMAGE_TRANSCODE_JPEG_QUALITY = 90

/** 栅格图片边界与 EXIF 方向探测结果。 */
internal data class ImageBoundsInfo(
    val width: Int,
    val height: Int,
    val needsOrientationTransform: Boolean = false,
)

/** 判断 MIME 类型是否属于主机端认定的文本类型。 */
internal fun isTextAttachmentMimeType(mimeType: String?): Boolean {
    val normalized = mimeType?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() } ?: return false
    return normalized.startsWith("text/") || normalized in EXTRA_TEXT_MIME_TYPES
}

/** 按主机端 promptShare 同口径估算整条消息占用的内联字节数（大文件链接记为 0）。 */
internal fun estimatePromptBytes(promptText: String, attachments: List<Attachment>): Long {
    var total = promptText.toByteArray(Charsets.UTF_8).size.toLong()
    for (att in attachments) {
        val size = (att.size ?: 0).coerceAtLeast(0).toLong()
        total += when {
            att.type == "image" -> (size * 4L + 2L) / 3L
            att.type == "text" -> if (size <= EMBED_TEXT_MAX_BYTES) size else 0L
            att.type == "file" && isTextAttachmentMimeType(att.mimeType) && size <= EMBED_TEXT_MAX_BYTES -> size
            else -> 0L
        }
    }
    return total
}

/** Source picker mode used to enforce type rules and MIME fallbacks. */
enum class AttachmentPickMode {
    IMAGE,
    FILE,
}

/** Structured validation failure categories for picked attachments. */
enum class AttachmentFailureReason {
    TOO_LARGE,
    EMPTY,
    UNSUPPORTED_TYPE,
    UNREADABLE,
    LIMIT_EXCEEDED,
    OFFLINE,
}

/** Validation error carrying a user-facing localized message and failure category. */
class AttachmentValidationException(
    val reason: AttachmentFailureReason,
    val fileName: String,
    message: String,
) : IllegalStateException(message)

/** Batch capacity decision when adding multiple picked items to a composer draft. */
data class AttachmentBatchPlan<T>(
    val accepted: List<T>,
    val droppedCount: Int,
    val limitMessage: String?,
)

/**
 * Computes which picked items fit within [maxCount] given [existingCount] and [uploadingCount].
 * Keeps valid items up to the remaining room and emits a clear limit notice when truncated.
 */
internal fun <T> planAttachmentBatch(
    picked: List<T>,
    existingCount: Int,
    uploadingCount: Int = 0,
    maxCount: Int = MAX_ATTACHMENTS_PER_MESSAGE,
): AttachmentBatchPlan<T> {
    if (picked.isEmpty()) {
        return AttachmentBatchPlan(emptyList(), droppedCount = 0, limitMessage = null)
    }
    val used = (existingCount + uploadingCount).coerceAtLeast(0)
    val room = (maxCount - used).coerceAtLeast(0)
    if (room == 0) {
        return AttachmentBatchPlan(
            accepted = emptyList(),
            droppedCount = picked.size,
            limitMessage = KettuStrings.tf("Up to %lld attachments per message.", maxCount),
        )
    }
    if (picked.size <= room) {
        return AttachmentBatchPlan(
            accepted = picked,
            droppedCount = 0,
            limitMessage = null,
        )
    }
    return AttachmentBatchPlan(
        accepted = picked.take(room),
        droppedCount = picked.size - room,
        limitMessage = KettuStrings.tf(
            "Only the first %lld attachments were added (limit %lld).",
            room,
            maxCount,
        ),
    )
}

/** Formats one or more batch attachment failure messages into a concise user-facing summary. */
internal fun formatAttachmentBatchError(errors: List<String>): String? {
    val cleaned = errors.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
    if (cleaned.isEmpty()) return null
    if (cleaned.size == 1) return cleaned.first()
    val shown = cleaned.take(2).joinToString(" ")
    val remaining = cleaned.size - 2
    val detail = if (remaining > 0) {
        "$shown ${KettuStrings.tf("and %lld more", remaining)}"
    } else {
        shown
    }
    return KettuStrings.tf("%lld files couldn't be added: %@", cleaned.size, detail)
}

/** Validates URI metadata before reading bytes into memory so oversized or invalid picks fail fast. */
internal fun validatePickedAttachmentMetadata(
    fileName: String,
    reportedMime: String?,
    reportedSizeBytes: Long?,
    mode: AttachmentPickMode,
    maxBytes: Int = MAX_ATTACHMENT_BYTES,
) {
    val safeName = fileName.ifBlank { KettuStrings.t("Attachment") }
    val normalizedMime = reportedMime?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
    if (normalizedMime == DOCUMENT_DIRECTORY_MIME) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.UNSUPPORTED_TYPE,
            fileName = safeName,
            message = KettuStrings.tf("%@ is a folder and cannot be attached.", safeName),
        )
    }
    if (mode == AttachmentPickMode.IMAGE && normalizedMime != null) {
        val generic = normalizedMime == "application/octet-stream" ||
            normalizedMime == "*/*" ||
            normalizedMime.endsWith("/*")
        if (!generic && !normalizedMime.startsWith("image/")) {
            throw AttachmentValidationException(
                reason = AttachmentFailureReason.UNSUPPORTED_TYPE,
                fileName = safeName,
                message = KettuStrings.tf("%@ is not a supported image type.", safeName),
            )
        }
    }
    if (reportedSizeBytes != null && reportedSizeBytes > maxBytes.toLong()) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.TOO_LARGE,
            fileName = safeName,
            message = KettuStrings.tf("%@ exceeds the 20 MB limit.", safeName),
        )
    }
    if (reportedSizeBytes == 0L) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.EMPTY,
            fileName = safeName,
            message = KettuStrings.tf("%@ is empty.", safeName),
        )
    }
}

/**
 * 校验并规范化待上传附件的原始字节。
 * 对所有栅格图片（含原生 JPEG/PNG/WebP 及 HEIC/BMP 等非原生格式，排除 SVG）：
 * 若格式非模型原生支持、长边超过 2000px、体积超过 3.75 MB 或含非正常 EXIF 旋转，
 * 均自动按 EXIF 摆正并缩放压缩至模型与主机端安全上限内（透明图保留 PNG，不透明图转 JPEG）。
 */
internal fun preparePickedAttachmentBytes(
    bytes: ByteArray,
    reportedMime: String?,
    fileName: String,
    mode: AttachmentPickMode,
    maxBytes: Int = MAX_ATTACHMENT_BYTES,
    transcodeImageToJpeg: ((ByteArray) -> ByteArray?)? = null,
    inspectImageBounds: (ByteArray) -> ImageBoundsInfo? = ::decodeImageBounds,
    normalizeImage: (ByteArray) -> Pair<ByteArray, String>? = ::normalizeRasterImage,
): Triple<ByteArray, String, String> {
    val safeName = fileName.ifBlank { KettuStrings.t("Attachment") }
    if (bytes.isEmpty()) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.EMPTY,
            fileName = safeName,
            message = KettuStrings.tf("%@ is empty.", safeName),
        )
    }
    if (bytes.size > maxBytes) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.TOO_LARGE,
            fileName = safeName,
            message = KettuStrings.tf("%@ exceeds the 20 MB limit.", safeName),
        )
    }

    val fallbackMime = if (mode == AttachmentPickMode.IMAGE) {
        "image/png"
    } else {
        "application/octet-stream"
    }
    val resolvedMime = resolveAttachmentMimeType(
        bytes = bytes,
        reportedMime = reportedMime,
        fileName = safeName,
        fallbackMime = fallbackMime,
    )
    if (resolvedMime == DOCUMENT_DIRECTORY_MIME) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.UNSUPPORTED_TYPE,
            fileName = safeName,
            message = KettuStrings.tf("%@ is a folder and cannot be attached.", safeName),
        )
    }
    if (mode == AttachmentPickMode.IMAGE && !resolvedMime.startsWith("image/")) {
        throw AttachmentValidationException(
            reason = AttachmentFailureReason.UNSUPPORTED_TYPE,
            fileName = safeName,
            message = KettuStrings.tf("%@ is not a supported image type.", safeName),
        )
    }

    val isRasterImage = resolvedMime.startsWith("image/") && resolvedMime != "image/svg+xml"
    if (isRasterImage) {
        val isNative = resolvedMime in MODEL_IMAGE_MIME_TYPES
        val bounds = inspectImageBounds(bytes)
        val exceedsPixelLimit = bounds != null && max(bounds.width, bounds.height) > IMAGE_MAX_SIDE_PX
        val exceedsImageBytes = bytes.size > IMAGE_MAX_BYTES
        val needsOrientation = bounds?.needsOrientationTransform == true
        if (!isNative || exceedsPixelLimit || exceedsImageBytes || needsOrientation) {
            val encoded: Pair<ByteArray, String>? = if (transcodeImageToJpeg != null) {
                transcodeImageToJpeg(bytes)?.let { it to "image/jpeg" }
            } else {
                normalizeImage(bytes)
            }
            if (encoded == null) {
                if (!isNative) {
                    throw AttachmentValidationException(
                        reason = AttachmentFailureReason.UNSUPPORTED_TYPE,
                        fileName = safeName,
                        message = KettuStrings.tf("Unsupported image format: %@", safeName),
                    )
                }
                if (exceedsImageBytes) {
                    throw AttachmentValidationException(
                        reason = AttachmentFailureReason.TOO_LARGE,
                        fileName = safeName,
                        message = KettuStrings.t("This picture is too large to send, even scaled down."),
                    )
                }
                return Triple(bytes, resolvedMime, safeName)
            }
            val (converted, outMime) = encoded
            val imageLimit = min(maxBytes, IMAGE_MAX_BYTES)
            if (converted.isEmpty() || converted.size > imageLimit) {
                throw AttachmentValidationException(
                    reason = AttachmentFailureReason.TOO_LARGE,
                    fileName = safeName,
                    message = if (converted.size > maxBytes) {
                        KettuStrings.tf("%@ exceeds the 20 MB limit.", safeName)
                    } else {
                        KettuStrings.t("This picture is too large to send, even scaled down.")
                    },
                )
            }
            val outName = if (outMime == resolvedMime) {
                safeName
            } else {
                replaceImageExtension(safeName, outMime)
            }
            return Triple(converted, outMime, outName)
        }
    }

    return Triple(bytes, resolvedMime, safeName)
}

private fun replaceImageExtension(name: String, mimeType: String): String {
    val ext = when (mimeType) {
        "image/png" -> "png"
        else -> "jpg"
    }
    val dot = name.lastIndexOf('.')
    val stem = if (dot > 0) name.substring(0, dot) else name
    return "$stem.$ext"
}

/** 仅解码图片宽高与 EXIF 旋转标记，不分配整图像素内存。 */
private fun decodeImageBounds(bytes: ByteArray): ImageBoundsInfo? = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val width = bounds.outWidth
    val height = bounds.outHeight
    if (width <= 0 || height <= 0) return null
    val orientation = readImageExifOrientation(bytes)
    val needsTransform = orientation != ExifInterface.ORIENTATION_NORMAL &&
        orientation != ExifInterface.ORIENTATION_UNDEFINED
    ImageBoundsInfo(width = width, height = height, needsOrientationTransform = needsTransform)
}.getOrNull()

/** 读取图片 EXIF 方向，读取失败时回退为正常方向。 */
private fun readImageExifOrientation(bytes: ByteArray): Int = runCatching {
    ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
        ExifInterface.TAG_ORIENTATION,
        ExifInterface.ORIENTATION_NORMAL,
    )
}.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

/** 按 EXIF 方向将位图摆正，返回新位图或原位图。 */
private fun applyImageExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
    val matrix = Matrix()
    when (orientation) {
        ExifInterface.ORIENTATION_FLIP_HORIZONTAL -> matrix.setScale(-1f, 1f)
        ExifInterface.ORIENTATION_ROTATE_180 -> matrix.setRotate(180f)
        ExifInterface.ORIENTATION_FLIP_VERTICAL -> matrix.setScale(1f, -1f)
        ExifInterface.ORIENTATION_TRANSPOSE -> {
            matrix.setRotate(90f)
            matrix.postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_90 -> matrix.setRotate(90f)
        ExifInterface.ORIENTATION_TRANSVERSE -> {
            matrix.setRotate(270f)
            matrix.postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
        else -> return bitmap
    }
    return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
}

/** 检测位图是否存在半透明像素（用于决定保留 PNG 还是转为 JPEG）。 */
private fun bitmapHasTransparency(bitmap: Bitmap): Boolean {
    if (!bitmap.hasAlpha()) return false
    val width = bitmap.width
    val height = bitmap.height
    if (width <= 0 || height <= 0) return false
    val row = IntArray(width)
    for (y in 0 until height) {
        bitmap.getPixels(row, 0, width, 0, y, width, 1)
        for (pixel in row) {
            if ((pixel ushr 24) < 0xFF) return true
        }
    }
    return false
}

/**
 * 将栅格图片按 EXIF 摆正并缩放到 2000px / 3.75 MB 以内（与桌面端、iOS、HarmonyOS 一致）。
 * 含透明通道像素时编码为 PNG，否则编码为 JPEG（90 质量），若超体积则按 0.8 倍逐步缩边直到满足限制。
 */
private fun normalizeRasterImage(bytes: ByteArray): Pair<ByteArray, String>? = try {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    val rawWidth = bounds.outWidth
    val rawHeight = bounds.outHeight
    if (rawWidth <= 0 || rawHeight <= 0) {
        null
    } else {
        val sample = computeInSampleSize(rawWidth, rawHeight, IMAGE_MAX_SIDE_PX)
        val decodeOpts = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts)
        if (decoded == null) {
            null
        } else {
            val orientation = readImageExifOrientation(bytes)
            val oriented = applyImageExifOrientation(decoded, orientation)
            if (oriented !== decoded) decoded.recycle()

            var current = oriented
            try {
                var side = min(max(current.width, current.height), IMAGE_MAX_SIDE_PX)
                if (max(current.width, current.height) > side) {
                    val ratio = side.toFloat() / max(current.width, current.height).toFloat()
                    val targetW = (current.width * ratio).roundToInt().coerceAtLeast(1)
                    val targetH = (current.height * ratio).roundToInt().coerceAtLeast(1)
                    val resized = current.scale(targetW, targetH)
                    if (resized !== current) current.recycle()
                    current = resized
                }

                val transparent = bitmapHasTransparency(current)
                val format = if (transparent) Bitmap.CompressFormat.PNG else Bitmap.CompressFormat.JPEG
                val mimeType = if (transparent) "image/png" else "image/jpeg"
                val quality = if (transparent) 100 else IMAGE_TRANSCODE_JPEG_QUALITY

                var result: Pair<ByteArray, String>? = null
                while (true) {
                    val out = ByteArrayOutputStream()
                    if (!current.compress(format, quality, out)) break
                    val encoded = out.toByteArray()
                    if (encoded.size <= IMAGE_MAX_BYTES) {
                        result = encoded to mimeType
                        break
                    }

                    side = floor(max(current.width, current.height) * 0.8).toInt()
                    if (side < IMAGE_MIN_SIDE_PX) break
                    val ratio = side.toFloat() / max(current.width, current.height).toFloat()
                    val targetW = (current.width * ratio).roundToInt().coerceAtLeast(1)
                    val targetH = (current.height * ratio).roundToInt().coerceAtLeast(1)
                    val smaller = current.scale(targetW, targetH)
                    if (smaller !== current) current.recycle()
                    current = smaller
                }
                result
            } finally {
                if (!current.isRecycled) current.recycle()
            }
        }
    }
} catch (_: Throwable) {
    null
}

/** Reads and validates a single content URI selected by a photo or document picker. */
internal fun readUriAttachment(
    context: Context,
    uri: Uri,
    mode: AttachmentPickMode,
): Triple<ByteArray, String, String> {
    val resolver = context.contentResolver
    var name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "attachment"
    var reportedSize: Long? = null
    runCatching {
        resolver.query(
            uri,
            arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE),
            null,
            null,
            null,
        )?.use { cursor ->
            if (cursor.moveToFirst()) {
                val nameIdx = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameIdx >= 0) {
                    cursor.getString(nameIdx)?.takeIf { it.isNotBlank() }?.let { name = it }
                }
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    reportedSize = cursor.getLong(sizeIdx)
                }
            }
        }
    }
    val reportedMime = runCatching { resolver.getType(uri) }.getOrNull()
    val effectiveMime = if (reportedMime == null && DocumentsContract.isTreeUri(uri)) {
        DOCUMENT_DIRECTORY_MIME
    } else {
        reportedMime
    }
    validatePickedAttachmentMetadata(
        fileName = name,
        reportedMime = effectiveMime,
        reportedSizeBytes = reportedSize,
        mode = mode,
    )

    val stream = runCatching { resolver.openInputStream(uri) }.getOrNull()
        ?: throw AttachmentValidationException(
            reason = AttachmentFailureReason.UNREADABLE,
            fileName = name,
            message = KettuStrings.tf("Cannot read %@.", name),
        )
    val bytes = stream.use { input ->
        try {
            readBoundedBytes(input, MAX_ATTACHMENT_BYTES)
        } catch (err: IllegalStateException) {
            throw AttachmentValidationException(
                reason = AttachmentFailureReason.TOO_LARGE,
                fileName = name,
                message = KettuStrings.tf("%@ exceeds the 20 MB limit.", name),
            )
        }
    }
    return preparePickedAttachmentBytes(
        bytes = bytes,
        reportedMime = effectiveMime,
        fileName = name,
        mode = mode,
    )
}

/** Reads up to [maxBytes] from [input], throwing before buffering unbounded data in memory. */
internal fun readBoundedBytes(input: InputStream, maxBytes: Int): ByteArray =
    readStreamAtMost(input, maxBytes)
        ?: throw IllegalStateException(KettuStrings.t("Attachment exceeds the 20 MB limit."))

/**
 * Resolves the attachment MIME type using magic bytes for model-supported image formats
 * (PNG, JPEG, GIF, WebP), falling back to [reportedMime], file extension, and [fallbackMime].
 */
internal fun resolveAttachmentMimeType(
    bytes: ByteArray,
    reportedMime: String?,
    fileName: String,
    fallbackMime: String,
): String {
    val sniffedImage = sniffImageMimeType(bytes)
    val normalizedReported = reportedMime?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
    val genericReported = normalizedReported == null ||
        normalizedReported == "application/octet-stream" ||
        normalizedReported == "*/*" ||
        normalizedReported.endsWith("/*")

    if (sniffedImage != null && (genericReported || normalizedReported.startsWith("image/"))) {
        return sniffedImage
    }
    if (!genericReported) {
        return normalizedReported!!
    }
    val byExtension = when (fileName.substringAfterLast('.', "").lowercase(Locale.ROOT)) {
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "heic" -> "image/heic"
        "heif" -> "image/heif"
        "bmp" -> "image/bmp"
        "avif" -> "image/avif"
        "svg" -> "image/svg+xml"
        "pdf" -> "application/pdf"
        "txt", "log" -> "text/plain"
        "md", "markdown" -> "text/markdown"
        "json" -> "application/json"
        "csv" -> "text/csv"
        "xml" -> "application/xml"
        "yaml", "yml" -> "application/yaml"
        else -> null
    }
    return byExtension ?: fallbackMime
}

private fun sniffImageMimeType(bytes: ByteArray): String? {
    // PNG: 89 50 4E 47 0D 0A 1A 0A
    if (bytes.size >= 8 &&
        bytes[0] == 0x89.toByte() &&
        bytes[1] == 0x50.toByte() &&
        bytes[2] == 0x4E.toByte() &&
        bytes[3] == 0x47.toByte() &&
        bytes[4] == 0x0D.toByte() &&
        bytes[5] == 0x0A.toByte() &&
        bytes[6] == 0x1A.toByte() &&
        bytes[7] == 0x0A.toByte()
    ) {
        return "image/png"
    }
    // JPEG: FF D8 FF
    if (bytes.size >= 3 &&
        bytes[0] == 0xFF.toByte() &&
        bytes[1] == 0xD8.toByte() &&
        bytes[2] == 0xFF.toByte()
    ) {
        return "image/jpeg"
    }
    // GIF: GIF87a / GIF89a
    if (bytes.size >= 6 &&
        bytes[0] == 'G'.code.toByte() &&
        bytes[1] == 'I'.code.toByte() &&
        bytes[2] == 'F'.code.toByte() &&
        bytes[3] == '8'.code.toByte() &&
        (bytes[4] == '7'.code.toByte() || bytes[4] == '9'.code.toByte()) &&
        bytes[5] == 'a'.code.toByte()
    ) {
        return "image/gif"
    }
    // WebP: RIFF....WEBP
    if (bytes.size >= 12 &&
        bytes[0] == 'R'.code.toByte() &&
        bytes[1] == 'I'.code.toByte() &&
        bytes[2] == 'F'.code.toByte() &&
        bytes[3] == 'F'.code.toByte() &&
        bytes[8] == 'W'.code.toByte() &&
        bytes[9] == 'E'.code.toByte() &&
        bytes[10] == 'B'.code.toByte() &&
        bytes[11] == 'P'.code.toByte()
    ) {
        return "image/webp"
    }
    return null
}

/** Formats a byte count into a compact label (e.g., "1.4 MB", "240 KB") for file cards. */
internal fun formatAttachmentSize(bytes: Int?): String? {
    if (bytes == null || bytes < 0) return null
    return when {
        bytes >= 1024 * 1024 -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
        bytes >= 1024 -> String.format(Locale.US, "%.0f KB", bytes / 1024.0)
        else -> "$bytes B"
    }
}

// ============================================================================
// Multi-select system photo & document picker launcher wrapper
// ============================================================================

/** Handle returned by [rememberMultiAttachmentPickers] to launch multi-select pickers safely. */
internal class MultiAttachmentPickers(
    val pickImages: () -> Unit,
    val pickFiles: () -> Unit,
)

/**
 * Registers multi-select Android photo (`PickMultipleVisualMedia`) and file
 * (`OpenMultipleDocuments`) launchers shared by regular sessions and Bot conversations.
 */
@Composable
internal fun rememberMultiAttachmentPickers(
    onImagesPicked: (List<Uri>) -> Unit,
    onFilesPicked: (List<Uri>) -> Unit,
    onLauncherUnavailable: (String) -> Unit = {},
): MultiAttachmentPickers {
    val imagePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.PickMultipleVisualMedia(MAX_ATTACHMENTS_PER_MESSAGE),
    ) { uris ->
        if (uris.isNotEmpty()) onImagesPicked(uris)
    }
    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenMultipleDocuments(),
    ) { uris ->
        if (uris.isNotEmpty()) onFilesPicked(uris)
    }

    return remember(imagePicker, filePicker, onLauncherUnavailable) {
        MultiAttachmentPickers(
            pickImages = {
                runCatching {
                    imagePicker.launch(
                        PickVisualMediaRequest(ActivityResultContracts.PickVisualMedia.ImageOnly),
                    )
                }.onFailure {
                    onLauncherUnavailable(
                        KettuStrings.t("No attachment picker is available on this device."),
                    )
                }
            },
            pickFiles = {
                runCatching {
                    filePicker.launch(arrayOf("*/*"))
                }.onFailure {
                    onLauncherUnavailable(
                        KettuStrings.t("No attachment picker is available on this device."),
                    )
                }
            },
        )
    }
}

private const val CAMERA_CAPTURE_FOLDER = "camera-captures"
private const val CAMERA_CAPTURE_STALE_MS = 24L * 60L * 60L * 1000L

/** Handle returned by [rememberCameraAttachmentPicker] to capture a photo safely. */
internal class CameraAttachmentPicker(
    val isAvailable: Boolean,
    val capturePhoto: () -> Unit,
)

/** Creates an isolated temporary JPEG destination for `TakePicture` and prunes stale captures. */
internal fun prepareCameraCaptureFile(
    cacheDir: File,
    nowMs: Long = System.currentTimeMillis(),
): File {
    val root = File(cacheDir, CAMERA_CAPTURE_FOLDER)
    root.listFiles()?.forEach { child ->
        if (nowMs - child.lastModified() > CAMERA_CAPTURE_STALE_MS) {
            child.deleteRecursively()
        }
    }
    val folder = File(root, UUID.randomUUID().toString())
    folder.mkdirs()
    val stamp = SimpleDateFormat("yyyyMMdd_HHmmss", Locale.US).format(Date(nowMs))
    return File(folder, "IMG_$stamp.jpg")
}

/** Deletes a temporary camera capture folder only when it resides inside the managed cache root. */
internal fun discardCameraCaptureFile(cacheDir: File, file: File) {
    val folder = file.parentFile ?: return
    val rootPrefix = File(cacheDir, CAMERA_CAPTURE_FOLDER).canonicalPath + File.separator
    if (folder.canonicalPath.startsWith(rootPrefix)) {
        folder.deleteRecursively()
    }
}

/**
 * Registers `CAMERA` runtime permission and `TakePicture` launchers backed by `FileProvider`.
 * Invokes [onPhotoCaptured] with the captured content [Uri] and a cleanup callback that deletes
 * the temporary capture folder once the caller has finished reading it.
 */
@Composable
internal fun rememberCameraAttachmentPicker(
    onPhotoCaptured: (uri: Uri, cleanup: () -> Unit) -> Unit,
    onError: (String) -> Unit = {},
): CameraAttachmentPicker {
    val context = LocalContext.current
    val appContext = context.applicationContext
    val hasCamera = remember(context) {
        context.packageManager.hasSystemFeature(PackageManager.FEATURE_CAMERA_ANY)
    }
    val latestOnCaptured by rememberUpdatedState(onPhotoCaptured)
    val latestOnError by rememberUpdatedState(onError)
    var pendingCapture by remember { mutableStateOf<Pair<File, Uri>?>(null) }

    val takePictureLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.TakePicture(),
    ) { saved ->
        val capture = pendingCapture
        pendingCapture = null
        if (capture == null) return@rememberLauncherForActivityResult
        val (file, uri) = capture
        if (saved && file.exists() && file.length() > 0L) {
            latestOnCaptured(uri) { discardCameraCaptureFile(appContext.cacheDir, file) }
        } else {
            discardCameraCaptureFile(appContext.cacheDir, file)
        }
    }

    fun launchCameraNow() {
        val photoFile = runCatching { prepareCameraCaptureFile(appContext.cacheDir) }.getOrElse {
            latestOnError(KettuStrings.t("Camera is not available on this device."))
            return
        }
        val uri = runCatching {
            FileProvider.getUriForFile(appContext, "${appContext.packageName}.fileprovider", photoFile)
        }.getOrElse {
            discardCameraCaptureFile(appContext.cacheDir, photoFile)
            latestOnError(KettuStrings.t("Camera is not available on this device."))
            return
        }
        pendingCapture = photoFile to uri
        runCatching {
            takePictureLauncher.launch(uri)
        }.onFailure {
            pendingCapture = null
            discardCameraCaptureFile(appContext.cacheDir, photoFile)
            latestOnError(KettuStrings.t("Camera is not available on this device."))
        }
    }

    val permissionLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.RequestPermission(),
    ) { granted ->
        if (granted) {
            launchCameraNow()
        } else {
            latestOnError(KettuStrings.t("Camera access is needed to take a photo."))
        }
    }

    DisposableEffect(appContext) {
        onDispose {
            val stale = pendingCapture
            pendingCapture = null
            if (stale != null) {
                discardCameraCaptureFile(appContext.cacheDir, stale.first)
            }
        }
    }

    return remember(hasCamera, takePictureLauncher, permissionLauncher, appContext) {
        CameraAttachmentPicker(
            isAvailable = hasCamera,
            capturePhoto = {
                if (!hasCamera) {
                    latestOnError(KettuStrings.t("Camera is not available on this device."))
                    return@CameraAttachmentPicker
                }
                val granted = ContextCompat.checkSelfPermission(
                    context,
                    Manifest.permission.CAMERA,
                ) == PackageManager.PERMISSION_GRANTED
                if (granted) {
                    launchCameraNow()
                } else {
                    permissionLauncher.launch(Manifest.permission.CAMERA)
                }
            },
        )
    }
}

// ============================================================================
// Shared attachment preview strip (thumbnail cards, file cards, progress, errors)
// ============================================================================

/**
 * Renders selected image thumbnails and file cards above a composer text field, with per-item
 * remove buttons, upload progress, and dismissible validation/upload error notices.
 */
@Composable
internal fun ComposerAttachmentCardsStrip(
    attachments: List<Attachment>,
    uploadingCount: Int,
    errors: List<String>,
    onRemoveAttachment: (String) -> Unit,
    onDismissErrors: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val hasCards = attachments.isNotEmpty() || uploadingCount > 0
    val errorSummary = remember(errors) { formatAttachmentBatchError(errors) }
    if (!hasCards && errorSummary == null) return

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        if (hasCards) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.Bottom,
            ) {
                attachments.forEach { att ->
                    if (att.isImageAttachment()) {
                        ImageAttachmentCard(
                            attachment = att,
                            onRemove = { onRemoveAttachment(att.id) },
                        )
                    } else {
                        FileAttachmentCard(
                            attachment = att,
                            onRemove = { onRemoveAttachment(att.id) },
                        )
                    }
                }
                if (uploadingCount > 0) {
                    UploadingAttachmentCard(count = uploadingCount)
                }
            }
        }
        if (errorSummary != null) {
            AttachmentErrorNotice(
                message = errorSummary,
                onDismiss = onDismissErrors,
            )
        }
    }
}

@Composable
private fun ImageAttachmentCard(
    attachment: Attachment,
    onRemove: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val density = LocalDensity.current
    val thumbBytes = remember(attachment.id, attachment.thumb) { decodeImageDataUrl(attachment.thumb) }
    val cardSize = 58.dp
    val targetPx = remember(cardSize, density) { with(density) { cardSize.roundToPx().coerceAtLeast(1) } }
    val cardShape = RoundedCornerShape(12.dp)

    Box(modifier = Modifier.size(64.dp)) {
        Box(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .size(cardSize)
                .clip(cardShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, cardShape),
            contentAlignment = Alignment.Center,
        ) {
            if (thumbBytes != null) {
                val request = remember(context, thumbBytes, attachment.id, targetPx) {
                    ImageRequest.Builder(context)
                        .data(thumbBytes)
                        .memoryCacheKey("composer-att:${attachment.id}")
                        .size(targetPx, targetPx)
                        .scale(Scale.FILL)
                        .crossfade(false)
                        .build()
                }
                AsyncImage(
                    model = request,
                    contentDescription = attachment.name,
                    contentScale = ContentScale.Crop,
                    modifier = Modifier.fillMaxSize(),
                )
            } else {
                Column(
                    modifier = Modifier.padding(4.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Image, size = 18.dp, tint = colors.ink2)
                    Text(
                        text = attachment.name,
                        style = KettuType.tag.copy(fontSize = 10.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        textAlign = TextAlign.Center,
                    )
                }
            }
        }

        AttachmentRemoveButton(
            name = attachment.name,
            onRemove = onRemove,
            modifier = Modifier.align(Alignment.TopEnd),
        )
    }
}

@Composable
private fun FileAttachmentCard(
    attachment: Attachment,
    onRemove: () -> Unit,
) {
    val colors = Palette.colors
    val cardShape = RoundedCornerShape(12.dp)
    val ext = remember(attachment.name) {
        attachment.name.substringAfterLast('.', "")
            .takeIf { it.isNotBlank() && it.length <= 6 && it != attachment.name }
            ?.uppercase(Locale.ROOT)
    }
    val sizeText = remember(attachment.size) { formatAttachmentSize(attachment.size) }
    val subtitle = remember(ext, sizeText) {
        listOfNotNull(ext, sizeText).joinToString(" · ")
    }

    Box(
        modifier = Modifier
            .height(64.dp)
            .widthIn(min = 132.dp, max = 196.dp),
    ) {
        Row(
            modifier = Modifier
                .align(Alignment.BottomStart)
                .padding(top = 6.dp, end = 6.dp)
                .height(58.dp)
                .clip(cardShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, cardShape)
                .padding(horizontal = 9.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.composerCard),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = if (attachment.type == "text") KettuIcon.File else KettuIcon.Attach,
                    size = 16.dp,
                    tint = colors.ink2,
                )
            }
            Column(
                modifier = Modifier.weight(1f, fill = false),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = attachment.name,
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = if (subtitle.isEmpty()) 2 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (subtitle.isNotEmpty()) {
                    Text(
                        text = subtitle,
                        style = KettuType.tag.copy(fontSize = 10.5.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        AttachmentRemoveButton(
            name = attachment.name,
            onRemove = onRemove,
            modifier = Modifier.align(Alignment.TopEnd),
        )
    }
}

@Composable
private fun UploadingAttachmentCard(count: Int) {
    val colors = Palette.colors
    val cardShape = RoundedCornerShape(12.dp)
    val label = if (count > 1) {
        KettuStrings.tf("Uploading %lld…", count)
    } else {
        KettuStrings.t("Uploading…")
    }
    Box(
        modifier = Modifier
            .height(64.dp)
            .padding(top = 6.dp),
        contentAlignment = Alignment.BottomStart,
    ) {
        Row(
            modifier = Modifier
                .height(58.dp)
                .clip(cardShape)
                .background(colors.subtle)
                .border(0.5.dp, colors.line, cardShape)
                .padding(horizontal = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            DotMatrix(
                size = 14.dp,
                color = colors.fox,
                animated = true,
            )
            Text(
                text = label,
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                maxLines = 1,
            )
        }
    }
}

@Composable
private fun AttachmentRemoveButton(
    name: String,
    onRemove: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val removeLabel = KettuStrings.tf("Remove %@", name)
    Box(
        modifier = modifier
            .size(28.dp)
            .semantics {
                contentDescription = removeLabel
                role = Role.Button
            }
            .clip(CircleShape)
            .clickable(onClick = onRemove),
        contentAlignment = Alignment.TopEnd,
    ) {
        Box(
            modifier = Modifier
                .size(20.dp)
                .clip(CircleShape)
                .background(colors.card)
                .border(0.5.dp, colors.lineStrong, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Close, size = 11.dp, tint = colors.ink)
        }
    }
}

/** Over a draft whose send got no answer: it may have arrived, and stays until the computer says so. */
@Composable
internal fun UnsureSendNotice(words: String, modifier: Modifier = Modifier) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.warningTint)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 10.dp, vertical = 7.dp)
            .semantics(mergeDescendants = true) { liveRegion = LiveRegionMode.Polite },
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(icon = KettuIcon.AlertCircle, size = 14.dp, tint = colors.warning)
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = KettuStrings.t("Not sure it arrived"),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
            Text(text = words, style = KettuType.tag, color = colors.ink2)
        }
    }
}

@Composable
private fun AttachmentErrorNotice(
    message: String,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    val dismissLabel = KettuStrings.t("Dismiss")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.dangerTint)
            .border(0.5.dp, colors.dangerStrong.copy(alpha = 0.28f), shape)
            .padding(start = 10.dp, end = 6.dp, top = 7.dp, bottom = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(icon = KettuIcon.AlertCircle, size = 14.dp, tint = colors.dangerStrong)
        SelectionContainer(modifier = Modifier.weight(1f)) {
            Text(
                text = message,
                style = KettuType.tag,
                color = colors.dangerStrong,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Box(
            modifier = Modifier
                .size(26.dp)
                .semantics {
                    contentDescription = dismissLabel
                    role = Role.Button
                }
                .clip(CircleShape)
                .clickable(onClick = onDismiss),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Close, size = 12.dp, tint = colors.dangerStrong)
        }
    }
}
