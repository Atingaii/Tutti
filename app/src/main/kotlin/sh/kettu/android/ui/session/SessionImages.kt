package cn.sparkon.tutti.ui.session

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import androidx.core.graphics.scale
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.ReplyGalleryMedia
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.loadRemoteMediaImageBytes
import sh.kettu.kit.client.blob
import sh.kettu.kit.client.readAttachment
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.ContentRef
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.MediaReferences
import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.SideChatEntry
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserContent
import java.io.ByteArrayOutputStream
import java.util.Base64
import java.util.Locale
import kotlin.math.max
import kotlin.math.roundToInt

/** Maximum total memory kept in [SessionBlobCache] to avoid OOM across image-heavy threads. */
internal const val DEFAULT_BLOB_CACHE_MAX_BYTES: Long = 24L * 1024L * 1024L

/** Largest single image payload retained in [SessionBlobCache]. */
internal const val DEFAULT_BLOB_CACHE_MAX_ENTRY_BYTES: Int = 16 * 1024 * 1024

/** Longest thumbnail side sent with image attachments, matching desktop and iOS limits. */
private const val ATTACHMENT_THUMB_MAX_SIDE_PX = 224

/** Maximum data URL length for generated thumbnails, matching host limits. */
private const val ATTACHMENT_THUMB_MAX_CHARS = 256 * 1024

/**
 * An image that appears inside a session thread and can be opened in the full-screen image viewer.
 */
internal sealed class ConversationImage {
    abstract val stableKey: String
    abstract val mimeType: String?
    abstract val title: String?

    /** Returns immediately available preview bytes embedded in the entry, if any. */
    abstract fun previewBytes(): ByteArray?

    /** An image carried directly as a [ContentRef.Image] (inline Base64 or session blob). */
    data class Inline(val ref: ContentRef.Image) : ConversationImage() {
        override val stableKey: String
            get() = if (!ref.blob.isNullOrBlank()) {
                "blob:${ref.blob}"
            } else {
                "inline:${ref.mimeType}:${ref.data?.hashCode() ?: 0}:${ref.data?.length ?: 0}"
            }

        override val mimeType: String get() = ref.mimeType
        override val title: String? get() = null

        override fun previewBytes(): ByteArray? = decodeInlineImagePayload(ref.data)
    }

    /** An image attached to a sent user message via [ContentRef.AttachmentRef]. */
    data class Attached(val attachment: Attachment) : ConversationImage() {
        override val stableKey: String
            get() = when {
                attachment.id.isNotBlank() -> "att:${attachment.id}"
                !attachment.blob.isNullOrBlank() -> "att-blob:${attachment.blob}"
                else -> "att-name:${attachment.name}:${attachment.size ?: 0}"
            }

        override val mimeType: String?
            get() = attachment.mimeType
                ?.trim()
                ?.takeIf { it.startsWith("image/", ignoreCase = true) }
                ?: inferImageMimeType(attachment.name)

        override val title: String get() = attachment.name

        override fun previewBytes(): ByteArray? = decodeImageDataUrl(attachment.thumb)
    }

    /** A local image referenced by a `ui gallery` reply card and loaded via host `media.read`. */
    data class RemoteMedia(
        val path: String,
        override val title: String?,
    ) : ConversationImage() {
        override val stableKey: String
            get() = "remote-media:${MediaReferences.sameFile(path)}"

        override val mimeType: String?
            get() = inferImageMimeType(MediaReferences.displayName(path))

        override fun previewBytes(): ByteArray? = null
    }
}

/**
 * Returns true when this [Attachment] represents an image, whether declared via `type == "image"`,
 * an image MIME type, or an image file extension with a missing/generic MIME type.
 */
internal fun Attachment.isImageAttachment(): Boolean {
    val normalizedType = type.trim().lowercase(Locale.ROOT)
    if (normalizedType == "image") return true
    if (normalizedType == "folder" || normalizedType == "text") return false

    val normalizedMime = mimeType?.trim()?.lowercase(Locale.ROOT)?.takeIf { it.isNotEmpty() }
    if (normalizedMime != null && normalizedMime.startsWith("image/")) return true

    val genericMime = normalizedMime == null ||
        normalizedMime == "application/octet-stream" ||
        normalizedMime == "*/*"
    return genericMime && FilePath.isImage(name)
}

/**
 * Returns true when this attachment is an image whose bytes can be loaded for thumbnail preview
 * and opened in the full-screen image viewer.
 */
internal fun Attachment.canOpenInImageViewer(): Boolean {
    if (!isImageAttachment()) return false
    if (!blob.isNullOrBlank()) return true
    if (decodeImageDataUrl(thumb) != null) return true
    // Attachments without a blob hash yet (sent or unsent) can still be fetched via attachments.read.
    return id.isNotBlank()
}

/** Infers an image MIME type from a file name extension when none was provided. */
internal fun inferImageMimeType(fileName: String?): String? {
    val ext = fileName?.substringAfterLast('.', "")?.trim()?.lowercase(Locale.ROOT) ?: return null
    return when (ext) {
        "png" -> "image/png"
        "jpg", "jpeg" -> "image/jpeg"
        "gif" -> "image/gif"
        "webp" -> "image/webp"
        "bmp" -> "image/bmp"
        "ico" -> "image/x-icon"
        "heic" -> "image/heic"
        "heif" -> "image/heif"
        "avif" -> "image/avif"
        "svg" -> "image/svg+xml"
        else -> null
    }
}

/** Decodes a `data:image/...;base64,...` thumbnail URL into raw image bytes, or null if invalid. */
internal fun decodeImageDataUrl(dataUrl: String?): ByteArray? {
    val raw = dataUrl?.trim() ?: return null
    if (!raw.startsWith("data:", ignoreCase = true)) return null
    val comma = raw.indexOf(',')
    if (comma <= 5 || comma >= raw.lastIndex) return null
    val header = raw.substring(5, comma).lowercase(Locale.ROOT)
    if (!header.startsWith("image/") || !header.contains(";base64")) return null
    val payload = raw.substring(comma + 1)
    return decodeBase64Payload(payload)
}

/** Decodes either a `data:image/...;base64,...` data URL or raw Base64 image payload. */
internal fun decodeInlineImagePayload(raw: String?): ByteArray? {
    val clean = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
    return decodeImageDataUrl(clean) ?: decodeBase64Payload(clean)
}

/** Decodes a standard or MIME-wrapped Base64 string into non-empty bytes, or null on failure. */
internal fun decodeBase64Payload(raw: String?): ByteArray? {
    val clean = raw?.trim() ?: return null
    if (clean.isEmpty()) return null
    return runCatching { Base64.getMimeDecoder().decode(clean) }
        .getOrNull()
        ?.takeIf { it.isNotEmpty() }
}

/**
 * Collects every viewable image in the conversation in thread order, deduplicated by [ConversationImage.stableKey]:
 * sent user image attachments (shown above the message bubble), inline user images, agent reply images,
 * and tool-result images (using expanded tool content when loaded).
 */
internal fun conversationImages(
    entries: List<ThreadEntry>,
    expandedTools: Map<String, ToolEntry>,
): List<ConversationImage> = buildList {
    for (entry in entries) {
        when (entry) {
            is ThreadEntry.User -> {
                val refs = entry.entry.content.mapNotNull { (it as? UserContent.Ref)?.ref }
                refs.forEach { ref ->
                    if (ref is ContentRef.AttachmentRef && ref.attachment.canOpenInImageViewer()) {
                        add(ConversationImage.Attached(ref.attachment))
                    }
                }
                refs.forEach { ref ->
                    if (ref is ContentRef.Image) {
                        add(ConversationImage.Inline(ref))
                    }
                }
            }
            is ThreadEntry.Agent -> {
                ReplyCard.galleryItemsInMarkdown(
                    markdown = entry.entry.markdown,
                    streaming = entry.entry.streaming,
                ).forEach { item ->
                    if (LocalFileLink.isLocalTarget(item.path)) {
                        add(
                            ConversationImage.RemoteMedia(
                                path = item.path,
                                title = item.caption.takeIf { it.isNotBlank() }
                                    ?: MediaReferences.displayName(item.path),
                            ),
                        )
                    }
                }
                entry.entry.attachments.forEach { ref ->
                    when (ref) {
                        is ContentRef.Image -> add(ConversationImage.Inline(ref))
                        is ContentRef.AttachmentRef -> if (ref.attachment.canOpenInImageViewer()) {
                            add(ConversationImage.Attached(ref.attachment))
                        }
                        else -> Unit
                    }
                }
            }
            is ThreadEntry.Tool -> {
                (expandedTools[entry.entry.id] ?: entry.entry).content.forEach { content ->
                    when (val ref = (content as? ToolContent.Ref)?.ref) {
                        is ContentRef.Image -> add(ConversationImage.Inline(ref))
                        is ContentRef.AttachmentRef -> if (ref.attachment.canOpenInImageViewer()) {
                            add(ConversationImage.Attached(ref.attachment))
                        }
                        else -> Unit
                    }
                }
            }
            else -> Unit
        }
    }
}.distinctBy { it.stableKey }

/**
 * Builds the [ViewerImage] list and starting page index when the user taps [picked] in the thread.
 */
internal fun buildViewerGallery(
    entries: List<ThreadEntry>,
    expandedTools: Map<String, ToolEntry>,
    picked: ConversationImage,
    preloadedFullBytes: ByteArray?,
    loadBytes: suspend (ConversationImage) -> ByteArray,
): Pair<List<ViewerImage>, Int> {
    val all = conversationImages(entries, expandedTools)
    val match = all.indexOfFirst { it.stableKey == picked.stableKey }
    val shown = if (match >= 0) all else listOf(picked)
    val startIndex = match.coerceAtLeast(0)
    val viewerImages = shown.map { item ->
        ViewerImage(
            id = item.stableKey,
            mimeType = item.mimeType,
            title = item.title,
            bytes = if (item.stableKey == picked.stableKey) preloadedFullBytes else null,
            previewBytes = item.previewBytes(),
            load = { loadBytes(item) },
        )
    }
    return viewerImages to startIndex
}

/**
 * Builds the [ViewerImage] list and starting page index when the user taps [picked] inside a
 * side-chat gallery card, allowing left/right swiping across all gallery images in [entries].
 */
internal fun buildSideChatViewerGallery(
    entries: List<SideChatEntry>,
    picked: ConversationImage,
    preloadedFullBytes: ByteArray?,
    loadBytes: suspend (ConversationImage) -> ByteArray,
): Pair<List<ViewerImage>, Int> {
    val all = buildList {
        for (entry in entries) {
            ReplyCard.galleryItemsInMarkdown(
                markdown = entry.answer,
                streaming = entry.status == SideChatEntry.Status.ANSWERING,
            ).forEach { item ->
                if (LocalFileLink.isLocalTarget(item.path)) {
                    add(
                        ConversationImage.RemoteMedia(
                            path = item.path,
                            title = item.caption.takeIf { it.isNotBlank() }
                                ?: MediaReferences.displayName(item.path),
                        ),
                    )
                }
            }
        }
    }.distinctBy { it.stableKey }
    val match = all.indexOfFirst { it.stableKey == picked.stableKey }
    val shown = if (match >= 0) all else listOf(picked)
    val startIndex = match.coerceAtLeast(0)
    val viewerImages = shown.map { item ->
        ViewerImage(
            id = item.stableKey,
            mimeType = item.mimeType,
            title = item.title,
            bytes = if (item.stableKey == picked.stableKey) preloadedFullBytes else null,
            previewBytes = item.previewBytes(),
            load = { loadBytes(item) },
        )
    }
    return viewerImages to startIndex
}

/**
 * Bounded LRU in-memory byte cache for fetched session image blobs so thumbnails and the full-screen
 * viewer share bytes without redundant RPCs or unbounded memory growth.
 */
internal class SessionBlobCache(
    private val maxTotalBytes: Long = DEFAULT_BLOB_CACHE_MAX_BYTES,
    private val maxEntryBytes: Int = DEFAULT_BLOB_CACHE_MAX_ENTRY_BYTES,
) {
    private val entries = LinkedHashMap<String, ByteArray>(16, 0.75f, true)
    private var totalBytes: Long = 0L

    @Synchronized
    fun get(key: String): ByteArray? = entries[key]

    @Synchronized
    fun put(key: String, bytes: ByteArray) {
        if (bytes.isEmpty() || bytes.size > maxEntryBytes || bytes.size.toLong() > maxTotalBytes) {
            return
        }
        val previous = entries.put(key, bytes)
        if (previous != null) {
            totalBytes -= previous.size.toLong()
        }
        totalBytes += bytes.size.toLong()
        val iterator = entries.entries.iterator()
        while (totalBytes > maxTotalBytes && iterator.hasNext()) {
            val eldest = iterator.next()
            totalBytes -= eldest.value.size.toLong()
            iterator.remove()
        }
    }

    @Synchronized
    fun sizeBytes(): Long = totalBytes

    @Synchronized
    fun clear() {
        entries.clear()
        totalBytes = 0L
    }
}

internal val sessionBlobCache = SessionBlobCache()

internal fun imageBlobCacheKey(hostId: String, sessionId: String, blobHash: String): String =
    "$hostId:$sessionId:$blobHash"

internal fun attachmentReadCacheKey(hostId: String, attachmentId: String): String =
    "$hostId:att:$attachmentId"

internal fun remoteMediaCacheKey(
    hostId: String,
    sessionId: String,
    projectPath: String,
    path: String,
): String = "$hostId:$sessionId:media:$projectPath:${MediaReferences.sameFile(path)}"

/**
 * Resolves a gallery `File` path into the `(projectPath, mediaPath)` pair sent to host `media.read`.
 * Paths inside one of [projectRoots] resolve to that root + project-relative path; out-of-project
 * absolute paths and `file:` URIs stay intact so `readMediaWithFallback` authorizes them via session.
 */
internal fun resolveGalleryMediaTarget(
    rawPath: String,
    defaultProjectPath: String,
    projectRoots: List<String> = emptyList(),
): Pair<String, String> {
    val trimmed = rawPath.trim()
    val roots = LocalFileLink.normalizeProjectRoots(
        buildList {
            if (defaultProjectPath.isNotBlank()) add(defaultProjectPath)
            addAll(projectRoots)
        },
    )
    if (roots.isNotEmpty() && trimmed.isNotEmpty()) {
        val resolved = if (LocalFileLink.isFileUri(trimmed)) {
            LocalFileLink.resolveProjectPath(raw = trimmed, projectRoots = roots)
        } else {
            LocalFileLink.resolveFileSystemPath(rawPath = trimmed, projectRoots = roots)
        }
        if (resolved != null) {
            return resolved.root to resolved.relativePath
        }
    }
    val fallbackProject = roots.firstOrNull() ?: defaultProjectPath.trim()
    return fallbackProject to trimmed
}

/** Builds a [ReplyGalleryMedia] adapter backed by host `media.read` and [sessionBlobCache]. */
internal fun createSessionGalleryMedia(
    host: HostModel,
    sessionId: String,
    projectPath: String,
    projectRoots: List<String> = emptyList(),
    isOnline: Boolean,
    cache: SessionBlobCache = sessionBlobCache,
    onOpenImage: (ConversationImage, ByteArray?) -> Unit,
): ReplyGalleryMedia {
    val normalizedDefaultProject = projectPath.trim()
    return ReplyGalleryMedia(
        cacheScopeKey = "${host.id}:$sessionId:$normalizedDefaultProject",
        isOnline = isOnline,
        peekCached = { path ->
            val (targetProject, targetPath) = resolveGalleryMediaTarget(
                rawPath = path,
                defaultProjectPath = normalizedDefaultProject,
                projectRoots = projectRoots,
            )
            cache.get(remoteMediaCacheKey(host.id, sessionId, targetProject, targetPath))
        },
        loadImage = { path ->
            val image = ConversationImage.RemoteMedia(
                path = path,
                title = MediaReferences.displayName(path),
            )
            loadConversationImageBytes(
                host = host,
                sessionId = sessionId,
                image = image,
                projectPath = normalizedDefaultProject,
                projectRoots = projectRoots,
                cache = cache,
            )
        },
        onOpenImage = { item, preloadedBytes ->
            val image = ConversationImage.RemoteMedia(
                path = item.path,
                title = item.caption.takeIf { it.isNotBlank() } ?: MediaReferences.displayName(item.path),
            )
            onOpenImage(image, preloadedBytes)
        },
    )
}

/** Reads a [ConversationImage]'s full bytes from inline data, cache, `sessions.blob`, `attachments.read`, or `media.read`. */
internal suspend fun loadConversationImageBytes(
    host: HostModel,
    sessionId: String,
    image: ConversationImage,
    projectPath: String = "",
    projectRoots: List<String> = emptyList(),
    cache: SessionBlobCache = sessionBlobCache,
): ByteArray = when (image) {
    is ConversationImage.RemoteMedia -> {
        val (targetProject, targetPath) = resolveGalleryMediaTarget(
            rawPath = image.path,
            defaultProjectPath = projectPath,
            projectRoots = projectRoots,
        )
        val key = remoteMediaCacheKey(host.id, sessionId, targetProject, targetPath)
        cache.get(key) ?: loadRemoteMediaImageBytes(
            host = host,
            projectPath = targetProject,
            path = targetPath,
            sessionId = sessionId.takeIf { it.isNotBlank() },
        ).also { cache.put(key, it) }
    }
    is ConversationImage.Inline -> {
        val rawInline = image.ref.data?.trim()?.takeIf { it.isNotEmpty() }
        val decodedInline = rawInline?.let {
            withContext(Dispatchers.Default) { decodeInlineImagePayload(it) }
        }
        if (decodedInline != null) {
            decodedInline
        } else {
            val hash = image.ref.blob?.takeIf { it.isNotBlank() }
            if (hash != null) {
                val key = imageBlobCacheKey(host.id, sessionId, hash)
                cache.get(key) ?: host.client.blob(sessionId, hash).bytes.also { cache.put(key, it) }
            } else if (rawInline != null) {
                throw IllegalStateException(KettuStrings.t("Malformed image data"))
            } else {
                throw IllegalStateException(KettuStrings.t("The picture has no content"))
            }
        }
    }
    is ConversationImage.Attached -> {
        val att = image.attachment
        val hash = att.blob?.takeIf { it.isNotBlank() }
        val fallbackThumb = withContext(Dispatchers.Default) { decodeImageDataUrl(att.thumb) }
        if (hash != null) {
            val key = imageBlobCacheKey(host.id, sessionId, hash)
            cache.get(key) ?: runCatching {
                host.client.blob(sessionId, hash).bytes.also { cache.put(key, it) }
            }.getOrElse { blobErr ->
                if (att.id.isNotBlank()) {
                    val attKey = attachmentReadCacheKey(host.id, att.id)
                    cache.get(attKey) ?: runCatching {
                        host.client.readAttachment(att.id).bytes.also { cache.put(attKey, it) }
                    }.getOrElse {
                        fallbackThumb ?: throw blobErr
                    }
                } else {
                    fallbackThumb ?: throw blobErr
                }
            }
        } else if (att.id.isNotBlank()) {
            val key = attachmentReadCacheKey(host.id, att.id)
            cache.get(key) ?: runCatching {
                host.client.readAttachment(att.id).bytes.also { cache.put(key, it) }
            }.getOrElse { err ->
                fallbackThumb ?: throw err
            }
        } else {
            fallbackThumb ?: throw IllegalStateException(KettuStrings.t("The picture has no content"))
        }
    }
}

/**
 * Generates a compact thumbnail data URL (`data:image/jpeg;base64,...` or PNG when transparent)
 * for image uploads, using downsampled decoding so large photos never spike memory.
 * Returns null for non-images or when Bitmap decoding is unavailable (such as in JVM unit tests).
 */
internal fun createImageThumbnailDataUrl(bytes: ByteArray, mimeType: String): String? {
    if (!mimeType.trim().lowercase(Locale.ROOT).startsWith("image/") || bytes.isEmpty()) return null
    return runCatching {
        val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
        val width = bounds.outWidth
        val height = bounds.outHeight
        if (width <= 0 || height <= 0) return null

        val sample = computeInSampleSize(width, height, ATTACHMENT_THUMB_MAX_SIDE_PX)
        val decodeOptions = BitmapFactory.Options().apply {
            inSampleSize = sample
            inPreferredConfig = Bitmap.Config.ARGB_8888
        }
        val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOptions) ?: return null
        val scaled = scaleDownToMaxSide(decoded, ATTACHMENT_THUMB_MAX_SIDE_PX)
        try {
            if (scaled.hasAlpha()) {
                val pngOut = ByteArrayOutputStream()
                if (scaled.compress(Bitmap.CompressFormat.PNG, 100, pngOut)) {
                    val pngUrl = "data:image/png;base64," + Base64.getEncoder().encodeToString(pngOut.toByteArray())
                    if (pngUrl.length <= ATTACHMENT_THUMB_MAX_CHARS) return pngUrl
                }
            }
            val jpegOut = ByteArrayOutputStream()
            if (!scaled.compress(Bitmap.CompressFormat.JPEG, 82, jpegOut)) return null
            val jpegUrl = "data:image/jpeg;base64," + Base64.getEncoder().encodeToString(jpegOut.toByteArray())
            jpegUrl.takeIf { it.length <= ATTACHMENT_THUMB_MAX_CHARS }
        } finally {
            if (scaled !== decoded) scaled.recycle()
            decoded.recycle()
        }
    }.getOrNull()
}

/** Computes a power-of-two `inSampleSize` so decoded pixels stay comfortably bounded before scaling. */
internal fun computeInSampleSize(width: Int, height: Int, maxSide: Int): Int {
    val longest = max(width, height)
    var sample = 1
    while (longest / (sample * 2) >= maxSide) {
        sample *= 2
    }
    return sample
}

private fun scaleDownToMaxSide(bitmap: Bitmap, maxSide: Int): Bitmap {
    val width = bitmap.width
    val height = bitmap.height
    val longest = max(width, height)
    if (longest <= maxSide || width <= 0 || height <= 0) return bitmap
    val ratio = maxSide.toFloat() / longest.toFloat()
    val targetWidth = (width * ratio).roundToInt().coerceAtLeast(1)
    val targetHeight = (height * ratio).roundToInt().coerceAtLeast(1)
    return bitmap.scale(targetWidth, targetHeight)
}
