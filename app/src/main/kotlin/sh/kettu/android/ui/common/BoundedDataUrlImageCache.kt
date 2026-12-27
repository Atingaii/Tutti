package cn.sparkon.tutti.ui.common

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import java.util.Base64
import java.util.Locale

internal const val DATA_URL_IMAGE_CACHE_MAX_ENTRIES: Int = 96
internal const val DATA_URL_IMAGE_CACHE_MAX_BYTES: Long = 8L * 1024L * 1024L
private const val DATA_URL_FAILED_ENTRY_BYTES: Long = 64L

/** Byte, source-dimension, and downsample targets for base64 `data:image/...` decoding. */
internal enum class DataUrlImageProfile(
    val maxRawBytes: Int,
    val maxSourceSidePx: Int,
    val targetMaxSidePx: Int,
) {
    /** Plugin and Marketplace tile icons (28–52 dp); matches desktop icon limits (512 KiB, 1024 px). */
    ICON(
        maxRawBytes = 512 * 1024,
        maxSourceSidePx = 1024,
        targetMaxSidePx = 256,
    ),

    /** Marketplace theme list swatches (52 dp); accepts preview-sized sources downsampled to swatch size. */
    THEME_SWATCH(
        maxRawBytes = 5 * 1024 * 1024,
        maxSourceSidePx = 4096,
        targetMaxSidePx = 256,
    ),

    /** Theme detail preview cards (210 dp tall); matches desktop theme preview limits (5 MiB, 4096 px). */
    THEME_PREVIEW(
        maxRawBytes = 5 * 1024 * 1024,
        maxSourceSidePx = 4096,
        targetMaxSidePx = 1024,
    ),
}

private fun maxEncodedBase64Length(maxRawBytes: Int): Long =
    maxRawBytes.toLong() * 3L / 2L + 64L

/** Fast O(1) pre-check for data URLs whose full string already exceeds the profile cap. */
internal fun isDataUrlTooLong(dataUrl: String, maxRawBytes: Int): Boolean =
    dataUrl.length.toLong() > maxEncodedBase64Length(maxRawBytes)

private sealed interface Base64DataUrlParse {
    data class Ok(val bytes: ByteArray) : Base64DataUrlParse
    data object TooLong : Base64DataUrlParse
    data object Invalid : Base64DataUrlParse
}

private fun parseBase64ImageDataUrl(dataUrl: String, maxRawBytes: Int): Base64DataUrlParse {
    if (isDataUrlTooLong(dataUrl, maxRawBytes)) return Base64DataUrlParse.TooLong
    if (!dataUrl.startsWith("data:image/", ignoreCase = true)) return Base64DataUrlParse.Invalid
    val comma = dataUrl.indexOf(',')
    if (comma <= 0) return Base64DataUrlParse.Invalid
    val header = dataUrl.substring(0, comma).lowercase(Locale.ROOT)
    if (header.startsWith("data:image/svg")) return Base64DataUrlParse.Invalid
    if (!header.contains(";base64")) return Base64DataUrlParse.Invalid
    val encodedLength = dataUrl.length - (comma + 1)
    if (encodedLength <= 0) return Base64DataUrlParse.Invalid
    val bytes = runCatching {
        Base64.getMimeDecoder().decode(dataUrl.substring(comma + 1))
    }.getOrNull() ?: return Base64DataUrlParse.Invalid
    if (bytes.isEmpty()) return Base64DataUrlParse.Invalid
    if (bytes.size > maxRawBytes) return Base64DataUrlParse.TooLong
    return Base64DataUrlParse.Ok(bytes)
}

/**
 * Validates and decodes a raster base64 `data:image/...` URL up to [maxRawBytes].
 * Rejects SVG payloads and oversized strings before allocating the decoded byte array.
 */
internal fun decodeBase64ImageDataUrl(dataUrl: String, maxRawBytes: Int): ByteArray? =
    (parseBase64ImageDataUrl(dataUrl, maxRawBytes) as? Base64DataUrlParse.Ok)?.bytes

/** Computes a power-of-two `inSampleSize` so the decoded image stays near [targetMaxSidePx]. */
internal fun computeDownsampleFactor(
    sourceWidth: Int,
    sourceHeight: Int,
    targetMaxSidePx: Int,
): Int {
    if (sourceWidth <= 0 || sourceHeight <= 0 || targetMaxSidePx <= 0) return 1
    var sample = 1
    val largest = maxOf(sourceWidth, sourceHeight)
    while (largest / (sample * 2) >= targetMaxSidePx) {
        sample *= 2
    }
    return sample
}

/**
 * Two-pass raster decoder: inspects bounds first to reject oversized dimensions before allocating
 * pixel memory, then decodes with `inSampleSize` tailored to [profile.targetMaxSidePx].
 */
internal fun decodeBoundedRasterBitmap(
    bytes: ByteArray,
    profile: DataUrlImageProfile,
    decodeBounds: (ByteArray) -> Pair<Int, Int>? = ::readAndroidBitmapBounds,
    decodePixels: (ByteArray, Int) -> ImageBitmap? = ::decodeAndroidSampledBitmap,
): ImageBitmap? {
    val (width, height) = decodeBounds(bytes) ?: return null
    if (width !in 1..profile.maxSourceSidePx || height !in 1..profile.maxSourceSidePx) return null
    val sample = computeDownsampleFactor(width, height, profile.targetMaxSidePx)
    val decoded = decodePixels(bytes, sample) ?: return null
    if (decoded.width !in 1..profile.maxSourceSidePx || decoded.height !in 1..profile.maxSourceSidePx) {
        return null
    }
    return decoded
}

private fun readAndroidBitmapBounds(bytes: ByteArray): Pair<Int, Int>? = runCatching {
    val opts = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)
    if (opts.outWidth > 0 && opts.outHeight > 0) opts.outWidth to opts.outHeight else null
}.getOrNull()

private fun decodeAndroidSampledBitmap(bytes: ByteArray, sampleSize: Int): ImageBitmap? = runCatching {
    val opts = BitmapFactory.Options().apply {
        inSampleSize = sampleSize.coerceAtLeast(1)
        inPreferredConfig = Bitmap.Config.ARGB_8888
    }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)?.asImageBitmap()
}.getOrNull()

/**
 * Byte- and entry-bounded LRU cache for base64 `data:image/...` icons and theme preview images.
 * Negatively caches invalid or oversized payloads so scrolling does not repeatedly attempt decoding.
 */
internal class BoundedDataUrlImageCache(
    private val maxEntries: Int = DATA_URL_IMAGE_CACHE_MAX_ENTRIES,
    private val maxBytes: Long = DATA_URL_IMAGE_CACHE_MAX_BYTES,
    private val decodeDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val rasterDecoder: (ByteArray, DataUrlImageProfile) -> ImageBitmap? = ::decodeBoundedRasterBitmap,
) {
    private data class CacheKey(val dataUrl: String, val profile: DataUrlImageProfile)

    private sealed interface Entry {
        data class Ready(val bitmap: ImageBitmap, val byteCount: Long) : Entry
        data object Failed : Entry
    }

    private val lock = Any()
    private val entries = LinkedHashMap<CacheKey, Entry>(32, 0.75f, true)
    private var totalBytes: Long = 0L

    fun peek(dataUrl: String, profile: DataUrlImageProfile = DataUrlImageProfile.ICON): ImageBitmap? {
        if (isDataUrlTooLong(dataUrl, profile.maxRawBytes)) return null
        return synchronized(lock) {
            (entries[CacheKey(dataUrl, profile)] as? Entry.Ready)?.bitmap
        }
    }

    suspend fun decode(
        dataUrl: String,
        profile: DataUrlImageProfile = DataUrlImageProfile.ICON,
    ): ImageBitmap? {
        if (isDataUrlTooLong(dataUrl, profile.maxRawBytes)) return null
        val key = CacheKey(dataUrl, profile)
        when (val cached = synchronized(lock) { entries[key] }) {
            is Entry.Ready -> return cached.bitmap
            Entry.Failed -> return null
            null -> Unit
        }
        return withContext(decodeDispatcher) {
            when (val cached = synchronized(lock) { entries[key] }) {
                is Entry.Ready -> return@withContext cached.bitmap
                Entry.Failed -> return@withContext null
                null -> Unit
            }
            val bytes = when (val parsed = parseBase64ImageDataUrl(dataUrl, profile.maxRawBytes)) {
                is Base64DataUrlParse.Ok -> parsed.bytes
                Base64DataUrlParse.TooLong -> return@withContext null
                Base64DataUrlParse.Invalid -> {
                    put(key, Entry.Failed)
                    return@withContext null
                }
            }
            val decoded = try {
                rasterDecoder(bytes, profile)
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                null
            }
            if (decoded != null) {
                val pixelBytes = maxOf(1L, decoded.width.toLong() * decoded.height.toLong() * 4L)
                put(key, Entry.Ready(decoded, pixelBytes))
                decoded
            } else {
                put(key, Entry.Failed)
                null
            }
        }
    }

    fun clear() = synchronized(lock) {
        entries.clear()
        totalBytes = 0L
    }

    internal fun size(): Int = synchronized(lock) { entries.size }

    internal fun currentBytes(): Long = synchronized(lock) { totalBytes }

    private fun entryWeight(key: CacheKey, entry: Entry): Long = when (entry) {
        is Entry.Ready -> entry.byteCount + key.dataUrl.length.toLong()
        Entry.Failed -> DATA_URL_FAILED_ENTRY_BYTES + key.dataUrl.length.toLong()
    }

    private fun put(key: CacheKey, entry: Entry) = synchronized(lock) {
        val weight = entryWeight(key, entry)
        if (weight > maxBytes) {
            entries.remove(key)?.let { previous ->
                totalBytes = (totalBytes - entryWeight(key, previous)).coerceAtLeast(0L)
            }
            return
        }
        val previous = entries.put(key, entry)
        if (previous != null) {
            totalBytes -= entryWeight(key, previous)
        }
        totalBytes += weight
        val iterator = entries.entries.iterator()
        while (iterator.hasNext() && (entries.size > maxEntries || totalBytes > maxBytes)) {
            val eldest = iterator.next()
            totalBytes -= entryWeight(eldest.key, eldest.value)
            iterator.remove()
        }
        if (totalBytes < 0L) totalBytes = 0L
    }
}
