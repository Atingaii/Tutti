package cn.sparkon.tutti.ui.artifacts

import android.annotation.SuppressLint
import android.app.Activity
import android.content.Context
import android.content.ContextWrapper
import android.graphics.Color as AndroidColor
import android.os.Bundle
import android.os.CancellationSignal
import android.os.Handler
import android.os.Looper
import android.os.ParcelFileDescriptor
import android.print.PageRange
import android.print.PrintAttributes
import android.print.PrintDocumentAdapter
import android.print.PrintManager
import android.view.MotionEvent
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.lifecycle.DefaultLifecycleObserver
import androidx.lifecycle.LifecycleOwner
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.coroutines.withTimeout
import kotlinx.coroutines.withTimeoutOrNull
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.ui.common.DISABLE_WEBRTC_INLINE_SCRIPT
import cn.sparkon.tutti.ui.common.applyKettuSandboxDefaults
import cn.sparkon.tutti.ui.common.injectSandboxedHtmlHead
import cn.sparkon.tutti.ui.common.isSafeInlinePreviewScheme
import cn.sparkon.tutti.ui.common.sandboxSecurityHeaders
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactPaths
import sh.kettu.kit.model.ArtifactRuntime
import sh.kettu.kit.model.Artifacts
import sh.kettu.kit.model.CanvasDocument
import sh.kettu.kit.model.CanvasNote
import java.io.ByteArrayInputStream
import java.util.Locale
import java.util.concurrent.atomic.AtomicBoolean
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.min
import kotlin.math.roundToInt

private const val PRINT_CANVAS_MAX_PAGES = 50
private const val PRINT_CANVAS_MAX_WIDTH_PX = 680.0
private const val PRINT_CANVAS_MAX_HEIGHT_PX = 920.0
private const val PRINT_WEBVIEW_WIDTH_PX = 820
private const val PRINT_WEBVIEW_HEIGHT_PX = 1160
private const val PRINT_BASE_LOAD_TIMEOUT_MS = 8_000L
private const val PRINT_EXTRA_PAGE_TIMEOUT_MS = 1_000L
private const val PRINT_MAX_LOAD_TIMEOUT_MS = 20_000L
private const val PRINT_SETTLE_DELAY_MS = 400L
private const val PRINT_STATIC_FILE_TIMEOUT_MS = 10_000L

private const val CANVAS_PRINT_WRAPPER_CSP =
    "default-src 'none'; style-src 'unsafe-inline'; frame-src 'self'; img-src 'none'; script-src 'none'; form-action 'none'; base-uri 'self'"

/** Prepared self-contained print job for rendering a WEB or CANVAS artifact locally via WebView. */
internal data class LocalPdfPrintDocument(
    val jobName: String,
    val version: Int,
    val sandboxHost: String,
    val mainUrl: String,
    val mainUrlPath: String,
    val mainHtml: String,
    val isCanvasComposite: Boolean,
    val loadTimeoutMs: Long,
    val runtimeScript: String,
    val fileCache: CoalescingArtifactFileCache,
)

/** Printable page entry extracted from a multi-file `canvas.json` document. */
internal data class CanvasPrintPageItem(
    val label: String,
    val file: String,
    val width: Double,
    val height: Double,
)

/** Printable sticky or text note entry extracted from a `canvas.json` document. */
internal data class CanvasPrintNoteItem(
    val sheetName: String,
    val text: String,
    val author: String?,
    val isSticky: Boolean,
    val done: Boolean,
)

/** Returns a safe Android PrintManager job name without a duplicate `.pdf` suffix. */
internal fun sanitizePrintJobName(title: String): String =
    sanitizeExportFileName(title, ArtifactExportFormat.PDF.extension)
        .removeSuffix(".pdf")
        .removeSuffix(".PDF")
        .ifBlank { "artifact" }

/** Virtual sandbox URL path for a synthetic `canvas.json` composite print document. */
internal fun buildArtifactPrintCanvasUrlPath(version: Int): String =
    "/${ArtifactPaths.RESERVED}/print/$version/canvas.html"

/** Computes a bounded load timeout scaled by the number of canvas frames being rendered. */
internal fun computeCanvasPrintLoadTimeoutMs(pageCount: Int): Long =
    (PRINT_BASE_LOAD_TIMEOUT_MS + (pageCount - 1).coerceAtLeast(0) * PRINT_EXTRA_PAGE_TIMEOUT_MS)
        .coerceAtMost(PRINT_MAX_LOAD_TIMEOUT_MS)

/** Security headers for the synthetic canvas print wrapper document (no script execution). */
internal fun artifactPrintCompositeHeaders(): Map<String, String> =
    sandboxSecurityHeaders(csp = CANVAS_PRINT_WRAPPER_CSP)

/**
 * Resolves the request interception policy for the local PDF export WebView:
 * - Blocks `file://`, `content://`, cleartext HTTP, other artifact origins, and non-allowlisted hosts.
 * - Matches the exact print main document path (either a regular entry page or the synthetic
 *   `/_kettu/print/<version>/canvas.html` composite wrapper, avoiding any collision with a canvas
 *   page file named `index.html`).
 * - Serves artifact static files under `/_kettu/v/<version>/<path>` through the shared cache.
 */
internal fun planArtifactPrintIntercept(
    scheme: String?,
    host: String?,
    port: Int,
    encodedPath: String?,
    mainDocumentUrlPath: String,
    expectedHost: String,
    userInfo: String? = null,
): ArtifactInterceptPlan {
    val lowerScheme = scheme?.lowercase(Locale.ROOT) ?: return ArtifactInterceptPlan.Forbidden
    if (isSafeInlinePreviewScheme(lowerScheme)) {
        return ArtifactInterceptPlan.PassThrough
    }
    if (lowerScheme != "https") {
        return ArtifactInterceptPlan.Forbidden
    }
    val lowerHost = host?.lowercase(Locale.ROOT) ?: return ArtifactInterceptPlan.Forbidden
    val standardHttpsPort = port == -1 || port == 443
    if (!standardHttpsPort || !userInfo.isNullOrEmpty()) {
        return ArtifactInterceptPlan.Forbidden
    }
    if (lowerHost == expectedHost.lowercase(Locale.ROOT)) {
        val rawPath = encodedPath.orEmpty()
        if (rawPath == "/favicon.ico") {
            return ArtifactInterceptPlan.LocalEmpty(204, "No Content")
        }
        if (rawPath == mainDocumentUrlPath) {
            return ArtifactInterceptPlan.MainDocument
        }
        val served = ArtifactPaths.served(rawPath)
            ?: return ArtifactInterceptPlan.LocalEmpty(404, "Not Found")
        return ArtifactInterceptPlan.StaticFile(served.version, served.path)
    }
    return if (lowerHost in ALLOWED_ARTIFACT_CDN_HOSTS) {
        ArtifactInterceptPlan.PassThrough
    } else {
        ArtifactInterceptPlan.Forbidden
    }
}

/**
 * Prepares an artifact HTML page (single WEB page or individual canvas frame) for offline PDF
 * printing in a locked-down WebView:
 * - Disables WebRTC APIs that bypass CSP/request filtering.
 * - Stubs `/_kettu/v1` runtime fetches locally as unavailable so pages invoking `kettu.use(...)`
 *   do not hang or prompt for host permissions during export (no `@JavascriptInterface` attached).
 * - Preserves background colors and graphics during Chromium PDF printing.
 */
internal fun prepareArtifactPrintHtml(
    rawHtml: String,
    entryPath: String,
    runtimeScript: String = "",
): String {
    val cleanEntryPath = entryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    val escapedPath = cleanEntryPath
        .replace("\\", "\\\\")
        .replace("'", "\\'")
        .replace("<", "\\u003c")
    val safeRuntimeScript = runtimeScript.replace("</script", "<\\/script", ignoreCase = true)
    val headStartMarkup = buildString {
        append("""<meta http-equiv="x-dns-prefetch-control" content="off">""")
        append(DISABLE_WEBRTC_INLINE_SCRIPT)
        append("<script>(function(){")
        append(
            "const origFetch=window.fetch?window.fetch.bind(window):null;" +
                "if(origFetch){window.fetch=function(input,init){" +
                "const url=typeof input==='string'?input:(input&&input.url)||'';" +
                "if(url==='/_kettu/v1'||url.endsWith('/_kettu/v1')){" +
                "let msg={};try{msg=JSON.parse((init&&typeof init.body==='string')?init.body:'{}');}catch(e){}" +
                "const v=(typeof msg.v==='number'&&msg.v>=1)?msg.v:${ArtifactRuntime.VERSION};" +
                "const id=typeof msg.id==='string'?msg.id:'';" +
                "const resp=msg.kind==='use'?{v:v,id:id,ok:true,value:null}:{v:v,id:id,ok:false,error:{code:'unsupported',message:'Nothing is offered here.'}};" +
                "return Promise.resolve(new Response(JSON.stringify(resp),{status:200,headers:{'Content-Type':'application/json'}}));" +
                "}" +
                "return origFetch(input,init);" +
                "};}",
        )
        if (safeRuntimeScript.isNotBlank()) {
            append(safeRuntimeScript)
            append(
                ";if(typeof __kettuRuntime!=='undefined'&&__kettuRuntime.start){" +
                    "__kettuRuntime.start({v:${ArtifactRuntime.VERSION},transport:'fetch',path:'$escapedPath',mark:''});}",
            )
        }
        append("if(document.currentScript)document.currentScript.remove();")
        append("})();</script>")
    }
    val printStyle = "<style>html,body{-webkit-print-color-adjust:exact;print-color-adjust:exact;}</style>"
    val withHeadStart = injectSandboxedHtmlHead(
        html = rawHtml,
        headContent = headStartMarkup,
        fragmentHeadPrefix = """<meta charset="utf-8">""",
    )
    return Artifacts.withHeadEnd(withHeadStart, printStyle)
}

/**
 * Builds a script-free composite HTML document that prints each non-blank page of a `canvas.json`
 * artifact on its own paginated PDF sheet at proportional scale, plus any readable canvas notes.
 */
internal fun buildCanvasPrintDocumentHtml(
    sandboxHost: String,
    version: Int,
    title: String,
    pages: List<CanvasPrintPageItem>,
    notes: List<CanvasPrintNoteItem>,
): String {
    val safeTitle = escapePrintHtml(title.ifBlank { "Canvas" })
    val body = buildString {
        pages.forEach { page ->
            val pageW = page.width.coerceIn(64.0, 8_000.0)
            val pageH = page.height.coerceIn(64.0, 8_000.0)
            val scale = min(1.0, min(PRINT_CANVAS_MAX_WIDTH_PX / pageW, PRINT_CANVAS_MAX_HEIGHT_PX / pageH))
            val scaledW = (pageW * scale).roundToInt().coerceAtLeast(1)
            val scaledH = (pageH * scale).roundToInt().coerceAtLeast(1)
            val scaleStr = String.format(Locale.US, "%.5f", scale)
            val frameUrl = escapePrintHtml(buildArtifactSandboxUrl(sandboxHost, version, page.file))
            append("""<section class="canvas-page">""")
            if (page.label.isNotBlank()) {
                append("""<header class="canvas-page-title">${escapePrintHtml(page.label)}</header>""")
            }
            append("""<div class="canvas-frame-box" style="width:${scaledW}px;height:${scaledH}px;">""")
            append(
                """<iframe src="$frameUrl" sandbox="allow-scripts allow-same-origin" referrerpolicy="no-referrer" scrolling="no" style="width:${pageW.roundToInt()}px;height:${pageH.roundToInt()}px;transform:scale($scaleStr);transform-origin:0 0;"></iframe>""",
            )
            append("</div></section>")
        }
        if (notes.isNotEmpty()) {
            append("""<section class="canvas-page canvas-notes">""")
            append("""<header class="canvas-page-title">$safeTitle</header>""")
            append("""<div class="notes-grid">""")
            notes.forEach { note ->
                val cls = buildString {
                    append(if (note.isSticky) "note-card sticky" else "note-card text-note")
                    if (note.done) append(" done")
                }
                append("""<article class="$cls">""")
                if (note.sheetName.isNotBlank()) {
                    append("""<div class="note-meta">${escapePrintHtml(note.sheetName)}</div>""")
                }
                append("""<div class="note-body">${escapePrintHtml(note.text)}</div>""")
                if (!note.author.isNullOrBlank()) {
                    append("""<div class="note-author">${escapePrintHtml(note.author)}</div>""")
                }
                append("</article>")
            }
            append("</div></section>")
        }
    }

    return """<!doctype html><html><head><meta charset="utf-8"><meta http-equiv="Content-Security-Policy" content="$CANVAS_PRINT_WRAPPER_CSP"><meta http-equiv="x-dns-prefetch-control" content="off"><title>$safeTitle</title><style>
@page { margin: 12mm; }
* { box-sizing: border-box; }
html, body {
  margin: 0;
  padding: 0;
  background: #ffffff;
  color: #1c1c1c;
  font: 12px/1.45 system-ui, -apple-system, sans-serif;
  -webkit-print-color-adjust: exact;
  print-color-adjust: exact;
}
.canvas-page {
  break-inside: avoid;
  page-break-inside: avoid;
  break-after: page;
  page-break-after: always;
  padding: 0;
}
.canvas-page:last-child {
  break-after: auto;
  page-break-after: auto;
}
.canvas-page-title {
  margin: 0 0 8px 0;
  font-size: 12px;
  font-weight: 600;
  color: #555555;
}
.canvas-frame-box {
  position: relative;
  overflow: hidden;
  background: #ffffff;
  border: 1px solid #e5e7eb;
  border-radius: 4px;
}
.canvas-frame-box iframe {
  position: absolute;
  left: 0;
  top: 0;
  border: 0;
  background: #ffffff;
  display: block;
}
.notes-grid {
  display: flex;
  flex-direction: column;
  gap: 10px;
}
.note-card {
  padding: 10px 12px;
  border-radius: 6px;
  border: 1px solid #e5e7eb;
  white-space: pre-wrap;
  overflow-wrap: anywhere;
}
.note-card.sticky {
  background: #fff4c2;
  border-color: #f0d574;
  color: #4d3b00;
}
.note-card.done {
  opacity: 0.6;
}
.note-meta, .note-author {
  font-size: 10px;
  color: #6b7280;
}
.note-meta {
  margin-bottom: 4px;
}
.note-author {
  margin-top: 6px;
}
</style></head><body>$body</body></html>"""
}

/**
 * Resolves and prepares the local WebView print payload for a `WEB` or `CANVAS` artifact version.
 * Supports single/multi-file HTML pages, legacy `data-page` HTML canvases, and `canvas.json`
 * multi-file canvas documents without ever invoking typed-only host RPCs.
 */
internal suspend fun buildLocalPdfPrintDocument(
    content: ArtifactContent,
    title: String,
    hostId: String = "",
    artifactId: String = "",
    entryPath: String = ArtifactPaths.ENTRY,
    runtimeScript: String = "",
    fileCache: CoalescingArtifactFileCache,
    nothingToExportMessage: String = "Nothing to export",
): LocalPdfPrintDocument {
    val effectiveTitle = title.ifBlank { content.title }.ifBlank { "artifact" }
    val jobName = sanitizePrintJobName(effectiveTitle)
    val sandboxHost = artifactSandboxHost(hostId, artifactId.ifBlank { effectiveTitle })

    if (content.isCanvasDocument) {
        val canvasJson = runCatching {
            String(fileCache.get(content.version, ArtifactPaths.CANVAS), Charsets.UTF_8)
        }.getOrNull()
        val canvasDoc = canvasJson?.let { runCatching { CanvasDocument.parse(it) }.getOrNull() }
        if (canvasDoc != null) {
            val pages = ArrayList<CanvasPrintPageItem>()
            val notes = ArrayList<CanvasPrintNoteItem>()
            val multiSheet = canvasDoc.canvases.size > 1
            for (sheet in canvasDoc.canvases) {
                val layout = canvasDoc.layout(sheet.id) { path -> content.has(path) }
                val sheetLabel = sheet.name.trim()
                for (placed in layout.pages) {
                    if (pages.size >= PRINT_CANVAS_MAX_PAGES) break
                    val file = placed.page.file?.trimStart('/') ?: continue
                    if (placed.page.blank || file.isEmpty()) continue
                    if (ArtifactPaths.pathProblem(file) != null || !ArtifactPaths.isHtml(file)) continue
                    val pageName = placed.page.name?.trim().orEmpty().ifEmpty { "Page ${placed.page.number}" }
                    val label = if (multiSheet && sheetLabel.isNotEmpty()) "$sheetLabel · $pageName" else pageName
                    pages.add(
                        CanvasPrintPageItem(
                            label = label,
                            file = file,
                            width = placed.page.width,
                            height = placed.page.height,
                        ),
                    )
                }
                for (note in layout.notes) {
                    when (val k = note.kind) {
                        is CanvasNote.Kind.Sticky -> if (k.text.isNotBlank()) {
                            notes.add(
                                CanvasPrintNoteItem(
                                    sheetName = if (multiSheet) sheetLabel else "",
                                    text = k.text,
                                    author = note.by,
                                    isSticky = true,
                                    done = k.done,
                                ),
                            )
                        }
                        is CanvasNote.Kind.Text -> if (k.text.isNotBlank()) {
                            notes.add(
                                CanvasPrintNoteItem(
                                    sheetName = if (multiSheet) sheetLabel else "",
                                    text = k.text,
                                    author = note.by,
                                    isSticky = false,
                                    done = false,
                                ),
                            )
                        }
                        else -> Unit
                    }
                }
            }
            if (pages.isNotEmpty() || notes.isNotEmpty()) {
                val mainUrlPath = buildArtifactPrintCanvasUrlPath(content.version)
                val html = buildCanvasPrintDocumentHtml(
                    sandboxHost = sandboxHost,
                    version = content.version,
                    title = effectiveTitle,
                    pages = pages,
                    notes = notes,
                )
                return LocalPdfPrintDocument(
                    jobName = jobName,
                    version = content.version,
                    sandboxHost = sandboxHost,
                    mainUrl = "https://$sandboxHost$mainUrlPath",
                    mainUrlPath = mainUrlPath,
                    mainHtml = html,
                    isCanvasComposite = true,
                    loadTimeoutMs = computeCanvasPrintLoadTimeoutMs(pages.size),
                    runtimeScript = runtimeScript,
                    fileCache = fileCache,
                )
            }
        }
    }

    val requestedEntry = entryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    val safeEntry = if (ArtifactPaths.pathProblem(requestedEntry) == null) requestedEntry else ArtifactPaths.ENTRY
    val (resolvedEntry, rawHtml) = when {
        safeEntry == ArtifactPaths.ENTRY && (content.files.isEmpty() || content.html.isNotEmpty()) ->
            ArtifactPaths.ENTRY to content.html
        content.has(safeEntry) -> {
            val fetched = String(fileCache.get(content.version, safeEntry), Charsets.UTF_8)
            safeEntry to fetched
        }
        content.html.isNotEmpty() -> ArtifactPaths.ENTRY to content.html
        else -> throw IllegalStateException(nothingToExportMessage)
    }
    if (rawHtml.isBlank()) {
        throw IllegalStateException(nothingToExportMessage)
    }

    val mainUrlPath = ArtifactPaths.urlPath(content.version, resolvedEntry)
    val preparedHtml = prepareArtifactPrintHtml(
        rawHtml = rawHtml,
        entryPath = resolvedEntry,
        runtimeScript = runtimeScript,
    )
    return LocalPdfPrintDocument(
        jobName = jobName,
        version = content.version,
        sandboxHost = sandboxHost,
        mainUrl = "https://$sandboxHost$mainUrlPath",
        mainUrlPath = mainUrlPath,
        mainHtml = preparedHtml,
        isCanvasComposite = false,
        loadTimeoutMs = PRINT_BASE_LOAD_TIMEOUT_MS,
        runtimeScript = runtimeScript,
        fileCache = fileCache,
    )
}

internal fun escapePrintHtml(text: String): String = buildString(text.length) {
    for (ch in text) {
        when (ch) {
            '&' -> append("&amp;")
            '<' -> append("&lt;")
            '>' -> append("&gt;")
            '"' -> append("&quot;")
            '\'' -> append("&#39;")
            else -> append(ch)
        }
    }
}

private tailrec fun Context.findPrintActivity(): Activity? = when (this) {
    is Activity -> this
    is ContextWrapper -> baseContext.findPrintActivity()
    else -> null
}

/**
 * Renders [document] inside a locked-down hidden WebView attached behind the Activity content and
 * launches Android's native PrintManager ("Save as PDF" / system print dialog). The temporary
 * WebView stays alive until PrintManager invokes `onFinish()` or the Activity is destroyed.
 */
@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
internal suspend fun printLocalArtifactWebViewPdf(
    context: Context,
    document: LocalPdfPrintDocument,
) {
    withContext(Dispatchers.Main) {
        val activity = context.findPrintActivity()
            ?.takeIf { !it.isFinishing && !it.isDestroyed }
            ?: throw IllegalStateException(KettuStrings.t("Export failed"))
        val printManager = activity.getSystemService(Context.PRINT_SERVICE) as? PrintManager
            ?: throw IllegalStateException(KettuStrings.t("Export failed"))

        val mainBytes = document.mainHtml.toByteArray(Charsets.UTF_8)
        val mainHeaders = if (document.isCanvasComposite) {
            artifactPrintCompositeHeaders()
        } else {
            artifactSecurityHeaders(isHtml = true)
        }
        val pageFinished = CompletableDeferred<Unit>()
        val mainFrameError = AtomicReference<Throwable?>(null)
        val cleaned = AtomicBoolean(false)
        val lifecycleOwner = activity as? LifecycleOwner

        val webView = object : WebView(activity) {
            override fun dispatchTouchEvent(ev: MotionEvent?): Boolean = false
            override fun onTouchEvent(event: MotionEvent?): Boolean = false
        }.apply {
            layoutParams = ViewGroup.LayoutParams(PRINT_WEBVIEW_WIDTH_PX, PRINT_WEBVIEW_HEIGHT_PX)
            setBackgroundColor(AndroidColor.WHITE)
            isClickable = false
            isFocusable = false
            isFocusableInTouchMode = false
            importantForAccessibility = View.IMPORTANT_FOR_ACCESSIBILITY_NO_HIDE_DESCENDANTS
            settings.applyKettuSandboxDefaults(
                javaScriptEnabled = true,
                domStorageEnabled = true,
                blockNetworkLoads = false,
                allowFileAccess = false,
                allowFileAccessFromFileURLs = false,
                useWideViewPort = true,
                loadWithOverviewMode = false,
            )
        }

        var cleanupFn: () -> Unit = {}
        val lifecycleObserver = object : DefaultLifecycleObserver {
            override fun onDestroy(owner: LifecycleOwner) {
                cleanupFn()
            }
        }
        cleanupFn = {
            if (cleaned.compareAndSet(false, true)) {
                val teardown = Runnable {
                    runCatching { lifecycleOwner?.lifecycle?.removeObserver(lifecycleObserver) }
                    runCatching { (webView.parent as? ViewGroup)?.removeView(webView) }
                    runCatching { webView.stopLoading() }
                    runCatching { webView.webViewClient = WebViewClient() }
                    runCatching { webView.destroy() }
                }
                if (Looper.myLooper() == Looper.getMainLooper()) {
                    teardown.run()
                } else {
                    Handler(Looper.getMainLooper()).post(teardown)
                }
            }
        }

        webView.webViewClient = object : WebViewClient() {
            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                val uri = request?.url ?: return true
                return !isSameArtifactOriginUri(
                    scheme = uri.scheme,
                    host = uri.host,
                    port = uri.port,
                    userInfo = uri.userInfo,
                    expectedHost = document.sandboxHost,
                )
            }

            override fun shouldInterceptRequest(view: WebView?, request: WebResourceRequest?): WebResourceResponse? {
                val uri = request?.url ?: return null
                return when (
                    val plan = planArtifactPrintIntercept(
                        scheme = uri.scheme,
                        host = uri.host,
                        port = uri.port,
                        encodedPath = uri.encodedPath,
                        mainDocumentUrlPath = document.mainUrlPath,
                        expectedHost = document.sandboxHost,
                        userInfo = uri.userInfo,
                    )
                ) {
                    ArtifactInterceptPlan.Forbidden -> WebResourceResponse(
                        "text/plain",
                        "UTF-8",
                        403,
                        "Forbidden",
                        artifactSecurityHeaders(isHtml = false),
                        ByteArrayInputStream(ByteArray(0)),
                    )
                    ArtifactInterceptPlan.MainDocument -> WebResourceResponse(
                        "text/html",
                        "UTF-8",
                        200,
                        "OK",
                        mainHeaders,
                        ByteArrayInputStream(mainBytes),
                    )
                    is ArtifactInterceptPlan.StaticFile -> {
                        val rawBytes = runCatching {
                            runBlocking(Dispatchers.IO) {
                                withTimeout(PRINT_STATIC_FILE_TIMEOUT_MS) {
                                    document.fileCache.get(plan.version, plan.path)
                                }
                            }
                        }.getOrNull() ?: return WebResourceResponse(
                            "text/plain",
                            "UTF-8",
                            404,
                            "Not Found",
                            artifactSecurityHeaders(isHtml = false),
                            ByteArrayInputStream(ByteArray(0)),
                        )
                        val isHtml = ArtifactPaths.isHtml(plan.path)
                        val bodyBytes = if (isHtml && document.isCanvasComposite) {
                            prepareArtifactPrintHtml(
                                rawHtml = String(rawBytes, Charsets.UTF_8),
                                entryPath = plan.path,
                                runtimeScript = document.runtimeScript,
                            ).toByteArray(Charsets.UTF_8)
                        } else {
                            rawBytes
                        }
                        val mime = normalizeArtifactMimeType(ArtifactPaths.contentType(plan.path))
                        val encoding = artifactResponseEncoding(mime)
                        WebResourceResponse(
                            mime,
                            encoding,
                            200,
                            "OK",
                            artifactSecurityHeaders(isHtml = isHtml),
                            ByteArrayInputStream(bodyBytes),
                        )
                    }
                    is ArtifactInterceptPlan.LocalEmpty -> WebResourceResponse(
                        "text/plain",
                        "UTF-8",
                        plan.statusCode,
                        plan.reason,
                        artifactSecurityHeaders(isHtml = false),
                        ByteArrayInputStream(ByteArray(0)),
                    )
                    ArtifactInterceptPlan.PassThrough -> null
                }
            }

            override fun onPageFinished(view: WebView?, url: String?) {
                if (url != null && url != "about:blank") {
                    pageFinished.complete(Unit)
                }
            }

            override fun onReceivedError(
                view: WebView?,
                request: WebResourceRequest?,
                error: WebResourceError?,
            ) {
                if (request?.isForMainFrame == true) {
                    val failure = IllegalStateException(error?.description?.toString() ?: KettuStrings.t("Export failed"))
                    mainFrameError.compareAndSet(null, failure)
                    pageFinished.completeExceptionally(failure)
                }
            }

            override fun onReceivedHttpError(
                view: WebView?,
                request: WebResourceRequest?,
                errorResponse: WebResourceResponse?,
            ) {
                if (request?.isForMainFrame == true && (errorResponse?.statusCode ?: 200) >= 400) {
                    val failure = IllegalStateException(errorResponse?.reasonPhrase ?: KettuStrings.t("Export failed"))
                    mainFrameError.compareAndSet(null, failure)
                    pageFinished.completeExceptionally(failure)
                }
            }

            override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
                val failure = IllegalStateException(KettuStrings.t("Export failed"))
                mainFrameError.compareAndSet(null, failure)
                pageFinished.completeExceptionally(failure)
                cleanupFn()
                return true
            }
        }

        try {
            lifecycleOwner?.lifecycle?.addObserver(lifecycleObserver)
            val contentRoot = activity.findViewById<ViewGroup>(android.R.id.content)
            if (contentRoot != null) {
                contentRoot.addView(webView, 0)
            } else {
                webView.measure(
                    View.MeasureSpec.makeMeasureSpec(PRINT_WEBVIEW_WIDTH_PX, View.MeasureSpec.EXACTLY),
                    View.MeasureSpec.makeMeasureSpec(PRINT_WEBVIEW_HEIGHT_PX, View.MeasureSpec.EXACTLY),
                )
                webView.layout(0, 0, PRINT_WEBVIEW_WIDTH_PX, PRINT_WEBVIEW_HEIGHT_PX)
            }

            webView.loadUrl(document.mainUrl)

            // Wait for the page (and any canvas iframes) to finish loading, with a bounded timeout
            // so slow CDN assets do not block PDF generation indefinitely.
            withTimeoutOrNull(document.loadTimeoutMs) {
                pageFinished.await()
            }
            mainFrameError.get()?.let { throw it }
            delay(PRINT_SETTLE_DELAY_MS)
            mainFrameError.get()?.let { throw it }

            if (activity.isFinishing || activity.isDestroyed) {
                cleanupFn()
                return@withContext
            }

            val adapter = CleanupPrintDocumentAdapter(
                delegate = webView.createPrintDocumentAdapter(document.jobName),
                onFinished = cleanupFn,
            )
            printManager.print(document.jobName, adapter, PrintAttributes.Builder().build())
        } catch (t: Throwable) {
            cleanupFn()
            throw t
        }
    }
}

/**
 * Delegates all PrintDocumentAdapter callbacks to WebView's adapter and tears down the temporary
 * print WebView once the Android PrintManager finishes or cancels the print job.
 */
private class CleanupPrintDocumentAdapter(
    private val delegate: PrintDocumentAdapter,
    private val onFinished: () -> Unit,
) : PrintDocumentAdapter() {
    override fun onStart() {
        delegate.onStart()
    }

    override fun onLayout(
        oldAttributes: PrintAttributes?,
        newAttributes: PrintAttributes?,
        cancellationSignal: CancellationSignal?,
        callback: LayoutResultCallback?,
        extras: Bundle?,
    ) {
        delegate.onLayout(oldAttributes, newAttributes, cancellationSignal, callback, extras)
    }

    override fun onWrite(
        pages: Array<out PageRange>?,
        destination: ParcelFileDescriptor?,
        cancellationSignal: CancellationSignal?,
        callback: WriteResultCallback?,
    ) {
        delegate.onWrite(pages, destination, cancellationSignal, callback)
    }

    override fun onFinish() {
        try {
            delegate.onFinish()
        } finally {
            onFinished()
        }
    }
}
