package cn.sparkon.tutti.system

import android.content.Context
import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.Matrix
import android.media.ExifInterface
import android.net.Uri
import android.provider.OpenableColumns
import androidx.core.graphics.scale
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.composer.readBoundedBytes
import java.io.ByteArrayInputStream
import java.io.ByteArrayOutputStream
import java.util.Locale
import java.util.UUID
import kotlin.math.max
import kotlin.math.roundToInt

/** Maximum screenshots that can be attached to a single Android problem report. */
const val MAX_REPORT_SCREENSHOTS: Int = 4

/** Maximum pixel length of the longer edge after resizing a report screenshot. */
const val MAX_REPORT_SCREENSHOT_LONG_EDGE_PX: Int = 1920

/** Maximum compressed byte size for a single report screenshot attachment (2 MB). */
const val MAX_REPORT_SCREENSHOT_BYTES: Int = 2 * 1024 * 1024

/** Hard upper bound when streaming raw input bytes before decoding to avoid OOM spikes. */
internal const val MAX_REPORT_SCREENSHOT_RAW_INPUT_BYTES: Int = 30 * 1024 * 1024

/** Maximum edge length for in-memory strip thumbnails to keep scrolling smooth. */
internal const val REPORT_SCREENSHOT_THUMB_MAX_EDGE_PX: Int = 360

/** Minimum long edge allowed when stepping down resolution for very dense images. */
private const val MIN_REPORT_SCREENSHOT_FALLBACK_EDGE_PX: Int = 480

/** Descending JPEG quality ladder tried before stepping down resolution. */
internal val REPORT_JPEG_QUALITY_STEPS: IntArray = intArrayOf(85, 76, 66, 56, 46)

/** Compressed screenshot entry ready to be packed into the diagnostic ZIP archive. */
data class DiagnosticScreenshot(
    val fileExtension: String,
    val bytes: ByteArray,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is DiagnosticScreenshot) return false
        return fileExtension == other.fileExtension && bytes.contentEquals(other.bytes)
    }

    override fun hashCode(): Int {
        var result = fileExtension.hashCode()
        result = 31 * result + bytes.contentHashCode()
        return result
    }
}

/** Processed screenshot kept in report form state for thumbnails, preview, and ZIP packing. */
data class ReportScreenshotAttachment(
    val id: String,
    val sourceUri: String,
    val displayName: String,
    val mimeType: String,
    val fileExtension: String,
    val bytes: ByteArray,
    val thumbnailBytes: ByteArray,
    val width: Int,
    val height: Int,
) {
    val sizeBytes: Int get() = bytes.size

    fun toDiagnosticScreenshot(): DiagnosticScreenshot = DiagnosticScreenshot(
        fileExtension = fileExtension,
        bytes = bytes,
    )

    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is ReportScreenshotAttachment) return false
        return id == other.id &&
            sourceUri == other.sourceUri &&
            displayName == other.displayName &&
            mimeType == other.mimeType &&
            fileExtension == other.fileExtension &&
            width == other.width &&
            height == other.height &&
            bytes.contentEquals(other.bytes) &&
            thumbnailBytes.contentEquals(other.thumbnailBytes)
    }

    override fun hashCode(): Int {
        var result = id.hashCode()
        result = 31 * result + sourceUri.hashCode()
        result = 31 * result + displayName.hashCode()
        result = 31 * result + mimeType.hashCode()
        result = 31 * result + fileExtension.hashCode()
        result = 31 * result + width
        result = 31 * result + height
        result = 31 * result + bytes.contentHashCode()
        result = 31 * result + thumbnailBytes.contentHashCode()
        return result
    }
}

/** Structured failure modes when reading, decoding, or compressing a selected screenshot. */
enum class ReportScreenshotError {
    UNREADABLE,
    EMPTY,
    CORRUPTED,
    TOO_LARGE,
    OUT_OF_MEMORY,
}

/** Exception thrown by screenshot loading/compression with a classified [error] cause. */
class ReportScreenshotException(
    val error: ReportScreenshotError,
    cause: Throwable? = null,
) : IllegalStateException(error.name, cause)

/**
 * Activity Result picker strategy derived from the number of remaining screenshot slots.
 * `PickMultipleVisualMedia` throws if `maxItems < 2`, so a single remaining slot routes to `PickVisualMedia`.
 */
internal sealed interface ScreenshotPickerMode {
    data object None : ScreenshotPickerMode
    data object Single : ScreenshotPickerMode
    data class Multiple(val maxItems: Int) : ScreenshotPickerMode {
        init {
            require(maxItems >= 2) { "PickMultipleVisualMedia requires maxItems >= 2, got $maxItems" }
        }
    }
}

/** Deduplicated and capacity-bounded selection batch from a photo picker callback. */
internal data class ScreenshotSelectionPlan(
    val acceptedUris: List<String>,
    val duplicateCount: Int,
    val truncatedCount: Int,
)

/** Pixel dimensions after proportional scaling. */
internal data class ImageDimensions(
    val width: Int,
    val height: Int,
)

/** Result returned by [encodeReportScreenshotWithinLimit]. */
internal data class EncodedReportScreenshot(
    val bytes: ByteArray,
    val mimeType: String,
    val fileExtension: String,
    val width: Int,
    val height: Int,
) {
    override fun equals(other: Any?): Boolean {
        if (this === other) return true
        if (other !is EncodedReportScreenshot) return false
        return mimeType == other.mimeType &&
            fileExtension == other.fileExtension &&
            width == other.width &&
            height == other.height &&
            bytes.contentEquals(other.bytes)
    }

    override fun hashCode(): Int {
        var result = mimeType.hashCode()
        result = 31 * result + fileExtension.hashCode()
        result = 31 * result + width
        result = 31 * result + height
        result = 31 * result + bytes.contentHashCode()
        return result
    }
}

/** Returns how many additional screenshots can still be attached. */
internal fun remainingScreenshotSlots(
    attachedCount: Int,
    loadingCount: Int = 0,
    maxCount: Int = MAX_REPORT_SCREENSHOTS,
): Int {
    val safeMax = maxCount.coerceAtLeast(0)
    val used = attachedCount.coerceAtLeast(0) + loadingCount.coerceAtLeast(0)
    return (safeMax - used).coerceAtLeast(0)
}

/**
 * Resolves the zero-permission photo picker contract mode for the current slot occupancy.
 * Uses [ScreenshotPickerMode.Single] when only 1 slot remains so `PickMultipleVisualMedia`
 * is always invoked with `maxItems >= 2`.
 */
internal fun resolveScreenshotPickerMode(
    attachedCount: Int,
    loadingCount: Int = 0,
    maxCount: Int = MAX_REPORT_SCREENSHOTS,
): ScreenshotPickerMode {
    val remaining = remainingScreenshotSlots(attachedCount, loadingCount, maxCount)
    return when {
        remaining <= 0 -> ScreenshotPickerMode.None
        remaining == 1 -> ScreenshotPickerMode.Single
        else -> ScreenshotPickerMode.Multiple(remaining)
    }
}

/**
 * Deduplicates picked URIs against [existingUris] (and within [pickedUris] itself) and caps the
 * accepted list to the remaining screenshot slots derived from [occupiedCount].
 */
internal fun planReportScreenshotSelection(
    pickedUris: List<String>,
    existingUris: Set<String>,
    occupiedCount: Int = existingUris.size,
    maxCount: Int = MAX_REPORT_SCREENSHOTS,
): ScreenshotSelectionPlan {
    if (pickedUris.isEmpty()) {
        return ScreenshotSelectionPlan(emptyList(), duplicateCount = 0, truncatedCount = 0)
    }
    val seen = HashSet<String>(existingUris.size + pickedUris.size).apply {
        addAll(existingUris)
    }
    val uniqueFresh = mutableListOf<String>()
    var duplicateCount = 0
    for (raw in pickedUris) {
        val uri = raw.trim()
        if (uri.isEmpty()) continue
        if (!seen.add(uri)) {
            duplicateCount += 1
        } else {
            uniqueFresh += uri
        }
    }
    val remaining = remainingScreenshotSlots(attachedCount = occupiedCount, loadingCount = 0, maxCount = maxCount)
    if (remaining == 0) {
        return ScreenshotSelectionPlan(
            acceptedUris = emptyList(),
            duplicateCount = duplicateCount,
            truncatedCount = uniqueFresh.size,
        )
    }
    if (uniqueFresh.size <= remaining) {
        return ScreenshotSelectionPlan(
            acceptedUris = uniqueFresh,
            duplicateCount = duplicateCount,
            truncatedCount = 0,
        )
    }
    return ScreenshotSelectionPlan(
        acceptedUris = uniqueFresh.take(remaining),
        duplicateCount = duplicateCount,
        truncatedCount = uniqueFresh.size - remaining,
    )
}

/** Removes the screenshot with [id] while preserving the order of remaining screenshots. */
internal fun removeReportScreenshot(
    current: List<ReportScreenshotAttachment>,
    id: String,
): List<ReportScreenshotAttachment> = current.filterNot { it.id == id }

/** Normalizes a screenshot file extension to a safe backend-friendly lowercase token (`png` or `jpg`). */
internal fun normalizeReportScreenshotExtension(extension: String): String =
    when (extension.trim().lowercase(Locale.ROOT)) {
        "png" -> "png"
        "jpg", "jpeg" -> "jpg"
        else -> "jpg"
    }

/**
 * Builds the relative ZIP entry path for screenshot [index] (`0`-based), matching Kettu's
 * problem report directory convention (`screenshots/screenshot-1.png`, etc.).
 */
internal fun reportScreenshotEntryPath(index: Int, extension: String): String {
    require(index >= 0) { "Screenshot index must be non-negative: $index" }
    val ext = normalizeReportScreenshotExtension(extension)
    return "screenshots/screenshot-${index + 1}.$ext"
}

/** Computes target dimensions so the longer edge is at most [maxLongEdge] while preserving aspect ratio. */
internal fun computeScaledDimensions(
    width: Int,
    height: Int,
    maxLongEdge: Int = MAX_REPORT_SCREENSHOT_LONG_EDGE_PX,
): ImageDimensions {
    require(width > 0 && height > 0 && maxLongEdge > 0) {
        "Dimensions and maxLongEdge must be positive (width=$width, height=$height, maxLongEdge=$maxLongEdge)"
    }
    val longEdge = max(width, height)
    if (longEdge <= maxLongEdge) return ImageDimensions(width, height)
    val scale = maxLongEdge.toDouble() / longEdge.toDouble()
    return ImageDimensions(
        width = (width * scale).roundToInt().coerceAtLeast(1),
        height = (height * scale).roundToInt().coerceAtLeast(1),
    )
}

/** Computes a power-of-two `inSampleSize` so full decode stays comfortably bounded before exact scaling. */
internal fun computeReportScreenshotSampleSize(
    width: Int,
    height: Int,
    maxLongEdge: Int = MAX_REPORT_SCREENSHOT_LONG_EDGE_PX,
): Int {
    if (width <= 0 || height <= 0 || maxLongEdge <= 0) return 1
    val longEdge = max(width, height)
    var sample = 1
    while (longEdge / (sample * 2) >= maxLongEdge) {
        sample *= 2
    }
    return sample
}

/** Checks whether [bytes] begins with the standard 8-byte PNG signature. */
internal fun isPngMagic(bytes: ByteArray): Boolean =
    bytes.size >= 8 &&
        bytes[0] == 0x89.toByte() &&
        bytes[1] == 0x50.toByte() &&
        bytes[2] == 0x4E.toByte() &&
        bytes[3] == 0x47.toByte() &&
        bytes[4] == 0x0D.toByte() &&
        bytes[5] == 0x0A.toByte() &&
        bytes[6] == 0x1A.toByte() &&
        bytes[7] == 0x0A.toByte()

/**
 * Resizes and compresses a decoded image so its longer edge is at most [maxLongEdgePx] and its
 * encoded payload is at most [maxBytes].
 *
 * When [preferPng] is true (typical for Android system screenshots), PNG is tried first so crisp
 * UI text stays lossless when it fits within [maxBytes]; otherwise it falls back to progressive
 * JPEG quality levels and, if still oversized, additional downscaling steps.
 */
internal fun encodeReportScreenshotWithinLimit(
    width: Int,
    height: Int,
    preferPng: Boolean,
    maxLongEdgePx: Int = MAX_REPORT_SCREENSHOT_LONG_EDGE_PX,
    maxBytes: Int = MAX_REPORT_SCREENSHOT_BYTES,
    qualitySteps: IntArray = REPORT_JPEG_QUALITY_STEPS,
    encodePng: (targetWidth: Int, targetHeight: Int) -> ByteArray?,
    encodeJpeg: (targetWidth: Int, targetHeight: Int, quality: Int) -> ByteArray?,
): EncodedReportScreenshot {
    if (width <= 0 || height <= 0) {
        throw ReportScreenshotException(ReportScreenshotError.CORRUPTED)
    }

    val initial = computeScaledDimensions(width, height, maxLongEdgePx)
    var producedAnyValidBytes = false

    if (preferPng) {
        val pngBytes = encodePng(initial.width, initial.height)
        if (pngBytes != null && pngBytes.isNotEmpty()) {
            producedAnyValidBytes = true
            if (pngBytes.size <= maxBytes) {
                return EncodedReportScreenshot(
                    bytes = pngBytes,
                    mimeType = "image/png",
                    fileExtension = "png",
                    width = initial.width,
                    height = initial.height,
                )
            }
        }
    }

    var currentEdge = max(initial.width, initial.height)
    repeat(5) { step ->
        val target = computeScaledDimensions(width, height, currentEdge)
        for (quality in qualitySteps) {
            val jpegBytes = encodeJpeg(target.width, target.height, quality)
            if (jpegBytes != null && jpegBytes.isNotEmpty()) {
                producedAnyValidBytes = true
                if (jpegBytes.size <= maxBytes) {
                    return EncodedReportScreenshot(
                        bytes = jpegBytes,
                        mimeType = "image/jpeg",
                        fileExtension = "jpg",
                        width = target.width,
                        height = target.height,
                    )
                }
            }
        }
        val nextEdge = (currentEdge * 0.75).roundToInt()
        if (step >= 4 || nextEdge >= currentEdge || nextEdge < MIN_REPORT_SCREENSHOT_FALLBACK_EDGE_PX) {
            throw ReportScreenshotException(
                if (producedAnyValidBytes) ReportScreenshotError.TOO_LARGE else ReportScreenshotError.CORRUPTED,
            )
        }
        currentEdge = nextEdge
    }

    throw ReportScreenshotException(
        if (producedAnyValidBytes) ReportScreenshotError.TOO_LARGE else ReportScreenshotError.CORRUPTED,
    )
}

/** Translates a [ReportScreenshotError] into localized user-facing copy. */
internal fun formatReportScreenshotError(error: ReportScreenshotError): String = when (error) {
    ReportScreenshotError.UNREADABLE -> KettuStrings.t("Couldn't read the selected image.")
    ReportScreenshotError.EMPTY -> KettuStrings.t("The selected image is empty.")
    ReportScreenshotError.CORRUPTED -> KettuStrings.t("The selected image is corrupted or unsupported.")
    ReportScreenshotError.TOO_LARGE -> KettuStrings.t("The selected image is too large to compress under 2 MB.")
    ReportScreenshotError.OUT_OF_MEMORY -> KettuStrings.t("Not enough memory to process the selected image.")
}

/** Builds a concise localized notice summarizing selection limits, duplicates, or failed decodes. */
internal fun formatReportScreenshotBatchNotice(
    plan: ScreenshotSelectionPlan,
    errors: List<ReportScreenshotError>,
    maxCount: Int = MAX_REPORT_SCREENSHOTS,
): String? {
    val parts = mutableListOf<String>()
    if (plan.truncatedCount > 0) {
        if (plan.acceptedUris.isEmpty()) {
            parts += KettuStrings.tf("Up to %lld screenshots per report.", maxCount)
        } else {
            parts += KettuStrings.tf(
                "Only the first %lld screenshots were added (limit %lld).",
                plan.acceptedUris.size,
                maxCount,
            )
        }
    }
    if (plan.duplicateCount == 1) {
        parts += KettuStrings.t("1 screenshot was already attached.")
    } else if (plan.duplicateCount > 1) {
        parts += KettuStrings.tf("%lld screenshots were already attached.", plan.duplicateCount)
    }
    if (errors.size == 1) {
        parts += formatReportScreenshotError(errors.first())
    } else if (errors.size > 1) {
        parts += KettuStrings.tf("%lld screenshots couldn't be attached.", errors.size)
    }
    return parts.joinToString(" ").ifBlank { null }
}

/**
 * Reads, orientation-corrects, resizes (`<= 1920px` long edge), and compresses (`<= 2 MB`) a user-picked
 * screenshot URI off the main thread. Also builds a lightweight thumbnail for smooth strip rendering.
 */
internal fun loadAndCompressReportScreenshot(
    context: Context,
    uri: Uri,
): ReportScreenshotAttachment {
    val resolver = context.contentResolver
    var displayName = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: "screenshot"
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
                    cursor.getString(nameIdx)?.takeIf { it.isNotBlank() }?.let { displayName = it }
                }
                val sizeIdx = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeIdx >= 0 && !cursor.isNull(sizeIdx)) {
                    reportedSize = cursor.getLong(sizeIdx)
                }
            }
        }
    }

    val size = reportedSize
    if (size == 0L) {
        throw ReportScreenshotException(ReportScreenshotError.EMPTY)
    }
    if (size != null && size > MAX_REPORT_SCREENSHOT_RAW_INPUT_BYTES.toLong()) {
        throw ReportScreenshotException(ReportScreenshotError.TOO_LARGE)
    }

    val stream = try {
        resolver.openInputStream(uri)
    } catch (err: Throwable) {
        throw ReportScreenshotException(ReportScreenshotError.UNREADABLE, err)
    } ?: throw ReportScreenshotException(ReportScreenshotError.UNREADABLE)

    val rawBytes = try {
        stream.use { input ->
            readBoundedBytes(input, MAX_REPORT_SCREENSHOT_RAW_INPUT_BYTES)
        }
    } catch (oom: OutOfMemoryError) {
        throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, oom)
    } catch (limitErr: IllegalStateException) {
        throw ReportScreenshotException(ReportScreenshotError.TOO_LARGE, limitErr)
    } catch (err: Throwable) {
        throw ReportScreenshotException(ReportScreenshotError.UNREADABLE, err)
    }

    if (rawBytes.isEmpty()) {
        throw ReportScreenshotException(ReportScreenshotError.EMPTY)
    }

    val exifOrientation = readExifOrientation(rawBytes)
    val preferPng = isPngMagic(rawBytes)

    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    try {
        BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, bounds)
    } catch (oom: OutOfMemoryError) {
        throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, oom)
    } catch (err: Throwable) {
        throw ReportScreenshotException(ReportScreenshotError.CORRUPTED, err)
    }
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) {
        throw ReportScreenshotException(ReportScreenshotError.CORRUPTED)
    }

    val initialSample = computeReportScreenshotSampleSize(
        width = bounds.outWidth,
        height = bounds.outHeight,
        maxLongEdge = MAX_REPORT_SCREENSHOT_LONG_EDGE_PX,
    )
    val decoded = decodeBitmapWithOomFallback(rawBytes, initialSample)
    val oriented = try {
        applyExifOrientation(decoded, exifOrientation)
    } catch (oom: OutOfMemoryError) {
        decoded.recycle()
        throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, oom)
    }
    if (oriented !== decoded) {
        decoded.recycle()
    }

    var cachedScaled: Bitmap? = null
    try {
        fun bitmapFor(targetW: Int, targetH: Int): Bitmap {
            if (oriented.width == targetW && oriented.height == targetH) return oriented
            val existing = cachedScaled
            if (existing != null && existing.width == targetW && existing.height == targetH) {
                return existing
            }
            existing?.recycle()
            val next = try {
                oriented.scale(targetW, targetH)
            } catch (oom: OutOfMemoryError) {
                cachedScaled = null
                throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, oom)
            }
            cachedScaled = next
            return next
        }

        val encoded = encodeReportScreenshotWithinLimit(
            width = oriented.width,
            height = oriented.height,
            preferPng = preferPng,
            encodePng = { w, h ->
                compressBitmap(bitmapFor(w, h), Bitmap.CompressFormat.PNG, 100)
            },
            encodeJpeg = { w, h, quality ->
                compressBitmap(bitmapFor(w, h), Bitmap.CompressFormat.JPEG, quality)
            },
        )

        val thumbSource = cachedScaled ?: oriented
        val thumbBytes = createThumbnailBytes(thumbSource) ?: encoded.bytes

        return ReportScreenshotAttachment(
            id = UUID.randomUUID().toString(),
            sourceUri = uri.toString(),
            displayName = displayName,
            mimeType = encoded.mimeType,
            fileExtension = encoded.fileExtension,
            bytes = encoded.bytes,
            thumbnailBytes = thumbBytes,
            width = encoded.width,
            height = encoded.height,
        )
    } finally {
        cachedScaled?.recycle()
        oriented.recycle()
    }
}

private fun decodeBitmapWithOomFallback(rawBytes: ByteArray, initialSampleSize: Int): Bitmap {
    var sample = initialSampleSize.coerceAtLeast(1)
    var lastOom: OutOfMemoryError? = null
    repeat(3) {
        try {
            val opts = BitmapFactory.Options().apply {
                inSampleSize = sample
                inPreferredConfig = Bitmap.Config.ARGB_8888
            }
            val bitmap = BitmapFactory.decodeByteArray(rawBytes, 0, rawBytes.size, opts)
                ?: throw ReportScreenshotException(ReportScreenshotError.CORRUPTED)
            return bitmap
        } catch (oom: OutOfMemoryError) {
            lastOom = oom
            sample *= 2
        } catch (err: ReportScreenshotException) {
            throw err
        } catch (err: Throwable) {
            throw ReportScreenshotException(ReportScreenshotError.CORRUPTED, err)
        }
    }
    throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, lastOom)
}

private fun readExifOrientation(bytes: ByteArray): Int = runCatching {
    ExifInterface(ByteArrayInputStream(bytes)).getAttributeInt(
        ExifInterface.TAG_ORIENTATION,
        ExifInterface.ORIENTATION_NORMAL,
    )
}.getOrDefault(ExifInterface.ORIENTATION_NORMAL)

private fun applyExifOrientation(bitmap: Bitmap, orientation: Int): Bitmap {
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
            matrix.setRotate(-90f)
            matrix.postScale(-1f, 1f)
        }
        ExifInterface.ORIENTATION_ROTATE_270 -> matrix.setRotate(270f)
        else -> return bitmap
    }
    return Bitmap.createBitmap(bitmap, 0, 0, bitmap.width, bitmap.height, matrix, true)
}

private fun compressBitmap(bitmap: Bitmap, format: Bitmap.CompressFormat, quality: Int): ByteArray? =
    try {
        val out = ByteArrayOutputStream()
        if (bitmap.compress(format, quality, out)) out.toByteArray() else null
    } catch (oom: OutOfMemoryError) {
        throw ReportScreenshotException(ReportScreenshotError.OUT_OF_MEMORY, oom)
    } catch (_: Throwable) {
        null
    }

private fun createThumbnailBytes(source: Bitmap): ByteArray? = runCatching {
    val dims = computeScaledDimensions(source.width, source.height, REPORT_SCREENSHOT_THUMB_MAX_EDGE_PX)
    val thumb = if (dims.width == source.width && dims.height == source.height) {
        source
    } else {
        source.scale(dims.width, dims.height)
    }
    try {
        val out = ByteArrayOutputStream()
        if (thumb.compress(Bitmap.CompressFormat.JPEG, 80, out)) out.toByteArray() else null
    } finally {
        if (thumb !== source) thumb.recycle()
    }
}.getOrNull()
