package cn.sparkon.tutti.ui.common

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import java.io.ByteArrayOutputStream
import java.io.InputStream

/** Outcome of reading a picked file with an upper byte limit. */
internal sealed interface BoundedFileRead {
    data class Ok(val name: String, val bytes: ByteArray) : BoundedFileRead

    data class TooLarge(val name: String, val maxBytes: Int) : BoundedFileRead

    data class Unreadable(val name: String, val cause: Throwable? = null) : BoundedFileRead
}

/**
 * Reads at most [maxBytes] from [input], stopping immediately once the stream passes the limit so
 * oversized files are never buffered in memory. Returns `null` when the stream exceeds [maxBytes].
 */
internal fun readStreamAtMost(input: InputStream, maxBytes: Int): ByteArray? {
    require(maxBytes >= 0) { "maxBytes must be non-negative" }
    val out = ByteArrayOutputStream()
    val buffer = ByteArray(16 * 1024)
    var total = 0L
    val cap = maxBytes.toLong()
    while (true) {
        val read = input.read(buffer)
        if (read < 0) break
        total += read
        if (total > cap) return null
        out.write(buffer, 0, read)
    }
    return out.toByteArray()
}

/**
 * Rejects files whose reported size already exceeds [maxBytes], then streams the content with a
 * hard byte cap so a missing or understated size still stops reading at [maxBytes].
 */
internal fun readPickedFileBounded(
    name: String,
    reportedSize: Long?,
    maxBytes: Int,
    openStream: () -> InputStream?,
): BoundedFileRead {
    if (reportedSize != null && reportedSize > maxBytes.toLong()) {
        return BoundedFileRead.TooLarge(name = name, maxBytes = maxBytes)
    }
    val stream = try {
        openStream()
    } catch (err: Throwable) {
        return BoundedFileRead.Unreadable(name = name, cause = err)
    } ?: return BoundedFileRead.Unreadable(name = name)
    return try {
        val bytes = stream.use { readStreamAtMost(it, maxBytes) }
        if (bytes == null) {
            BoundedFileRead.TooLarge(name = name, maxBytes = maxBytes)
        } else {
            BoundedFileRead.Ok(name = name, bytes = bytes)
        }
    } catch (err: Throwable) {
        BoundedFileRead.Unreadable(name = name, cause = err)
    }
}

/**
 * Shared bounded reader for Android document/file pickers. Queries display name and size first,
 * then streams bytes up to [maxBytes] (or [maxBytesForName] when limit depends on file name).
 */
internal fun readPickedUriBounded(
    context: Context,
    uri: Uri,
    maxBytes: Int,
    fallbackName: String = "file",
    maxBytesForName: ((String) -> Int)? = null,
): BoundedFileRead {
    val resolver = context.contentResolver
    var name = uri.lastPathSegment?.substringAfterLast('/')?.takeIf { it.isNotBlank() } ?: fallbackName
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
                val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                if (nameAt >= 0) {
                    cursor.getString(nameAt)?.takeIf { it.isNotBlank() }?.let { name = it }
                }
                val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                if (sizeAt >= 0 && !cursor.isNull(sizeAt)) {
                    reportedSize = cursor.getLong(sizeAt)
                }
            }
        }
    }
    val effectiveMaxBytes = maxBytesForName?.invoke(name) ?: maxBytes
    return readPickedFileBounded(
        name = name,
        reportedSize = reportedSize,
        maxBytes = effectiveMaxBytes,
        openStream = { resolver.openInputStream(uri) },
    )
}
