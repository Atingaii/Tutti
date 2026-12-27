package cn.sparkon.tutti.ui.common

import android.annotation.SuppressLint
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import java.io.ByteArrayInputStream
import java.util.Locale

/**
 * Permissions-Policy header value aligned with desktop `ARTIFACT_PERMISSIONS_POLICY`, disabling
 * powerful browser capabilities inside all sandboxed WebViews.
 */
internal const val KETTU_SANDBOX_PERMISSIONS_POLICY: String =
    "camera=(), microphone=(), geolocation=(), display-capture=(), usb=(), serial=(), hid=(), " +
        "bluetooth=(), midi=(), payment=(), clipboard-read=(), clipboard-write=(), fullscreen=()"

/**
 * Self-removing inline script that disables WebRTC APIs, which operate outside HTTP request
 * interception and CSP `connect-src`.
 */
internal const val DISABLE_WEBRTC_INLINE_SCRIPT: String =
    "<script>(function(){" +
        "['RTCPeerConnection','webkitRTCPeerConnection','RTCDataChannel','RTCIceCandidate'," +
        "'RTCSessionDescription','RTCRtpSender','RTCRtpReceiver','RTCRtpTransceiver']" +
        ".forEach(function(n){try{Object.defineProperty(window,n,{value:undefined,writable:false,configurable:false});}catch(e){}});" +
        "if(document.currentScript)document.currentScript.remove();" +
        "})();</script>"

/**
 * Applies Kettu's shared default-closed sandbox configuration to [WebSettings].
 *
 * Every WebView in the app routes through this helper so security invariants (no content provider
 * access, no universal file access, no WebSQL database, no mixed content, no popups) are enforced
 * consistently in one place and opt-in capabilities remain explicit at each call site.
 */
@SuppressLint("SetJavaScriptEnabled")
internal fun WebSettings.applyKettuSandboxDefaults(
    javaScriptEnabled: Boolean = false,
    domStorageEnabled: Boolean = false,
    blockNetworkLoads: Boolean = true,
    allowFileAccess: Boolean = false,
    allowFileAccessFromFileURLs: Boolean = false,
    cacheMode: Int? = WebSettings.LOAD_NO_CACHE,
    useWideViewPort: Boolean? = null,
    loadWithOverviewMode: Boolean? = null,
    supportZoom: Boolean = false,
    builtInZoomControls: Boolean = false,
    textZoom: Int? = null,
) {
    this.javaScriptEnabled = javaScriptEnabled
    this.domStorageEnabled = domStorageEnabled
    this.blockNetworkLoads = blockNetworkLoads
    this.allowFileAccess = allowFileAccess
    allowContentAccess = false
    @Suppress("DEPRECATION")
    this.allowFileAccessFromFileURLs = allowFileAccessFromFileURLs
    @Suppress("DEPRECATION")
    allowUniversalAccessFromFileURLs = false
    @Suppress("DEPRECATION")
    databaseEnabled = false
    setGeolocationEnabled(false)
    mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
    setSupportMultipleWindows(false)
    javaScriptCanOpenWindowsAutomatically = false
    displayZoomControls = false
    setSupportZoom(supportZoom)
    this.builtInZoomControls = builtInZoomControls
    if (cacheMode != null) {
        this.cacheMode = cacheMode
    }
    if (useWideViewPort != null) {
        this.useWideViewPort = useWideViewPort
    }
    if (loadWithOverviewMode != null) {
        this.loadWithOverviewMode = loadWithOverviewMode
    }
    if (textZoom != null) {
        this.textZoom = textZoom
    }
}

/** Standard security response headers applied to intercepted virtual-origin responses. */
internal fun sandboxSecurityHeaders(
    csp: String? = null,
    includePermissionsPolicy: Boolean = true,
): Map<String, String> = buildMap {
    put("Referrer-Policy", "no-referrer")
    put("Cache-Control", "no-store")
    put("X-Content-Type-Options", "nosniff")
    put("Cross-Origin-Resource-Policy", "same-origin")
    if (includePermissionsPolicy) {
        put("Permissions-Policy", KETTU_SANDBOX_PERMISSIONS_POLICY)
    }
    if (csp != null) {
        put("Content-Security-Policy", csp)
    }
}

/** Builds an HTTP 200 UTF-8 HTML response carrying a header-level Content-Security-Policy. */
internal fun sandboxHtmlResponse(
    htmlBytes: ByteArray,
    csp: String,
): WebResourceResponse = WebResourceResponse(
    "text/html",
    "UTF-8",
    200,
    "OK",
    sandboxSecurityHeaders(csp = csp),
    ByteArrayInputStream(htmlBytes),
)

/** Builds an empty HTTP 403 Forbidden response for blocked sandbox requests. */
internal fun sandboxForbiddenResponse(): WebResourceResponse = WebResourceResponse(
    "text/plain",
    "UTF-8",
    403,
    "Forbidden",
    sandboxSecurityHeaders(csp = null),
    ByteArrayInputStream(ByteArray(0)),
)

/** Builds an empty status response (such as 204 or 404) for local virtual-origin misses. */
internal fun sandboxEmptyResponse(
    statusCode: Int,
    reason: String,
): WebResourceResponse = WebResourceResponse(
    "text/plain",
    "UTF-8",
    statusCode,
    reason,
    sandboxSecurityHeaders(csp = null),
    ByteArrayInputStream(ByteArray(0)),
)

/** Returns true for safe inline/virtual schemes that do not access network or local storage. */
internal fun isSafeInlinePreviewScheme(scheme: String?): Boolean =
    when (scheme?.lowercase(Locale.ROOT)) {
        "about", "data", "blob" -> true
        else -> false
    }

/** Kind of active leading tag located by [findDocumentHeadTarget]. */
internal enum class DocumentHeadTargetKind {
    HEAD,
    HTML,
}

/** Location of the active leading `<head>` or `<html>` open tag outside leading trivia/comments. */
internal data class DocumentHeadTarget(
    val kind: DocumentHeadTargetKind,
    val end: Int,
)

private fun isHtmlSpace(c: Char): Boolean =
    c == ' ' || c == '\t' || c == '\n' || c == '\u000C' || c == '\r'

private fun isAsciiLetter(c: Char): Boolean =
    c in 'A'..'Z' || c in 'a'..'z'

private fun skipLeadingTrivia(html: String, from: Int, allowDoctype: Boolean): Int {
    val n = html.length
    var i = from
    while (i < n) {
        while (i < n && isHtmlSpace(html[i])) i++
        if (i >= n) return n
        if (html.startsWith("<!--", i)) {
            // HTML5 abruptly-closed comments terminate immediately at `>`.
            if (html.startsWith("<!-->", i)) {
                i += 5
                continue
            }
            if (html.startsWith("<!--->", i)) {
                i += 6
                continue
            }
            val close = html.indexOf("-->", i + 4)
            if (close < 0) return n
            i = close + 3
            continue
        }
        if (
            allowDoctype &&
            i + 9 <= n &&
            html[i] == '<' &&
            html[i + 1] == '!' &&
            html.regionMatches(i + 2, "doctype", 0, 7, ignoreCase = true)
        ) {
            if (i + 9 < n) {
                val afterKeyword = html[i + 9]
                if (isHtmlSpace(afterKeyword) || afterKeyword == '>') {
                    val close = html.indexOf('>', i + 9)
                    if (close < 0) return n
                    i = close + 1
                    continue
                }
            }
        }
        break
    }
    return i
}

private data class ParsedStartTag(val name: String, val end: Int)

private fun readStartTagAt(html: String, from: Int): ParsedStartTag? {
    val n = html.length
    if (from + 2 >= n || html[from] != '<' || !isAsciiLetter(html[from + 1])) {
        return null
    }
    var nameEnd = from + 2
    while (nameEnd < n) {
        val c = html[nameEnd]
        if (isHtmlSpace(c) || c == '/' || c == '>') break
        nameEnd++
    }
    val name = html.substring(from + 1, nameEnd).lowercase(Locale.ROOT)
    var i = nameEnd
    while (i < n) {
        val c = html[i]
        if (c == '>') return ParsedStartTag(name = name, end = i + 1)
        if (isHtmlSpace(c) || c == '/') {
            i++
            continue
        }
        // Attribute name.
        i++
        while (i < n) {
            val d = html[i]
            if (isHtmlSpace(d) || d == '/' || d == '>' || d == '=') break
            i++
        }
        while (i < n && isHtmlSpace(html[i])) i++
        if (i >= n || html[i] != '=') continue
        i++
        while (i < n && isHtmlSpace(html[i])) i++
        if (i >= n) return null
        val quote = html[i]
        if (quote == '"' || quote == '\'') {
            val close = html.indexOf(quote, i + 1)
            if (close < 0) return null
            i = close + 1
        } else {
            while (i < n && !isHtmlSpace(html[i]) && html[i] != '>') i++
        }
    }
    return null
}

/**
 * Locates the document's active leading `<head>` or `<html>` open tag outside leading BOM,
 * whitespace, HTML comments, and doctypes. Returns `null` for fragments or documents whose first
 * active token is neither `<html>` nor `<head>` (such as leading `<script>`, `<style>`, text, or
 * unclosed comments).
 */
internal fun findDocumentHeadTarget(html: String): DocumentHeadTarget? {
    val start = if (html.isNotEmpty() && html[0] == '\uFEFF') 1 else 0
    val firstAt = skipLeadingTrivia(html, start, allowDoctype = true)
    val first = readStartTagAt(html, firstAt) ?: return null
    if (first.name == "head") {
        return DocumentHeadTarget(DocumentHeadTargetKind.HEAD, first.end)
    }
    if (first.name == "html") {
        val secondAt = skipLeadingTrivia(html, first.end, allowDoctype = false)
        val second = readStartTagAt(html, secondAt)
        if (second?.name == "head") {
            return DocumentHeadTarget(DocumentHeadTargetKind.HEAD, second.end)
        }
        return DocumentHeadTarget(DocumentHeadTargetKind.HTML, first.end)
    }
    return null
}

/**
 * Inserts [headContent] before any page content: inside the active leading `<head>`, inside a
 * synthesized `<head>` immediately after the active leading `<html>`, or inside a complete
 * `<!doctype html><html><head>...</head><body>...</body></html>` wrapper for fragments and
 * documents with non-head leading tokens.
 */
internal fun injectSandboxedHtmlHead(
    html: String,
    headContent: String,
    fragmentHeadPrefix: String = "",
    fragmentHtmlAttributes: String = "",
): String {
    val target = findDocumentHeadTarget(html)
    return when (target?.kind) {
        DocumentHeadTargetKind.HEAD -> buildString(html.length + headContent.length + 2) {
            append(html, 0, target.end)
            append('\n')
            append(headContent)
            append('\n')
            append(html, target.end, html.length)
        }
        DocumentHeadTargetKind.HTML -> buildString(html.length + headContent.length + 16) {
            append(html, 0, target.end)
            append("\n<head>\n")
            append(headContent)
            append("\n</head>\n")
            append(html, target.end, html.length)
        }
        null -> buildString(html.length + headContent.length + fragmentHeadPrefix.length + 64) {
            append("<!doctype html><html")
            append(fragmentHtmlAttributes)
            append("><head>")
            append(fragmentHeadPrefix)
            append(headContent)
            append("</head><body>")
            append(html)
            append("</body></html>")
        }
    }
}

/**
 * Escapes `<`, `>`, and Unicode line separators inside an already-encoded JSON string so it can
 * be embedded directly inside an inline HTML `<script>` without closing tags or breaking syntax.
 */
internal fun escapeJsonForInlineScript(json: String): String = buildString(json.length) {
    for (ch in json) {
        when (ch) {
            '<' -> append("\\u003c")
            '>' -> append("\\u003e")
            '\u2028' -> append("\\u2028")
            '\u2029' -> append("\\u2029")
            else -> append(ch)
        }
    }
}
