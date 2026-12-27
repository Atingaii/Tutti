package cn.sparkon.tutti.ui.requests
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.annotation.SuppressLint
import android.util.Base64
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.rotate
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.compose.ui.window.Dialog
import androidx.compose.ui.window.DialogProperties
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalFontPreference
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeFontPreference
import cn.sparkon.tutti.theme.toCssFontFamily
import cn.sparkon.tutti.ui.artifacts.artifactKindPalette
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.applyKettuSandboxDefaults
import cn.sparkon.tutti.ui.common.injectSandboxedHtmlHead
import cn.sparkon.tutti.ui.common.isSafeInlinePreviewScheme
import cn.sparkon.tutti.ui.common.sandboxForbiddenResponse
import cn.sparkon.tutti.ui.common.sandboxHtmlResponse
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.session.imageBlobCacheKey
import cn.sparkon.tutti.ui.session.sessionBlobCache
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.blob
import sh.kettu.kit.client.undoDecision
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.DecisionAnswerKind
import sh.kettu.kit.model.DecisionCompareMode
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.DecisionFallbackImage
import sh.kettu.kit.model.DecisionOption
import sh.kettu.kit.model.DecisionOptionPreview
import sh.kettu.kit.model.DecisionStatus
import sh.kettu.kit.model.ThreadRequest
import java.util.Locale
import java.util.concurrent.atomic.AtomicReference
import kotlin.math.roundToInt

// ============================================================================
// 1. Visual Decision Preview Renderer (Image / Artifact / Sandboxed HTML / Fallback)
// ============================================================================

@Composable
internal fun DecisionPreviewView(
    option: DecisionOption,
    letter: String?,
    sessionId: String,
    host: HostModel?,
    fallbackImage: DecisionFallbackImage? = null,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val hostState = host?.state?.collectAsState()?.value
    val connected = hostState?.linkVisual == HostLinkVisual.Online

    val blobId = option.preview?.effectivePngBlob ?: fallbackImage?.effectiveBlobId
    val inlineImageData = if (blobId.isNullOrBlank()) fallbackImage?.effectiveInlineData else null
    val artifactId = (option.preview as? DecisionOptionPreview.Artifact)?.artifactId
    val htmlPreview = option.preview as? DecisionOptionPreview.Html
    val inlineHtml = htmlPreview?.html
    val htmlBlobId = if (blobId.isNullOrBlank() && inlineHtml.isNullOrBlank()) htmlPreview?.htmlBlob else null

    val cacheKey = remember(host?.id, sessionId, blobId) {
        if (host != null && !blobId.isNullOrBlank()) imageBlobCacheKey(host.id, sessionId, blobId) else null
    }
    var imageBytes by remember(cacheKey, inlineImageData) {
        val initial = cacheKey?.let { sessionBlobCache.get(it) }
            ?: inlineImageData?.let { raw -> runCatching { Base64.decode(raw, Base64.DEFAULT) }.getOrNull() }
        mutableStateOf(initial)
    }
    var fetchedHtml by remember(host?.id, sessionId, htmlBlobId) { mutableStateOf<String?>(null) }
    var artifact by remember(host?.id, artifactId) { mutableStateOf<ArtifactSummary?>(null) }
    var loading by remember(cacheKey, artifactId, htmlBlobId) { mutableStateOf(false) }

    LaunchedEffect(host?.id, sessionId, blobId, htmlBlobId, artifactId, connected) {
        if (host == null || !connected) return@LaunchedEffect
        if (!blobId.isNullOrBlank() && imageBytes == null) {
            loading = true
            runCatching { host.client.blob(sessionId, blobId).bytes }
                .onSuccess { bytes ->
                    cacheKey?.let { sessionBlobCache.put(it, bytes) }
                    imageBytes = bytes
                }
            loading = false
            return@LaunchedEffect
        }
        if (!htmlBlobId.isNullOrBlank() && fetchedHtml == null) {
            loading = true
            runCatching { host.client.blob(sessionId, htmlBlobId).bytes.toString(Charsets.UTF_8) }
                .onSuccess { fetchedHtml = it }
            loading = false
            return@LaunchedEffect
        }
        if (!artifactId.isNullOrBlank() && artifact == null) {
            loading = true
            runCatching { host.client.artifacts(deleted = false).firstOrNull { it.id == artifactId } }
                .onSuccess { artifact = it }
            loading = false
        }
    }
    val effectiveHtml = inlineHtml ?: fetchedHtml

    Box(
        modifier = modifier
            .background(colors.subtle)
            .clipToBounds(),
        contentAlignment = Alignment.Center,
    ) {
        when {
            imageBytes != null -> {
                val request = remember(context, imageBytes, cacheKey) {
                    ImageRequest.Builder(context)
                        .data(imageBytes)
                        .memoryCacheKey(cacheKey)
                        .crossfade(false)
                        .build()
                }
                AsyncImage(
                    model = request,
                    contentDescription = option.label,
                    contentScale = ContentScale.Fit,
                    modifier = Modifier.fillMaxSize(),
                )
            }
            artifact != null -> {
                val kindPal = artifactKindPalette(artifact!!.kind)
                Column(
                    modifier = Modifier.padding(if (compact) 4.dp else 10.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(if (compact) 2.dp else 5.dp),
                ) {
                    KettuIconView(
                        icon = kindPal.symbolIcon,
                        size = if (compact) 13.dp else 20.dp,
                        tint = kindPal.color,
                    )
                    if (!compact) {
                        Text(
                            text = artifact!!.title.ifBlank { option.label },
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }
            !effectiveHtml.isNullOrBlank() -> {
                DecisionHtmlPreview(html = effectiveHtml, modifier = Modifier.fillMaxSize())
            }
            loading -> {
                DotMatrix(
                    size = if (compact) 10.dp else 14.dp,
                    color = colors.fox,
                    animated = true,
                )
            }
            else -> {
                Column(
                    modifier = Modifier.padding(if (compact) 2.dp else 8.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(if (compact) 1.dp else 4.dp),
                ) {
                    Text(
                        text = if (option.isCurrent) {
                            KettuStrings.t("Current")
                        } else {
                            letter ?: option.label.take(1).ifBlank { "?" }
                        },
                        style = KettuType.navTitle.copy(
                            fontSize = if (compact) 11.sp else 16.sp,
                            fontWeight = FontWeight.SemiBold,
                        ),
                        color = if (option.isCurrent) colors.ink2 else colors.primaryInk,
                        maxLines = 1,
                    )
                    if (!compact && option.label.isNotBlank()) {
                        Text(
                            text = option.label,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            }
        }
    }
}

internal const val DECISION_PREVIEW_SANDBOX_HOST = "kettu-decision-preview.local"
internal const val DECISION_PREVIEW_SANDBOX_URL = "https://$DECISION_PREVIEW_SANDBOX_HOST/preview.html"

internal const val DECISION_PREVIEW_CSP =
    "default-src 'none'; script-src 'none'; style-src 'unsafe-inline'; " +
        "img-src data: blob:; font-src data:; connect-src 'none'; frame-src 'none'; " +
        "object-src 'none'; form-action 'none'; base-uri 'none'"

/** Interception decision for [DecisionHtmlPreview]. */
internal enum class DecisionPreviewInterceptDecision {
    SERVE_DOCUMENT,
    PASS_THROUGH,
    BLOCK,
}

/** Classifies a request from [DecisionHtmlPreview], allowing only the virtual document and inline schemes. */
internal fun planDecisionPreviewIntercept(
    scheme: String?,
    host: String?,
    port: Int,
    encodedPath: String?,
): DecisionPreviewInterceptDecision {
    val lowerScheme = scheme?.lowercase(Locale.ROOT)
    if (
        lowerScheme == "https" &&
        host.equals(DECISION_PREVIEW_SANDBOX_HOST, ignoreCase = true) &&
        (port == -1 || port == 443) &&
        encodedPath == "/preview.html"
    ) {
        return DecisionPreviewInterceptDecision.SERVE_DOCUMENT
    }
    return if (isSafeInlinePreviewScheme(lowerScheme)) {
        DecisionPreviewInterceptDecision.PASS_THROUGH
    } else {
        DecisionPreviewInterceptDecision.BLOCK
    }
}

/** Assembles a script-free, offline-CSP HTML document for a decision option preview. */
internal fun buildSandboxedDecisionHtmlDocument(
    rawHtml: String,
    fontPreference: ThemeFontPreference = ThemeFontPreference.Default,
): String {
    val headInjection = """
        <meta http-equiv="Content-Security-Policy" content="$DECISION_PREVIEW_CSP">
        <meta http-equiv="x-dns-prefetch-control" content="off">
        <meta name="viewport" content="width=device-width,initial-scale=1">
        <style>html,body{margin:0;padding:8px;background:transparent;font-family:${fontPreference.toCssFontFamily()};overflow:hidden;display:flex;align-items:center;justify-content:center;min-height:100%;box-sizing:border-box;}</style>
    """.trimIndent()
    return injectSandboxedHtmlHead(
        html = rawHtml,
        headContent = headInjection,
        fragmentHeadPrefix = """<meta charset="utf-8">""",
    )
}

@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
@Composable
private fun DecisionHtmlPreview(
    html: String,
    modifier: Modifier = Modifier,
) {
    val fontPreference = LocalFontPreference.current
    val doc = remember(html, fontPreference) {
        buildSandboxedDecisionHtmlDocument(rawHtml = html, fontPreference = fontPreference)
    }
    val docBytesRef = remember { AtomicReference(doc.toByteArray(Charsets.UTF_8)) }
    docBytesRef.set(doc.toByteArray(Charsets.UTF_8))
    var lastLoadedDoc by remember { mutableStateOf<String?>(null) }

    AndroidView(
        factory = { ctx ->
            WebView(ctx).apply {
                settings.applyKettuSandboxDefaults(
                    javaScriptEnabled = false,
                    domStorageEnabled = false,
                    blockNetworkLoads = true,
                    allowFileAccess = false,
                    allowFileAccessFromFileURLs = false,
                )
                setBackgroundColor(android.graphics.Color.TRANSPARENT)
                isVerticalScrollBarEnabled = false
                isHorizontalScrollBarEnabled = false
                setOnTouchListener { _, _ -> true }
                webViewClient = object : WebViewClient() {
                    override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean = true

                    override fun shouldInterceptRequest(
                        view: WebView?,
                        request: WebResourceRequest?,
                    ): WebResourceResponse? {
                        val uri = request?.url ?: return sandboxForbiddenResponse()
                        return when (
                            planDecisionPreviewIntercept(
                                scheme = uri.scheme,
                                host = uri.host,
                                port = uri.port,
                                encodedPath = uri.encodedPath,
                            )
                        ) {
                            DecisionPreviewInterceptDecision.SERVE_DOCUMENT ->
                                sandboxHtmlResponse(docBytesRef.get(), DECISION_PREVIEW_CSP)
                            DecisionPreviewInterceptDecision.PASS_THROUGH -> null
                            DecisionPreviewInterceptDecision.BLOCK -> sandboxForbiddenResponse()
                        }
                    }
                }
                lastLoadedDoc = doc
                loadUrl(DECISION_PREVIEW_SANDBOX_URL)
            }
        },
        update = { webView ->
            if (lastLoadedDoc != doc) {
                lastLoadedDoc = doc
                webView.loadUrl(DECISION_PREVIEW_SANDBOX_URL)
            }
        },
        onRelease = { webView ->
            webView.stopLoading()
            webView.destroy()
        },
        modifier = modifier,
    )
}

// ============================================================================
// 2. Compact Thread Card + Settled Done Line (`g5-requests/decision.html`)
// ============================================================================

@Composable
internal fun DecisionThreadCard(
    entry: DecisionEntry,
    sessionId: String,
    agentId: String,
    agentName: String,
    host: HostModel,
    selectedOptionId: String,
    onSelectOption: (String) -> Unit,
    onOpenCompare: () -> Unit,
    onJumpToDock: (() -> Unit)? = null,
    onPick: ((String) -> Unit)? = null,
    onToast: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    if (!entry.isWaiting) {
        DecisionDoneLine(
            entry = entry,
            sessionId = sessionId,
            host = host,
            onToast = onToast,
            modifier = modifier,
        )
        return
    }

    val colors = Palette.colors
    val ordered = remember(entry.options) { entry.orderedOptions }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AttentionDot(size = 7.dp)
                AgentMark(agentId = agentId, size = 18.dp)
                Text(
                    text = KettuStrings.tf("%@ asks you to pick", agentName),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = KettuStrings.tf("%lld options", ordered.size),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }

            if (entry.title.isNotBlank()) {
                Text(
                    text = entry.title,
                    style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
            }

            val promptText = entry.effectiveContext
            if (!promptText.isNullOrBlank()) {
                Text(
                    text = promptText,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }

            if (ordered.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    ordered.forEachIndexed { idx, option ->
                        val selected = option.id == selectedOptionId
                        val letter = entry.optionLetter(option.id)
                        val fallback = entry.fallbackImageFor(option.id, idx)
                        val tileShape = RoundedCornerShape(10.dp)
                        Column(
                            modifier = Modifier
                                .width(114.dp)
                                .clickable { onSelectOption(option.id) },
                            verticalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            DecisionPreviewView(
                                option = option,
                                letter = letter,
                                sessionId = sessionId,
                                host = host,
                                fallbackImage = fallback,
                                modifier = Modifier
                                    .size(width = 114.dp, height = 74.dp)
                                    .clip(tileShape)
                                    .border(
                                        width = if (selected) 2.dp else 0.5.dp,
                                        color = if (selected) colors.control else colors.line,
                                        shape = tileShape,
                                    ),
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                if (option.isCurrent) {
                                    Text(
                                        text = KettuStrings.t("Current"),
                                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                        maxLines = 1,
                                    )
                                } else {
                                    if (letter != null) {
                                        Text(
                                            text = letter,
                                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                            color = if (selected) colors.control else colors.ink,
                                        )
                                    }
                                    Text(
                                        text = option.label,
                                        style = KettuType.tag,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(onClick = onOpenCompare)
                        .padding(vertical = 4.dp, horizontal = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Expand, size = 14.dp, tint = colors.primaryInk)
                    Text(
                        text = KettuStrings.t("Enlarge to compare"),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.primaryInk,
                    )
                }
                if (onJumpToDock != null) {
                    Text(
                        text = KettuStrings.t("Answer below"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.att,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable(onClick = onJumpToDock)
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                    )
                } else if (onPick != null) {
                    val chosen = ordered.firstOrNull { it.id == selectedOptionId } ?: ordered.firstOrNull()
                    if (chosen != null) {
                        KettuButton(
                            text = KettuStrings.tf("Pick %@ and go", entry.shortLabel(chosen)),
                            style = KettuButtonStyle.Primary,
                            icon = KettuIcon.Check,
                            compact = true,
                            onClick = { onPick(chosen.id) },
                        )
                    }
                }
            }
        }
    }
}

@Composable
internal fun DecisionDoneLine(
    entry: DecisionEntry,
    sessionId: String,
    host: HostModel,
    onToast: (String) -> Unit = {},
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val connected = hostState.linkVisual == HostLinkVisual.Online

    var nowMs by remember(entry.id) { mutableLongStateOf(System.currentTimeMillis()) }
    val undoUntilMs = entry.answer?.undoUntil?.let(hostState::phoneTime)
    LaunchedEffect(entry.id, undoUntilMs) {
        val until = undoUntilMs ?: return@LaunchedEffect
        while (isActive && System.currentTimeMillis().toDouble() < until) {
            nowMs = System.currentTimeMillis()
            delay(1000L)
        }
        nowMs = System.currentTimeMillis()
    }
    var undoing by remember(entry.id) { mutableStateOf(false) }

    val pickedOption = remember(entry.answer, entry.options) {
        entry.answer?.optionId?.let { id -> entry.options.firstOrNull { it.id == id } }
    }
    val (icon, tint) = when (entry.status) {
        DecisionStatus.ANSWERED -> when (entry.answer?.kind) {
            DecisionAnswerKind.PICK -> KettuIcon.CheckCircle to colors.ok
            DecisionAnswerKind.REVISE -> KettuIcon.Edit to colors.ink2
            DecisionAnswerKind.NONE -> KettuIcon.Close to colors.dangerStrong
            null -> KettuIcon.CheckCircle to colors.ok
        }
        DecisionStatus.EXPIRED -> KettuIcon.Clock to colors.ink3
        DecisionStatus.WITHDRAWN -> KettuIcon.MinusCircle to colors.ink3
        DecisionStatus.WAITING -> KettuIcon.Clock to colors.att
    }
    val headline = when (entry.status) {
        DecisionStatus.ANSWERED -> when (entry.answer?.kind) {
            DecisionAnswerKind.PICK -> if (pickedOption != null) {
                KettuStrings.tf("Picked %@", entry.shortLabel(pickedOption))
            } else if (!entry.answer?.optionLabel.isNullOrBlank()) {
                KettuStrings.tf("Picked %@", entry.answer!!.optionLabel!!)
            } else {
                KettuStrings.t("Picked an option")
            }
            DecisionAnswerKind.REVISE -> KettuStrings.t("Asked for another version")
            DecisionAnswerKind.NONE -> KettuStrings.t("None of these")
            null -> KettuStrings.t("Answered")
        }
        DecisionStatus.EXPIRED -> KettuStrings.t("Decision expired")
        DecisionStatus.WITHDRAWN -> KettuStrings.t("Decision withdrawn")
        DecisionStatus.WAITING -> KettuStrings.t("Waiting for your choice")
    }
    val subject = when {
        entry.status == DecisionStatus.ANSWERED && entry.answer?.kind == DecisionAnswerKind.PICK && pickedOption != null ->
            if (!pickedOption.isCurrent && pickedOption.label.isNotBlank()) pickedOption.label else pickedOption.summary
        !entry.answer?.note.isNullOrBlank() -> entry.answer?.note
        entry.title.isNotBlank() -> entry.title
        else -> null
    }
    val deviceName = entry.answer?.device?.name?.takeIf { it.isNotBlank() && it != hostState.deviceName }
    val canUndo = entry.canUndo(nowMs = hostState.hostNow(nowMs))

    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        backgroundColor = colors.card,
        borderColor = colors.line,
        cornerRadius = 13.dp,
        padding = PaddingValues(horizontal = 12.dp, vertical = 9.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = icon, size = 15.dp, tint = tint)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    text = if (!subject.isNullOrBlank()) "$headline · $subject" else headline,
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (deviceName != null) {
                    Text(
                        text = KettuStrings.tf("Answered on %@", deviceName),
                        style = KettuType.tag,
                        color = colors.faint,
                    )
                }
            }
            if (canUndo) {
                KettuButton(
                    text = KettuStrings.t("Undo"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    loading = undoing,
                    enabled = connected && !undoing,
                    onClick = {
                        undoing = true
                        scope.launch {
                            runCatching { host.client.undoDecision(sessionId, entry.id) }
                                .onFailure { err -> onToast(err.message ?: KettuStrings.t("Undo failed")) }
                            undoing = false
                        }
                    },
                )
            }
        }
    }
}

// ============================================================================
// 3. Decision Dock Body (`RequestDock` & compact card)
// ============================================================================

@Composable
internal fun DecisionDockBody(
    request: ThreadRequest.Decision,
    compact: Boolean,
    host: HostModel?,
    sessionId: String?,
    selectedOptionId: String?,
    onSelectOption: ((String) -> Unit)?,
    onOpenCompare: (() -> Unit)?,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    val ordered = remember(entry.options) { entry.orderedOptions }

    var localSelectedId by remember(entry.id) { mutableStateOf(entry.defaultOptionId.orEmpty()) }
    val effectiveSelectedId = selectedOptionId?.takeIf { it.isNotBlank() } ?: localSelectedId
    val selectedOption = ordered.firstOrNull { it.id == effectiveSelectedId } ?: ordered.firstOrNull()
    var note by remember(entry.id) { mutableStateOf("") }
    var requireNoteHint by remember(entry.id) { mutableStateOf(false) }
    val noteFocus = remember { FocusRequester() }

    fun choose(id: String) {
        localSelectedId = id
        onSelectOption?.invoke(id)
    }

    fun submit(kind: DecisionAnswerKind, optionId: String?) {
        val trimmed = note.trim()
        val payload = buildMap<String, Any?> {
            if (!optionId.isNullOrBlank()) put("optionId", optionId)
            if (trimmed.isNotEmpty()) put("note", trimmed)
        }
        onAnswer(kind.rawValue, payload)
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!compact && onOpenCompare != null) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.SpaceBetween,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Pick an option"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                )
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.primaryBg)
                        .clickable(onClick = onOpenCompare)
                        .padding(horizontal = 10.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Expand, size = 12.dp, tint = colors.primaryInk)
                    Text(
                        text = KettuStrings.t("Compare"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.primaryInk,
                    )
                }
            }
        }

        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            ordered.forEachIndexed { idx, option ->
                DecisionOptionRow(
                    option = option,
                    letter = entry.optionLetter(option.id),
                    selected = option.id == selectedOption?.id,
                    sessionId = sessionId.orEmpty(),
                    host = host,
                    fallbackImage = entry.fallbackImageFor(option.id, idx),
                    onClick = { choose(option.id) },
                )
            }
        }

        if (!compact) {
            val fieldShape = RoundedCornerShape(11.dp)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(fieldShape)
                    .background(colors.subtle)
                    .border(
                        width = if (requireNoteHint) 1.dp else 0.5.dp,
                        color = if (requireNoteHint) colors.attRing else colors.lineSubtle,
                        shape = fieldShape,
                    )
                    .padding(horizontal = 11.dp, vertical = 9.dp),
            ) {
                if (note.isEmpty()) {
                    Text(
                        text = if (requireNoteHint) {
                            KettuStrings.t("Describe what to change for another version…")
                        } else {
                            KettuStrings.t("Anything else? (optional) It goes with your choice…")
                        },
                        style = KettuType.facts,
                        color = if (requireNoteHint) colors.att else colors.faint,
                    )
                }
                BasicTextField(
                    value = note,
                    onValueChange = {
                        note = it
                        if (it.isNotBlank()) requireNoteHint = false
                    },
                    textStyle = KettuType.facts.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    maxLines = 3,
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(noteFocus),
                )
            }
        }

        val pickLabel = selectedOption?.let { entry.shortLabel(it) }.orEmpty()
        KettuButton(
            text = if (pickLabel.isNotBlank()) {
                KettuStrings.tf("Pick %@ and go", pickLabel)
            } else {
                KettuStrings.t("Pick and go")
            },
            icon = KettuIcon.Check,
            style = KettuButtonStyle.Primary,
            enabled = selectedOption != null,
            compact = compact,
            onClick = { submit(DecisionAnswerKind.PICK, selectedOption?.id) },
            modifier = Modifier.fillMaxWidth(),
        )

        AnswerRow {
            KettuButton(
                text = KettuStrings.t("None of these"),
                icon = KettuIcon.Close,
                style = KettuButtonStyle.Subtle,
                compact = compact,
                onClick = { submit(DecisionAnswerKind.NONE, null) },
                modifier = Modifier.weight(1f),
            )
            if (!compact) {
                KettuButton(
                    text = KettuStrings.t("Ask for another version"),
                    icon = KettuIcon.Edit,
                    style = KettuButtonStyle.Subtle,
                    compact = compact,
                    onClick = {
                        if (note.isBlank()) {
                            requireNoteHint = true
                            runCatching { noteFocus.requestFocus() }
                        } else {
                            submit(DecisionAnswerKind.REVISE, selectedOption?.id)
                        }
                    },
                    modifier = Modifier.weight(1.25f),
                )
            }
        }
    }
}

@Composable
internal fun DecisionOptionRow(
    option: DecisionOption,
    letter: String?,
    selected: Boolean,
    sessionId: String,
    host: HostModel?,
    fallbackImage: DecisionFallbackImage? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val heading = when {
        option.isCurrent -> option.label.ifBlank { KettuStrings.t("Current") }
        letter != null -> "$letter · ${option.label}"
        else -> option.label
    }
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (selected) colors.primaryBg else colors.card)
            .border(
                width = if (selected) 1.5.dp else 0.5.dp,
                color = if (selected) colors.control else colors.lineSubtle,
                shape = shape,
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // Radio mark
        Box(
            modifier = Modifier
                .padding(top = 4.dp)
                .size(18.dp)
                .clip(CircleShape)
                .border(
                    width = if (selected) 5.dp else 1.5.dp,
                    color = if (selected) colors.control else colors.lineStrong,
                    shape = CircleShape,
                ),
        )

        DecisionPreviewView(
            option = option,
            letter = letter,
            sessionId = sessionId,
            host = host,
            fallbackImage = fallbackImage,
            compact = true,
            modifier = Modifier
                .padding(top = 1.dp)
                .size(width = 34.dp, height = 26.dp)
                .clip(RoundedCornerShape(6.dp))
                .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(6.dp)),
        )

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = heading,
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (option.recommended == true) {
                    KettuTag(
                        text = KettuStrings.t("Recommended"),
                        color = colors.primaryInk,
                        background = colors.primaryBg,
                    )
                }
            }
            if (option.summary.isNotBlank()) {
                Text(
                    text = option.summary,
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink2,
                )
            }
            val thenText = option.then
            if (selected && !thenText.isNullOrBlank()) {
                Text(
                    text = thenText,
                    style = KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.primaryInk,
                    modifier = Modifier.padding(top = 2.dp),
                )
            }
        }
    }
}

// ============================================================================
// 4. Fullscreen Comparison Modal: Swipe / Side-by-side / Flip (`g5-requests/decision-compare.html`)
// ============================================================================

@Composable
internal fun DecisionCompareSheet(
    entry: DecisionEntry,
    sessionId: String,
    host: HostModel,
    selectedOptionId: String,
    onSelectOption: (String) -> Unit,
    onPick: (optionId: String) -> Unit,
    onOpenArtifact: ((artifactId: String) -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val ordered = remember(entry.options) { entry.orderedOptions }

    var mode by remember(entry.id) { mutableStateOf(entry.compare) }
    var leftId by remember(entry.id) { mutableStateOf(ordered.firstOrNull()?.id.orEmpty()) }
    var rightId by remember(entry.id) {
        val first = ordered.firstOrNull()?.id.orEmpty()
        val initialRight = ordered.firstOrNull { it.id == selectedOptionId && it.id != first }?.id
            ?: ordered.drop(1).firstOrNull()?.id
            ?: first
        mutableStateOf(initialRight)
    }
    var splitRatio by remember(entry.id) { mutableFloatStateOf(0.5f) }
    var showingRightInFlip by remember(entry.id) { mutableStateOf(true) }
    var showPairMenu by remember { mutableStateOf(false) }

    val selectedOption = ordered.firstOrNull { it.id == selectedOptionId } ?: ordered.firstOrNull()
    val leftOption = ordered.firstOrNull { it.id == leftId } ?: ordered.firstOrNull()
    val rightOption = ordered.firstOrNull { it.id == rightId } ?: ordered.drop(1).firstOrNull() ?: ordered.firstOrNull()
    val artifactTarget = remember(entry, selectedOption?.id) {
        entry.artifactPreview(preferredOptionId = selectedOption?.id)
    }

    val allPairs = remember(ordered) {
        buildList {
            for (i in ordered.indices) {
                for (j in i + 1 until ordered.size) {
                    add(ordered[i] to ordered[j])
                }
            }
        }
    }

    fun pairLabel(opt: DecisionOption): String = when {
        opt.isCurrent -> opt.label.ifBlank { KettuStrings.t("Current") }
        else -> entry.optionLetter(opt.id) ?: opt.label
    }

    fun fullTag(opt: DecisionOption): String = when {
        opt.isCurrent -> opt.label.ifBlank { KettuStrings.t("Current") }
        else -> entry.optionLetter(opt.id)?.let { "$it · ${opt.label}" } ?: opt.label
    }

    Dialog(
        onDismissRequest = onDismiss,
        properties = DialogProperties(
            usePlatformDefaultWidth = false,
            decorFitsSystemWindows = false,
        ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app)
                .topSafeInsetPadding()
                .navigationBarsPadding(),
        ) {
            // Header
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = KettuStrings.t("Compare"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                    )
                    if (entry.title.isNotBlank()) {
                        Text(
                            text = entry.title,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
                }
            }

            // Mode segmented control + pair picker
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuSegmentedControl(
                    options = listOf(
                        DecisionCompareMode.SWIPE to KettuStrings.t("Swipe"),
                        DecisionCompareMode.SIDE to KettuStrings.t("Side by side"),
                        DecisionCompareMode.FLIP to KettuStrings.t("Flip"),
                    ),
                    selected = mode,
                    onSelect = { mode = it },
                    modifier = Modifier.weight(1f),
                )

                if (ordered.size >= 2 && leftOption != null && rightOption != null) {
                    Box {
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { showPairMenu = true }
                                .padding(horizontal = 10.dp, vertical = 7.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Text(
                                text = pairLabel(leftOption),
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            KettuIconView(icon = KettuIcon.ArrowRight, size = 11.dp, tint = colors.ink3)
                            Text(
                                text = pairLabel(rightOption),
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 11.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = showPairMenu,
                            onDismissRequest = { showPairMenu = false },
                        ) {
                            allPairs.forEach { (l, r) ->
                                val active = l.id == leftId && r.id == rightId
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = "${pairLabel(l)} → ${pairLabel(r)}",
                                            color = if (active) colors.control else colors.ink,
                                            fontWeight = if (active) FontWeight.SemiBold else FontWeight.Normal,
                                        )
                                    },
                                    trailingIcon = if (active) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else {
                                        null
                                    },
                                    onClick = {
                                        leftId = l.id
                                        rightId = r.id
                                        showPairMenu = false
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // Interactive comparison stage
            if (leftOption != null && rightOption != null) {
                val stageShape = RoundedCornerShape(16.dp)
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(260.dp)
                        .padding(horizontal = 16.dp),
                ) {
                    when (mode) {
                        DecisionCompareMode.SWIPE -> {
                            BoxWithConstraints(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .clip(stageShape)
                                    .border(0.5.dp, colors.line, stageShape)
                                    .pointerInput(Unit) {
                                        detectTapGestures { offset ->
                                            if (size.width > 0) {
                                                splitRatio = (offset.x / size.width.toFloat()).coerceIn(0.08f, 0.92f)
                                            }
                                        }
                                    }
                                    .pointerInput(Unit) {
                                        detectHorizontalDragGestures { change, _ ->
                                            change.consume()
                                            if (size.width > 0) {
                                                splitRatio = (change.position.x / size.width.toFloat()).coerceIn(0.08f, 0.92f)
                                            }
                                        }
                                    },
                            ) {
                                val fullWidth = maxWidth
                                val fullHeight = maxHeight
                                val splitWidth = fullWidth * splitRatio
                                val density = LocalDensity.current
                                val splitPx = with(density) { splitWidth.roundToPx() }

                                // Right option full background
                                DecisionPreviewView(
                                    option = rightOption,
                                    letter = entry.optionLetter(rightOption.id),
                                    sessionId = sessionId,
                                    host = host,
                                    fallbackImage = entry.fallbackImageFor(rightOption.id, ordered.indexOf(rightOption)),
                                    modifier = Modifier.fillMaxSize(),
                                )

                                // Left option clipped to [0, splitWidth]
                                Box(
                                    modifier = Modifier
                                        .width(splitWidth)
                                        .height(fullHeight)
                                        .clipToBounds(),
                                ) {
                                    DecisionPreviewView(
                                        option = leftOption,
                                        letter = entry.optionLetter(leftOption.id),
                                        sessionId = sessionId,
                                        host = host,
                                        fallbackImage = entry.fallbackImageFor(leftOption.id, ordered.indexOf(leftOption)),
                                        modifier = Modifier.size(fullWidth, fullHeight),
                                    )
                                }

                                // Vertical divider line
                                Box(
                                    modifier = Modifier
                                        .offset { IntOffset(splitPx - 1.dp.roundToPx(), 0) }
                                        .width(2.dp)
                                        .fillMaxHeight()
                                        .background(Color.White.copy(alpha = 0.94f)),
                                )

                                // Center circular drag knob
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.CenterStart)
                                        .offset { IntOffset(splitPx - 15.dp.roundToPx(), 0) }
                                        .size(30.dp)
                                        .clip(CircleShape)
                                        .background(colors.card)
                                        .border(0.75.dp, colors.lineStrong, CircleShape),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = KettuIcon.UpDown,
                                        size = 13.dp,
                                        tint = colors.ink,
                                        modifier = Modifier.rotate(90f),
                                    )
                                }

                                // Corner labels
                                Row(
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .fillMaxWidth()
                                        .padding(10.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    CompareStagePill(fullTag(leftOption))
                                    CompareStagePill(fullTag(rightOption))
                                }
                            }
                        }

                        DecisionCompareMode.SIDE -> {
                            Row(
                                modifier = Modifier.fillMaxSize(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                listOf(leftOption, rightOption).forEach { opt ->
                                    val paneShape = RoundedCornerShape(14.dp)
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .fillMaxHeight()
                                            .clip(paneShape)
                                            .border(0.5.dp, colors.line, paneShape),
                                    ) {
                                        DecisionPreviewView(
                                            option = opt,
                                            letter = entry.optionLetter(opt.id),
                                            sessionId = sessionId,
                                            host = host,
                                            fallbackImage = entry.fallbackImageFor(opt.id, ordered.indexOf(opt)),
                                            modifier = Modifier.fillMaxSize(),
                                        )
                                        CompareStagePill(
                                            text = fullTag(opt),
                                            modifier = Modifier
                                                .align(Alignment.BottomStart)
                                                .padding(8.dp),
                                        )
                                    }
                                }
                            }
                        }

                        DecisionCompareMode.FLIP -> {
                            val active = if (showingRightInFlip) rightOption else leftOption
                            val other = if (showingRightInFlip) leftOption else rightOption
                            Box(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .clip(stageShape)
                                    .border(0.5.dp, colors.line, stageShape)
                                    .clickable { showingRightInFlip = !showingRightInFlip },
                            ) {
                                DecisionPreviewView(
                                    option = active,
                                    letter = entry.optionLetter(active.id),
                                    sessionId = sessionId,
                                    host = host,
                                    fallbackImage = entry.fallbackImageFor(active.id, ordered.indexOf(active)),
                                    modifier = Modifier.fillMaxSize(),
                                )
                                Row(
                                    modifier = Modifier
                                        .align(Alignment.BottomCenter)
                                        .fillMaxWidth()
                                        .padding(10.dp),
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    CompareStagePill(fullTag(active))
                                    CompareStagePill(KettuStrings.tf("Tap to flip to %@", pairLabel(other)))
                                }
                            }
                        }
                    }
                }
            }

            // Option rows below comparison stage
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .verticalScroll(rememberScrollState())
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                ordered.forEachIndexed { idx, option ->
                    DecisionOptionRow(
                        option = option,
                        letter = entry.optionLetter(option.id),
                        selected = option.id == selectedOption?.id,
                        sessionId = sessionId,
                        host = host,
                        fallbackImage = entry.fallbackImageFor(option.id, idx),
                        onClick = {
                            onSelectOption(option.id)
                            if (option.id != leftId) rightId = option.id
                        },
                    )
                }
            }

            // Footer: Open in artifact + Pick <X> and go
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (artifactTarget != null && onOpenArtifact != null) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .clickable {
                                onDismiss()
                                onOpenArtifact(artifactTarget.first)
                            }
                            .padding(horizontal = 8.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.primaryInk)
                        Text(
                            text = KettuStrings.t("Open in artifact"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.primaryInk,
                        )
                    }
                }
                Spacer(Modifier.weight(1f))
                if (selectedOption != null) {
                    KettuButton(
                        text = KettuStrings.tf("Pick %@ and go", entry.shortLabel(selectedOption)),
                        icon = KettuIcon.Check,
                        style = KettuButtonStyle.Primary,
                        onClick = {
                            onPick(selectedOption.id)
                            onDismiss()
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun CompareStagePill(
    text: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Text(
        text = text,
        style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
        color = colors.ink,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .clip(CircleShape)
            .background(colors.raised.copy(alpha = 0.90f))
            .border(0.5.dp, colors.line, CircleShape)
            .padding(horizontal = 8.dp, vertical = 4.dp),
    )
}

// ============================================================================
// 5. Inline Thread Questions Card (`g5-requests/questions.html`)
// ============================================================================

/**
 * Interactive multi-step Questions card rendered inline inside the conversation thread
 * with an orange waiting ring (`colors.attRing`), keeping the composer accessible below.
 */
@Composable
internal fun InlineQuestionsThreadCard(
    request: ThreadRequest.Questions,
    agentId: String,
    agentName: String,
    failure: String?,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AttentionDot(size = 7.dp)
                AgentMark(agentId = agentId, size = 18.dp)
                Text(
                    text = request.questions.firstOrNull()?.header?.takeIf { it.isNotBlank() }
                        ?: KettuStrings.tf("%@ has a question", agentName),
                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                KettuTag(
                    text = KettuStrings.t("Waiting for you"),
                    color = colors.att,
                    background = colors.attTint,
                )
            }

            QuestionsRequestBody(
                request = request,
                compact = false,
                onAnswer = onAnswer,
            )

            if (!failure.isNullOrBlank()) {
                HostBanner(text = failure)
            }
        }
    }
}
