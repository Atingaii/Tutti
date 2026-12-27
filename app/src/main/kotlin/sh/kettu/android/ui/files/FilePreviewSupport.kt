package cn.sparkon.tutti.ui.files

import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.toArgb
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.ui.common.DISABLE_WEBRTC_INLINE_SCRIPT
import cn.sparkon.tutti.ui.common.injectSandboxedHtmlHead
import cn.sparkon.tutti.ui.common.sandboxSecurityHeaders
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.LocalFileLink
import java.net.URLEncoder
import java.nio.charset.StandardCharsets
import java.util.Locale

internal const val FILE_PREVIEW_SANDBOX_HOST = "kettu-file-preview.local"
internal const val FILE_PREVIEW_PATH_PREFIX = "/_kettu_file/"
internal const val FILE_PREVIEW_SVG_SANDBOX_URL = "https://$FILE_PREVIEW_SANDBOX_HOST/_kettu_svg/preview.html"

internal const val FILE_PREVIEW_HTML_CSP =
    "default-src 'none'; script-src 'self' 'unsafe-inline'; style-src 'self' 'unsafe-inline'; " +
        "img-src 'self' data: blob:; font-src 'self' data:; media-src 'self' data: blob:; " +
        "connect-src 'none'; frame-src 'none'; object-src 'none'; form-action 'none'; base-uri 'self'"

internal const val FILE_PREVIEW_SVG_CSP =
    "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; " +
        "img-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; " +
        "object-src 'none'; form-action 'none'; base-uri 'none'"

/** Limits guarding mobile WebView memory and host RPC load during HTML/SVG file previews. */
internal object FilePreviewLimits {
    const val MAX_HTML_PREVIEW_BYTES: Int = 2 * 1024 * 1024
    const val MAX_SVG_PREVIEW_BYTES: Int = 1024 * 1024
    const val MAX_SUBRESOURCE_REQUESTS: Int = 64
    const val SUBRESOURCE_TIMEOUT_MS: Long = 10_000L

    fun maxBytesFor(kind: FilePreviewKind): Int? = when (kind) {
        FilePreviewKind.HTML -> MAX_HTML_PREVIEW_BYTES
        FilePreviewKind.SVG -> MAX_SVG_PREVIEW_BYTES
        FilePreviewKind.MARKDOWN -> null
    }
}

/** Supported rich preview modes in [FileViewerScreen]. */
internal enum class FilePreviewKind(val prefKey: String) {
    MARKDOWN("filePreview.markdown"),
    HTML("filePreview.html"),
    SVG("filePreview.svg"),
}

/** Returns the preview mode supported for [filePath], or `null` for plain source/binary files. */
internal fun filePreviewKind(filePath: String): FilePreviewKind? {
    val name = FilePath.name(filePath.replace('\\', '/')).lowercase(Locale.ROOT)
    val dot = name.lastIndexOf('.')
    if (dot <= 0 || dot == name.lastIndex) return null
    return when (name.substring(dot + 1)) {
        "md", "markdown", "mdx" -> FilePreviewKind.MARKDOWN
        "html", "htm" -> FilePreviewKind.HTML
        "svg" -> FilePreviewKind.SVG
        else -> null
    }
}

/** Persistence abstraction for remembering preview vs. source selection across app restarts. */
internal interface FilePreviewPreferencesBackend {
    fun readBoolean(key: String, defaultValue: Boolean): Boolean
    fun writeBoolean(key: String, value: Boolean)
}

internal class FilePreviewPreferencesStore(
    private val backend: FilePreviewPreferencesBackend,
) {
    fun preferPreview(kind: FilePreviewKind): Boolean =
        backend.readBoolean(kind.prefKey, defaultValue = true)

    fun setPreferPreview(kind: FilePreviewKind, preferPreview: Boolean) {
        backend.writeBoolean(kind.prefKey, preferPreview)
    }
}

/** Subresource interception decision for [FilePreviewWebView]. */
internal sealed class PreviewSubresourceDecision {
    /** Allow WebView to handle safe inline/virtual schemes (`about:`, `data:`, `blob:`). */
    data object PassThrough : PreviewSubresourceDecision()

    /** Serve a validated project file inside the entry file's directory via host RPC. */
    data class ServeProjectFile(
        val relativePath: String,
        val mimeType: String,
        val isMedia: Boolean,
    ) : PreviewSubresourceDecision()

    /** Block with HTTP 403 (external network, `file://`, directory escape, or disallowed type). */
    data object Block : PreviewSubresourceDecision()
}

/** Top-level link click decision for [FilePreviewWebView]. */
internal sealed class PreviewNavigationDecision {
    /** Let WebView scroll to an in-page `#anchor` within the same HTML document. */
    data object AllowInPageAnchor : PreviewNavigationDecision()

    /** Open another project file through [FileViewerScreen]. */
    data class OpenProjectFile(val relativePath: String) : PreviewNavigationDecision()

    /** Route a `kettu://` URI through `AppModel.handleIncomingUri()`. */
    data class OpenKettuUri(val uri: String) : PreviewNavigationDecision()

    /** Prompt user confirmation before opening an external `http(s)` or `mailto:` link. */
    data class ConfirmExternalUrl(val url: String) : PreviewNavigationDecision()

    /** Silently deny unsafe schemes (`file://`, `javascript:`, `content:`, `intent:`, etc.). */
    data object Block : PreviewNavigationDecision()
}

private data class SubresourceMime(val mimeType: String, val isMedia: Boolean)

private val ALLOWED_SUBRESOURCE_MIMES: Map<String, SubresourceMime> = mapOf(
    "css" to SubresourceMime("text/css", isMedia = false),
    "js" to SubresourceMime("text/javascript", isMedia = false),
    "mjs" to SubresourceMime("text/javascript", isMedia = false),
    "svg" to SubresourceMime("image/svg+xml", isMedia = false),
    "png" to SubresourceMime("image/png", isMedia = true),
    "jpg" to SubresourceMime("image/jpeg", isMedia = true),
    "jpeg" to SubresourceMime("image/jpeg", isMedia = true),
    "gif" to SubresourceMime("image/gif", isMedia = true),
    "webp" to SubresourceMime("image/webp", isMedia = true),
    "avif" to SubresourceMime("image/avif", isMedia = true),
    "bmp" to SubresourceMime("image/bmp", isMedia = true),
    "ico" to SubresourceMime("image/x-icon", isMedia = true),
    "woff" to SubresourceMime("font/woff", isMedia = true),
    "woff2" to SubresourceMime("font/woff2", isMedia = true),
    "ttf" to SubresourceMime("font/ttf", isMedia = true),
    "otf" to SubresourceMime("font/otf", isMedia = true),
)

private val VIEWPORT_META_REGEX = Regex("""<meta\b[^>]*\bname\s*=\s*["']?viewport["']?[^>]*>""", RegexOption.IGNORE_CASE)
private val SCHEME_PREFIX_REGEX = Regex("""^([a-zA-Z][a-zA-Z0-9+.-]*):""")

/** Builds the virtual HTTPS sandbox base URL for a project-relative [entryFilePath]. */
internal fun buildFilePreviewBaseUrl(entryFilePath: String): String {
    val normalized = normalizeRelativePath(entryFilePath) ?: "index.html"
    val encoded = normalized.split('/').joinToString("/") { segment ->
        URLEncoder.encode(segment, StandardCharsets.UTF_8.name()).replace("+", "%20")
    }
    return "https://$FILE_PREVIEW_SANDBOX_HOST$FILE_PREVIEW_PATH_PREFIX$encoded"
}

/** Returns true when [requestUrl] matches the virtual main HTML document URL for [entryFilePath]. */
internal fun isFilePreviewMainDocumentRequest(
    entryFilePath: String,
    requestUrl: String,
): Boolean {
    val normalizedEntry = normalizeRelativePath(entryFilePath) ?: "index.html"
    val parsed = parseSandboxUrl(requestUrl.trim()) ?: return false
    return parsed.relativePath == normalizedEntry && parsed.fragment == null
}

/** Returns true when [requestUrl] matches the virtual main SVG preview document URL. */
internal fun isFilePreviewSvgDocumentRequest(requestUrl: String): Boolean =
    requestUrl.trim().equals(FILE_PREVIEW_SVG_SANDBOX_URL, ignoreCase = true)

/** Security response headers for the intercepted main HTML or SVG file preview document. */
internal fun filePreviewDocumentHeaders(isSvg: Boolean): Map<String, String> =
    sandboxSecurityHeaders(csp = if (isSvg) FILE_PREVIEW_SVG_CSP else FILE_PREVIEW_HTML_CSP)

/**
 * Classifies a subresource URL requested by a sandboxed HTML preview.
 *
 * Security invariants:
 * - Blocks all external network URLs, `file://`, `content://`, and unknown schemes.
 * - Allows only `about:`, `data:`, `blob:`, and relative CSS/JS/image/font assets within the
 *   previewed HTML file's own directory (or subdirectories beneath it).
 */
internal fun classifyPreviewSubresource(
    entryFilePath: String,
    requestUrl: String,
): PreviewSubresourceDecision {
    val trimmed = requestUrl.trim()
    if (trimmed.isEmpty() || trimmed.any { it.code < 0x20 || it.code == 0x7F }) {
        return PreviewSubresourceDecision.Block
    }
    val scheme = SCHEME_PREFIX_REGEX.find(trimmed)?.groupValues?.get(1)?.lowercase(Locale.ROOT)
        ?: return PreviewSubresourceDecision.Block

    when (scheme) {
        "about", "data", "blob" -> return PreviewSubresourceDecision.PassThrough
        "https" -> Unit
        else -> return PreviewSubresourceDecision.Block
    }

    val normalizedEntry = normalizeRelativePath(entryFilePath) ?: return PreviewSubresourceDecision.Block
    val parsed = parseSandboxUrl(trimmed) ?: return PreviewSubresourceDecision.Block
    val targetPath = parsed.relativePath

    // Enforce same-directory boundary: requests cannot escape above the HTML file's folder.
    val entryDir = FilePath.folder(normalizedEntry)
    if (entryDir.isNotEmpty() && !targetPath.startsWith("$entryDir/")) {
        return PreviewSubresourceDecision.Block
    }

    val ext = extensionOf(targetPath)
    val allowed = ALLOWED_SUBRESOURCE_MIMES[ext] ?: return PreviewSubresourceDecision.Block
    return PreviewSubresourceDecision.ServeProjectFile(
        relativePath = targetPath,
        mimeType = allowed.mimeType,
        isMedia = allowed.isMedia,
    )
}

/** Classifies a top-level navigation attempt inside a sandboxed HTML preview. */
internal fun classifyPreviewNavigation(
    entryFilePath: String,
    requestUrl: String,
): PreviewNavigationDecision {
    val trimmed = requestUrl.trim()
    if (trimmed.isEmpty() || trimmed.any { it.code < 0x20 || it.code == 0x7F }) {
        return PreviewNavigationDecision.Block
    }
    if (KettuLink.isKettuUri(trimmed)) {
        return PreviewNavigationDecision.OpenKettuUri(trimmed)
    }

    val parsedSandbox = parseSandboxUrl(trimmed)
    if (parsedSandbox != null) {
        val normalizedEntry = normalizeRelativePath(entryFilePath)
        if (normalizedEntry != null && parsedSandbox.relativePath == normalizedEntry && parsedSandbox.fragment != null) {
            return PreviewNavigationDecision.AllowInPageAnchor
        }
        return PreviewNavigationDecision.OpenProjectFile(parsedSandbox.relativePath)
    }

    if (LocalFileLink.isExternalLink(trimmed)) {
        // Never treat malformed sandbox host URLs as external links.
        val afterScheme = trimmed.substringAfter("://", "")
        val host = afterScheme.substringBefore('/').substringBefore('?').substringBefore('#').lowercase(Locale.ROOT)
        if (host == FILE_PREVIEW_SANDBOX_HOST) {
            return PreviewNavigationDecision.Block
        }
        return PreviewNavigationDecision.ConfirmExternalUrl(trimmed)
    }

    return PreviewNavigationDecision.Block
}

/**
 * Injects the strict sandbox CSP, DNS-prefetch guard, WebRTC disable script, and default viewport
 * meta before any page content without relying on naive `<head>` regex matching.
 *
 * The same CSP is also enforced at the HTTP response-header level when [FilePreviewWebView] serves
 * the main document from `shouldInterceptRequest`.
 */
internal fun buildSandboxedHtmlPreviewDocument(rawHtml: String): String {
    val trimmed = rawHtml.trim()
    val hasViewport = VIEWPORT_META_REGEX.containsMatchIn(trimmed)
    val injection = buildString {
        append("""<meta http-equiv="Content-Security-Policy" content="$FILE_PREVIEW_HTML_CSP">""")
        append('\n')
        append("""<meta http-equiv="x-dns-prefetch-control" content="off">""")
        if (!hasViewport) {
            append('\n')
            append("""<meta name="viewport" content="width=device-width, initial-scale=1.0">""")
        }
        append('\n')
        append(DISABLE_WEBRTC_INLINE_SCRIPT)
    }
    return injectSandboxedHtmlHead(
        html = trimmed,
        headContent = injection,
        fragmentHeadPrefix = """<meta charset="utf-8">""",
    )
}

/** Wraps raw SVG XML in a script-disabled, CSP-hardened HTML document with theme-aware backdrop. */
internal fun buildSandboxedSvgPreviewDocument(
    rawSvg: String,
    useLightPaper: Boolean,
    colors: KettuColors,
): String {
    val bgCss = if (useLightPaper) "#FFFFFF" else colors.desk.toPreviewCssColor()
    val themeName = if (colors.isDark) "dark" else "light"
    return """
        <!doctype html>
        <html>
        <head>
          <meta charset="utf-8">
          <meta name="viewport" content="width=device-width, initial-scale=1.0, maximum-scale=5.0, user-scalable=yes">
          <meta http-equiv="Content-Security-Policy" content="$FILE_PREVIEW_SVG_CSP">
          <meta http-equiv="x-dns-prefetch-control" content="off">
          <style>
            :root { color-scheme: $themeName; }
            html, body {
              margin: 0;
              padding: 0;
              width: 100%;
              min-height: 100%;
              background: $bgCss;
            }
            body {
              display: flex;
              align-items: center;
              justify-content: center;
              padding: 16px;
              box-sizing: border-box;
            }
            svg {
              max-width: 100%;
              height: auto;
              display: block;
            }
          </style>
        </head>
        <body>$rawSvg</body>
        </html>
    """.trimIndent()
}

private data class ParsedSandboxUrl(
    val relativePath: String,
    val fragment: String?,
)

private fun parseSandboxUrl(url: String): ParsedSandboxUrl? {
    if (!url.regionMatches(0, "https://", 0, 8, ignoreCase = true)) return null
    val afterScheme = url.substring(8)
    val slashIdx = afterScheme.indexOf('/')
    if (slashIdx <= 0) return null
    val authority = afterScheme.substring(0, slashIdx)
    if (!authority.equals(FILE_PREVIEW_SANDBOX_HOST, ignoreCase = true)) return null

    val pathAndTail = afterScheme.substring(slashIdx)
    val hashIdx = pathAndTail.indexOf('#')
    val beforeFragment = if (hashIdx >= 0) pathAndTail.substring(0, hashIdx) else pathAndTail
    val fragment = if (hashIdx >= 0) pathAndTail.substring(hashIdx + 1) else null
    val queryIdx = beforeFragment.indexOf('?')
    val rawPath = if (queryIdx >= 0) beforeFragment.substring(0, queryIdx) else beforeFragment

    if (!rawPath.startsWith(FILE_PREVIEW_PATH_PREFIX)) return null
    val encodedRel = rawPath.removePrefix(FILE_PREVIEW_PATH_PREFIX)
    if (encodedRel.isEmpty() || encodedRel.endsWith("/")) return null

    val rawSegments = encodedRel.split('/')
    val resolved = ArrayList<String>(rawSegments.size)
    for (rawSegment in rawSegments) {
        if (rawSegment.isEmpty()) return null
        val decoded = LocalFileLink.percentDecode(rawSegment) ?: return null
        if (decoded.isEmpty() || '/' in decoded || '\\' in decoded || decoded.any { it.code < 0x20 || it.code == 0x7F }) {
            return null
        }
        when (decoded) {
            "." -> continue
            ".." -> {
                if (resolved.isEmpty()) return null
                resolved.removeAt(resolved.lastIndex)
            }
            else -> resolved.add(decoded)
        }
    }
    if (resolved.isEmpty()) return null
    return ParsedSandboxUrl(relativePath = resolved.joinToString("/"), fragment = fragment)
}

private fun normalizeRelativePath(path: String): String? {
    val clean = path.trim().replace('\\', '/').trimStart('/')
    if (clean.isEmpty() || clean.endsWith("/")) return null
    val resolved = ArrayList<String>()
    for (segment in clean.split('/')) {
        if (segment.isEmpty() || segment == ".") continue
        if (segment == "..") {
            if (resolved.isEmpty()) return null
            resolved.removeAt(resolved.lastIndex)
        } else {
            resolved.add(segment)
        }
    }
    return resolved.takeIf { it.isNotEmpty() }?.joinToString("/")
}

private fun extensionOf(path: String): String {
    val name = FilePath.name(path)
    val dot = name.lastIndexOf('.')
    return if (dot > 0 && dot < name.lastIndex) name.substring(dot + 1).lowercase(Locale.ROOT) else ""
}

private fun Color.toPreviewCssColor(): String {
    val argb = toArgb()
    val r = (argb shr 16) and 0xFF
    val g = (argb shr 8) and 0xFF
    val b = argb and 0xFF
    return String.format(Locale.US, "#%02X%02X%02X", r, g, b)
}
