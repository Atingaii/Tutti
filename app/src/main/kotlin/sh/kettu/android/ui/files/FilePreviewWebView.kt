package cn.sparkon.tutti.ui.files

import android.annotation.SuppressLint
import android.graphics.Color as AndroidColor
import android.os.Handler
import android.os.Looper
import android.view.View
import android.view.ViewGroup
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceError
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Box
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.viewinterop.AndroidView
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeoutOrNull
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.applyKettuSandboxDefaults
import cn.sparkon.tutti.ui.common.isSafeInlinePreviewScheme
import cn.sparkon.tutti.ui.common.sandboxEmptyResponse
import cn.sparkon.tutti.ui.common.sandboxForbiddenResponse
import cn.sparkon.tutti.ui.common.sandboxHtmlResponse
import cn.sparkon.tutti.ui.common.sandboxSecurityHeaders
import cn.sparkon.tutti.ui.common.svgNeedsLightPaper
import sh.kettu.kit.client.readFile
import sh.kettu.kit.client.readMedia
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.MediaRead
import java.io.ByteArrayInputStream
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.atomic.AtomicInteger
import java.util.concurrent.atomic.AtomicReference

private sealed interface CachedAssetLookup {
    data class Found(val mimeType: String, val bytes: ByteArray) : CachedAssetLookup
    data object Missing : CachedAssetLookup
}

/**
 * Sandboxed WebView renderer for project `.html` / `.htm` and `.svg` files.
 *
 * Security invariants:
 * - Disables `file://` and `content://` access, DOM storage, databases, mixed content, and popups.
 * - Blocks all external network loads in [WebViewClient.shouldInterceptRequest] and via strict CSP.
 * - For HTML files, intercepts only same-directory relative CSS/JS/image/font assets from the host
 *   project (bounded by request count and timeout) plus `data:` / `blob:`.
 * - For SVG files, disables JavaScript and network loads completely.
 * - Reports WebView creation errors, main-frame errors, and renderer crashes via [onRenderFailed]
 *   so [FileViewerScreen] can cleanly fall back to the syntax-highlighted source view.
 */
@SuppressLint("SetJavaScriptEnabled")
@Composable
internal fun FilePreviewWebView(
    kind: FilePreviewKind,
    host: HostModel,
    projectPath: String,
    filePath: String,
    sourceText: String,
    onNavigateLink: (PreviewNavigationDecision) -> Unit,
    onRenderFailed: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val mainHandler = remember { Handler(Looper.getMainLooper()) }
    val currentOnNavigateLink by rememberUpdatedState(onNavigateLink)
    val currentOnRenderFailed by rememberUpdatedState(onRenderFailed)

    val isSvg = kind == FilePreviewKind.SVG
    val useLightSvgPaper = remember(isSvg, sourceText, colors.isDark) {
        isSvg && colors.isDark && svgNeedsLightPaper(sourceText)
    }

    val pageUrl = remember(isSvg, filePath) {
        if (isSvg) FILE_PREVIEW_SVG_SANDBOX_URL else buildFilePreviewBaseUrl(filePath)
    }
    val preparedHtml = remember(kind, sourceText, useLightSvgPaper, colors.isDark) {
        if (isSvg) {
            buildSandboxedSvgPreviewDocument(
                rawSvg = sourceText,
                useLightPaper = useLightSvgPaper,
                colors = colors,
            )
        } else {
            buildSandboxedHtmlPreviewDocument(sourceText)
        }
    }
    val mainDocBytesRef = remember { AtomicReference(preparedHtml.toByteArray(Charsets.UTF_8)) }
    mainDocBytesRef.set(preparedHtml.toByteArray(Charsets.UTF_8))

    val assetCache = remember(host.id, projectPath, filePath) {
        ConcurrentHashMap<String, CachedAssetLookup>()
    }
    val requestCounter = remember(host.id, projectPath, filePath, sourceText.hashCode()) {
        AtomicInteger(0)
    }

    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var lastLoadedKey by remember(host.id, projectPath, filePath) { mutableStateOf("") }
    var creationFailed by remember(host.id, projectPath, filePath, sourceText.hashCode()) { mutableStateOf(false) }

    if (creationFailed) {
        Box(modifier = modifier)
        return
    }

    val backdropColor = if (isSvg && !useLightSvgPaper) colors.desk else Color.White

    AndroidView(
        modifier = modifier.background(backdropColor),
        factory = { ctx ->
            try {
                WebView(ctx).apply {
                    // 显式指定 MATCH_PARENT，避免 Compose 默认 WRAP_CONTENT 触发 Chromium 0px 布局高度白屏
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    setBackgroundColor(if (isSvg) AndroidColor.TRANSPARENT else AndroidColor.WHITE)
                    settings.applyKettuSandboxDefaults(
                        javaScriptEnabled = !isSvg,
                        domStorageEnabled = false,
                        // Every virtual-origin response (main HTML/SVG document and same-directory
                        // assets) is served locally via shouldInterceptRequest; real network traffic
                        // stays blocked.
                        blockNetworkLoads = true,
                        allowFileAccess = false,
                        allowFileAccessFromFileURLs = false,
                        useWideViewPort = true,
                        loadWithOverviewMode = !isSvg,
                        supportZoom = true,
                        builtInZoomControls = true,
                    )
                    webViewClient = object : WebViewClient() {
                        override fun shouldOverrideUrlLoading(
                            view: WebView?,
                            request: WebResourceRequest?,
                        ): Boolean {
                            val rawUrl = request?.url?.toString() ?: return true
                            if (isSvg) return true
                            return when (val decision = classifyPreviewNavigation(filePath, rawUrl)) {
                                PreviewNavigationDecision.AllowInPageAnchor -> false
                                PreviewNavigationDecision.Block -> true
                                else -> {
                                    mainHandler.post { currentOnNavigateLink(decision) }
                                    true
                                }
                            }
                        }

                        override fun shouldInterceptRequest(
                            view: WebView?,
                            request: WebResourceRequest?,
                        ): WebResourceResponse? {
                            val rawUrl = request?.url?.toString() ?: return previewForbiddenResponse()
                            if (isSvg) {
                                if (isFilePreviewSvgDocumentRequest(rawUrl)) {
                                    return sandboxHtmlResponse(mainDocBytesRef.get(), FILE_PREVIEW_SVG_CSP)
                                }
                                return if (isSafeInlinePreviewScheme(request.url?.scheme)) {
                                    null
                                } else {
                                    previewForbiddenResponse()
                                }
                            }
                            if (isFilePreviewMainDocumentRequest(filePath, rawUrl)) {
                                return sandboxHtmlResponse(mainDocBytesRef.get(), FILE_PREVIEW_HTML_CSP)
                            }
                            return when (val decision = classifyPreviewSubresource(filePath, rawUrl)) {
                                PreviewSubresourceDecision.PassThrough -> null
                                PreviewSubresourceDecision.Block -> previewForbiddenResponse()
                                is PreviewSubresourceDecision.ServeProjectFile -> {
                                    if (requestCounter.incrementAndGet() > FilePreviewLimits.MAX_SUBRESOURCE_REQUESTS) {
                                        return previewForbiddenResponse()
                                    }
                                    loadProjectSubresource(
                                        host = host,
                                        projectPath = projectPath,
                                        target = decision,
                                        cache = assetCache,
                                    )
                                }
                            }
                        }

                        override fun onReceivedError(
                            view: WebView?,
                            request: WebResourceRequest?,
                            error: WebResourceError?,
                        ) {
                            if (request?.isForMainFrame == true) {
                                val desc = error?.description?.toString()?.takeIf { it.isNotBlank() }
                                    ?: KettuStrings.t("WebView failed to load the page.")
                                mainHandler.post { currentOnRenderFailed(desc) }
                            }
                        }

                        override fun onRenderProcessGone(
                            view: WebView?,
                            detail: RenderProcessGoneDetail?,
                        ): Boolean {
                            val reason = KettuStrings.t("The web renderer stopped unexpectedly.")
                            mainHandler.post {
                                webViewRef?.destroy()
                                webViewRef = null
                                currentOnRenderFailed(reason)
                            }
                            return true
                        }
                    }
                    webViewRef = this
                }
            } catch (e: Throwable) {
                creationFailed = true
                val reason = e.message?.takeIf { it.isNotBlank() }
                    ?: KettuStrings.t("WebView is unavailable on this device.")
                mainHandler.post { currentOnRenderFailed(reason) }
                View(ctx)
            }
        },
        update = { view ->
            val web = view as? WebView ?: return@AndroidView
            val loadKey = "$kind|$filePath|${preparedHtml.hashCode()}"
            if (lastLoadedKey != loadKey) {
                lastLoadedKey = loadKey
                web.loadUrl(pageUrl)
            }
        },
    )

    DisposableEffect(host.id, projectPath, filePath, kind) {
        onDispose {
            webViewRef?.apply {
                stopLoading()
                destroy()
            }
            webViewRef = null
        }
    }
}

private fun loadProjectSubresource(
    host: HostModel,
    projectPath: String,
    target: PreviewSubresourceDecision.ServeProjectFile,
    cache: ConcurrentHashMap<String, CachedAssetLookup>,
): WebResourceResponse {
    cache[target.relativePath]?.let { cached ->
        return when (cached) {
            is CachedAssetLookup.Found -> previewOkResponse(cached.mimeType, cached.bytes)
            CachedAssetLookup.Missing -> previewNotFoundResponse()
        }
    }

    val loaded: CachedAssetLookup = runCatching {
        runBlocking(Dispatchers.IO) {
            withTimeoutOrNull(FilePreviewLimits.SUBRESOURCE_TIMEOUT_MS) {
                fetchProjectAsset(host, projectPath, target)
            }
        }
    }.getOrNull() ?: CachedAssetLookup.Missing

    cache[target.relativePath] = loaded
    return when (loaded) {
        is CachedAssetLookup.Found -> previewOkResponse(loaded.mimeType, loaded.bytes)
        CachedAssetLookup.Missing -> previewNotFoundResponse()
    }
}

private suspend fun fetchProjectAsset(
    host: HostModel,
    projectPath: String,
    target: PreviewSubresourceDecision.ServeProjectFile,
): CachedAssetLookup {
    if (target.isMedia) {
        val media = runCatching { host.client.readMedia(projectPath, target.relativePath) }.getOrNull()
        if (media is MediaRead.Granted && media.bytes.isNotEmpty()) {
            val mime = media.media.mimeType.takeIf { it.isNotBlank() } ?: target.mimeType
            return CachedAssetLookup.Found(mimeType = mime, bytes = media.bytes)
        }
        return CachedAssetLookup.Missing
    }

    val file = runCatching { host.client.readFile(projectPath, target.relativePath) }.getOrNull()
    return when (file) {
        is FileContent.Text -> {
            CachedAssetLookup.Found(
                mimeType = target.mimeType,
                bytes = file.text.toByteArray(Charsets.UTF_8),
            )
        }
        is FileContent.Media -> {
            val media = runCatching { host.client.readMedia(projectPath, target.relativePath) }.getOrNull()
            if (media is MediaRead.Granted && media.bytes.isNotEmpty()) {
                val mime = media.media.mimeType.takeIf { it.isNotBlank() } ?: target.mimeType
                CachedAssetLookup.Found(mimeType = mime, bytes = media.bytes)
            } else {
                CachedAssetLookup.Missing
            }
        }
        else -> CachedAssetLookup.Missing
    }
}

private fun previewOkResponse(mimeType: String, bytes: ByteArray): WebResourceResponse {
    val encoding = if (mimeType.startsWith("text/") || mimeType == "image/svg+xml") "UTF-8" else null
    return WebResourceResponse(
        mimeType,
        encoding,
        200,
        "OK",
        sandboxSecurityHeaders(csp = null),
        ByteArrayInputStream(bytes),
    )
}

private fun previewNotFoundResponse(): WebResourceResponse = sandboxEmptyResponse(404, "Not Found")

private fun previewForbiddenResponse(): WebResourceResponse = sandboxForbiddenResponse()
