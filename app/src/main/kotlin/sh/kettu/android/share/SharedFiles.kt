package cn.sparkon.tutti.share

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import cn.sparkon.tutti.app.SharedFile
import cn.sparkon.tutti.ui.composer.AttachmentPickMode
import cn.sparkon.tutti.ui.composer.preparePickedAttachmentBytes
import sh.kettu.kit.remote.MAX_UPLOAD_BYTES
import java.io.File
import java.io.FileNotFoundException
import java.io.InputStream
import java.util.UUID

/** What a share's files came to: the copies, and the names of those left out. */
data class SharedCopies(
    val files: List<SharedFile> = emptyList(),
    val tooLarge: List<String> = emptyList(),
    val unreadable: List<String> = emptyList(),
)

private const val FOLDER = "shared-in"

/** A copy this old was never sent, as when New session was closed without sending. */
private const val STALE_AFTER_MS = 24L * 60 * 60 * 1000

/**
 * Copies what was shared into the cache, one folder each so two files of one name keep it. The
 * grant to read a shared address ends with the share screen, so this runs while it is open.
 */
internal fun copySharedFiles(context: Context, uris: List<Uri>): SharedCopies {
    val root = File(context.cacheDir, FOLDER)
    removeStaleCopies(root)
    val resolver = context.contentResolver
    val files = mutableListOf<SharedFile>()
    val tooLarge = mutableListOf<String>()
    val unreadable = mutableListOf<String>()
    for (uri in uris) {
        var name = uri.lastPathSegment?.substringAfterLast('/')
        var size: Long? = null
        runCatching {
            resolver.query(uri, arrayOf(OpenableColumns.DISPLAY_NAME, OpenableColumns.SIZE), null, null, null)
                ?.use { cursor ->
                    if (cursor.moveToFirst()) {
                        val nameAt = cursor.getColumnIndex(OpenableColumns.DISPLAY_NAME)
                        if (nameAt >= 0) cursor.getString(nameAt)?.takeIf { it.isNotBlank() }?.let { name = it }
                        val sizeAt = cursor.getColumnIndex(OpenableColumns.SIZE)
                        if (sizeAt >= 0 && !cursor.isNull(sizeAt)) size = cursor.getLong(sizeAt)
                    }
                }
        }
        val safeName = fileName(name)
        if ((size ?: 0L) > MAX_UPLOAD_BYTES) {
            tooLarge += safeName
            continue
        }
        val place = File(root, UUID.randomUUID().toString())
        val copy = File(place, safeName)
        try {
            place.mkdirs()
            val input = resolver.openInputStream(uri) ?: throw FileNotFoundException(uri.toString())
            val copied = input.use { copyAtMost(it, copy, MAX_UPLOAD_BYTES) }
            when {
                copied == null -> {
                    place.deleteRecursively()
                    tooLarge += safeName
                }
                copied == 0L -> {
                    place.deleteRecursively()
                    unreadable += safeName
                }
                else -> files += SharedFile(path = copy.path, name = safeName, mimeType = resolver.getType(uri))
            }
        } catch (_: Exception) {
            place.deleteRecursively()
            unreadable += safeName
        }
    }
    return SharedCopies(files, tooLarge, unreadable)
}

/** 读取已复制的分享文件并执行统一的格式探测与大图压缩，返回规范化后的字节、MIME 与文件名。 */
internal fun SharedFile.readPrepared(context: Context): Triple<ByteArray, String, String> {
    val file = File(path)
    val root = File(context.cacheDir, FOLDER).canonicalPath + File.separator
    require(file.canonicalPath.startsWith(root)) { "Not a shared copy" }
    val bytes = file.readBytes()
    return preparePickedAttachmentBytes(
        bytes = bytes,
        reportedMime = mimeType,
        fileName = name,
        mode = AttachmentPickMode.FILE,
    )
}

/** 读取已复制的分享文件字节与 MIME 类型（大图自动缩放压缩）。 */
internal fun SharedFile.read(context: Context): Pair<ByteArray, String> {
    val (bytes, resolvedMime, _) = readPrepared(context)
    return bytes to resolvedMime
}

/** Removes a copy with its folder, once it is uploaded or no longer wanted. */
internal fun SharedFile.discard(context: Context) {
    val folder = File(path).parentFile ?: return
    val root = File(context.cacheDir, FOLDER).canonicalPath + File.separator
    if (folder.canonicalPath.startsWith(root)) folder.deleteRecursively()
}

/** A name the copy can take: no folders in it, and "." and ".." name folders. */
private fun fileName(raw: String?): String {
    val safe = raw.orEmpty().replace('/', '-').replace(':', '-')
    return if (safe.trim('.').isBlank()) "File" else safe
}

/** Copies up to [limit] bytes, returning how many, or null once the stream runs past it. */
private fun copyAtMost(input: InputStream, target: File, limit: Int): Long? {
    var total = 0L
    target.outputStream().use { out ->
        val buffer = ByteArray(64 * 1024)
        while (true) {
            val read = input.read(buffer)
            if (read < 0) break
            total += read
            if (total > limit) return null
            out.write(buffer, 0, read)
        }
    }
    return total
}

private fun removeStaleCopies(root: File) {
    val now = System.currentTimeMillis()
    root.listFiles()?.forEach { folder ->
        if (now - folder.lastModified() > STALE_AFTER_MS) folder.deleteRecursively()
    }
}
