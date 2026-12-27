package sh.kettu.kit.model

import kotlinx.serialization.KSerializer
import kotlinx.serialization.Serializable
import kotlinx.serialization.SerializationException
import kotlinx.serialization.descriptors.PrimitiveKind
import kotlinx.serialization.descriptors.PrimitiveSerialDescriptor
import kotlinx.serialization.descriptors.buildClassSerialDescriptor
import kotlinx.serialization.encoding.Decoder
import kotlinx.serialization.encoding.Encoder
import kotlinx.serialization.json.JsonDecoder
import kotlinx.serialization.json.JsonEncoder
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import kotlinx.serialization.json.encodeToJsonElement
import kotlinx.serialization.json.put
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.bytes
import sh.kettu.kit.core.int
import sh.kettu.kit.core.str
import java.net.URLDecoder
import java.nio.charset.StandardCharsets
import java.util.Locale
import java.util.regex.Pattern

// ============================================================================
// 项目文件树、模糊路径筛选、文件内容与媒体引用提取（1:1 对照 FileTypes.swift / MediaReferences.swift）
// ============================================================================

/** 项目文件列表响应（路径均相对项目根目录，使用 `/` 分隔）。 */
@Serializable
data class FileList(
    val paths: List<String> = emptyList(),
    val truncated: Boolean = false,
)

/** 媒体文件类别。 */
@Serializable(with = MediaKindSerializer::class)
enum class MediaKind(val rawValue: String) {
    IMAGE("image"),
    AUDIO("audio"),
    VIDEO("video"),
    DOCUMENT("document"),
    OTHER("other");

    companion object {
        fun fromRaw(raw: String?): MediaKind = entries.firstOrNull { it.rawValue == raw } ?: OTHER
    }
}

private object MediaKindSerializer : KSerializer<MediaKind> {
    override val descriptor = PrimitiveSerialDescriptor("MediaKind", PrimitiveKind.STRING)
    override fun serialize(encoder: Encoder, value: MediaKind) = encoder.encodeString(value.rawValue)
    override fun deserialize(decoder: Decoder): MediaKind = MediaKind.fromRaw(decoder.decodeString())
}

/** 主机通过文件魔数识别的媒体文件元数据。 */
@Serializable
data class MediaFile(
    val name: String,
    val kind: MediaKind,
    val mimeType: String,
    val size: Int,
    val width: Int? = null,
    val height: Int? = null,
)

/** `media.read` 分片读取响应。 */
sealed class MediaRead {
    data class Granted(
        val media: MediaFile,
        val offset: Int,
        val length: Int,
        val bytes: ByteArray,
    ) : MediaRead() {
        override fun equals(other: Any?): Boolean {
            if (this === other) return true
            if (other !is Granted) return false
            return media == other.media && offset == other.offset && length == other.length && bytes.contentEquals(other.bytes)
        }

        override fun hashCode(): Int {
            var r = media.hashCode()
            r = 31 * r + offset
            r = 31 * r + length
            r = 31 * r + bytes.contentHashCode()
            return r
        }
    }

    data object NotFound : MediaRead()
    data object Forbidden : MediaRead()
    data object NotMedia : MediaRead()
    data class Unsupported(val kind: String) : MediaRead()

    companion object {
        fun fromJson(json: JsonObject): MediaRead {
            val kind = json.str("kind") ?: ""
            return when (kind) {
                "granted" -> {
                    val bytes = json.bytes("bytes")
                        ?: throw HostRpcException("internal", "主机返回了损坏的媒体分片数据")
                    val mediaEl = json["media"]
                        ?: throw HostRpcException("internal", "主机缺少 media 字段")
                    val media = ModelJson.decodeFromJsonElement<MediaFile>(mediaEl)
                    Granted(
                        media = media,
                        offset = json.int("offset") ?: 0,
                        length = json.int("length") ?: bytes.size,
                        bytes = bytes,
                    )
                }
                "not_found" -> NotFound
                "forbidden" -> Forbidden
                "not_media" -> NotMedia
                else -> Unsupported(kind)
            }
        }
    }
}

/** `files.read` 读取结果。 */
@Serializable(with = FileContentSerializer::class)
sealed class FileContent {
    /** 文本文件：`version` 为字节内容 SHA-256，`editable` 为 false 表示非合法 UTF-8。 */
    data class Text(
        val path: String,
        val size: Int,
        val text: String,
        val version: String,
        val editable: Boolean,
    ) : FileContent()

    /** 媒体文件：需通过 `media.read` 读取实际内容。 */
    data class Media(
        val path: String,
        val media: MediaFile,
    ) : FileContent()

    data class Binary(
        val path: String,
        val size: Int,
    ) : FileContent()

    data class TooLarge(
        val path: String,
        val size: Int,
        val limit: Int,
    ) : FileContent()

    data class Unsupported(val kind: String) : FileContent()
}

private object FileContentSerializer : KSerializer<FileContent> {
    override val descriptor = buildClassSerialDescriptor("FileContent")
    override fun serialize(encoder: Encoder, value: FileContent) {
        val jsonEncoder = encoder as? JsonEncoder ?: throw SerializationException("FileContent 仅支持 JSON 编码")
        val obj = when (value) {
            is FileContent.Text -> buildJsonObject {
                put("kind", "text")
                put("path", value.path)
                put("size", value.size)
                put("text", value.text)
                put("version", value.version)
                put("editable", value.editable)
            }
            is FileContent.Media -> buildJsonObject {
                put("kind", "media")
                put("path", value.path)
                put("media", ModelJson.encodeToJsonElement(value.media))
            }
            is FileContent.Binary -> buildJsonObject {
                put("kind", "binary")
                put("path", value.path)
                put("size", value.size)
            }
            is FileContent.TooLarge -> buildJsonObject {
                put("kind", "too-large")
                put("path", value.path)
                put("size", value.size)
                put("limit", value.limit)
            }
            is FileContent.Unsupported -> buildJsonObject { put("kind", value.kind) }
        }
        jsonEncoder.encodeJsonElement(obj)
    }

    override fun deserialize(decoder: Decoder): FileContent {
        val jsonDecoder = decoder as? JsonDecoder ?: throw SerializationException("FileContent 仅支持 JSON 解码")
        val obj = jsonDecoder.decodeJsonElement() as? JsonObject ?: throw SerializationException("FileContent 必须是 JSON 对象")
        val kind = obj.str("kind") ?: throw SerializationException("FileContent 缺少 kind")
        return when (kind) {
            "text" -> FileContent.Text(
                path = obj.str("path") ?: "",
                size = obj.int("size") ?: 0,
                text = obj.str("text") ?: "",
                version = obj.str("version") ?: "",
                editable = obj.bool("editable") ?: false,
            )
            "media" -> FileContent.Media(
                path = obj.str("path") ?: "",
                media = ModelJson.decodeFromJsonElement(obj["media"] ?: throw SerializationException("缺少 media")),
            )
            "binary" -> FileContent.Binary(
                path = obj.str("path") ?: "",
                size = obj.int("size") ?: 0,
            )
            "too-large" -> FileContent.TooLarge(
                path = obj.str("path") ?: "",
                size = obj.int("size") ?: 0,
                limit = obj.int("limit") ?: 0,
            )
            else -> FileContent.Unsupported(kind)
        }
    }
}

/** 全文搜索单条命中结果（`line` 从 1 开始）。 */
@Serializable
data class FileMatch(
    val path: String,
    val line: Int,
    val text: String,
)

/** `files.search` 全文搜索结果。 */
@Serializable
data class FileSearch(
    val matches: List<FileMatch> = emptyList(),
    val truncated: Boolean = false,
)

/** 项目相对路径解析与媒体扩展名判定工具。 */
object FilePath {
    private val IMAGE_EXTS = setOf("png", "jpg", "jpeg", "gif", "webp", "avif", "bmp", "ico", "svg")
    private val VIDEO_EXTS = setOf("mp4", "m4v", "webm", "mov", "mkv")
    private val AUDIO_EXTS = setOf("mp3", "wav", "m4a", "aac", "ogg", "oga", "opus", "flac", "weba")
    private val DOCUMENT_EXTS = setOf("pdf", "doc", "docx", "xls", "xlsx", "ppt", "pptx", "rtf", "pages", "numbers", "key", "epub")

    fun name(path: String): String = path.substringAfterLast('/')

    /** Joins a host folder path with a relative path, preserving POSIX or Windows separators. */
    fun joinHostPath(baseDir: String, relativePath: String): String {
        val rel = relativePath.trim()
        val trimmedBase = baseDir.trim()
        if (rel.isEmpty()) return trimmedBase
        val isAbsolute = rel.startsWith("/") || rel.startsWith("\\") ||
            (rel.length >= 2 && rel[1] == ':' && rel[0].isLetter())
        if (isAbsolute || trimmedBase.isEmpty()) return rel
        val useBackslash = trimmedBase.contains('\\') && !trimmedBase.contains('/')
        val sep = if (useBackslash) "\\" else "/"
        val cleanBase = trimmedBase.trimEnd('/', '\\')
        val cleanRel = rel.trimStart('/', '\\').let { if (useBackslash) it.replace('/', '\\') else it }
        return "$cleanBase$sep$cleanRel"
    }

    /** 根目录文件返回空串 `""`。 */
    fun folder(path: String): String {
        val idx = path.lastIndexOf('/')
        return if (idx >= 0) path.substring(0, idx) else ""
    }

    /** 从最外层到最内层返回所有祖先目录路径。 */
    fun foldersAbove(path: String): List<String> {
        val folders = mutableListOf<String>()
        var idx = path.indexOf('/')
        while (idx >= 0) {
            folders.add(path.substring(0, idx))
            idx = path.indexOf('/', idx + 1)
        }
        return folders
    }

    fun isImage(path: String): Boolean = extensionOf(path) in IMAGE_EXTS

    fun isDocument(path: String): Boolean = extensionOf(path) in DOCUMENT_EXTS

    fun isPlayable(path: String): Boolean {
        val ext = extensionOf(path)
        return ext in AUDIO_EXTS || ext in VIDEO_EXTS
    }

    /** 按文件扩展名推断可能的媒体类型（最终类型由主机检查文件头魔数决定）。 */
    fun mediaKind(path: String): MediaKind? {
        val ext = extensionOf(path)
        return when {
            ext in IMAGE_EXTS -> MediaKind.IMAGE
            ext in VIDEO_EXTS -> MediaKind.VIDEO
            ext in AUDIO_EXTS -> MediaKind.AUDIO
            else -> null
        }
    }

    private fun extensionOf(path: String): String {
        val fileName = name(path.replace('\\', '/'))
        val dot = fileName.lastIndexOf('.')
        return if (dot >= 0) fileName.substring(dot + 1).lowercase(Locale.ROOT) else ""
    }
}

/** 项目文件树（目录优先、各自按文件名不区分大小写排序）。 */
class FileTree(paths: List<String>) {
    data class Row(
        val path: String,
        val depth: Int,
        val isFolder: Boolean,
    ) {
        val id: String get() = path
    }

    private class Folder {
        val folders = mutableListOf<String>()
        val files = mutableListOf<String>()
    }

    private val index = linkedMapOf("" to Folder())

    init {
        for (path in paths) {
            addFile(path)
        }
        val byName = Comparator<String> { a, b ->
            FilePath.name(a).lowercase(Locale.ROOT).compareTo(FilePath.name(b).lowercase(Locale.ROOT))
        }
        for (folder in index.values) {
            folder.folders.sortWith(byName)
            folder.files.sortWith(byName)
        }
    }

    private fun addFile(path: String) {
        val parent = FilePath.folder(path)
        addFolder(parent)
        index[parent]?.files?.add(path)
    }

    private fun addFolder(path: String) {
        if (path in index) return
        index[path] = Folder()
        val parent = FilePath.folder(path)
        addFolder(parent)
        index[parent]?.folders?.add(path)
    }

    /** 展开指定目录集合，输出供列表渲染的扁平行。 */
    fun rows(open: Set<String>): List<Row> {
        val out = mutableListOf<Row>()
        fun walk(path: String, depth: Int) {
            val folder = index[path] ?: return
            for (child in folder.folders) {
                out.add(Row(path = child, depth = depth, isFolder = true))
                if (child in open) walk(child, depth + 1)
            }
            for (file in folder.files) {
                out.add(Row(path = file, depth = depth, isFolder = false))
            }
        }
        walk("", 0)
        return out
    }
}

/** 路径模糊匹配结果与命中字符位置（代码点偏移）。 */
data class PathMatch(
    val path: String,
    val score: Double,
    val positions: List<Int>,
)

/** 过滤结果：截取前 `limit` 条及总命中数。 */
data class PathFilterResult(
    val matches: List<PathMatch>,
    val total: Int,
)

/** 与桌面端完全一致的 fzf 风格路径模糊匹配与打分器。 */
object PathFilter {
    private val SEPARATORS = setOf('/'.code, '-'.code, '_'.code, '.'.code, ' '.code)

    fun match(query: String, path: String): PathMatch? {
        val q = normalize(query)
        if (q.isEmpty()) return PathMatch(path = path, score = 0.0, positions = emptyList())
        val scalars = path.codePoints().toArray()
        val lower = IntArray(scalars.size) { Character.toLowerCase(scalars[it]) }

        var at = 0
        for (ch in q) {
            var found = -1
            for (idx in at until lower.size) {
                if (lower[idx] == ch) {
                    found = idx
                    break
                }
            }
            if (found < 0) return null
            at = found + 1
        }
        at -= 1
        val positions = IntArray(q.size)
        for (i in q.lastIndex downTo 0) {
            while (lower[at] != q[i]) at -= 1
            positions[i] = at
            at -= 1
        }
        var lastSlash = -1
        for (i in 0 until maxOf(0, scalars.size - 1)) {
            if (scalars[i] == '/'.code) lastSlash = i
        }
        val nameStart = lastSlash + 1
        var score = 0.0
        for ((i, idx) in positions.withIndex()) {
            score += 1.0
            if (i > 0 && positions[i - 1] == idx - 1) score += 5.0
            if (idx == 0 || scalars[idx - 1] in SEPARATORS) score += 4.0
            if (idx >= nameStart) score += 2.0
        }
        return PathMatch(
            path = path,
            score = score - scalars.size.toDouble() / 1000.0,
            positions = positions.toList(),
        )
    }

    fun filter(query: String, paths: List<String>, limit: Int): PathFilterResult {
        val matched = paths.mapNotNull { match(query, it) }.sortedWith { a, b ->
            if (a.score != b.score) b.score.compareTo(a.score) else a.path.compareTo(b.path)
        }
        return PathFilterResult(matches = matched.take(limit), total = matched.size)
    }

    private fun normalize(query: String): IntArray {
        val out = mutableListOf<Int>()
        query.codePoints().forEach { cp ->
            if (!Character.isWhitespace(cp)) out.add(Character.toLowerCase(cp))
        }
        return out.toIntArray()
    }
}

/** 从 Markdown 回复或工具调用中提取本地媒体文件路径引用。 */
object MediaReferences {
    private val SCHEME_REGEX = Regex("""^[a-zA-Z][a-zA-Z\d+.-]*:""")
    private val DRIVE_REGEX = Regex("""^[a-zA-Z]:[\\/]""")
    private val PATH_START_REGEX = Regex("""^(?:/(?!/)|~[\\/]|\.{1,2}[\\/]|[a-zA-Z]:[\\/]|[fF][iI][lL][eE]:)""")
    private val FENCE_REGEX = Regex("""^\s*(`{3,}|~{3,})""")
    private val INLINE_TOKEN_REGEX = Regex("""!\[[^\]]*]\(([^)\n]+)\)|\[[^\]]+]\(([^)\n]+)\)|`([^`\n]+)`""")

    /** 判断文本是否指向本地媒体文件路径。 */
    fun path(text: String): String? {
        val value = text.trim()
        if (value.isEmpty() || '\n' in value || value.startsWith("#") || value.startsWith("//")) return null
        if (hasScheme(value) && !hasDrive(value) && !value.lowercase(Locale.ROOT).startsWith("file:")) return null
        if (value.any { it.isWhitespace() } && !hasPathStart(value)) return null
        return if (FilePath.mediaKind(value) == null) null else value
    }

    /**
     * Extracts all local media paths referenced in Markdown body text and top-level `ui gallery`
     * reply cards in document order (skipping ordinary fenced code blocks, nested cards inside
     * code blocks, and remote URLs; deduplicated by [sameFile]).
     */
    fun inMarkdown(markdown: String): List<String> {
        val found = mutableListOf<String>()
        val seen = hashSetOf<String>()
        fun add(candidate: String?) {
            val p = candidate ?: return
            if (seen.add(sameFile(p))) found.add(p)
        }

        val normalized = if ('\r' in markdown) {
            markdown.replace("\r\n", "\n").replace('\r', '\n')
        } else {
            markdown
        }

        var fenceChar: Char? = null
        var fenceLen = 0
        var inGalleryFence = false
        val galleryLines = mutableListOf<String>()

        fun flushGallery() {
            if (!inGalleryFence) return
            val card = ReplyCard.parse("gallery", galleryLines.joinToString("\n"), done = true)
            for (item in card.galleryItems()) {
                add(localGalleryMediaPath(item.path))
            }
            galleryLines.clear()
            inGalleryFence = false
        }

        for (line in normalized.split('\n')) {
            val fenceMatch = FENCE_REGEX.find(line)
            val fence = fenceMatch?.groupValues?.get(1)
            if (fence != null) {
                val ch = fence[0]
                val afterFence = line.substring(fenceMatch.range.last + 1)
                if (fenceChar == null) {
                    if (ch != '`' || '`' !in afterFence) {
                        fenceChar = ch
                        fenceLen = fence.length
                        inGalleryFence = ReplyCard.cardTypeForFenceInfo(afterFence) == "gallery"
                        if (inGalleryFence) galleryLines.clear()
                        continue
                    }
                } else if (fenceChar == ch && fence.length >= fenceLen && afterFence.all { it == ' ' || it == '\t' }) {
                    flushGallery()
                    fenceChar = null
                    fenceLen = 0
                    continue
                }
            }
            if (fenceChar != null) {
                if (inGalleryFence) galleryLines.add(line)
                continue
            }

            for (match in INLINE_TOKEN_REGEX.findAll(line)) {
                val imgDest = match.groupValues[1]
                val linkDest = match.groupValues[2]
                val inlineCode = match.groupValues[3]
                when {
                    imgDest.isNotEmpty() -> {
                        val cleaned = stripMarkdownDest(imgDest)
                        localPath(cleaned)?.takeIf { FilePath.mediaKind(it) != null }?.let(::add)
                    }
                    linkDest.isNotEmpty() -> {
                        val cleaned = stripMarkdownDest(linkDest)
                        localPath(cleaned)?.let(::path)?.let(::add)
                    }
                    inlineCode.isNotEmpty() -> add(path(inlineCode))
                }
            }
        }
        flushGallery()
        return found
    }

    /** 提取工具调用涉及的本地媒体路径（排除删除工具与已内嵌图片）。 */
    fun inTool(tool: ToolEntry): List<String> {
        if (tool.toolKind == ToolEntry.Kind.DELETE) return emptyList()
        if (tool.content.any { it is ToolContent.Ref && it.ref is ContentRef.Image }) return emptyList()
        val paths = mutableListOf<String>()
        for (content in tool.content) {
            when (content) {
                is ToolContent.Diff -> paths.add(content.path)
                is ToolContent.Digest -> if (content.digest.of == ContentDigest.Of.DIFF) {
                    content.digest.path?.let { paths.add(it) }
                }
                else -> Unit
            }
        }
        paths.addAll(tool.locations.map { it.path })
        val seen = hashSetOf<String>()
        return paths.filter { FilePath.mediaKind(it) != null && seen.add(sameFile(it)) }
    }

    /** 归一化同一文件的不同书写方式（斜杠与前导 `./`）。 */
    fun sameFile(path: String): String {
        var file = path.replace('\\', '/')
        while (file.startsWith("./")) file = file.removePrefix("./")
        return file
    }

    /**
     * Ordered, deduplicated path candidates to send to `media.read` for a referenced [path].
     *
     * The host authorizes out-of-project media by checking whether the session's raw thread text
     * mentions the requested path string. Trying both raw and percent-encoded/decoded forms ensures
     * authorization succeeds without relaxing host security checks.
     */
    fun readCandidates(path: String): List<String> {
        val result = ArrayList<String>(3)
        fun appendUnique(candidate: String?) {
            if (!candidate.isNullOrEmpty() && candidate !in result) {
                result.add(candidate)
            }
        }
        appendUnique(path)
        if (LocalFileLink.isFileUri(path)) {
            LocalFileLink.parseFileUriPath(path)?.let(::appendUnique)
            if ('%' in path) {
                val decoded = LocalFileLink.percentDecode(path)
                if (decoded != null && '#' !in decoded && '?' !in decoded) {
                    appendUnique(decoded)
                }
            } else {
                appendUnique(LocalFileLink.encodeFileUri(path))
            }
        } else {
            if ('%' in path) {
                appendUnique(LocalFileLink.percentDecode(path))
            } else {
                val encoded = LocalFileLink.encodePathForMediaFallback(path)
                if (encoded != path) {
                    appendUnique(encoded)
                }
            }
        }
        return result
    }

    /** Extracts a user-facing file name for a media path or `file:` URI. */
    fun displayName(path: String): String {
        val normalized = LocalFileLink.displayPath(path).replace('\\', '/')
        return FilePath.name(normalized)
    }

    private fun stripMarkdownDest(raw: String): String {
        val trimmed = raw.trim()
        if (trimmed.startsWith("<") && trimmed.endsWith(">")) {
            return trimmed.substring(1, trimmed.length - 1)
        }
        // 去除可选的 Markdown 链接标题，如 `path/to/a.png "title"`
        val quoteIdx = trimmed.indexOfFirst { it == '"' || it == '\'' }
        return if (quoteIdx > 0 && trimmed[quoteIdx - 1].isWhitespace()) {
            trimmed.substring(0, quoteIdx).trimEnd()
        } else {
            trimmed
        }
    }

    private fun localPath(raw: String): String? {
        if (raw.isEmpty() || raw.startsWith("#") || raw.startsWith("//")) return null
        if (hasScheme(raw) && !hasDrive(raw) && !raw.lowercase(Locale.ROOT).startsWith("file:")) return null
        return runCatching { URLDecoder.decode(raw, StandardCharsets.UTF_8) }.getOrDefault(raw)
    }

    /** Validates a gallery file cell as a local media path while preserving literal `+` and spaces. */
    private fun localGalleryMediaPath(raw: String): String? {
        val value = raw.trim()
        if (value.isEmpty() || '\n' in value || '\r' in value || value.startsWith("#") || value.startsWith("//")) {
            return null
        }
        if (hasScheme(value) && !hasDrive(value) && !value.lowercase(Locale.ROOT).startsWith("file:")) {
            return null
        }
        val pathForExt = if (LocalFileLink.isFileUri(value)) LocalFileLink.displayPath(value) else value
        return if (FilePath.mediaKind(pathForExt) == null) null else value
    }

    private fun hasScheme(text: String): Boolean = SCHEME_REGEX.containsMatchIn(text)
    private fun hasDrive(text: String): Boolean = DRIVE_REGEX.containsMatchIn(text)
    private fun hasPathStart(text: String): Boolean = PATH_START_REGEX.containsMatchIn(text)
}

// ============================================================================
// File Write Result, Size Limits, Diff Gutter Marks, and Editor Find/Replace
// ============================================================================

/** Result of `files.write`: the new byte SHA-256 version and byte length on disk. */
@Serializable
data class FileWritten(
    val version: String,
    val size: Int,
)

/** Size caps matching the host's `files.write` limits (`1 MiB` text, `10 MB` HTML). */
object FileWriteLimits {
    const val TEXT_BYTES: Int = 1024 * 1024
    const val HTML_BYTES: Int = 10_000_000

    fun limitForPath(path: String): Int {
        val ext = FilePath.name(path).substringAfterLast('.', "").lowercase(Locale.ROOT)
        return if (ext == "html" || ext == "htm") HTML_BYTES else TEXT_BYTES
    }
}

/** Git gutter markings mapped to 1-based line numbers in the current file text. */
data class CodeChanges(
    /** 1-based lines that were added or modified. */
    val changed: Set<Int> = emptySet(),
    /** 1-based lines immediately following a deleted stretch (0 indicates deletion after the last line). */
    val removedBefore: Set<Int> = emptySet(),
) {
    val isEmpty: Boolean get() = changed.isEmpty() && removedBefore.isEmpty()

    companion object {
        fun from(diff: LineDiff): CodeChanges {
            val changed = HashSet<Int>()
            val removedBefore = HashSet<Int>()
            var pendingRemoval = false
            for (line in diff.lines) {
                when (line.kind) {
                    DiffLine.Kind.ADDED -> {
                        line.newNumber?.let { changed.add(it) }
                        pendingRemoval = false
                    }
                    DiffLine.Kind.REMOVED -> {
                        pendingRemoval = true
                    }
                    DiffLine.Kind.CONTEXT -> {
                        if (pendingRemoval) {
                            line.newNumber?.let { removedBefore.add(it) }
                            pendingRemoval = false
                        }
                    }
                }
            }
            if (pendingRemoval) {
                removedBefore.add(0)
            }
            return CodeChanges(changed = changed, removedBefore = removedBefore)
        }
    }
}

/** Search options for the in-editor Find & Replace bar. */
data class EditorFindOptions(
    val matchCase: Boolean = false,
    val wholeWord: Boolean = false,
    val regex: Boolean = false,
)

/** A half-open character range `[start, end)` matched inside editor text. */
data class EditorFindMatch(
    val start: Int,
    val end: Int,
) {
    val length: Int get() = (end - start).coerceAtLeast(0)
}

/** Pure find & replace engine shared between the monospace editor and unit tests. */
object EditorFindEngine {
    /** Finds all non-overlapping matches of [query] inside [text]. Fails only on invalid regex syntax. */
    fun findAll(
        text: String,
        query: String,
        options: EditorFindOptions = EditorFindOptions(),
    ): Result<List<EditorFindMatch>> {
        if (query.isEmpty() || text.isEmpty()) return Result.success(emptyList())
        val compiled = compileRegex(query, options).getOrElse { return Result.failure(it) }
        val matches = mutableListOf<EditorFindMatch>()
        var cursor = 0
        while (cursor <= text.length) {
            val found = compiled.find(text, cursor) ?: break
            val start = found.range.first
            val end = found.range.last + 1
            if (end > start) {
                if (!options.wholeWord || hasWholeWordBoundaries(text, start, end)) {
                    matches.add(EditorFindMatch(start = start, end = end))
                    cursor = end
                } else {
                    cursor = start + Character.charCount(text.codePointAt(start))
                }
            } else {
                cursor = if (start < text.length) {
                    start + Character.charCount(text.codePointAt(start))
                } else {
                    start + 1
                }
            }
        }
        return Result.success(matches)
    }

    /** Replaces all matches of [query] in [text] with [replacement], returning `(updatedText, count)`. */
    fun replaceAll(
        text: String,
        query: String,
        replacement: String,
        options: EditorFindOptions = EditorFindOptions(),
    ): Result<Pair<String, Int>> {
        val matches = findAll(text, query, options).getOrElse { return Result.failure(it) }
        if (matches.isEmpty()) return Result.success(text to 0)
        val out = StringBuilder(text.length)
        var last = 0
        for (match in matches) {
            out.append(text, last, match.start)
            out.append(replacement)
            last = match.end
        }
        out.append(text, last, text.length)
        return Result.success(out.toString() to matches.size)
    }

    /** Replaces a single [match] range inside [text] with [replacement]. */
    fun replaceOne(text: String, match: EditorFindMatch, replacement: String): String {
        val safeStart = match.start.coerceIn(0, text.length)
        val safeEnd = match.end.coerceIn(safeStart, text.length)
        return buildString(text.length - (safeEnd - safeStart) + replacement.length) {
            append(text, 0, safeStart)
            append(replacement)
            append(text, safeEnd, text.length)
        }
    }

    // Unicode word character class matching desktop CodeMirror's charCategorizer (letters,
    // numbers, combining marks, and underscore). Explicit lookarounds avoid both JVM/ICU `\b`
    // divergence and Android ICU's lack of `(?U)` support; [hasWholeWordBoundaries] additionally
    // guards supplementary-plane code points whose surrogate pairs OpenJDK's lookbehind splits.
    private const val UNICODE_WORD_CHAR = "[\\p{L}\\p{N}\\p{M}_]"
    private const val UNICODE_WORD_BOUNDARY = "(?:(?<!$UNICODE_WORD_CHAR)|(?!$UNICODE_WORD_CHAR))"

    private fun isUnicodeWordCodePoint(cp: Int): Boolean {
        if (cp == '_'.code) return true
        return when (Character.getType(cp).toByte()) {
            Character.UPPERCASE_LETTER,
            Character.LOWERCASE_LETTER,
            Character.TITLECASE_LETTER,
            Character.MODIFIER_LETTER,
            Character.OTHER_LETTER,
            Character.DECIMAL_DIGIT_NUMBER,
            Character.LETTER_NUMBER,
            Character.OTHER_NUMBER,
            Character.NON_SPACING_MARK,
            Character.COMBINING_SPACING_MARK,
            Character.ENCLOSING_MARK,
            -> true
            else -> false
        }
    }

    private fun hasWholeWordBoundaries(text: String, start: Int, end: Int): Boolean {
        if (start >= end) return false
        val beforeIsWord = start > 0 && isUnicodeWordCodePoint(Character.codePointBefore(text, start))
        val firstIsWord = isUnicodeWordCodePoint(Character.codePointAt(text, start))
        val lastIsWord = isUnicodeWordCodePoint(Character.codePointBefore(text, end))
        val afterIsWord = end < text.length && isUnicodeWordCodePoint(Character.codePointAt(text, end))
        return (!beforeIsWord || !firstIsWord) && (!afterIsWord || !lastIsWord)
    }

    private fun compileRegex(query: String, options: EditorFindOptions): Result<Regex> {
        val base = if (options.regex) query else Regex.escape(query)
        val pattern = if (options.wholeWord) {
            "$UNICODE_WORD_BOUNDARY(?:$base)$UNICODE_WORD_BOUNDARY"
        } else {
            base
        }
        var flags = Pattern.MULTILINE
        if (!options.matchCase) {
            flags = flags or Pattern.CASE_INSENSITIVE or Pattern.UNICODE_CASE
        }
        return runCatching { Pattern.compile(pattern, flags).toRegex() }
    }
}
