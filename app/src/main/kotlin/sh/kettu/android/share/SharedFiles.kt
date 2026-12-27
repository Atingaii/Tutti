package cn.sparkon.tutti.share

import android.content.Context
import android.net.Uri
import android.provider.OpenableColumns
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.SharedAttachmentUpload
import cn.sparkon.tutti.app.SharedFile
import cn.sparkon.tutti.ui.composer.AttachmentPickMode
import cn.sparkon.tutti.ui.composer.MAX_ATTACHMENTS_PER_MESSAGE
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
    val skippedOverLimit: Int = 0,
)

/** Metadata and stream provider for a single incoming shared item. */
internal data class SharedFileSource(
    val displayName: String?,
    val reportedSize: Long?,
    val mimeType: String?,
    val openStream: () -> InputStream?,
)

private const val FOLDER = "shared-in"

/** A copy this old was never sent, as when New session was closed without sending. */
private const val STALE_AFTER_MS = 24L * 60 * 60 * 1000

/**
 * Copies what was shared into the cache, one folder each so two files of one name keep it. The
 * grant to read a shared address ends with the share screen, so this runs while it is open.
 * Stops copying once [maxFiles] copies have been created so excess files never hit disk cache.
 */
internal fun copySharedFiles(
    context: Context,
    uris: List<Uri>,
    maxFiles: Int = MAX_ATTACHMENTS_PER_MESSAGE,
): SharedCopies {
    val root = File(context.cacheDir, FOLDER)
    val resolver = context.contentResolver
    val sources = uris.map { uri ->
        {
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
            SharedFileSource(
                displayName = name,
                reportedSize = size,
                mimeType = resolver.getType(uri),
                openStream = { resolver.openInputStream(uri) },
            )
        }
    }
    return copySharedSources(root = root, sources = sources, maxFiles = maxFiles)
}

/**
 * Core copy loop enforcing [maxFiles] before opening or copying excess shared items.
 */
internal fun copySharedSources(
    root: File,
    sources: List<() -> SharedFileSource>,
    maxFiles: Int = MAX_ATTACHMENTS_PER_MESSAGE,
): SharedCopies {
    removeStaleCopies(root)
    val limit = maxFiles.coerceAtLeast(0)
    val files = mutableListOf<SharedFile>()
    val tooLarge = mutableListOf<String>()
    val unreadable = mutableListOf<String>()
    var skippedOverLimit = 0
    for (index in sources.indices) {
        if (files.size >= limit) {
            skippedOverLimit = sources.size - index
            break
        }
        val source = try {
            sources[index]()
        } catch (_: Exception) {
            unreadable += "File"
            continue
        }
        val safeName = fileName(source.displayName)
        if ((source.reportedSize ?: 0L) > MAX_UPLOAD_BYTES) {
            tooLarge += safeName
            continue
        }
        val place = File(root, UUID.randomUUID().toString())
        val copy = File(place, safeName)
        try {
            place.mkdirs()
            val input = source.openStream() ?: throw FileNotFoundException(safeName)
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
                else -> files += SharedFile(path = copy.path, name = safeName, mimeType = source.mimeType)
            }
        } catch (_: Exception) {
            place.deleteRecursively()
            unreadable += safeName
        }
    }
    return SharedCopies(files, tooLarge, unreadable, skippedOverLimit)
}

/** 读取已复制的分享文件并执行统一的格式探测与大图压缩，返回规范化后的字节、MIME 与文件名。 */
internal fun SharedFile.readPrepared(context: Context): Triple<ByteArray, String, String> =
    readPreparedIn(File(context.cacheDir, FOLDER))

internal fun SharedFile.readPreparedIn(root: File): Triple<ByteArray, String, String> {
    val file = File(path)
    val rootPath = root.canonicalPath + File.separator
    require(file.canonicalPath.startsWith(rootPath)) { "Not a shared copy" }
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
    discardIn(File(context.cacheDir, FOLDER))
}

internal fun SharedFile.discardIn(root: File) {
    val folder = File(path).parentFile ?: return
    val rootPath = root.canonicalPath + File.separator
    if (folder.canonicalPath.startsWith(rootPath)) folder.deleteRecursively()
}

/** Builds an upload that only reads the copy; the caller discards it after upload succeeds. */
internal fun SharedFile.toAttachmentUpload(context: Context): SharedAttachmentUpload =
    toAttachmentUploadIn(File(context.cacheDir, FOLDER))

internal fun SharedFile.toAttachmentUploadIn(
    root: File,
    ioDispatcher: CoroutineDispatcher = Dispatchers.IO,
): SharedAttachmentUpload = SharedAttachmentUpload(
    load = {
        if (ioDispatcher == Dispatchers.Unconfined) {
            readPreparedIn(root)
        } else {
            withContext(ioDispatcher) { readPreparedIn(root) }
        }
    },
    discard = { discardIn(root) },
)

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
