package cn.sparkon.tutti.ui.common

import android.graphics.Bitmap
import android.graphics.BitmapFactory
import android.graphics.BlendMode
import android.graphics.Canvas
import android.graphics.Color
import android.graphics.ColorMatrixColorFilter
import android.graphics.DashPathEffect
import android.graphics.LinearGradient
import android.graphics.Matrix
import android.graphics.Paint
import android.graphics.Path
import android.graphics.PorterDuff
import android.graphics.PorterDuffXfermode
import android.graphics.RadialGradient
import android.graphics.RectF
import android.graphics.Shader
import android.os.Build
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.asImageBitmap
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineDispatcher
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.theme.parseSvgPathSafe
import sh.kettu.kit.model.PROJECT_ICON_IMAGE_MAX_PX
import sh.kettu.kit.model.PROJECT_ICON_SVG_MAX_BYTES
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.ProjectIconImageMimeType
import java.nio.ByteBuffer
import java.nio.charset.CodingErrorAction
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt
import kotlin.math.tan

internal const val PROJECT_ICON_CACHE_MAX_ENTRIES: Int = 64
internal const val PROJECT_ICON_CACHE_MAX_BYTES: Int = 2 * 1024 * 1024
internal const val PROJECT_ICON_SVG_RASTER_MAX_PX: Int = 128
private const val PROJECT_ICON_FAILED_ENTRY_BYTES: Int = 64

/** Cached outcome for decoding a custom project icon `data:` URL. */
internal sealed interface ProjectIconDecodeEntry {
    data class Ready(
        val bitmap: ImageBitmap,
        val byteCount: Int,
    ) : ProjectIconDecodeEntry

    data object Failed : ProjectIconDecodeEntry
}

/**
 * Bounded in-memory LRU cache and off-main-thread decoder for `ProjectIcon.Image` `data:` URLs.
 *
 * Enforces strict MIME, Base64, raw byte-size, magic-byte, and pixel-dimension bounds before
 * decoding, negatively caches invalid/corrupt payloads to prevent repeated decode storms while
 * scrolling, and propagates coroutine cancellation cleanly without poisoning the cache.
 */
internal class ProjectIconImageCache(
    private val maxEntries: Int = PROJECT_ICON_CACHE_MAX_ENTRIES,
    private val maxBytes: Int = PROJECT_ICON_CACHE_MAX_BYTES,
    private val decodeDispatcher: CoroutineDispatcher = Dispatchers.Default,
    private val rasterDecoder: (ByteArray) -> ImageBitmap? = ::decodeProjectIconRasterBitmap,
    private val svgDecoder: (ParsedProjectIconSvg) -> ImageBitmap? = ::rasterizeProjectIconSvg,
) {
    private val lock = Any()
    private val entries = LinkedHashMap<String, ProjectIconDecodeEntry>(16, 0.75f, true)
    private var totalBytes: Int = 0

    /** Synchronously peeks the LRU cache without blocking or starting a decode. */
    fun peek(dataUrl: String): ProjectIconDecodeEntry? = synchronized(lock) {
        entries[dataUrl]
    }

    /**
     * Decodes [dataUrl] off the main thread on [decodeDispatcher], validates its format and bounds,
     * caches the outcome (including failures), and returns the decoded [ImageBitmap] or `null`.
     */
    suspend fun load(dataUrl: String): ImageBitmap? {
        when (val cached = peek(dataUrl)) {
            is ProjectIconDecodeEntry.Ready -> return cached.bitmap
            ProjectIconDecodeEntry.Failed -> return null
            null -> Unit
        }
        return withContext(decodeDispatcher) {
            when (val cached = peek(dataUrl)) {
                is ProjectIconDecodeEntry.Ready -> return@withContext cached.bitmap
                ProjectIconDecodeEntry.Failed -> return@withContext null
                null -> Unit
            }
            val parsed = ProjectIcon.parseImageDataUrl(dataUrl)
            if (parsed == null) {
                put(dataUrl, ProjectIconDecodeEntry.Failed)
                return@withContext null
            }
            val decoded = try {
                when (parsed.mimeType) {
                    ProjectIconImageMimeType.Png,
                    ProjectIconImageMimeType.Webp,
                    -> {
                        val header = ProjectIcon.inspectRasterImage(parsed.mimeType, parsed.bytes)
                        if (header == null) {
                            null
                        } else {
                            rasterDecoder(parsed.bytes)?.takeIf { bmp ->
                                bmp.width in 1..PROJECT_ICON_IMAGE_MAX_PX &&
                                    bmp.height in 1..PROJECT_ICON_IMAGE_MAX_PX
                            }
                        }
                    }
                    ProjectIconImageMimeType.Svg -> {
                        val doc = ProjectIconSvgParser.parse(parsed.bytes)
                        if (doc == null) {
                            null
                        } else {
                            svgDecoder(doc)?.takeIf { bmp ->
                                bmp.width in 1..PROJECT_ICON_SVG_RASTER_MAX_PX &&
                                    bmp.height in 1..PROJECT_ICON_SVG_RASTER_MAX_PX
                            }
                        }
                    }
                }
            } catch (ce: CancellationException) {
                throw ce
            } catch (_: Throwable) {
                null
            }
            if (decoded != null) {
                val weight = maxOf(1, decoded.width * decoded.height * 4)
                put(dataUrl, ProjectIconDecodeEntry.Ready(decoded, weight))
                decoded
            } else {
                put(dataUrl, ProjectIconDecodeEntry.Failed)
                null
            }
        }
    }

    fun clear() = synchronized(lock) {
        entries.clear()
        totalBytes = 0
    }

    internal fun size(): Int = synchronized(lock) { entries.size }

    internal fun currentBytes(): Int = synchronized(lock) { totalBytes }

    private fun entryWeight(entry: ProjectIconDecodeEntry): Int = when (entry) {
        is ProjectIconDecodeEntry.Ready -> entry.byteCount
        ProjectIconDecodeEntry.Failed -> PROJECT_ICON_FAILED_ENTRY_BYTES
    }

    private fun put(key: String, entry: ProjectIconDecodeEntry) = synchronized(lock) {
        val weight = entryWeight(entry)
        val previous = entries.put(key, entry)
        if (previous != null) {
            totalBytes -= entryWeight(previous)
        }
        totalBytes += weight
        trimToBudgetLocked()
    }

    private fun trimToBudgetLocked() {
        val iterator = entries.entries.iterator()
        while (iterator.hasNext() && (entries.size > maxEntries || totalBytes > maxBytes)) {
            val eldest = iterator.next()
            totalBytes -= entryWeight(eldest.value)
            iterator.remove()
        }
        if (totalBytes < 0) totalBytes = 0
    }
}

/** Process-wide LRU registry backing `ProjectIconMark` image rendering. */
internal object ProjectIconImageRegistry {
    private val cache = ProjectIconImageCache()

    fun peek(dataUrl: String): ProjectIconDecodeEntry? = cache.peek(dataUrl)

    suspend fun load(dataUrl: String): ImageBitmap? = cache.load(dataUrl)

    fun clear() = cache.clear()
}

/**
 * Two-pass Android [BitmapFactory] raster decoder enforcing `1..maxPx` per side both before and
 * after decoding so malformed or oversized raster payloads fail closed cleanly.
 */
internal fun decodeProjectIconRasterBitmap(
    bytes: ByteArray,
    maxPx: Int = PROJECT_ICON_IMAGE_MAX_PX,
): ImageBitmap? = runCatching {
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth !in 1..maxPx || bounds.outHeight !in 1..maxPx) return@runCatching null
    val decodeOpts = BitmapFactory.Options().apply {
        inPreferredConfig = Bitmap.Config.ARGB_8888
        inScaled = false
    }
    val decoded = BitmapFactory.decodeByteArray(bytes, 0, bytes.size, decodeOpts) ?: return@runCatching null
    if (decoded.width !in 1..maxPx || decoded.height !in 1..maxPx) {
        decoded.recycle()
        return@runCatching null
    }
    decoded.asImageBitmap()
}.getOrNull()

// ============================================================================
// Lightweight zero-dependency SVG parser & Android Canvas rasterizer for
// host-sanitized <= 16 KiB custom project icons (with fail-closed fallback).
// ============================================================================

internal data class SvgViewBox(
    val minX: Float,
    val minY: Float,
    val width: Float,
    val height: Float,
)

internal sealed interface SvgPaint {
    data object None : SvgPaint
    data object CurrentColor : SvgPaint
    data class Solid(val argb: Int) : SvgPaint
    data class UrlRef(val id: String) : SvgPaint
}

internal enum class SvgLineCap { Butt, Round, Square }
internal enum class SvgLineJoin { Miter, Round, Bevel }
internal enum class SvgFillRule { NonZero, EvenOdd }
internal enum class SvgSpreadMethod { Pad, Reflect, Repeat }

internal sealed interface SvgTransform {
    data class MatrixValues(
        val a: Float,
        val b: Float,
        val c: Float,
        val d: Float,
        val e: Float,
        val f: Float,
    ) : SvgTransform

    data class Translate(val tx: Float, val ty: Float) : SvgTransform
    data class Scale(val sx: Float, val sy: Float) : SvgTransform
    data class Rotate(val degrees: Float, val cx: Float?, val cy: Float?) : SvgTransform
    data class SkewX(val degrees: Float) : SvgTransform
    data class SkewY(val degrees: Float) : SvgTransform
}

internal data class SvgCoord(
    val value: Float,
    val isPercent: Boolean,
)

internal data class SvgGradientStop(
    val offset: Float,
    val colorArgb: Int,
    val opacity: Float,
)

internal sealed interface SvgGradientDef {
    val id: String
    val href: String?
    val userSpaceOnUse: Boolean?
    val spreadMethod: SvgSpreadMethod?
    val transforms: List<SvgTransform>
    val stops: List<SvgGradientStop>

    data class Linear(
        override val id: String,
        override val href: String?,
        override val userSpaceOnUse: Boolean?,
        override val spreadMethod: SvgSpreadMethod?,
        override val transforms: List<SvgTransform>,
        override val stops: List<SvgGradientStop>,
        val x1: SvgCoord?,
        val y1: SvgCoord?,
        val x2: SvgCoord?,
        val y2: SvgCoord?,
    ) : SvgGradientDef

    data class Radial(
        override val id: String,
        override val href: String?,
        override val userSpaceOnUse: Boolean?,
        override val spreadMethod: SvgSpreadMethod?,
        override val transforms: List<SvgTransform>,
        override val stops: List<SvgGradientStop>,
        val cx: SvgCoord?,
        val cy: SvgCoord?,
        val r: SvgCoord?,
    ) : SvgGradientDef
}

internal data class SvgElementNode(
    val tag: String,
    val attrs: Map<String, String>,
    val children: List<SvgElementNode>,
)

internal data class ParsedProjectIconSvg(
    val viewBox: SvgViewBox,
    val aspectWidth: Float,
    val aspectHeight: Float,
    val root: SvgElementNode,
    val byId: Map<String, SvgElementNode>,
    val gradients: Map<String, SvgGradientDef>,
    val clipPaths: Map<String, SvgElementNode>,
    val cssRules: Map<String, Map<String, String>>,
)

/**
 * Pure-Kotlin strict allowlist SVG parser for lightweight custom project icons.
 * Rejects XXE/DTD internal subsets, processing instructions, `<script>`/`<foreignObject>`,
 * external URLs, NUL bytes, invalid UTF-8, excessive depth/node counts, and SVGs with no
 * drawable primitives.
 */
internal object ProjectIconSvgParser {
    private const val MAX_NODES = 1500
    private const val MAX_DEPTH = 48
    private const val MAX_VIEWBOX_EXTENT = 100_000f
    private const val MAX_DIM_EXTENT = 10_000f

    private val FORBIDDEN_TAGS = setOf("script", "foreignobject", "iframe", "object", "embed")
    private val DRAWABLE_TAGS = setOf(
        "path", "circle", "ellipse", "rect", "line", "polyline", "polygon", "use",
    )
    private val CONTAINER_TAGS = setOf(
        "svg", "g", "defs", "symbol", "clippath", "lineargradient", "radialgradient", "mask",
    )
    private val ALLOWED_TAGS = DRAWABLE_TAGS + CONTAINER_TAGS + setOf("style", "stop", "title", "desc")
    private val SKIPPED_SUBTREE_TAGS = setOf("title", "desc", "metadata", "pattern", "filter")

    private val FRAGMENT_REF_REGEX = Regex("""^#[A-Za-z_][A-Za-z0-9_.:-]*$""")
    private val UNSAFE_CSS_REGEX = Regex(
        """(?:@import|@charset|@namespace|expression\s*\(|javascript\s*:|vbscript\s*:|data\s*:|behavior\s*:)""",
        RegexOption.IGNORE_CASE,
    )
    private val CSS_URL_REGEX = Regex("""url\s*\(([^)]*)\)""", RegexOption.IGNORE_CASE)
    private val NUMERIC_LENGTH_REGEX = Regex("""^\s*([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*(px)?\s*$""", RegexOption.IGNORE_CASE)
    private val COORD_REGEX = Regex("""^\s*([+-]?(?:\d+(?:\.\d+)?|\.\d+))\s*(%|px)?\s*$""", RegexOption.IGNORE_CASE)
    private val TRANSFORM_REGEX = Regex("""([a-zA-Z]+)\s*\(([^)]*)\)""")
    private val NUMBER_TOKEN_REGEX = Regex("""[+-]?(?:\d+(?:\.\d+)?|\.\d+)(?:[eE][+-]?\d+)?""")
    private val ENTITY_REGEX = Regex("""&(#x[0-9a-fA-F]+|#\d+|amp|lt|gt|quot|apos);""")

    fun parse(bytes: ByteArray, maxBytes: Int = PROJECT_ICON_SVG_MAX_BYTES): ParsedProjectIconSvg? {
        if (bytes.isEmpty() || bytes.size > maxBytes) return null
        if (bytes.any { it == 0.toByte() }) return null
        val text = decodeUtf8Strict(bytes) ?: return null
        return parseMarkup(text, maxBytes)
    }

    internal fun parseMarkup(raw: String, maxBytes: Int = PROJECT_ICON_SVG_MAX_BYTES): ParsedProjectIconSvg? {
        if (raw.isEmpty() || raw.length > maxBytes || '\u0000' in raw) return null
        var source = raw.removePrefix("\uFEFF").trim()
        if (Regex("""<!\s*entity\b""", RegexOption.IGNORE_CASE).containsMatchIn(source)) return null

        // Strip safe leading XML declarations, comments, and subset-free SVG DOCTYPE prologs.
        while (source.isNotEmpty()) {
            when {
                source.startsWith("<!--") -> {
                    val end = source.indexOf("-->", 4)
                    if (end < 0) return null
                    source = source.substring(end + 3).trimStart()
                }
                source.startsWith("<?xml", ignoreCase = true) &&
                    (source.length == 5 || source[5].isWhitespace() || source.startsWith("<?xml?>", ignoreCase = true)) -> {
                    val end = source.indexOf("?>", 5)
                    if (end < 0) return null
                    source = source.substring(end + 2).trimStart()
                }
                Regex("""^<!doctype\s+svg\b""", RegexOption.IGNORE_CASE).containsMatchIn(source) -> {
                    val end = source.indexOf('>', 9)
                    if (end < 0) return null
                    val decl = source.substring(0, end + 1)
                    if ('[' in decl) return null
                    source = source.substring(end + 1).trimStart()
                }
                else -> break
            }
        }

        if (!Regex("""^<svg(?:\s|>|/)""", RegexOption.IGNORE_CASE).containsMatchIn(source)) return null
        if (Regex("""<\?|<!(?!--)""").containsMatchIn(source)) return null

        val root = parseXmlTree(source) ?: return null
        if (root.tag != "svg") return null

        val rawViewBox = root.attrs["viewbox"]
        val parsedViewBox = if (rawViewBox != null) {
            parseViewBox(rawViewBox) ?: return null
        } else {
            null
        }
        val width = parseLength(root.attrs["width"])
        val height = parseLength(root.attrs["height"])
        val viewBox = parsedViewBox
            ?: if (width != null && height != null) SvgViewBox(0f, 0f, width, height) else SvgViewBox(0f, 0f, 64f, 64f)
        val aspectWidth = width ?: viewBox.width
        val aspectHeight = height ?: viewBox.height
        if (aspectWidth <= 0f || aspectHeight <= 0f) return null

        val byId = LinkedHashMap<String, SvgElementNode>()
        val gradients = LinkedHashMap<String, SvgGradientDef>()
        val clipPaths = LinkedHashMap<String, SvgElementNode>()
        val cssRules = LinkedHashMap<String, MutableMap<String, String>>()

        collectMetadata(root, byId, gradients, clipPaths, cssRules)
        if (!hasReachableDrawable(root, byId, depth = 0, visited = HashSet())) return null

        return ParsedProjectIconSvg(
            viewBox = viewBox,
            aspectWidth = aspectWidth,
            aspectHeight = aspectHeight,
            root = root,
            byId = byId,
            gradients = gradients,
            clipPaths = clipPaths,
            cssRules = cssRules,
        )
    }

    private fun decodeUtf8Strict(bytes: ByteArray): String? = runCatching {
        val decoder = Charsets.UTF_8.newDecoder()
            .onMalformedInput(CodingErrorAction.REPORT)
            .onUnmappableCharacter(CodingErrorAction.REPORT)
        decoder.decode(ByteBuffer.wrap(bytes)).toString()
    }.getOrNull()

    private class MutableElement(
        val tag: String,
        val attrs: Map<String, String>,
        val skipping: Boolean,
        val children: MutableList<SvgElementNode> = mutableListOf(),
        val textContent: StringBuilder = StringBuilder(),
    )

    private fun parseXmlTree(source: String): SvgElementNode? {
        val stack = ArrayList<MutableElement>()
        var root: SvgElementNode? = null
        var nodeCount = 0
        var pos = 0
        val len = source.length

        while (pos < len) {
            if (source[pos] == '<') {
                if (source.startsWith("<!--", pos)) {
                    val end = source.indexOf("-->", pos + 4)
                    if (end < 0) return null
                    pos = end + 3
                    continue
                }
                var end = pos + 1
                var activeQuote: Char? = null
                while (end < len) {
                    val ch = source[end]
                    if (activeQuote != null) {
                        if (ch == activeQuote) activeQuote = null
                    } else if (ch == '"' || ch == '\'') {
                        activeQuote = ch
                    } else if (ch == '>') {
                        break
                    }
                    end++
                }
                if (end >= len) return null
                val token = source.substring(pos + 1, end).trim()
                pos = end + 1
                if (token.isEmpty()) return null

                if (token.startsWith("/")) {
                    val closeName = token.substring(1).trim().lowercase(Locale.ROOT)
                    if (stack.isEmpty()) return null
                    val frame = stack.removeAt(stack.lastIndex)
                    if (frame.tag != closeName) return null
                    if (!frame.skipping) {
                        val finalAttrs = if (frame.tag == "style") {
                            frame.attrs + ("__css__" to frame.textContent.toString())
                        } else {
                            frame.attrs
                        }
                        val node = SvgElementNode(frame.tag, finalAttrs, frame.children)
                        if (stack.isEmpty()) {
                            root = node
                            break
                        } else {
                            stack.last().children.add(node)
                        }
                    }
                    continue
                }

                if (root != null) return null

                val selfClosing = token.endsWith("/")
                val body = if (selfClosing) token.dropLast(1).trimEnd() else token
                val nameEnd = body.indexOfFirst { it.isWhitespace() }.let { if (it < 0) body.length else it }
                if (nameEnd == 0) return null
                val rawName = body.substring(0, nameEnd)
                if (!rawName[0].isLetter()) return null
                val tag = rawName.lowercase(Locale.ROOT)
                if (tag in FORBIDDEN_TAGS) return null

                nodeCount += 1
                if (nodeCount > MAX_NODES) return null

                val parentSkipping = stack.any { it.skipping }
                if (stack.isEmpty() && tag != "svg") return null

                val rawAttrSlice = body.substring(nameEnd)
                val attrs = parseAttributes(rawAttrSlice) ?: return null
                val skipping = parentSkipping || tag in SKIPPED_SUBTREE_TAGS || tag !in ALLOWED_TAGS

                if (selfClosing) {
                    if (!skipping) {
                        val node = SvgElementNode(tag, attrs, emptyList())
                        if (stack.isEmpty()) {
                            root = node
                            break
                        } else {
                            stack.last().children.add(node)
                        }
                    }
                } else {
                    if (stack.size >= MAX_DEPTH) return null
                    stack.add(MutableElement(tag = tag, attrs = attrs, skipping = skipping))
                }
            } else {
                val nextTag = source.indexOf('<', pos).let { if (it < 0) len else it }
                val text = source.substring(pos, nextTag)
                pos = nextTag
                val current = stack.lastOrNull()
                if (current != null && !current.skipping && current.tag == "style") {
                    current.textContent.append(text)
                }
            }
        }

        if (stack.isNotEmpty() || root == null) return null
        val trailing = source.substring(pos).trim()
        if (trailing.isNotEmpty() && !trailing.startsWith("<!--")) return null
        return root
    }

    private fun parseAttributes(raw: String): Map<String, String>? {
        val attrs = LinkedHashMap<String, String>()
        var i = 0
        val len = raw.length
        while (i < len) {
            while (i < len && raw[i].isWhitespace()) i++
            if (i >= len) break
            val nameStart = i
            while (i < len && isAttrNameChar(raw[i])) i++
            if (i == nameStart) return null
            val lowerName = raw.substring(nameStart, i).lowercase(Locale.ROOT)
            while (i < len && raw[i].isWhitespace()) i++
            if (i >= len || raw[i] != '=') continue
            i++
            while (i < len && raw[i].isWhitespace()) i++
            if (i >= len) return null
            val rawValue: String
            val quote = raw[i]
            if (quote == '"' || quote == '\'') {
                i++
                val endQuote = raw.indexOf(quote, i)
                if (endQuote < 0) return null
                rawValue = raw.substring(i, endQuote)
                i = endQuote + 1
            } else {
                val valStart = i
                while (i < len && !raw[i].isWhitespace() && raw[i] != '/' && raw[i] != '>') i++
                rawValue = raw.substring(valStart, i)
            }
            if (lowerName.startsWith("on")) continue
            val decoded = decodeEntities(rawValue).trim()
            if (lowerName == "href" || lowerName == "xlink:href") {
                if (!FRAGMENT_REF_REGEX.matches(decoded)) continue
            }
            if (decoded.contains("url(", ignoreCase = true) && !hasOnlyLocalUrls(decoded)) continue
            if (UNSAFE_CSS_REGEX.containsMatchIn(decoded)) continue
            attrs[lowerName] = decoded
        }
        return attrs
    }

    private fun isAttrNameChar(ch: Char): Boolean =
        ch.isLetterOrDigit() || ch == '_' || ch == '.' || ch == ':' || ch == '-'

    private fun decodeEntities(input: String): String {
        if ('&' !in input) return input
        return ENTITY_REGEX.replace(input) { match ->
            val body = match.groupValues[1].lowercase(Locale.ROOT)
            when {
                body == "amp" -> "&"
                body == "lt" -> "<"
                body == "gt" -> ">"
                body == "quot" -> "\""
                body == "apos" -> "'"
                body.startsWith("#x") -> {
                    val code = body.substring(2).toIntOrNull(16)
                    if (code != null && code in 1..0x10FFFF) String(Character.toChars(code)) else match.value
                }
                body.startsWith("#") -> {
                    val code = body.substring(1).toIntOrNull(10)
                    if (code != null && code in 1..0x10FFFF) String(Character.toChars(code)) else match.value
                }
                else -> match.value
            }
        }
    }

    private fun hasOnlyLocalUrls(value: String): Boolean {
        for (match in CSS_URL_REGEX.findAll(value)) {
            val inner = match.groupValues[1].trim().trim('\'', '"').trim()
            if (!FRAGMENT_REF_REGEX.matches(inner)) return false
        }
        return true
    }

    private fun collectMetadata(
        node: SvgElementNode,
        byId: MutableMap<String, SvgElementNode>,
        gradients: MutableMap<String, SvgGradientDef>,
        clipPaths: MutableMap<String, SvgElementNode>,
        cssRules: MutableMap<String, MutableMap<String, String>>,
    ) {
        val id = node.attrs["id"]?.takeIf { it.isNotBlank() }
        if (id != null && id !in byId) {
            byId[id] = node
        }
        when (node.tag) {
            "style" -> parseStyleBlock(node.attrs["__css__"].orEmpty(), cssRules)
            "clippath" -> if (id != null) clipPaths[id] = node
            "lineargradient" -> if (id != null) parseLinearGradient(id, node)?.let { gradients[id] = it }
            "radialgradient" -> if (id != null) parseRadialGradient(id, node)?.let { gradients[id] = it }
        }
        for (child in node.children) {
            collectMetadata(child, byId, gradients, clipPaths, cssRules)
        }
    }

    private fun parseStyleBlock(
        rawCss: String,
        target: MutableMap<String, MutableMap<String, String>>,
    ) {
        val stripped = rawCss.replace(Regex("""/\*[\s\S]*?\*/"""), "")
        val decoded = decodeEntities(stripped)
        if ('<' in decoded || '>' in decoded) return
        if (UNSAFE_CSS_REGEX.containsMatchIn(decoded)) return
        if (!hasOnlyLocalUrls(decoded)) return

        val ruleRegex = Regex("""([^{}]+)\{([^{}]*)\}""")
        for (match in ruleRegex.findAll(decoded)) {
            val selectors = match.groupValues[1].split(',').map { it.trim() }.filter { it.isNotEmpty() }
            val decls = parseInlineStyle(match.groupValues[2])
            if (decls.isEmpty()) continue
            for (sel in selectors) {
                val normalizedSel = when {
                    sel.startsWith('.') || sel.startsWith('#') -> sel
                    sel.all { it.isLetterOrDigit() || it == '-' } -> sel.lowercase(Locale.ROOT)
                    else -> continue
                }
                val bucket = target.getOrPut(normalizedSel) { LinkedHashMap() }
                bucket.putAll(decls)
            }
        }
    }

    internal fun parseInlineStyle(raw: String): Map<String, String> {
        if (raw.isBlank()) return emptyMap()
        if (UNSAFE_CSS_REGEX.containsMatchIn(raw) || !hasOnlyLocalUrls(raw)) return emptyMap()
        val out = LinkedHashMap<String, String>()
        for (part in raw.split(';')) {
            val colon = part.indexOf(':')
            if (colon <= 0) continue
            val key = part.substring(0, colon).trim().lowercase(Locale.ROOT)
            val value = part.substring(colon + 1).trim()
            if (key.isNotEmpty() && value.isNotEmpty()) {
                out[key] = value
            }
        }
        return out
    }

    private fun parseLinearGradient(id: String, node: SvgElementNode): SvgGradientDef.Linear? {
        val stops = parseGradientStops(node)
        val href = (node.attrs["href"] ?: node.attrs["xlink:href"])?.removePrefix("#")
        if (stops.isEmpty() && href == null) return null
        val units = node.attrs["gradientunits"]?.lowercase(Locale.ROOT)
        val userSpace = when (units) {
            "userspaceonuse" -> true
            "objectboundingbox" -> false
            else -> null
        }
        return SvgGradientDef.Linear(
            id = id,
            href = href,
            userSpaceOnUse = userSpace,
            spreadMethod = parseSpreadMethod(node.attrs["spreadmethod"]),
            transforms = parseTransforms(node.attrs["gradienttransform"]),
            stops = stops,
            x1 = parseCoord(node.attrs["x1"]),
            y1 = parseCoord(node.attrs["y1"]),
            x2 = parseCoord(node.attrs["x2"]),
            y2 = parseCoord(node.attrs["y2"]),
        )
    }

    private fun parseRadialGradient(id: String, node: SvgElementNode): SvgGradientDef.Radial? {
        val stops = parseGradientStops(node)
        val href = (node.attrs["href"] ?: node.attrs["xlink:href"])?.removePrefix("#")
        if (stops.isEmpty() && href == null) return null
        val units = node.attrs["gradientunits"]?.lowercase(Locale.ROOT)
        val userSpace = when (units) {
            "userspaceonuse" -> true
            "objectboundingbox" -> false
            else -> null
        }
        return SvgGradientDef.Radial(
            id = id,
            href = href,
            userSpaceOnUse = userSpace,
            spreadMethod = parseSpreadMethod(node.attrs["spreadmethod"]),
            transforms = parseTransforms(node.attrs["gradienttransform"]),
            stops = stops,
            cx = parseCoord(node.attrs["cx"]),
            cy = parseCoord(node.attrs["cy"]),
            r = parseCoord(node.attrs["r"]),
        )
    }

    private fun parseGradientStops(node: SvgElementNode): List<SvgGradientStop> {
        val out = mutableListOf<SvgGradientStop>()
        for (child in node.children) {
            if (child.tag != "stop") continue
            val styleDecls = parseInlineStyle(child.attrs["style"].orEmpty())
            val rawOffset = child.attrs["offset"] ?: "0"
            val offsetCoord = parseCoord(rawOffset)
            val offset = when {
                offsetCoord == null -> 0f
                offsetCoord.isPercent -> (offsetCoord.value / 100f).coerceIn(0f, 1f)
                else -> offsetCoord.value.coerceIn(0f, 1f)
            }
            val rawColor = styleDecls["stop-color"] ?: child.attrs["stop-color"] ?: "#000000"
            val paint = parsePaint(rawColor)
            val argb = when (paint) {
                is SvgPaint.Solid -> paint.argb
                SvgPaint.CurrentColor -> 0xFF000000.toInt()
                else -> continue
            }
            val rawOpacity = styleDecls["stop-opacity"] ?: child.attrs["stop-opacity"]
            val opacity = rawOpacity?.toFloatOrNull()?.takeIf { it.isFinite() }?.coerceIn(0f, 1f) ?: 1f
            out.add(SvgGradientStop(offset = offset, colorArgb = argb, opacity = opacity))
        }
        return out.sortedBy { it.offset }
    }

    private fun hasReachableDrawable(
        node: SvgElementNode,
        byId: Map<String, SvgElementNode>,
        depth: Int,
        visited: MutableSet<String>,
    ): Boolean {
        if (depth > 16) return false
        if (node.tag == "defs" || node.tag == "symbol" || node.tag == "clippath" || node.tag == "mask") return false
        if (node.attrs["display"]?.equals("none", ignoreCase = true) == true) return false
        if (node.tag == "use") {
            val refId = (node.attrs["href"] ?: node.attrs["xlink:href"])?.removePrefix("#") ?: return false
            if (!visited.add(refId)) return false
            val target = byId[refId] ?: return false
            val found = if (target.tag in DRAWABLE_TAGS && target.tag != "use") {
                true
            } else {
                target.children.any { hasReachableDrawable(it, byId, depth + 1, visited) }
            }
            visited.remove(refId)
            return found
        }
        if (node.tag in DRAWABLE_TAGS) return true
        return node.children.any { hasReachableDrawable(it, byId, depth + 1, visited) }
    }

    private fun parseViewBox(raw: String): SvgViewBox? {
        val nums = parseNumberList(raw)
        if (nums.size != 4) return null
        val (minX, minY, w, h) = nums
        if (w <= 0f || h <= 0f || w > MAX_VIEWBOX_EXTENT || h > MAX_VIEWBOX_EXTENT) return null
        return SvgViewBox(minX, minY, w, h)
    }

    internal fun parseLength(raw: String?): Float? {
        if (raw.isNullOrBlank()) return null
        val match = NUMERIC_LENGTH_REGEX.matchEntire(raw) ?: return null
        val num = match.groupValues[1].toFloatOrNull() ?: return null
        return if (num.isFinite() && num > 0f && num <= MAX_DIM_EXTENT) num else null
    }

    internal fun parseCoord(raw: String?): SvgCoord? {
        if (raw.isNullOrBlank()) return null
        val match = COORD_REGEX.matchEntire(raw) ?: return null
        val num = match.groupValues[1].toFloatOrNull() ?: return null
        if (!num.isFinite()) return null
        return SvgCoord(value = num, isPercent = match.groupValues[2] == "%")
    }

    internal fun parseNumberList(raw: String?): List<Float> {
        if (raw.isNullOrBlank()) return emptyList()
        val out = mutableListOf<Float>()
        for (match in NUMBER_TOKEN_REGEX.findAll(raw)) {
            val v = match.value.toFloatOrNull() ?: continue
            if (v.isFinite()) out.add(v)
        }
        return out
    }

    internal fun parseTransforms(raw: String?): List<SvgTransform> {
        if (raw.isNullOrBlank()) return emptyList()
        val out = mutableListOf<SvgTransform>()
        for (match in TRANSFORM_REGEX.findAll(raw)) {
            val fn = match.groupValues[1].lowercase(Locale.ROOT)
            val args = parseNumberList(match.groupValues[2])
            when (fn) {
                "translate" -> if (args.isNotEmpty()) {
                    out.add(SvgTransform.Translate(args[0], args.getOrElse(1) { 0f }))
                }
                "scale" -> if (args.isNotEmpty()) {
                    out.add(SvgTransform.Scale(args[0], args.getOrElse(1) { args[0] }))
                }
                "rotate" -> if (args.isNotEmpty()) {
                    val cx = if (args.size >= 3) args[1] else null
                    val cy = if (args.size >= 3) args[2] else null
                    out.add(SvgTransform.Rotate(args[0], cx, cy))
                }
                "matrix" -> if (args.size >= 6) {
                    out.add(SvgTransform.MatrixValues(args[0], args[1], args[2], args[3], args[4], args[5]))
                }
                "skewx" -> if (args.isNotEmpty()) {
                    out.add(SvgTransform.SkewX(args[0]))
                }
                "skewy" -> if (args.isNotEmpty()) {
                    out.add(SvgTransform.SkewY(args[0]))
                }
            }
        }
        return out
    }

    /** A `transform` attribute turned around the node's `transform-origin`, when that is given in plain numbers. */
    internal fun parseNodeTransforms(attrs: Map<String, String>): List<SvgTransform> {
        val transforms = parseTransforms(attrs["transform"])
        val origin = attrs["transform-origin"]
        if (transforms.isEmpty() || origin == null || origin.any { it.isLetter() || it == '%' }) return transforms
        val (x, y) = parseNumberList(origin).takeIf { it.size == 2 } ?: return transforms
        return listOf(SvgTransform.Translate(x, y)) + transforms + SvgTransform.Translate(-x, -y)
    }

    internal fun parsePaint(raw: String?): SvgPaint? {
        val value = raw?.trim()?.takeIf { it.isNotEmpty() } ?: return null
        val lower = value.lowercase(Locale.ROOT)
        if (lower == "none") return SvgPaint.None
        if (lower == "transparent") return SvgPaint.Solid(0x00000000)
        if (lower == "currentcolor") return SvgPaint.CurrentColor
        if (lower.startsWith("url(")) {
            val match = CSS_URL_REGEX.find(value) ?: return null
            val inner = match.groupValues[1].trim().trim('\'', '"').trim()
            if (!FRAGMENT_REF_REGEX.matches(inner)) return null
            return SvgPaint.UrlRef(inner.removePrefix("#"))
        }
        val argb = parseColorArgb(lower) ?: return null
        return SvgPaint.Solid(argb)
    }

    private fun parseSpreadMethod(raw: String?): SvgSpreadMethod? = when (raw?.trim()?.lowercase(Locale.ROOT)) {
        "pad" -> SvgSpreadMethod.Pad
        "reflect" -> SvgSpreadMethod.Reflect
        "repeat" -> SvgSpreadMethod.Repeat
        else -> null
    }

    internal fun parseColorArgb(lower: String): Int? {
        if (lower.startsWith("#")) {
            val hex = lower.substring(1)
            return when (hex.length) {
                3 -> {
                    val r = hex[0].digitToIntOrNull(16) ?: return null
                    val g = hex[1].digitToIntOrNull(16) ?: return null
                    val b = hex[2].digitToIntOrNull(16) ?: return null
                    (0xFF shl 24) or ((r * 17) shl 16) or ((g * 17) shl 8) or (b * 17)
                }
                4 -> {
                    val r = hex[0].digitToIntOrNull(16) ?: return null
                    val g = hex[1].digitToIntOrNull(16) ?: return null
                    val b = hex[2].digitToIntOrNull(16) ?: return null
                    val a = hex[3].digitToIntOrNull(16) ?: return null
                    ((a * 17) shl 24) or ((r * 17) shl 16) or ((g * 17) shl 8) or (b * 17)
                }
                6 -> {
                    val rgb = hex.toIntOrNull(16) ?: return null
                    (0xFF shl 24) or rgb
                }
                8 -> {
                    val rgba = hex.toLongOrNull(16) ?: return null
                    val r = ((rgba ushr 24) and 0xFF).toInt()
                    val g = ((rgba ushr 16) and 0xFF).toInt()
                    val b = ((rgba ushr 8) and 0xFF).toInt()
                    val a = (rgba and 0xFF).toInt()
                    (a shl 24) or (r shl 16) or (g shl 8) or b
                }
                else -> null
            }
        }
        if (lower.startsWith("rgb(") || lower.startsWith("rgba(")) {
            val open = lower.indexOf('(')
            val close = lower.lastIndexOf(')')
            if (open < 0 || close <= open) return null
            val tokens = lower.substring(open + 1, close)
                .replace('/', ' ')
                .split(Regex("""[\s,]+"""))
                .filter { it.isNotEmpty() }
            if (tokens.size < 3 || tokens.size > 4) return null
            val r = parseRgbChannel(tokens[0]) ?: return null
            val g = parseRgbChannel(tokens[1]) ?: return null
            val b = parseRgbChannel(tokens[2]) ?: return null
            val a = if (tokens.size == 4) parseAlphaChannel(tokens[3]) ?: return null else 255
            return (a shl 24) or (r shl 16) or (g shl 8) or b
        }
        return NAMED_COLORS[lower]
    }

    private fun parseRgbChannel(token: String): Int? {
        return if (token.endsWith("%")) {
            val pct = token.dropLast(1).toFloatOrNull()?.takeIf { it.isFinite() } ?: return null
            ((pct / 100f) * 255f).roundToInt().coerceIn(0, 255)
        } else {
            token.toFloatOrNull()?.takeIf { it.isFinite() }?.roundToInt()?.coerceIn(0, 255)
        }
    }

    private fun parseAlphaChannel(token: String): Int? {
        return if (token.endsWith("%")) {
            val pct = token.dropLast(1).toFloatOrNull()?.takeIf { it.isFinite() } ?: return null
            ((pct / 100f) * 255f).roundToInt().coerceIn(0, 255)
        } else {
            val v = token.toFloatOrNull()?.takeIf { it.isFinite() } ?: return null
            (v * 255f).roundToInt().coerceIn(0, 255)
        }
    }

    private val NAMED_COLORS: Map<String, Int> = mapOf(
        "black" to 0xFF000000.toInt(),
        "white" to 0xFFFFFFFF.toInt(),
        "red" to 0xFFFF0000.toInt(),
        "green" to 0xFF008000.toInt(),
        "lime" to 0xFF00FF00.toInt(),
        "blue" to 0xFF0000FF.toInt(),
        "yellow" to 0xFFFFFF00.toInt(),
        "cyan" to 0xFF00FFFF.toInt(),
        "aqua" to 0xFF00FFFF.toInt(),
        "magenta" to 0xFFFF00FF.toInt(),
        "fuchsia" to 0xFFFF00FF.toInt(),
        "orange" to 0xFFFFA500.toInt(),
        "purple" to 0xFF800080.toInt(),
        "pink" to 0xFFFFC0CB.toInt(),
        "gray" to 0xFF808080.toInt(),
        "grey" to 0xFF808080.toInt(),
        "silver" to 0xFFC0C0C0.toInt(),
        "darkgray" to 0xFFA9A9A9.toInt(),
        "darkgrey" to 0xFFA9A9A9.toInt(),
        "lightgray" to 0xFFD3D3D3.toInt(),
        "lightgrey" to 0xFFD3D3D3.toInt(),
        "navy" to 0xFF000080.toInt(),
        "teal" to 0xFF008080.toInt(),
        "olive" to 0xFF808000.toInt(),
        "maroon" to 0xFF800000.toInt(),
        "indigo" to 0xFF4B0082.toInt(),
        "violet" to 0xFFEE82EE.toInt(),
        "gold" to 0xFFFFD700.toInt(),
        "coral" to 0xFFFF7F50.toInt(),
        "crimson" to 0xFFDC143C.toInt(),
        "skyblue" to 0xFF87CEEB.toInt(),
        "slategray" to 0xFF708090.toInt(),
        "slategrey" to 0xFF708090.toInt(),
        "rebeccapurple" to 0xFF663399.toInt(),
    )
}

/** Rasterizes a validated [ParsedProjectIconSvg] onto an Android [ImageBitmap], or null on failure. */
internal fun rasterizeProjectIconSvg(
    doc: ParsedProjectIconSvg,
    maxSidePx: Int = PROJECT_ICON_SVG_RASTER_MAX_PX,
): ImageBitmap? = runCatching {
    if (maxSidePx <= 0) return@runCatching null
    val scaleOut = maxSidePx.toFloat() / max(doc.aspectWidth, doc.aspectHeight)
    val outW = (doc.aspectWidth * scaleOut).roundToInt().coerceIn(1, maxSidePx)
    val outH = (doc.aspectHeight * scaleOut).roundToInt().coerceIn(1, maxSidePx)
    val bitmap = Bitmap.createBitmap(outW, outH, Bitmap.Config.ARGB_8888)
    val canvas = Canvas(bitmap)

    val vb = doc.viewBox
    val uniformScale = min(outW.toFloat() / vb.width, outH.toFloat() / vb.height)
    val offsetX = (outW.toFloat() - vb.width * uniformScale) / 2f
    val offsetY = (outH.toFloat() - vb.height * uniformScale) / 2f

    canvas.save()
    canvas.translate(offsetX, offsetY)
    canvas.scale(uniformScale, uniformScale)
    canvas.translate(-vb.minX, -vb.minY)

    val state = SvgRasterizerState(doc = doc, canvas = canvas)
    val rootStyle = SvgStyleState.Default.merge(doc.root, doc.cssRules)
    state.drawChildren(doc.root.children, rootStyle)
    canvas.restore()

    if (state.drawnCount == 0) {
        bitmap.recycle()
        return@runCatching null
    }
    bitmap.asImageBitmap()
}.getOrNull()

private data class SvgStyleState(
    val fill: SvgPaint,
    val stroke: SvgPaint,
    val fillOpacity: Float,
    val strokeOpacity: Float,
    val opacity: Float,
    val strokeWidth: Float,
    val strokeLineCap: SvgLineCap,
    val strokeLineJoin: SvgLineJoin,
    val strokeMiterLimit: Float,
    val strokeDash: List<Float>,
    val fillRule: SvgFillRule,
    val color: Int,
    val visible: Boolean,
) {
    fun merge(node: SvgElementNode, cssRules: Map<String, Map<String, String>>): SvgStyleState {
        val merged = LinkedHashMap<String, String>()
        cssRules[node.tag]?.let { merged.putAll(it) }
        node.attrs["class"]
            ?.split(Regex("""\s+"""))
            ?.filter { it.isNotEmpty() }
            ?.forEach { cls -> cssRules[".$cls"]?.let { merged.putAll(it) } }
        node.attrs["id"]?.takeIf { it.isNotEmpty() }?.let { id ->
            cssRules["#$id"]?.let { merged.putAll(it) }
        }
        merged.putAll(node.attrs)
        node.attrs["style"]?.let { merged.putAll(ProjectIconSvgParser.parseInlineStyle(it)) }

        val nextColor = merged["color"]?.let {
            (ProjectIconSvgParser.parsePaint(it) as? SvgPaint.Solid)?.argb
        } ?: color
        val nextFill = merged["fill"]?.let { ProjectIconSvgParser.parsePaint(it) } ?: fill
        val nextStroke = merged["stroke"]?.let { ProjectIconSvgParser.parsePaint(it) } ?: stroke
        val nextFillOpacity = merged["fill-opacity"]?.toFloatOrNull()?.takeIf { it.isFinite() }
            ?.coerceIn(0f, 1f) ?: fillOpacity
        val nextStrokeOpacity = merged["stroke-opacity"]?.toFloatOrNull()?.takeIf { it.isFinite() }
            ?.coerceIn(0f, 1f) ?: strokeOpacity
        val nodeOpacity = merged["opacity"]?.toFloatOrNull()?.takeIf { it.isFinite() }
            ?.coerceIn(0f, 1f) ?: 1f
        val nextStrokeWidth = merged["stroke-width"]?.let {
            ProjectIconSvgParser.parseLength(it) ?: it.toFloatOrNull()?.takeIf { v -> v.isFinite() && v >= 0f }
        } ?: strokeWidth
        val nextCap = when (merged["stroke-linecap"]?.lowercase(Locale.ROOT)) {
            "round" -> SvgLineCap.Round
            "square" -> SvgLineCap.Square
            "butt" -> SvgLineCap.Butt
            else -> strokeLineCap
        }
        val nextJoin = when (merged["stroke-linejoin"]?.lowercase(Locale.ROOT)) {
            "round" -> SvgLineJoin.Round
            "bevel" -> SvgLineJoin.Bevel
            "miter" -> SvgLineJoin.Miter
            else -> strokeLineJoin
        }
        val nextMiter = merged["stroke-miterlimit"]?.toFloatOrNull()?.takeIf { it.isFinite() && it >= 1f }
            ?: strokeMiterLimit
        val nextDash = merged["stroke-dasharray"]?.let { raw ->
            val lengths = ProjectIconSvgParser.parseNumberList(raw).filter { it >= 0f }
            if (lengths.size % 2 == 0) lengths else lengths + lengths
        } ?: strokeDash
        val nextFillRule = when (merged["fill-rule"]?.lowercase(Locale.ROOT)) {
            "evenodd" -> SvgFillRule.EvenOdd
            "nonzero" -> SvgFillRule.NonZero
            else -> fillRule
        }
        val displayNone = merged["display"]?.equals("none", ignoreCase = true) == true
        val visibilityHidden = merged["visibility"]?.equals("hidden", ignoreCase = true) == true
        return SvgStyleState(
            fill = nextFill,
            stroke = nextStroke,
            fillOpacity = nextFillOpacity,
            strokeOpacity = nextStrokeOpacity,
            opacity = (opacity * nodeOpacity).coerceIn(0f, 1f),
            strokeWidth = nextStrokeWidth,
            strokeLineCap = nextCap,
            strokeLineJoin = nextJoin,
            strokeMiterLimit = nextMiter,
            strokeDash = nextDash,
            fillRule = nextFillRule,
            color = nextColor,
            visible = visible && !displayNone && !visibilityHidden,
        )
    }

    companion object {
        val Default = SvgStyleState(
            fill = SvgPaint.Solid(0xFF000000.toInt()),
            stroke = SvgPaint.None,
            fillOpacity = 1f,
            strokeOpacity = 1f,
            opacity = 1f,
            strokeWidth = 1f,
            strokeLineCap = SvgLineCap.Butt,
            strokeLineJoin = SvgLineJoin.Miter,
            strokeMiterLimit = 4f,
            strokeDash = emptyList(),
            fillRule = SvgFillRule.NonZero,
            color = 0xFF000000.toInt(),
            visible = true,
        )
    }
}

private class SvgRasterizerState(
    private val doc: ParsedProjectIconSvg,
    private val canvas: Canvas,
) {
    var drawnCount: Int = 0
    private var useExpansions: Int = 0
    private val activeUseIds = HashSet<String>()
    private val activeMaskIds = HashSet<String>()
    private var maskDraws: Int = 0

    fun drawChildren(children: List<SvgElementNode>, parentStyle: SvgStyleState, useDepth: Int = 0) {
        for (child in children) {
            drawNode(child, parentStyle, useDepth)
        }
    }

    private fun drawNode(node: SvgElementNode, parentStyle: SvgStyleState, useDepth: Int) {
        when (node.tag) {
            "defs", "symbol", "clippath", "mask", "lineargradient", "radialgradient", "stop", "style" -> return
        }
        val style = parentStyle.merge(node, doc.cssRules)
        if (!style.visible || style.opacity <= 0f) return

        val transforms = ProjectIconSvgParser.parseNodeTransforms(node.attrs)
        val inlineStyle = ProjectIconSvgParser.parseInlineStyle(node.attrs["style"].orEmpty())
        fun localRef(name: String): String? = (node.attrs[name] ?: inlineStyle[name])
            ?.let { ProjectIconSvgParser.parsePaint(it) as? SvgPaint.UrlRef }
            ?.id
        val clipRef = localRef("clip-path")
        val mask = localRef("mask")?.let { doc.byId[it] }?.takeIf { it.tag == "mask" }
        val blendPaint = blendPaint(node.attrs["mix-blend-mode"] ?: inlineStyle["mix-blend-mode"])
        val needsSave = transforms.isNotEmpty() || clipRef != null || mask != null || blendPaint != null
        if (needsSave) {
            canvas.save()
            if (transforms.isNotEmpty()) {
                canvas.concat(toAndroidMatrix(transforms))
            }
            if (clipRef != null) {
                buildClipPath(clipRef)?.let { canvas.clipPath(it) }
            }
        }

        if (blendPaint != null) canvas.saveLayer(null, blendPaint)

        val draw = {
            when (node.tag) {
                "g", "svg" -> drawChildren(node.children, style, useDepth)
                "use" -> drawUse(node, style, useDepth)
                else -> buildShapePath(node)?.let { path -> drawStyledPath(path, style) }
            }
        }
        if (mask != null) drawMasked(mask, useDepth) { draw() } else draw()

        if (blendPaint != null) canvas.restore()
        if (needsSave) {
            canvas.restore()
        }
    }

    /** Draws [content] into its own layer, then keeps it only where [mask] is light (or, for an alpha mask, opaque). */
    private fun drawMasked(mask: SvgElementNode, useDepth: Int, content: () -> Unit) {
        val id = mask.attrs["id"].orEmpty()
        if (maskDraws >= MAX_MASK_DRAWS || !activeMaskIds.add(id)) return
        maskDraws += 1
        maskRegion(mask)?.let { canvas.clipRect(it) }
        canvas.saveLayer(null, null)
        content()

        val style = SvgStyleState.Default.merge(mask, doc.cssRules)
        val byAlpha = ProjectIconSvgParser.parseInlineStyle(mask.attrs["style"].orEmpty())["mask-type"] == "alpha" ||
            mask.attrs["mask-type"] == "alpha"
        val keep = Paint().apply {
            xfermode = PorterDuffXfermode(PorterDuff.Mode.DST_IN)
            if (!byAlpha) colorFilter = ColorMatrixColorFilter(LUMINANCE_TO_ALPHA)
        }
        val drawnBefore = drawnCount
        canvas.saveLayer(null, keep)
        // On black, a see-through or soft edge counts for as much as it covers.
        if (!byAlpha) canvas.drawColor(Color.BLACK)
        drawChildren(mask.children, style, useDepth)
        canvas.restore()
        drawnCount = drawnBefore

        canvas.restore()
        activeMaskIds.remove(id)
    }

    private fun maskRegion(mask: SvgElementNode): RectF? {
        if (!mask.attrs["maskunits"].equals("userSpaceOnUse", ignoreCase = true)) return null
        val x = mask.attrs["x"]?.toFloatOrNull() ?: return null
        val y = mask.attrs["y"]?.toFloatOrNull() ?: return null
        val width = ProjectIconSvgParser.parseLength(mask.attrs["width"]) ?: return null
        val height = ProjectIconSvgParser.parseLength(mask.attrs["height"]) ?: return null
        return RectF(x, y, x + width, y + height)
    }

    /** The layer paint for a `mix-blend-mode`; before Android 10 the shape is drawn without blending. */
    private fun blendPaint(mode: String?): Paint? {
        if (mode == null || Build.VERSION.SDK_INT < Build.VERSION_CODES.Q) return null
        val blend = when (mode.lowercase(Locale.ROOT)) {
            "multiply" -> BlendMode.MULTIPLY
            "screen" -> BlendMode.SCREEN
            "overlay" -> BlendMode.OVERLAY
            "soft-light" -> BlendMode.SOFT_LIGHT
            "difference" -> BlendMode.DIFFERENCE
            else -> return null
        }
        return Paint().apply { blendMode = blend }
    }

    private fun drawUse(node: SvgElementNode, style: SvgStyleState, useDepth: Int) {
        if (useDepth >= 8 || useExpansions >= 64) return
        val refId = (node.attrs["href"] ?: node.attrs["xlink:href"])?.removePrefix("#") ?: return
        val target = doc.byId[refId] ?: return
        if (!activeUseIds.add(refId)) return
        useExpansions += 1
        val tx = ProjectIconSvgParser.parseCoord(node.attrs["x"])?.value ?: 0f
        val ty = ProjectIconSvgParser.parseCoord(node.attrs["y"])?.value ?: 0f
        canvas.save()
        if (tx != 0f || ty != 0f) canvas.translate(tx, ty)
        try {
            if (target.tag == "symbol" || target.tag == "g" || target.tag == "svg") {
                val merged = style.merge(target, doc.cssRules)
                drawChildren(target.children, merged, useDepth + 1)
            } else {
                drawNode(target, style, useDepth + 1)
            }
        } finally {
            canvas.restore()
            activeUseIds.remove(refId)
        }
    }

    private fun buildClipPath(id: String): Path? {
        val clipNode = doc.clipPaths[id] ?: return null
        val combined = Path()
        var added = false
        for (child in clipNode.children) {
            val childPath = buildShapePath(child) ?: continue
            val transforms = ProjectIconSvgParser.parseTransforms(child.attrs["transform"])
            if (transforms.isNotEmpty()) {
                childPath.transform(toAndroidMatrix(transforms))
            }
            combined.addPath(childPath)
            added = true
        }
        return if (added) combined else null
    }

    private fun buildShapePath(node: SvgElementNode): Path? {
        return when (node.tag) {
            "path" -> {
                val d = node.attrs["d"]?.takeIf { it.isNotBlank() } ?: return null
                val path = parseSvgPathSafe(d)
                if (path.isEmpty) null else path
            }
            "rect" -> {
                val x = node.attrs["x"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val y = node.attrs["y"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val w = ProjectIconSvgParser.parseLength(node.attrs["width"]) ?: return null
                val h = ProjectIconSvgParser.parseLength(node.attrs["height"]) ?: return null
                val rawRx = node.attrs["rx"]?.toFloatOrNull()?.takeIf { it.isFinite() && it >= 0f }
                val rawRy = node.attrs["ry"]?.toFloatOrNull()?.takeIf { it.isFinite() && it >= 0f }
                val rx = min(rawRx ?: rawRy ?: 0f, w / 2f)
                val ry = min(rawRy ?: rawRx ?: 0f, h / 2f)
                Path().apply {
                    val rect = RectF(x, y, x + w, y + h)
                    if (rx > 0f || ry > 0f) addRoundRect(rect, rx, ry, Path.Direction.CW)
                    else addRect(rect, Path.Direction.CW)
                }
            }
            "circle" -> {
                val cx = node.attrs["cx"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val cy = node.attrs["cy"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val r = ProjectIconSvgParser.parseLength(node.attrs["r"]) ?: return null
                Path().apply { addCircle(cx, cy, r, Path.Direction.CW) }
            }
            "ellipse" -> {
                val cx = node.attrs["cx"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val cy = node.attrs["cy"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val rx = ProjectIconSvgParser.parseLength(node.attrs["rx"]) ?: return null
                val ry = ProjectIconSvgParser.parseLength(node.attrs["ry"]) ?: return null
                Path().apply { addOval(RectF(cx - rx, cy - ry, cx + rx, cy + ry), Path.Direction.CW) }
            }
            "line" -> {
                val x1 = node.attrs["x1"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val y1 = node.attrs["y1"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val x2 = node.attrs["x2"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                val y2 = node.attrs["y2"]?.toFloatOrNull()?.takeIf { it.isFinite() } ?: 0f
                Path().apply {
                    moveTo(x1, y1)
                    lineTo(x2, y2)
                }
            }
            "polyline", "polygon" -> {
                val coords = ProjectIconSvgParser.parseNumberList(node.attrs["points"])
                if (coords.size < 4) return null
                Path().apply {
                    moveTo(coords[0], coords[1])
                    var idx = 2
                    while (idx + 1 < coords.size) {
                        lineTo(coords[idx], coords[idx + 1])
                        idx += 2
                    }
                    if (node.tag == "polygon") close()
                }
            }
            else -> null
        }
    }

    private fun drawStyledPath(path: Path, style: SvgStyleState) {
        path.fillType = when (style.fillRule) {
            SvgFillRule.EvenOdd -> Path.FillType.EVEN_ODD
            SvgFillRule.NonZero -> Path.FillType.WINDING
        }
        val bounds = RectF()
        path.computeBounds(bounds, true)

        if (style.fill != SvgPaint.None && style.fillOpacity > 0f) {
            val fillPaint = buildAndroidPaint(
                paint = style.fill,
                isStroke = false,
                alphaFactor = style.opacity * style.fillOpacity,
                style = style,
                bounds = bounds,
            )
            if (fillPaint != null) {
                canvas.drawPath(path, fillPaint)
                drawnCount += 1
            }
        }

        if (style.stroke != SvgPaint.None && style.strokeOpacity > 0f && style.strokeWidth > 0f) {
            val strokePaint = buildAndroidPaint(
                paint = style.stroke,
                isStroke = true,
                alphaFactor = style.opacity * style.strokeOpacity,
                style = style,
                bounds = bounds,
            )
            if (strokePaint != null) {
                canvas.drawPath(path, strokePaint)
                drawnCount += 1
            }
        }
    }

    private fun buildAndroidPaint(
        paint: SvgPaint,
        isStroke: Boolean,
        alphaFactor: Float,
        style: SvgStyleState,
        bounds: RectF,
    ): Paint? {
        val clampedAlpha = alphaFactor.coerceIn(0f, 1f)
        if (clampedAlpha <= 0f) return null
        val out = Paint(Paint.ANTI_ALIAS_FLAG).apply {
            this.style = if (isStroke) Paint.Style.STROKE else Paint.Style.FILL
            if (isStroke) {
                strokeWidth = style.strokeWidth
                strokeCap = when (style.strokeLineCap) {
                    SvgLineCap.Butt -> Paint.Cap.BUTT
                    SvgLineCap.Round -> Paint.Cap.ROUND
                    SvgLineCap.Square -> Paint.Cap.SQUARE
                }
                strokeJoin = when (style.strokeLineJoin) {
                    SvgLineJoin.Miter -> Paint.Join.MITER
                    SvgLineJoin.Round -> Paint.Join.ROUND
                    SvgLineJoin.Bevel -> Paint.Join.BEVEL
                }
                strokeMiter = style.strokeMiterLimit
                if (style.strokeDash.sum() > 0f) pathEffect = DashPathEffect(style.strokeDash.toFloatArray(), 0f)
            }
        }

        when (paint) {
            SvgPaint.None -> return null
            SvgPaint.CurrentColor -> out.color = multiplyAlpha(style.color, clampedAlpha)
            is SvgPaint.Solid -> out.color = multiplyAlpha(paint.argb, clampedAlpha)
            is SvgPaint.UrlRef -> {
                val resolved = resolveGradientShader(paint.id, bounds, clampedAlpha) ?: return null
                when (resolved) {
                    is ResolvedPaintFill.Gradient -> out.shader = resolved.shader
                    is ResolvedPaintFill.SolidColor -> out.color = resolved.argb
                }
            }
        }
        return out
    }

    private sealed interface ResolvedPaintFill {
        data class Gradient(val shader: Shader) : ResolvedPaintFill
        data class SolidColor(val argb: Int) : ResolvedPaintFill
    }

    private fun resolveGradientShader(
        id: String,
        bounds: RectF,
        alphaFactor: Float,
    ): ResolvedPaintFill? {
        val raw = doc.gradients[id] ?: return null
        val stops = resolveGradientStops(raw, depth = 0)
        if (stops.isEmpty()) return null
        if (stops.size == 1) {
            val stop = stops[0]
            return ResolvedPaintFill.SolidColor(multiplyAlpha(stop.colorArgb, stop.opacity * alphaFactor))
        }
        val colors = IntArray(stops.size) { i ->
            multiplyAlpha(stops[i].colorArgb, stops[i].opacity * alphaFactor)
        }
        val positions = FloatArray(stops.size) { i -> stops[i].offset }
        val userSpace = resolveGradientUserSpace(raw, depth = 0)
        val tileMode = when (resolveGradientSpread(raw, depth = 0)) {
            SvgSpreadMethod.Reflect -> Shader.TileMode.MIRROR
            SvgSpreadMethod.Repeat -> Shader.TileMode.REPEAT
            SvgSpreadMethod.Pad -> Shader.TileMode.CLAMP
        }

        fun resolveAxis(coord: SvgCoord?, defaultFraction: Float, origin: Float, span: Float): Float {
            if (userSpace) {
                val vbSpan = span.takeIf { it > 0f } ?: 1f
                return when {
                    coord == null -> origin + defaultFraction * vbSpan
                    coord.isPercent -> origin + (coord.value / 100f) * vbSpan
                    else -> coord.value
                }
            }
            val fraction = when {
                coord == null -> defaultFraction
                coord.isPercent -> coord.value / 100f
                else -> coord.value
            }
            return origin + fraction * span
        }

        val originX = if (userSpace) doc.viewBox.minX else bounds.left
        val originY = if (userSpace) doc.viewBox.minY else bounds.top
        val spanX = if (userSpace) doc.viewBox.width else bounds.width()
        val spanY = if (userSpace) doc.viewBox.height else bounds.height()

        val shader: Shader = when (raw) {
            is SvgGradientDef.Linear -> {
                val x1 = resolveAxis(raw.x1, 0f, originX, spanX)
                val y1 = resolveAxis(raw.y1, 0f, originY, spanY)
                val x2 = resolveAxis(raw.x2, 1f, originX, spanX)
                val y2 = resolveAxis(raw.y2, 0f, originY, spanY)
                if (abs(x2 - x1) < 1e-4f && abs(y2 - y1) < 1e-4f) {
                    return ResolvedPaintFill.SolidColor(colors.last())
                }
                LinearGradient(x1, y1, x2, y2, colors, positions, tileMode)
            }
            is SvgGradientDef.Radial -> {
                val cx = resolveAxis(raw.cx, 0.5f, originX, spanX)
                val cy = resolveAxis(raw.cy, 0.5f, originY, spanY)
                val rSpan = max(spanX, spanY)
                val r = when {
                    raw.r == null -> 0.5f * rSpan
                    raw.r.isPercent -> (raw.r.value / 100f) * rSpan
                    userSpace -> raw.r.value
                    else -> raw.r.value * rSpan
                }
                if (!r.isFinite() || r <= 1e-4f) {
                    return ResolvedPaintFill.SolidColor(colors.last())
                }
                RadialGradient(cx, cy, r, colors, positions, tileMode)
            }
        }
        val transforms = resolveGradientTransforms(raw, depth = 0)
        if (transforms.isNotEmpty()) {
            shader.setLocalMatrix(toAndroidMatrix(transforms))
        }
        return ResolvedPaintFill.Gradient(shader)
    }

    private fun resolveGradientStops(def: SvgGradientDef, depth: Int): List<SvgGradientStop> {
        if (def.stops.isNotEmpty() || depth >= 4) return def.stops
        val parent = def.href?.let { doc.gradients[it] } ?: return emptyList()
        return resolveGradientStops(parent, depth + 1)
    }

    private fun resolveGradientUserSpace(def: SvgGradientDef, depth: Int): Boolean {
        def.userSpaceOnUse?.let { return it }
        if (depth >= 4) return false
        val parent = def.href?.let { doc.gradients[it] } ?: return false
        return resolveGradientUserSpace(parent, depth + 1)
    }

    private fun resolveGradientSpread(def: SvgGradientDef, depth: Int): SvgSpreadMethod {
        def.spreadMethod?.let { return it }
        if (depth >= 4) return SvgSpreadMethod.Pad
        val parent = def.href?.let { doc.gradients[it] } ?: return SvgSpreadMethod.Pad
        return resolveGradientSpread(parent, depth + 1)
    }

    private fun resolveGradientTransforms(def: SvgGradientDef, depth: Int): List<SvgTransform> {
        if (def.transforms.isNotEmpty() || depth >= 4) return def.transforms
        val parent = def.href?.let { doc.gradients[it] } ?: return emptyList()
        return resolveGradientTransforms(parent, depth + 1)
    }

    private fun multiplyAlpha(argb: Int, factor: Float): Int {
        val baseAlpha = (argb ushr 24) and 0xFF
        val nextAlpha = (baseAlpha * factor).roundToInt().coerceIn(0, 255)
        return (nextAlpha shl 24) or (argb and 0x00FFFFFF)
    }

    private fun toAndroidMatrix(transforms: List<SvgTransform>): Matrix {
        val m = Matrix()
        for (t in transforms) {
            when (t) {
                is SvgTransform.Translate -> m.preTranslate(t.tx, t.ty)
                is SvgTransform.Scale -> m.preScale(t.sx, t.sy)
                is SvgTransform.Rotate -> if (t.cx != null && t.cy != null) {
                    m.preRotate(t.degrees, t.cx, t.cy)
                } else {
                    m.preRotate(t.degrees)
                }
                is SvgTransform.MatrixValues -> {
                    val step = Matrix()
                    step.setValues(floatArrayOf(t.a, t.c, t.e, t.b, t.d, t.f, 0f, 0f, 1f))
                    m.preConcat(step)
                }
                is SvgTransform.SkewX -> m.preSkew(tan(Math.toRadians(t.degrees.toDouble())).toFloat(), 0f)
                is SvgTransform.SkewY -> m.preSkew(0f, tan(Math.toRadians(t.degrees.toDouble())).toFloat())
            }
        }
        return m
    }
}

/** Each masked shape takes two full-size layers, so a crafted file cannot ask for thousands of them. */
private const val MAX_MASK_DRAWS = 128

private val LUMINANCE_TO_ALPHA = floatArrayOf(
    0f, 0f, 0f, 0f, 0f,
    0f, 0f, 0f, 0f, 0f,
    0f, 0f, 0f, 0f, 0f,
    0.2126f, 0.7152f, 0.0722f, 0f, 0f,
)
