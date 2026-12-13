package cn.sparkon.tutti.ui.artifacts
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.annotation.SuppressLint
import android.content.Context
import android.content.Intent
import android.graphics.Color as AndroidColor
import android.net.Uri
import android.view.ViewGroup
import android.webkit.JavascriptInterface
import android.webkit.RenderProcessGoneDetail
import android.webkit.WebResourceRequest
import android.webkit.WebResourceResponse
import android.webkit.WebSettings
import android.webkit.WebView
import android.webkit.WebViewClient
import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectTransformGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.aspectRatio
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.clipToBounds
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.ParentDataModifier
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Density
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.viewinterop.AndroidView
import java.util.concurrent.atomic.AtomicReference
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.async
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuDialogTextField
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.answerConsent
import sh.kettu.kit.client.artifactComments
import sh.kettu.kit.client.artifactFile
import sh.kettu.kit.client.artifactVersions
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.closeFrame
import sh.kettu.kit.client.comment
import sh.kettu.kit.client.deleteArtifact
import sh.kettu.kit.client.frameRuntime
import sh.kettu.kit.client.markSent
import sh.kettu.kit.client.newShareCode
import sh.kettu.kit.client.openFrame
import sh.kettu.kit.client.openSharedLink
import sh.kettu.kit.client.publish
import sh.kettu.kit.client.publishes
import sh.kettu.kit.client.readArtifact
import sh.kettu.kit.client.renameArtifact
import sh.kettu.kit.client.reply
import sh.kettu.kit.client.resolve
import sh.kettu.kit.client.restoreArtifactVersion
import sh.kettu.kit.client.setShareAccess
import sh.kettu.kit.client.shareVisitors
import sh.kettu.kit.client.sharingStatus
import sh.kettu.kit.client.undeleteArtifact
import sh.kettu.kit.client.unpublish
import sh.kettu.kit.client.unwatchArtifact
import sh.kettu.kit.client.updatePublished
import sh.kettu.kit.client.watchArtifact
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str
import sh.kettu.kit.model.ArtifactComment
import sh.kettu.kit.model.ArtifactComments
import sh.kettu.kit.model.ArtifactConsentAsk
import sh.kettu.kit.model.ArtifactContent
import sh.kettu.kit.model.ArtifactEvent
import sh.kettu.kit.model.ArtifactPaths
import sh.kettu.kit.model.ArtifactRuntime
import sh.kettu.kit.model.ArtifactSession
import sh.kettu.kit.model.Artifacts
import java.util.Locale
import sh.kettu.kit.model.ArtifactSource
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.ArtifactTypeName
import sh.kettu.kit.model.CanvasDocument
import sh.kettu.kit.model.CanvasLayout
import sh.kettu.kit.model.CanvasNote
import sh.kettu.kit.model.CommentAnchor
import sh.kettu.kit.model.CommentThread
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.PublishedArtifact
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.ShareAccess
import sh.kettu.kit.model.SharingFailureException
import sh.kettu.kit.model.SharingStatus
import sh.kettu.kit.model.SharingTarget
import sh.kettu.kit.model.Slide
import sh.kettu.kit.model.SlideDeck
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.VersionSummary
import java.io.ByteArrayInputStream
import kotlin.math.abs
import kotlin.math.hypot
import kotlin.math.max
import kotlin.math.min
import kotlin.math.roundToInt

// ============================================================================
// Artifact 查看器内部模型
// ============================================================================

private sealed interface ViewerPayload {
    data class Page(
        val content: ArtifactContent,
        val html: String,
        val entryPath: String = ArtifactPaths.ENTRY,
    ) : ViewerPayload
    data class Document(val content: ArtifactContent, val markdown: String) : ViewerPayload
    data class Slides(val content: ArtifactContent, val deck: SlideDeck) : ViewerPayload
    data class Board(val content: ArtifactContent, val document: CanvasDocument, val files: Set<String>) : ViewerPayload
    data class Unreadable(val reason: String) : ViewerPayload
}

private enum class ViewerSheetKind {
    VERSIONS,
    COMMENTS,
    SHARE,
}

/** 拦截页面发往 Kettu Runtime 的受控能力确认请求（本地拦截或主机下发）。 */
private data class RuntimeCapabilityPrompt(
    val title: String,
    val message: String,
    val onAnswer: (Boolean) -> Unit,
)

/** 在画布上长按放图钉后待提交的临时位置锚点。 */
private data class CanvasPinDraft(
    val worldX: Double,
    val worldY: Double,
    val page: CommentAnchor.Page?,
    val path: String,
)

// ============================================================================
// ArtifactViewerScreen：多类型隔离查看器 + 版本历史 + 评论 + 分享
// ============================================================================

/**
 * Artifact 独立查看器页面（1:1 复刻 iOS ArtifactViewer + ArtifactWeb + DocumentViewer + SlidesViewer + CanvasView + ArtifactSheets + ShareSheet）。
 * - 顶部工具栏：返回、标题与版本号（点开 Versions Sheet）、Page 视口切换（Mobile / Desktop 1024px）、评论角标按钮、分享按钮、更多菜单
 * - 隔离查看器：WebView 沙箱（禁用 file:// 访问、自动注入 assets/page-runtime.js 并桥接 Runtime 权限确认）、
 *   Markdown 原生排版/源码切换、原生 Slides 演示文稿、可双指缩放单指平移并支持长按放图钉评论的交互式 Canvas 画布
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ArtifactViewerScreen(
    app: AppModel,
    host: HostModel,
    artifactId: String,
    initialSheet: String? = null,
    initialPlace: String? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    // 幻灯片 / 画布 / 页面 Artifact 查看器期间允许手机端横屏，退出自动恢复竖屏锁定
    AllowLandscapeEffect()
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()

    LaunchedEffect(host.id, artifactId) {
        ArtifactOpenHistory.recordOpened(context, host.id, artifactId)
    }

    var exporting by remember { mutableStateOf(false) }

    var summary by remember { mutableStateOf<ArtifactSummary?>(null) }
    var payload by remember { mutableStateOf<ViewerPayload?>(null) }
    var versions by remember { mutableStateOf<List<VersionSummary>>(emptyList()) }
    var threads by remember { mutableStateOf<List<CommentThread>>(emptyList()) }
    var activeSessions by remember { mutableStateOf<List<ArtifactSession>>(emptyList()) }
    var sharing by remember { mutableStateOf<SharingStatus?>(null) }
    var supportsSharing by remember { mutableStateOf(false) }

    var pickedVersion by remember { mutableStateOf<Int?>(null) }
    var loading by remember { mutableStateOf(true) }
    var errorText by remember { mutableStateOf<String?>(null) }
    var reloadNonce by remember { mutableIntStateOf(0) }

    // Page 视口模式：false = Mobile 自适应，true = Desktop 1024px 缩放视图
    var desktopView by remember(host.id, artifactId) { mutableStateOf(false) }
    // Document 模式：预览 vs Markdown 源码
    var showDocumentSource by remember(host.id, artifactId) { mutableStateOf(false) }
    // Canvas 当前画布页 ID
    var selectedCanvasSheetId by remember(host.id, artifactId) { mutableStateOf<String?>(null) }
    // 页面运行时 Frame 路径
    var runtimeFramePath by remember { mutableStateOf<String?>(null) }
    // 已经本会话同意的本地能力（按能力名记录，避免重复弹窗）
    val grantedLocalCaps = remember(artifactId) { mutableStateListOf<String>() }
    var pendingConsentPrompt by remember { mutableStateOf<RuntimeCapabilityPrompt?>(null) }
    val hostConsentQueue = remember { mutableStateListOf<ArtifactConsentAsk>() }

    // Sheet 与弹窗状态
    var activeSheet by remember { mutableStateOf<ViewerSheetKind?>(null) }
    var initialSheetApplied by remember(artifactId, initialSheet) { mutableStateOf(false) }
    val parsedInitialPlace = remember(artifactId, initialPlace) { KettuLink.parseArtifactPlace(initialPlace) }
    var moreMenuExpanded by remember { mutableStateOf(false) }
    var renameDialogOpen by remember { mutableStateOf(false) }
    var renameDraft by remember { mutableStateOf("") }
    var pendingExternalLink by remember { mutableStateOf<String?>(null) }
    var canvasPinDraft by remember { mutableStateOf<CanvasPinDraft?>(null) }
    var canvasPinCommentText by remember { mutableStateOf("") }
    var currentCanvasPage by remember { mutableStateOf<Pair<CommentAnchor.Page, String>?>(null) }

    fun handleArtifactLink(url: String) {
        val trimmed = url.trim()
        when {
            KettuLink.isKettuUri(trimmed) -> app.handleIncomingUri(Uri.parse(trimmed), preferredHostId = host.id)
            LocalFileLink.isExternalLink(trimmed) -> pendingExternalLink = trimmed
            trimmed.isEmpty() || trimmed.startsWith("#") -> Unit
            else -> app.showToast(KettuStrings.t("Cannot open link"))
        }
    }

    val fileCache = remember(host.id, artifactId) {
        CoalescingArtifactFileCache { ver, path ->
            host.client.artifactFile(artifactId, ver, path)
        }
    }
    val runtimeScript = remember(context) {
        runCatching {
            context.assets.open("page-runtime.js").bufferedReader(Charsets.UTF_8).use { it.readText() }
        }.getOrNull().orEmpty()
    }

    val headVersion = max(summary?.version ?: 0, versions.maxOfOrNull { it.version } ?: 0).takeIf { it > 0 }
    val shownVersion = when (val p = payload) {
        is ViewerPayload.Page -> p.content.version
        is ViewerPayload.Document -> p.content.version
        is ViewerPayload.Slides -> p.content.version
        is ViewerPayload.Board -> p.content.version
        else -> pickedVersion ?: headVersion ?: 1
    }
    val viewingEarlier = pickedVersion != null && headVersion != null && pickedVersion!! < headVersion
    val titleText = summary?.title?.takeIf { it.isNotBlank() }
        ?: when (val p = payload) {
            is ViewerPayload.Page -> p.content.title
            is ViewerPayload.Document -> p.content.title
            is ViewerPayload.Slides -> p.content.title
            is ViewerPayload.Board -> p.content.title
            else -> KettuStrings.t("Artifact")
        }
    val placeName = summary?.let { artifactHostProjectName(host, it.project, it.scratch) } ?: hostUi.name
    val openCommentsCount = threads.count { !it.isResolved }
    val publishedRecord = sharing?.page(artifactId)

    suspend fun fetchArtifactFile(version: Int, path: String): ByteArray =
        fileCache.get(version, path)

    suspend fun loadContent(version: Int?) {
        loading = true
        errorText = null
        try {
            val content = host.client.readArtifact(artifactId, version = version)
            val resolved: ViewerPayload = when {
                content.type != null -> {
                    val typeName = content.type?.name
                    when (typeName) {
                        ArtifactTypeName.DOCUMENT.rawValue -> {
                            val md = runCatching {
                                String(fetchArtifactFile(content.version, ArtifactTypeName.DOCUMENT.entry), Charsets.UTF_8)
                            }.getOrElse { content.html }
                            ViewerPayload.Document(content, md)
                        }
                        ArtifactTypeName.SLIDES.rawValue -> {
                            val jsonStr = runCatching {
                                String(fetchArtifactFile(content.version, ArtifactTypeName.SLIDES.entry), Charsets.UTF_8)
                            }.getOrNull()
                            val deck = jsonStr?.let { runCatching { SlideDeck.parse(it) }.getOrNull() }
                            if (deck != null) {
                                ViewerPayload.Slides(content, deck)
                            } else {
                                ViewerPayload.Unreadable(KettuStrings.t("This slide deck could not be parsed."))
                            }
                        }
                        else -> ViewerPayload.Page(content, content.html)
                    }
                }
                content.isCanvasDocument -> {
                    val jsonStr = runCatching {
                        String(fetchArtifactFile(content.version, ArtifactPaths.CANVAS), Charsets.UTF_8)
                    }.getOrNull()
                    val doc = jsonStr?.let { runCatching { CanvasDocument.parse(it) }.getOrNull() }
                    if (doc != null) {
                        val preferredSheet = when (val place = parsedInitialPlace) {
                            is KettuLink.Artifact.Place.Page ->
                                doc.canvases.firstOrNull { it.id == place.id }?.id
                            is KettuLink.Artifact.Place.Frame ->
                                doc.pages.firstOrNull { it.id == place.id }?.canvas
                                    ?.takeIf { cid -> doc.canvases.any { it.id == cid } }
                            else -> null
                        }
                        if (selectedCanvasSheetId == null || doc.canvases.none { it.id == selectedCanvasSheetId }) {
                            selectedCanvasSheetId = preferredSheet ?: doc.canvases.firstOrNull()?.id
                        }
                        ViewerPayload.Board(content, doc, content.files.map { it.path }.toSet())
                    } else {
                        ViewerPayload.Unreadable(KettuStrings.t("This canvas could not be parsed."))
                    }
                }
                else -> {
                    val requestedFile = (parsedInitialPlace as? KettuLink.Artifact.Place.File)?.path
                    if (requestedFile != null && requestedFile != ArtifactPaths.ENTRY && content.has(requestedFile)) {
                        val targetHtml = runCatching {
                            String(fetchArtifactFile(content.version, requestedFile), Charsets.UTF_8)
                        }.getOrNull()
                        if (targetHtml != null) {
                            ViewerPayload.Page(content, targetHtml, entryPath = requestedFile)
                        } else {
                            ViewerPayload.Page(content, content.html)
                        }
                    } else {
                        ViewerPayload.Page(content, content.html)
                    }
                }
            }
            payload = resolved
        } catch (e: Throwable) {
            errorText = e.message ?: KettuStrings.t("Could not open this artifact")
        } finally {
            loading = false
        }
    }

    suspend fun refreshMeta() {
        runCatching {
            val (allList, vers, cmts, pub) = kotlinx.coroutines.coroutineScope {
                val liveD = async { runCatching { host.client.artifacts(deleted = false) }.getOrDefault(emptyList()) }
                val delD = async { runCatching { host.client.artifacts(deleted = true) }.getOrDefault(emptyList()) }
                val verD = async { runCatching { host.client.artifactVersions(artifactId) }.getOrDefault(emptyList()) }
                val cmtD = async { runCatching { host.client.artifactComments(artifactId) }.getOrDefault(emptyList()) }
                val pubD = async { runCatching { host.client.publishes() }.getOrDefault(false) }
                listOf(liveD.await() + delD.await(), verD.await(), cmtD.await(), pubD.await())
            }
            @Suppress("UNCHECKED_CAST")
            summary = (allList as List<ArtifactSummary>).firstOrNull { it.id == artifactId } ?: summary
            @Suppress("UNCHECKED_CAST")
            versions = (vers as List<VersionSummary>).sortedByDescending { it.version }
            @Suppress("UNCHECKED_CAST")
            threads = cmts as List<CommentThread>
            supportsSharing = pub as Boolean
            if (supportsSharing) {
                sharing = runCatching { host.client.sharingStatus() }.getOrNull() ?: sharing
            }
        }
    }

    // 打开时自动展开调用方指定的 initialSheet
    LaunchedEffect(initialSheet, loading) {
        if (!initialSheetApplied && !loading && initialSheet != null) {
            initialSheetApplied = true
            activeSheet = when (initialSheet.lowercase()) {
                "comments" -> ViewerSheetKind.COMMENTS
                "versions" -> ViewerSheetKind.VERSIONS
                "share" -> ViewerSheetKind.SHARE
                else -> null
            }
        }
    }

    // 启动监听、拉取数据与订阅主机实时事件
    LaunchedEffect(host.id, artifactId, reloadNonce) {
        runCatching { host.client.watchArtifact(artifactId) }
        launch { refreshMeta() }
        loadContent(pickedVersion)
        // 监听主机推送的 Artifact 更新、评论与权限询问事件
        host.channel.events.collect { raw ->
            val type = raw.payload.str("type") ?: raw.name
            if (type == "sharing.changed") {
                val statusEl = (raw.payload as? JsonObject)?.get("status")
                statusEl?.let {
                    runCatching { KettuJson.decodeFromJsonElement(SharingStatus.serializer(), it) }.getOrNull()
                }?.let { sharing = it }
                return@collect
            }
            val ask = ArtifactConsentAsk.fromEvent(raw.payload)
            if (ask != null && ask.artifactId == artifactId) {
                if (hostConsentQueue.none { it.requestId == ask.requestId }) {
                    hostConsentQueue.add(ask)
                }
                return@collect
            }
            if (type == "artifacts.consentSettled") {
                val reqId = raw.payload.str("requestId")
                hostConsentQueue.removeAll { it.requestId == reqId }
                if (raw.payload.str("artifactId") == artifactId && raw.payload.bool("reload") == true) {
                    reloadNonce++
                }
                return@collect
            }
            when (val ev = ArtifactEvent.fromJson(raw.payload)) {
                is ArtifactEvent.Changed -> refreshMeta()
                is ArtifactEvent.Version -> if (ev.id == artifactId) {
                    refreshMeta()
                    if (pickedVersion == null) loadContent(null)
                }
                is ArtifactEvent.Activity -> if (ev.id == artifactId) {
                    activeSessions = ev.sessions
                }
                is ArtifactEvent.Comments -> if (ev.id == artifactId) {
                    threads = runCatching { host.client.artifactComments(artifactId) }.getOrDefault(threads)
                }
                else -> Unit
            }
        }
    }

    // 页面销毁时退订并关闭运行时 Frame
    DisposableEffect(host.id, artifactId) {
        onDispose {
            val frame = runtimeFramePath
            CoroutineScope(Dispatchers.IO).launch {
                if (frame != null) runCatching { host.client.closeFrame(frame) }
                runCatching { host.client.unwatchArtifact(artifactId) }
            }
        }
    }

    // 处理页面发往 Kettu Runtime 的受控能力请求：敏感能力先弹窗确认再转交主机
    fun handlePageRuntimeRequest(
        messageJson: String,
        onResult: (String) -> Unit,
    ) {
        scope.launch {
            val parsed = runCatching { KettuJson.parseToJsonElement(messageJson) }.getOrNull()
            if (parsed == null) {
                onResult(ArtifactRuntime.error(null, "invalid", "Invalid JSON message").toString())
                return@launch
            }
            val kind = parsed.str("kind").orEmpty()
            val cap = parsed.str("cap").orEmpty()
            val needsConfirm = (kind == "use" || kind == "call" || kind == "stream") &&
                cap in setOf("files", "sample") &&
                cap !in grantedLocalCaps

            suspend fun forwardToHost() {
                if (!host.isOnline) {
                    onResult(ArtifactRuntime.unavailable(parsed).toString())
                    return
                }
                val answer = runCatching {
                    val frame = runtimeFramePath ?: host.client.openFrame(artifactId).also { runtimeFramePath = it }
                    val raw = host.client.frameRuntime(frame, parsed)
                    ArtifactRuntime.stamped(raw, parsed)
                }.getOrElse { err ->
                    ArtifactRuntime.error(parsed, "failed", err.message ?: "Host request failed")
                }
                onResult(answer.toString())
            }

            if (needsConfirm) {
                val promptTitle = if (cap == "sample") {
                    KettuStrings.tf("Let “%@” ask your agent?", titleText)
                } else {
                    KettuStrings.tf("Let “%@” read files in %@?", titleText, placeName)
                }
                val promptMsg = if (cap == "sample") {
                    KettuStrings.tf(
                        "Each question runs in a hidden session on %@ with no tools: it can't read or change files or run commands.",
                        hostUi.name,
                    )
                } else {
                    KettuStrings.tf(
                        "The page can read any file in this project on %@, but can't change them or send them anywhere.",
                        hostUi.name,
                    )
                }
                pendingConsentPrompt = RuntimeCapabilityPrompt(
                    title = promptTitle,
                    message = promptMsg,
                    onAnswer = { allowed ->
                        pendingConsentPrompt = null
                        if (allowed) {
                            grantedLocalCaps.add(cap)
                            scope.launch { forwardToHost() }
                        } else {
                            onResult(ArtifactRuntime.error(parsed, "denied", "Permission denied by user").toString())
                        }
                    },
                )
            } else {
                forwardToHost()
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // 顶部查看器工具栏（独立子组件，避免巨型 Composable 寄存器溢出）
        ArtifactViewerTopBar(
            titleText = titleText,
            placeName = placeName,
            shownVersion = shownVersion,
            headVersion = headVersion,
            viewingEarlier = viewingEarlier,
            payload = payload,
            summary = summary,
            desktopView = desktopView,
            showDocumentSource = showDocumentSource,
            activeSheet = activeSheet,
            openCommentsCount = openCommentsCount,
            publishedRecord = publishedRecord,
            supportsSharing = supportsSharing,
            exporting = exporting,
            moreMenuExpanded = moreMenuExpanded,
            onBack = onBack,
            onOpenVersions = { activeSheet = ViewerSheetKind.VERSIONS },
            onToggleDesktopView = {
                desktopView = !desktopView
                app.showToast(
                    if (desktopView) KettuStrings.t("Desktop view (1024px)") else KettuStrings.t("Mobile view"),
                )
            },
            onToggleDocumentSource = { showDocumentSource = !showDocumentSource },
            onOpenComments = { activeSheet = ViewerSheetKind.COMMENTS },
            onOpenShare = { activeSheet = ViewerSheetKind.SHARE },
            onOpenPublishedInBrowser = { pub ->
                scope.launch {
                    val targetUrl = if (pub.target == SharingTarget.KETTU) {
                        runCatching { host.client.openSharedLink(artifactId) }.getOrNull() ?: pub.url
                    } else {
                        pub.url
                    }
                    pendingExternalLink = targetUrl
                }
            },
            onCopyPublishedLink = { url ->
                clipboard.setText(AnnotatedString(url))
                app.showToast(KettuStrings.t("Copied link"))
            },
            onExportFormat = { fmt ->
                if (!exporting) {
                    exporting = true
                    scope.launch {
                        exportAndShareArtifact(
                            context = context,
                            host = host,
                            artifactId = artifactId,
                            title = titleText,
                            version = shownVersion,
                            format = fmt,
                        ).onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Failed"))
                        }
                        exporting = false
                    }
                }
            },
            onCopyPath = { realPath ->
                clipboard.setText(AnnotatedString(realPath))
                app.showToast(KettuStrings.t("Copied"))
            },
            onMoreMenuExpandedChange = { moreMenuExpanded = it },
            onRequestRename = {
                renameDraft = titleText
                renameDialogOpen = true
            },
            onOpenSession = { sid -> onNavigate(AppRoute.Session(SessionRef(host.id, sid))) },
            onReload = { reloadNonce++ },
            onUndelete = {
                scope.launch {
                    runCatching { host.client.undeleteArtifact(artifactId) }
                        .onSuccess {
                            refreshMeta()
                            app.showToast(KettuStrings.t("Restored"))
                        }
                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                }
            },
            onDelete = {
                scope.launch {
                    runCatching { host.client.deleteArtifact(artifactId, permanently = false) }
                        .onSuccess {
                            app.showToast(
                                message = KettuStrings.tf("Moved “%@” to Recently deleted", titleText),
                                actionLabel = KettuStrings.t("Undo"),
                                onAction = {
                                    scope.launch {
                                        runCatching { host.client.undeleteArtifact(artifactId) }
                                    }
                                },
                            )
                            onBack()
                        }
                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                }
            },
            onRestoreEarlier = { head ->
                scope.launch {
                    runCatching {
                        host.client.restoreArtifactVersion(artifactId, shownVersion, head)
                    }.onSuccess {
                        pickedVersion = null
                        refreshMeta()
                        loadContent(null)
                        app.showToast(KettuStrings.t("Restored as new version"))
                    }.onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                }
            },
            onBackToLatest = {
                pickedVersion = null
                scope.launch { loadContent(null) }
            },
        )

        // 主体内容隔离查看区
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .navigationBarsPadding(),
        ) {
            when {
                loading && payload == null -> {
                    Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 24.dp, color = colors.fox, animated = true)
                    }
                }
                errorText != null && payload == null -> {
                    Column(
                        modifier = Modifier
                            .align(Alignment.Center)
                            .padding(24.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Alert, size = 30.dp, tint = colors.dangerStrong)
                        SelectionContainer {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Could not open this artifact"),
                                    style = KettuType.navTitle,
                                    color = colors.ink,
                                )
                                Text(text = errorText.orEmpty(), style = KettuType.facts, color = colors.ink3)
                            }
                        }
                        KettuButton(
                            text = KettuStrings.t("Retry"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            onClick = { reloadNonce++ },
                        )
                    }
                }
                else -> {
                    when (val p = payload) {
                        is ViewerPayload.Page -> {
                            SandboxedArtifactWebView(
                                html = p.html,
                                version = p.content.version,
                                desktopView = desktopView,
                                runtimeScript = runtimeScript,
                                pins = ArtifactComments.pins(threads),
                                fetchFile = { v, path -> fetchArtifactFile(v, path) },
                                onRuntimeMessage = ::handlePageRuntimeRequest,
                                onExternalLink = ::handleArtifactLink,
                                entryPath = p.entryPath,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        is ViewerPayload.Document -> {
                            DocumentArtifactView(
                                markdown = p.markdown,
                                showSource = showDocumentSource,
                                onLinkClick = ::handleArtifactLink,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        is ViewerPayload.Slides -> {
                            val startSlideIndex = remember(p.deck, parsedInitialPlace) {
                                (parsedInitialPlace as? KettuLink.Artifact.Place.Slide)
                                    ?.let { KettuLink.resolveSlideIndex(p.deck.slides, it) }
                                    ?: 0
                            }
                            SlidesArtifactView(
                                deck = p.deck,
                                initialSlideIndex = startSlideIndex,
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        is ViewerPayload.Board -> {
                            val activeSheetId = selectedCanvasSheetId ?: p.document.canvases.firstOrNull()?.id.orEmpty()
                            val layout = remember(p.document, activeSheetId, p.files) {
                                p.document.layout(activeSheetId) { it in p.files }
                            }
                            InteractiveCanvasArtifactView(
                                document = p.document,
                                layout = layout,
                                version = p.content.version,
                                activeSheetId = activeSheetId,
                                runtimeScript = runtimeScript,
                                threads = threads,
                                activeSessions = activeSessions,
                                host = host,
                                fetchFile = { v, path -> fetchArtifactFile(v, path) },
                                onRuntimeMessage = ::handlePageRuntimeRequest,
                                onExternalLink = ::handleArtifactLink,
                                onSelectSheet = { selectedCanvasSheetId = it },
                                onCurrentPageChanged = { currentCanvasPage = it },
                                onLongPressPin = { draft ->
                                    canvasPinDraft = draft
                                    canvasPinCommentText = ""
                                },
                                onTapPin = { activeSheet = ViewerSheetKind.COMMENTS },
                                onOpenSession = { sid ->
                                    onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
                                },
                                modifier = Modifier.fillMaxSize(),
                            )
                        }
                        is ViewerPayload.Unreadable -> {
                            Box(Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                                Text(text = p.reason, style = KettuType.body, color = colors.ink3)
                            }
                        }
                        null -> Unit
                    }
                }
            }
        }
    }

    // ------------------------------------------------------------------------
    // Sheets 与弹窗（独立子组件，降低主屏幕函数体积）
    // ------------------------------------------------------------------------
    ArtifactViewerSheetsAndDialogs(
        app = app,
        host = host,
        hostName = hostUi.name,
        artifactId = artifactId,
        titleText = titleText,
        summary = summary,
        versions = versions,
        shownVersion = shownVersion,
        headVersion = headVersion,
        threads = threads,
        activeSessions = activeSessions,
        sharing = sharing,
        currentCanvasPage = currentCanvasPage,
        activeSheet = activeSheet,
        renameDialogOpen = renameDialogOpen,
        renameDraft = renameDraft,
        canvasPinDraft = canvasPinDraft,
        canvasPinCommentText = canvasPinCommentText,
        pendingConsentPrompt = pendingConsentPrompt,
        hostConsentQueue = hostConsentQueue,
        pendingExternalLink = pendingExternalLink,
        onDismissSheet = { activeSheet = null },
        onSelectVersion = { ver ->
            pickedVersion = if (ver == headVersion) null else ver
            scope.launch { loadContent(pickedVersion) }
        },
        onRestoreVersion = { ver ->
            val base = headVersion ?: ver
            scope.launch {
                runCatching { host.client.restoreArtifactVersion(artifactId, ver, base) }
                    .onSuccess {
                        pickedVersion = null
                        refreshMeta()
                        loadContent(null)
                        app.showToast(KettuStrings.t("Restored as new version"))
                    }
                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
            }
        },
        onRefreshComments = {
            threads = runCatching { host.client.artifactComments(artifactId) }.getOrDefault(threads)
        },
        onOpenSession = { sid ->
            activeSheet = null
            onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
        },
        onSharingUpdated = { sharing = it },
        onRequestOpenExternal = { url -> pendingExternalLink = url },
        onDismissRename = { renameDialogOpen = false },
        onRenameDraftChange = { renameDraft = it },
        onConfirmRename = { next ->
            renameDialogOpen = false
            scope.launch {
                runCatching { host.client.renameArtifact(artifactId, next) }
                    .onSuccess { refreshMeta() }
                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
            }
        },
        onDismissCanvasPin = { canvasPinDraft = null },
        onCanvasPinCommentChange = { canvasPinCommentText = it },
        onConfirmCanvasPin = { pin, body ->
            val anchor = CommentAnchor(
                version = headVersion ?: shownVersion,
                path = pin.path,
                page = pin.page,
                offset = null,
                tag = "canvas",
                text = "@(${pin.worldX.roundToInt()},${pin.worldY.roundToInt()})",
            )
            canvasPinDraft = null
            scope.launch {
                runCatching { host.client.comment(artifactId, anchor, body) }
                    .onSuccess {
                        threads = runCatching { host.client.artifactComments(artifactId) }.getOrDefault(threads)
                        app.showToast(KettuStrings.t("Comment added"))
                    }
                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
            }
        },
        onAnswerHostConsent = { ask, allow ->
            hostConsentQueue.remove(ask)
            scope.launch { runCatching { host.client.answerConsent(ask.requestId, allow = allow) } }
        },
        onDismissExternalLink = { pendingExternalLink = null },
        onConfirmExternalLink = { url ->
            pendingExternalLink = null
            runCatching {
                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
            }
        },
    )
}

/** 顶部查看器工具栏与历史版本提示条。 */
@Composable
private fun ArtifactViewerTopBar(
    titleText: String,
    placeName: String,
    shownVersion: Int,
    headVersion: Int?,
    viewingEarlier: Boolean,
    payload: ViewerPayload?,
    summary: ArtifactSummary?,
    desktopView: Boolean,
    showDocumentSource: Boolean,
    activeSheet: ViewerSheetKind?,
    openCommentsCount: Int,
    publishedRecord: PublishedArtifact?,
    supportsSharing: Boolean,
    exporting: Boolean,
    moreMenuExpanded: Boolean,
    onBack: () -> Unit,
    onOpenVersions: () -> Unit,
    onToggleDesktopView: () -> Unit,
    onToggleDocumentSource: () -> Unit,
    onOpenComments: () -> Unit,
    onOpenShare: () -> Unit,
    onOpenPublishedInBrowser: (PublishedArtifact) -> Unit,
    onCopyPublishedLink: (String) -> Unit,
    onExportFormat: (ArtifactExportFormat) -> Unit,
    onCopyPath: (String) -> Unit,
    onMoreMenuExpandedChange: (Boolean) -> Unit,
    onRequestRename: () -> Unit,
    onOpenSession: (String) -> Unit,
    onReload: () -> Unit,
    onUndelete: () -> Unit,
    onDelete: () -> Unit,
    onRestoreEarlier: (Int) -> Unit,
    onBackToLatest: () -> Unit,
) {
    val colors = Palette.colors
    val isDeleted = summary?.deletedAt != null
    val isPublished = publishedRecord != null
    val publishedAccess = publishedRecord?.access
    val exportKind = summary?.kind ?: when (payload) {
        is ViewerPayload.Document -> ArtifactKind.DOCUMENT
        is ViewerPayload.Slides -> ArtifactKind.SLIDES
        is ViewerPayload.Board -> ArtifactKind.CANVAS
        else -> ArtifactKind.WEB
    }
    val copyPathValue = summary?.copyablePath()

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .topSafeInsetPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(54.dp)
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable(onClick = onBack),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Back, size = 18.dp, tint = colors.ink)
            }

            Column(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(onClick = onOpenVersions)
                    .padding(horizontal = 6.dp, vertical = 3.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = titleText,
                        style = KettuType.navTitle.copy(fontSize = 15.5.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Box(
                        modifier = Modifier
                            .size(17.dp)
                            .clip(CircleShape)
                            .background(colors.selected),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.ChevronDown, size = 11.dp, tint = colors.ink2)
                    }
                }
                val sub = when {
                    exporting -> KettuStrings.t("Exporting…")
                    viewingEarlier && headVersion != null -> "v$shownVersion / v$headVersion · $placeName"
                    payload is ViewerPayload.Slides -> {
                        "${KettuStrings.tf("%lld slides", payload.deck.slides.size)} · $placeName"
                    }
                    else -> "v$shownVersion · $placeName"
                }
                Text(
                    text = sub,
                    style = KettuType.tag.copy(fontSize = 11.5.sp),
                    color = if (viewingEarlier) colors.warning else colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (!isDeleted) {
                Box {
                    ViewerBarButton(
                        icon = KettuIcon.Comment,
                        active = activeSheet == ViewerSheetKind.COMMENTS,
                        contentDescription = KettuStrings.t("Comments"),
                        onClick = onOpenComments,
                    )
                    if (openCommentsCount > 0) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = 2.dp, y = (-2).dp)
                                .heightIn(min = 16.dp)
                                .clip(CircleShape)
                                .background(colors.control)
                                .padding(horizontal = 4.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = if (openCommentsCount > 99) "99+" else openCommentsCount.toString(),
                                style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.SemiBold),
                                color = Color.White,
                            )
                        }
                    }
                }

                if (supportsSharing) {
                    ViewerBarButton(
                        icon = if (publishedAccess == ShareAccess.PUBLIC) KettuIcon.Globe else KettuIcon.Share,
                        active = isPublished,
                        contentDescription = KettuStrings.t("Share"),
                        onClick = onOpenShare,
                    )
                }
            }

            Box {
                ViewerBarButton(
                    icon = KettuIcon.More,
                    active = moreMenuExpanded,
                    contentDescription = KettuStrings.t("More"),
                    onClick = { onMoreMenuExpandedChange(true) },
                )
                DropdownMenu(
                    expanded = moreMenuExpanded,
                    onDismissRequest = { onMoreMenuExpandedChange(false) },
                    containerColor = colors.card,
                ) {
                    if (payload is ViewerPayload.Page) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Computer, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Desktop view"), color = colors.ink)
                                    if (desktopView) {
                                        KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                                    }
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onToggleDesktopView()
                            },
                        )
                    }
                    if (payload is ViewerPayload.Document) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Code, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Show source"), color = colors.ink)
                                    if (showDocumentSource) {
                                        KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                                    }
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onToggleDocumentSource()
                            },
                        )
                    }
                    if (publishedRecord != null) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Open in browser"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onOpenPublishedInBrowser(publishedRecord)
                            },
                        )
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Link, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Copy link"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onCopyPublishedLink(publishedRecord.url)
                            },
                        )
                    }
                    if (!isDeleted && supportsSharing) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Share, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Share…"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onOpenShare()
                            },
                        )
                    }
                    DropdownMenuItem(
                        text = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.History, size = 16.dp, tint = colors.ink2)
                                Text(KettuStrings.t("Version history"), color = colors.ink)
                            }
                        },
                        onClick = {
                            onMoreMenuExpandedChange(false)
                            onOpenVersions()
                        },
                    )
                    if (!isDeleted) {
                        exportFormatsForKind(exportKind).forEach { fmt ->
                            DropdownMenuItem(
                                text = {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        KettuIconView(
                                            icon = if (fmt == ArtifactExportFormat.PDF) KettuIcon.Pdf else KettuIcon.Download,
                                            size = 16.dp,
                                            tint = colors.ink2,
                                        )
                                        Text(exportActionLabel(fmt), color = colors.ink)
                                    }
                                },
                                onClick = {
                                    onMoreMenuExpandedChange(false)
                                    onExportFormat(fmt)
                                },
                            )
                        }
                    }
                    HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                    if (!isDeleted) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Rename, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Rename…"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onRequestRename()
                            },
                        )
                    }
                    val sid = summary?.sessionId.orEmpty()
                    if (sid.isNotBlank() && summary?.isImported != true) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Chat, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Open its session"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onOpenSession(sid)
                            },
                        )
                    }
                    if (copyPathValue != null) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.ink2)
                                    Text(KettuStrings.t("Copy path"), color = colors.ink)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onCopyPath(copyPathValue)
                            },
                        )
                    }
                    DropdownMenuItem(
                        text = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink2)
                                Text(KettuStrings.t("Reload"), color = colors.ink)
                            }
                        },
                        onClick = {
                            onMoreMenuExpandedChange(false)
                            onReload()
                        },
                    )
                    HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                    if (isDeleted) {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Undo, size = 16.dp, tint = colors.control)
                                    Text(KettuStrings.t("Restore"), color = colors.control)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onUndelete()
                            },
                        )
                    } else {
                        DropdownMenuItem(
                            text = {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong)
                                    Text(KettuStrings.t("Move to Recently deleted"), color = colors.dangerStrong)
                                }
                            },
                            onClick = {
                                onMoreMenuExpandedChange(false)
                                onDelete()
                            },
                        )
                    }
                }
            }
        }

        val deletedAt = summary?.deletedAt
        if (deletedAt != null) {
            val daysLeft = Artifacts.daysLeft(deletedAt, System.currentTimeMillis().toDouble())
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = "${KettuStrings.t("Recently deleted")} · ${KettuStrings.tf("%lld days left", daysLeft)}",
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Restore"),
                    icon = KettuIcon.Undo,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    onClick = onUndelete,
                )
            }
        }

        if (viewingEarlier && headVersion != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.warningTint)
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.tf("Showing v%lld of %lld", shownVersion, headVersion),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.warning,
                    )
                }
                Text(
                    text = KettuStrings.t("Restore"),
                    style = KettuType.buttonSmall,
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { onRestoreEarlier(headVersion) }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
                Text(
                    text = KettuStrings.t("Latest"),
                    style = KettuType.buttonSmall,
                    color = colors.ink2,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onBackToLatest)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
    }
}

/** 查看器底部 Sheet 与各类确认弹窗。 */
@Composable
private fun ArtifactViewerSheetsAndDialogs(
    app: AppModel,
    host: HostModel,
    hostName: String,
    artifactId: String,
    titleText: String,
    summary: ArtifactSummary?,
    versions: List<VersionSummary>,
    shownVersion: Int,
    headVersion: Int?,
    threads: List<CommentThread>,
    activeSessions: List<ArtifactSession>,
    sharing: SharingStatus?,
    currentCanvasPage: Pair<CommentAnchor.Page, String>?,
    activeSheet: ViewerSheetKind?,
    renameDialogOpen: Boolean,
    renameDraft: String,
    canvasPinDraft: CanvasPinDraft?,
    canvasPinCommentText: String,
    pendingConsentPrompt: RuntimeCapabilityPrompt?,
    hostConsentQueue: List<ArtifactConsentAsk>,
    pendingExternalLink: String?,
    onDismissSheet: () -> Unit,
    onSelectVersion: (Int) -> Unit,
    onRestoreVersion: (Int) -> Unit,
    onRefreshComments: suspend () -> Unit,
    onOpenSession: (String) -> Unit,
    onSharingUpdated: (SharingStatus) -> Unit,
    onRequestOpenExternal: (String) -> Unit,
    onDismissRename: () -> Unit,
    onRenameDraftChange: (String) -> Unit,
    onConfirmRename: (String) -> Unit,
    onDismissCanvasPin: () -> Unit,
    onCanvasPinCommentChange: (String) -> Unit,
    onConfirmCanvasPin: (CanvasPinDraft, String) -> Unit,
    onAnswerHostConsent: (ArtifactConsentAsk, Boolean) -> Unit,
    onDismissExternalLink: () -> Unit,
    onConfirmExternalLink: (String) -> Unit,
) {
    val colors = Palette.colors
    when (activeSheet) {
        ViewerSheetKind.VERSIONS -> {
            VersionsBottomSheet(
                host = host,
                versions = versions,
                shownVersion = shownVersion,
                headVersion = headVersion,
                inTrash = summary?.deletedAt != null,
                onSelectVersion = onSelectVersion,
                onRestoreVersion = onRestoreVersion,
                onDismiss = onDismissSheet,
            )
        }
        ViewerSheetKind.COMMENTS -> {
            CommentsBottomSheet(
                app = app,
                host = host,
                artifactId = artifactId,
                summary = summary,
                title = titleText,
                headVersion = headVersion ?: shownVersion,
                threads = threads,
                activeSessions = activeSessions,
                defaultPage = currentCanvasPage?.first,
                defaultPath = currentCanvasPage?.second ?: ArtifactPaths.ENTRY,
                onRefreshComments = onRefreshComments,
                onOpenSession = onOpenSession,
                onDismiss = onDismissSheet,
            )
        }
        ViewerSheetKind.SHARE -> {
            ShareBottomSheet(
                app = app,
                host = host,
                artifactId = artifactId,
                title = titleText,
                shownVersion = shownVersion,
                headVersion = headVersion,
                sharing = sharing,
                onSharingUpdated = onSharingUpdated,
                onRequestOpenExternal = onRequestOpenExternal,
                onDismiss = onDismissSheet,
            )
        }
        null -> Unit
    }

    if (renameDialogOpen) {
        AlertDialog(
            onDismissRequest = onDismissRename,
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename artifact"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                KettuDialogTextField(
                    value = renameDraft,
                    onValueChange = { if (it.length <= Artifacts.TITLE_CHARS) onRenameDraftChange(it) },
                    placeholder = KettuStrings.t("Title"),
                    singleLine = true,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = renameDraft.trim().isNotEmpty(),
                    onClick = { onConfirmRename(renameDraft.trim()) },
                ) {
                    Text(KettuStrings.t("Rename"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissRename) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    canvasPinDraft?.let { pin ->
        AlertDialog(
            onDismissRequest = onDismissCanvasPin,
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Add a comment here"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    val locDesc = buildString {
                        pin.page?.let { p ->
                            append(p.name?.takeIf { it.isNotBlank() } ?: KettuStrings.tf("Page %lld", p.number))
                            append(" · ")
                        }
                        append("(${pin.worldX.roundToInt()}, ${pin.worldY.roundToInt()})")
                    }
                    Text(text = locDesc, style = KettuType.facts, color = colors.ink3)
                    KettuDialogTextField(
                        value = canvasPinCommentText,
                        onValueChange = onCanvasPinCommentChange,
                        placeholder = KettuStrings.t("Write a comment…"),
                        singleLine = false,
                        minLines = 2,
                        maxLines = 5,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = canvasPinCommentText.trim().isNotEmpty(),
                    onClick = { onConfirmCanvasPin(pin, canvasPinCommentText.trim()) },
                ) {
                    Text(KettuStrings.t("Post"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = onDismissCanvasPin) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    pendingConsentPrompt?.let { prompt ->
        AlertDialog(
            onDismissRequest = { prompt.onAnswer(false) },
            containerColor = colors.card,
            title = { Text(prompt.title, style = KettuType.navTitle, color = colors.ink) },
            text = { Text(prompt.message, style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { prompt.onAnswer(true) }) {
                    Text(KettuStrings.t("Allow"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { prompt.onAnswer(false) }) {
                    Text(KettuStrings.t("Don’t allow"), color = colors.ink2)
                }
            },
        )
    }

    hostConsentQueue.firstOrNull()?.let { ask ->
        val askTitle = if (ask.capability == "sample") {
            KettuStrings.tf("Let “%@” ask %@?", ask.title, ask.agent ?: KettuStrings.t("your agent"))
        } else {
            KettuStrings.tf("Let “%@” read files in %@?", ask.title, artifactHostProjectName(host, ask.project, false))
        }
        val askMsg = if (ask.capability == "sample") {
            KettuStrings.tf(
                "Each question runs in a hidden session on %@ with no tools: it can't read or change files or run commands.",
                hostName,
            )
        } else {
            KettuStrings.tf(
                "The page can read any file in this project on %@, but can't change them or send them anywhere.",
                hostName,
            )
        }
        AlertDialog(
            onDismissRequest = { onAnswerHostConsent(ask, false) },
            containerColor = colors.card,
            title = { Text(askTitle, style = KettuType.navTitle, color = colors.ink) },
            text = { Text(askMsg, style = KettuType.body, color = colors.ink2) },
            confirmButton = {
                TextButton(onClick = { onAnswerHostConsent(ask, true) }) {
                    Text(KettuStrings.t("Allow"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { onAnswerHostConsent(ask, false) }) {
                    Text(KettuStrings.t("Don’t allow"), color = colors.ink2)
                }
            },
        )
    }

    pendingExternalLink?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = { onConfirmExternalLink(url) },
            onDismiss = onDismissExternalLink,
        )
    }
}

// ============================================================================
// 1. 隔离沙箱 WebView（Page / HTML）
// ============================================================================

/** 主文档快照，供 WebViewClient 在 IO 线程安全响应主 HTML 与版本路径匹配。 */
private data class ArtifactMainDocumentState(
    val version: Int,
    val entryPath: String,
    val htmlBytes: ByteArray,
)

/**
 * 隔离沙箱 WebView：
 * - 显式指定 MATCH_PARENT 布局参数，避免 Compose AndroidViewHolder 以 WRAP_CONTENT 触发 Chromium 0px 布局高度塌陷
 * - 彻底禁用 file:// 本地文件访问与跨域读取，并统一经虚拟 HTTPS 域名拦截主文档与同版本附属资源
 * - 自动注入 assets/page-runtime.js 并挂载 @JavascriptInterface 拦截 /_kettu/v1 受控能力请求
 * - 支持 Mobile 自适应宽度、Desktop 1024px 视图与画布单页聚焦宽度精准适配
 */
@SuppressLint("SetJavaScriptEnabled", "JavascriptInterface")
@Composable
private fun SandboxedArtifactWebView(
    html: String,
    version: Int,
    desktopView: Boolean,
    runtimeScript: String,
    pins: List<sh.kettu.kit.model.CommentPinPlace>,
    fetchFile: suspend (Int, String) -> ByteArray,
    onRuntimeMessage: (String, (String) -> Unit) -> Unit,
    onExternalLink: (String) -> Unit,
    modifier: Modifier = Modifier,
    entryPath: String = ArtifactPaths.ENTRY,
    fixedViewportWidth: Int? = null,
) {
    val density = LocalDensity.current
    val mark = remember(version, entryPath, html) { ArtifactSource.newMark() }
    val cleanEntryPath = entryPath.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    val pageUrl = remember(version, cleanEntryPath) { buildArtifactSandboxUrl(version, cleanEntryPath) }
    val targetViewportWidth = fixedViewportWidth?.takeIf { it > 0 } ?: if (desktopView) 1024 else null

    val preparedHtml = remember(html, version, targetViewportWidth, runtimeScript, mark, cleanEntryPath) {
        prepareSandboxedArtifactHtml(
            rawHtml = html,
            entryPath = cleanEntryPath,
            runtimeScript = runtimeScript,
            mark = mark,
            targetViewportWidth = targetViewportWidth,
        )
    }

    val currentFetchFile by rememberUpdatedState(fetchFile)
    val currentOnRuntimeMessage by rememberUpdatedState(onRuntimeMessage)
    val currentOnExternalLink by rememberUpdatedState(onExternalLink)
    val mainDocRef = remember {
        AtomicReference(
            ArtifactMainDocumentState(
                version = version,
                entryPath = cleanEntryPath,
                htmlBytes = preparedHtml.toByteArray(Charsets.UTF_8),
            ),
        )
    }
    mainDocRef.set(
        ArtifactMainDocumentState(
            version = version,
            entryPath = cleanEntryPath,
            htmlBytes = preparedHtml.toByteArray(Charsets.UTF_8),
        ),
    )

    var webViewRef by remember { mutableStateOf<WebView?>(null) }
    var lastLoadedKey by remember { mutableStateOf("") }
    var renderRecoveryNonce by remember { mutableIntStateOf(0) }

    BoxWithConstraints(modifier = modifier.background(Color.White)) {
        val containerWidthPx = with(density) { maxWidth.toPx() }.roundToInt().coerceAtLeast(1)

        key(renderRecoveryNonce) {
            AndroidView(
                modifier = Modifier.fillMaxSize(),
                factory = { ctx ->
                    WebView(ctx).apply {
                        // 必须显式指定 MATCH_PARENT，防止 Chromium 将默认 WRAP_CONTENT 视为 0px 初始包含块高度导致白屏
                        layoutParams = ViewGroup.LayoutParams(
                            ViewGroup.LayoutParams.MATCH_PARENT,
                            ViewGroup.LayoutParams.MATCH_PARENT,
                        )
                        setBackgroundColor(AndroidColor.WHITE)
                        settings.apply {
                            javaScriptEnabled = true
                            domStorageEnabled = true
                            cacheMode = WebSettings.LOAD_NO_CACHE
                            // 严格禁用 file:// 与 content:// 本地文件读写访问，防止沙箱逃逸
                            allowFileAccess = false
                            allowContentAccess = false
                            @Suppress("DEPRECATION")
                            allowFileAccessFromFileURLs = false
                            @Suppress("DEPRECATION")
                            allowUniversalAccessFromFileURLs = false
                            mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                            setSupportMultipleWindows(false)
                            javaScriptCanOpenWindowsAutomatically = false
                            displayZoomControls = false
                        }
                        addJavascriptInterface(
                            object {
                                @JavascriptInterface
                                fun postRuntime(reqId: String, bodyJson: String) {
                                    currentOnRuntimeMessage(bodyJson) { responseJson ->
                                        post {
                                            val safeResp = KettuJson.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(responseJson))
                                            val safeId = KettuJson.encodeToString(JsonPrimitive.serializer(), JsonPrimitive(reqId))
                                            evaluateJavascript("window.__kettuBridgeResolve && window.__kettuBridgeResolve($safeId, $safeResp);", null)
                                        }
                                    }
                                }
                            },
                            "KettuRuntimeBridge",
                        )
                        webViewClient = object : WebViewClient() {
                            override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean {
                                val url = request?.url?.toString() ?: return true
                                if (url.startsWith("https://$ARTIFACT_SANDBOX_HOST/")) return false
                                if (
                                    KettuLink.isKettuUri(url) ||
                                    url.startsWith("http://") ||
                                    url.startsWith("https://") ||
                                    url.startsWith("mailto:")
                                ) {
                                    currentOnExternalLink(url)
                                }
                                return true
                            }

                            override fun shouldInterceptRequest(view: WebView?, request: WebResourceRequest?): WebResourceResponse? {
                                val uri = request?.url ?: return null
                                val snapshot = mainDocRef.get()
                                return when (
                                    val plan = planArtifactIntercept(
                                        scheme = uri.scheme,
                                        host = uri.host,
                                        encodedPath = uri.encodedPath,
                                        expectedVersion = snapshot.version,
                                        expectedEntryPath = snapshot.entryPath,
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
                                        artifactSecurityHeaders(isHtml = true),
                                        ByteArrayInputStream(snapshot.htmlBytes),
                                    )
                                    is ArtifactInterceptPlan.StaticFile -> {
                                        val bytes = runCatching {
                                            runBlocking(Dispatchers.IO) { currentFetchFile(plan.version, plan.path) }
                                        }.getOrNull() ?: return WebResourceResponse(
                                            "text/plain",
                                            "UTF-8",
                                            404,
                                            "Not Found",
                                            artifactSecurityHeaders(isHtml = false),
                                            ByteArrayInputStream(ByteArray(0)),
                                        )
                                        val mime = normalizeArtifactMimeType(ArtifactPaths.contentType(plan.path))
                                        val encoding = artifactResponseEncoding(mime)
                                        WebResourceResponse(
                                            mime,
                                            encoding,
                                            200,
                                            "OK",
                                            artifactSecurityHeaders(isHtml = ArtifactPaths.isHtml(plan.path)),
                                            ByteArrayInputStream(bytes),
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

                            override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
                                // 渲染进程意外退出时重建 WebView，避免整机闪退
                                lastLoadedKey = ""
                                webViewRef = null
                                renderRecoveryNonce++
                                return true
                            }
                        }
                        webViewRef = this
                    }
                },
                update = { web ->
                    val useWide = targetViewportWidth != null
                    web.settings.useWideViewPort = useWide
                    web.settings.loadWithOverviewMode = useWide
                    web.settings.setSupportZoom(useWide)
                    web.settings.builtInZoomControls = useWide
                    if (targetViewportWidth != null) {
                        val scalePct = ((containerWidthPx * 100f) / targetViewportWidth.toFloat())
                            .roundToInt()
                            .coerceIn(10, 400)
                        web.setInitialScale(scalePct)
                    } else {
                        web.setInitialScale(0)
                    }
                    val loadKey = "$renderRecoveryNonce|$version|$cleanEntryPath|$targetViewportWidth|$containerWidthPx|${preparedHtml.hashCode()}"
                    if (lastLoadedKey != loadKey) {
                        lastLoadedKey = loadKey
                        web.scrollTo(0, 0)
                        web.loadUrl(pageUrl)
                    }
                },
                onRelease = { web ->
                    web.stopLoading()
                    web.destroy()
                    if (webViewRef === web) webViewRef = null
                },
            )
        }
    }

    // 当评论图钉更新时同步给页面叠加层
    LaunchedEffect(pins, webViewRef) {
        val web = webViewRef ?: return@LaunchedEffect
        val arr = pins.joinToString(",") { pin ->
            val src = pin.source?.toString() ?: "null"
            """{"n":${pin.number},"src":$src,"answered":false}"""
        }
        web.post {
            web.evaluateJavascript(
                "window.postMessage({v:1,kind:'select-pins',pins:[$arr]}, '*');",
                null,
            )
        }
    }
}

// ============================================================================
// 2. Document (Markdown) 查看器（支持预览 / 源码切换）
// ============================================================================

@Composable
private fun DocumentArtifactView(
    markdown: String,
    showSource: Boolean,
    onLinkClick: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    var copied by remember { mutableStateOf(false) }

    Column(
        modifier = modifier
            .background(colors.desk)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 14.dp, vertical = 14.dp),
    ) {
        KettuCard(
            modifier = Modifier.fillMaxWidth(),
            backgroundColor = colors.card,
            cornerRadius = 16.dp,
            padding = PaddingValues(18.dp),
        ) {
            if (showSource) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(bottom = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "Markdown",
                        style = KettuType.tag,
                        color = colors.ink3,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                        style = KettuType.buttonSmall,
                        color = if (copied) colors.success else colors.control,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable {
                                clipboard.setText(AnnotatedString(markdown))
                                copied = true
                            }
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }
                HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                Spacer(Modifier.height(10.dp))
                Text(
                    text = markdown,
                    style = KettuType.code,
                    color = colors.ink,
                )
            } else {
                KettuMarkdown(
                    markdown = markdown,
                    onLinkClick = onLinkClick,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

// ============================================================================
// 3. Slides 演示文稿原生查看器（1:1 对标 SlidesViewer.swift）
// ============================================================================

@Composable
private fun SlidesArtifactView(
    deck: SlideDeck,
    initialSlideIndex: Int = 0,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val slideCount = deck.slides.size
    if (slideCount == 0) {
        Box(modifier.background(colors.desk), contentAlignment = Alignment.Center) {
            Text(text = KettuStrings.t("No slides yet"), style = KettuType.body, color = colors.ink3)
        }
        return
    }
    val pagerState = rememberPagerState(
        initialPage = initialSlideIndex.coerceIn(0, slideCount - 1),
        pageCount = { slideCount },
    )
    val aspectRatio = (deck.size.first / max(deck.size.second, 1.0)).toFloat()

    val isDarkSlide = deck.theme == SlideDeck.Theme.DARK
    val slideBg = if (isDarkSlide) Color(0xFF16181C) else Color(0xFFFFFFFF)
    val slideText = if (isDarkSlide) Color(0xFFF2F3F5) else Color(0xFF1B1E23)
    val slideMuted = if (isDarkSlide) Color(0xFFA4ABB5) else Color(0xFF5D6672)
    val slideAccent = if (isDarkSlide) Color(0xFFFF8D4D) else Color(0xFFD9590F)
    val slideSurface = if (isDarkSlide) Color(0xFF22252B) else Color(0xFFF3F4F6)
    val slideLine = if (isDarkSlide) Color(0xFF363A41) else Color(0xFFDDE0E5)

    Column(
        modifier = modifier
            .background(colors.desk)
            .padding(vertical = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Spacer(Modifier.weight(0.4f))

        HorizontalPager(
            state = pagerState,
            contentPadding = PaddingValues(horizontal = 14.dp),
            pageSpacing = 12.dp,
            modifier = Modifier.fillMaxWidth(),
        ) { idx ->
            val slide = deck.slides[idx]
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .aspectRatio(aspectRatio)
                    .shadow(6.dp, RoundedCornerShape(8.dp))
                    .clip(RoundedCornerShape(8.dp))
                    .background(slideBg)
                    .border(0.5.dp, slideLine, RoundedCornerShape(8.dp))
                    .padding(18.dp),
            ) {
                SlideContentLayout(
                    slide = slide,
                    textColor = slideText,
                    mutedColor = slideMuted,
                    accentColor = slideAccent,
                    surfaceColor = slideSurface,
                    lineColor = slideLine,
                )
            }
        }

        Spacer(Modifier.height(14.dp))

        // 页码圆点指示器
        Row(
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            val current = pagerState.currentPage
            val shown = min(slideCount, 9)
            val first = max(0, min(current - shown / 2, slideCount - shown))
            for (i in first until (first + shown)) {
                Box(
                    modifier = Modifier
                        .height(6.dp)
                        .width(if (i == current) 16.dp else 6.dp)
                        .clip(CircleShape)
                        .background(if (i == current) colors.ink else colors.lineStrong),
                )
            }
        }

        Spacer(Modifier.height(18.dp))

        // 底部可点选缩略条
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState())
                .padding(horizontal = 14.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            deck.slides.forEachIndexed { i, slide ->
                val selected = i == pagerState.currentPage
                Box(
                    modifier = Modifier
                        .width(92.dp)
                        .aspectRatio(aspectRatio)
                        .clip(RoundedCornerShape(6.dp))
                        .background(slideBg)
                        .border(if (selected) 2.dp else 0.5.dp, if (selected) colors.ink else colors.line, RoundedCornerShape(6.dp))
                        .clickable { scope.launch { pagerState.animateScrollToPage(i) } }
                        .padding(6.dp),
                ) {
                    val caption = when (val l = slide.layout) {
                        is Slide.Layout.Title -> l.title
                        is Slide.Layout.Section -> l.title
                        is Slide.Layout.Bullets -> l.title
                        is Slide.Layout.TwoColumn -> l.title ?: l.left.heading.orEmpty()
                        is Slide.Layout.Image -> l.title ?: l.caption ?: l.alt
                        is Slide.Layout.Quote -> l.quote
                        is Slide.Layout.Stats -> l.title ?: l.stats.firstOrNull()?.value.orEmpty()
                        is Slide.Layout.Table -> l.title ?: l.columns.joinToString(" · ")
                    }
                    Text(
                        text = caption,
                        style = KettuType.tag.copy(fontSize = 9.sp, lineHeight = 11.sp),
                        color = slideText,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "${i + 1}",
                        style = KettuType.tag.copy(fontSize = 9.sp),
                        color = colors.ink3,
                        modifier = Modifier
                            .align(Alignment.BottomStart)
                            .clip(RoundedCornerShape(3.dp))
                            .background(colors.card.copy(alpha = 0.85f))
                            .padding(horizontal = 3.dp, vertical = 1.dp),
                    )
                }
            }
        }

        Spacer(Modifier.weight(1f))
    }
}

@Composable
private fun SlideContentLayout(
    slide: Slide,
    textColor: Color,
    mutedColor: Color,
    accentColor: Color,
    surfaceColor: Color,
    lineColor: Color,
) {
    when (val l = slide.layout) {
        is Slide.Layout.Title -> {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.Center,
            ) {
                Box(Modifier.width(36.dp).height(3.dp).background(accentColor, CircleShape))
                Spacer(Modifier.height(10.dp))
                Text(text = l.title, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = textColor, lineHeight = 25.sp)
                l.subtitle?.let {
                    Spacer(Modifier.height(6.dp))
                    Text(text = it, fontSize = 13.sp, color = mutedColor, lineHeight = 18.sp)
                }
            }
        }
        is Slide.Layout.Section -> {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.Center,
            ) {
                Box(Modifier.width(28.dp).height(3.dp).background(accentColor, CircleShape))
                Spacer(Modifier.height(8.dp))
                Text(text = l.title, fontSize = 18.sp, fontWeight = FontWeight.Bold, color = textColor)
                l.subtitle?.let {
                    Spacer(Modifier.height(5.dp))
                    Text(text = it, fontSize = 12.sp, color = mutedColor)
                }
            }
        }
        is Slide.Layout.Bullets -> {
            Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(text = l.title, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = textColor, maxLines = 2)
                l.bullets.take(6).forEach { b ->
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text("•", color = accentColor, fontSize = 12.sp, fontWeight = FontWeight.Bold)
                        Column {
                            Text(text = b.text, fontSize = 11.5.sp, color = textColor, lineHeight = 15.sp)
                            b.bullets.take(2).forEach { sub ->
                                Text(text = "◦ $sub", fontSize = 10.sp, color = mutedColor, lineHeight = 13.sp)
                            }
                        }
                    }
                }
            }
        }
        is Slide.Layout.TwoColumn -> {
            Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                l.title?.let { Text(text = it, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = textColor, maxLines = 1) }
                Row(modifier = Modifier.weight(1f), horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                    listOf(l.left, l.right).forEach { col ->
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            col.heading?.let { Text(it, fontSize = 12.sp, fontWeight = FontWeight.SemiBold, color = textColor) }
                            col.text?.let { Text(it, fontSize = 10.5.sp, color = mutedColor, lineHeight = 14.sp) }
                            col.bullets?.take(4)?.forEach { b ->
                                Text("• ${b.text}", fontSize = 10.sp, color = textColor, lineHeight = 13.sp)
                            }
                        }
                    }
                }
            }
        }
        is Slide.Layout.Image -> {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.spacedBy(6.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                l.title?.let {
                    Text(it, fontSize = 14.sp, fontWeight = FontWeight.Bold, color = textColor, modifier = Modifier.fillMaxWidth())
                }
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(6.dp))
                        .background(surfaceColor),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        KettuIconView(icon = KettuIcon.Image, size = 22.dp, tint = mutedColor)
                        Text(l.alt.ifBlank { l.image }, fontSize = 10.sp, color = mutedColor, maxLines = 1)
                    }
                }
                l.caption?.let { Text(it, fontSize = 10.sp, color = mutedColor, textAlign = TextAlign.Center) }
            }
        }
        is Slide.Layout.Quote -> {
            Column(
                modifier = Modifier.fillMaxSize(),
                verticalArrangement = Arrangement.Center,
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = "“${l.quote}”",
                    fontSize = 15.sp,
                    fontStyle = FontStyle.Italic,
                    color = textColor,
                    textAlign = TextAlign.Center,
                    lineHeight = 20.sp,
                )
                l.attribution?.let {
                    Spacer(Modifier.height(8.dp))
                    Text(text = "— $it", fontSize = 11.sp, color = mutedColor)
                }
            }
        }
        is Slide.Layout.Stats -> {
            Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                l.title?.let { Text(it, fontSize = 15.sp, fontWeight = FontWeight.Bold, color = textColor) }
                Row(
                    modifier = Modifier.weight(1f).fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceEvenly,
                ) {
                    l.stats.take(4).forEach { st ->
                        Column(horizontalAlignment = Alignment.CenterHorizontally, modifier = Modifier.weight(1f)) {
                            Text(st.value, fontSize = 20.sp, fontWeight = FontWeight.Bold, color = accentColor, maxLines = 1)
                            st.label?.let { Text(it, fontSize = 10.sp, color = mutedColor, textAlign = TextAlign.Center, maxLines = 2) }
                        }
                    }
                }
            }
        }
        is Slide.Layout.Table -> {
            Column(modifier = Modifier.fillMaxSize(), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                l.title?.let { Text(it, fontSize = 14.sp, fontWeight = FontWeight.Bold, color = textColor) }
                Column(modifier = Modifier.border(0.5.dp, lineColor)) {
                    Row(modifier = Modifier.background(surfaceColor).padding(4.dp)) {
                        l.columns.forEach { col ->
                            Text(col, fontSize = 9.5.sp, fontWeight = FontWeight.Bold, color = textColor, modifier = Modifier.weight(1f), maxLines = 1)
                        }
                    }
                    l.rows.take(5).forEach { row ->
                        HorizontalDivider(color = lineColor, thickness = 0.5.dp)
                        Row(modifier = Modifier.padding(4.dp)) {
                            row.forEach { cell ->
                                Text(cell, fontSize = 9.5.sp, color = textColor, modifier = Modifier.weight(1f), maxLines = 1)
                            }
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// 4. 交互式 Canvas 画布查看器（双指缩放、单指平移、节点/便签/连线、长按放图钉）
// ============================================================================

private fun canvasNoteColor(color: CanvasNote.NoteColor, isDark: Boolean): Color = when (color) {
    CanvasNote.NoteColor.INK -> if (isDark) Color(0xFFEDEDED) else Color(0xFF1F1F1F)
    CanvasNote.NoteColor.RED -> if (isDark) Color(0xFFFF6369) else Color(0xFFE5484D)
    CanvasNote.NoteColor.ORANGE -> if (isDark) Color(0xFFFF7A3D) else Color(0xFFF2581B)
    CanvasNote.NoteColor.YELLOW -> if (isDark) Color(0xFFF5C542) else Color(0xFFE9A800)
    CanvasNote.NoteColor.GREEN -> if (isDark) Color(0xFF4CC38A) else Color(0xFF30A46C)
    CanvasNote.NoteColor.BLUE -> if (isDark) Color(0xFF52A9FF) else Color(0xFF0090FF)
    CanvasNote.NoteColor.VIOLET -> if (isDark) Color(0xFFA88BEB) else Color(0xFF7653C9)
}

@Composable
private fun InteractiveCanvasArtifactView(
    document: CanvasDocument,
    layout: CanvasLayout,
    version: Int,
    activeSheetId: String,
    runtimeScript: String,
    threads: List<CommentThread>,
    activeSessions: List<ArtifactSession>,
    host: HostModel,
    fetchFile: suspend (Int, String) -> ByteArray,
    onRuntimeMessage: (String, (String) -> Unit) -> Unit,
    onExternalLink: (String) -> Unit,
    onSelectSheet: (String) -> Unit,
    onCurrentPageChanged: (Pair<CommentAnchor.Page, String>?) -> Unit,
    onLongPressPin: (CanvasPinDraft) -> Unit,
    onTapPin: () -> Unit,
    onOpenSession: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val density = LocalDensity.current

    var zoom by remember(activeSheetId) { mutableFloatStateOf(0.4f) }
    var panX by remember(activeSheetId) { mutableFloatStateOf(0f) }
    var panY by remember(activeSheetId) { mutableFloatStateOf(0f) }
    var initialized by remember(activeSheetId) { mutableStateOf(false) }
    var selectedPageIndex by remember(activeSheetId) { mutableIntStateOf(0) }
    var focusedPageIndex by remember(activeSheetId) { mutableStateOf<Int?>(null) }

    // 聚焦单页时按系统返回键优先退出聚焦回到画布
    BackHandler(enabled = focusedPageIndex != null) {
        focusedPageIndex = null
    }

    val pageBoxes = remember(layout) { layout.pageBoxes }

    // 同步当前选中页给外部 CommentsSheet
    LaunchedEffect(selectedPageIndex, focusedPageIndex, layout) {
        val activeIdx = focusedPageIndex ?: selectedPageIndex
        val placed = layout.pages.getOrNull(activeIdx)
        if (placed != null) {
            onCurrentPageChanged(
                CommentAnchor.Page(placed.page.number, placed.page.name) to (placed.page.file ?: ArtifactPaths.ENTRY),
            )
        } else {
            onCurrentPageChanged(null)
        }
    }

    BoxWithConstraints(
        modifier = modifier
            .background(if (colors.isDark) Color(0xFF121316) else Color(0xFFF6F7F9)),
    ) {
        val viewportW = with(density) { maxWidth.toPx() }.coerceAtLeast(1f)
        val viewportH = with(density) { maxHeight.toPx() }.coerceAtLeast(1f)

        fun fitAll() {
            val contentW = layout.width.coerceAtLeast(320.0).toFloat()
            val contentH = layout.height.coerceAtLeast(240.0).toFloat()
            val pad = 48f
            val fitZ = min((viewportW - pad * 2f) / contentW, (viewportH - pad * 3f) / contentH)
                .coerceIn(0.12f, 1.5f)
            zoom = fitZ
            panX = (viewportW - contentW * fitZ) / 2f - layout.x.toFloat() * fitZ
            panY = (viewportH - contentH * fitZ) / 2f - layout.y.toFloat() * fitZ
        }

        fun focusPage(index: Int) {
            val placed = layout.pages.getOrNull(index) ?: return
            selectedPageIndex = index
            val pw = placed.page.width.toFloat().coerceAtLeast(100f)
            val ph = placed.page.height.toFloat().coerceAtLeast(100f)
            val fitZ = min((viewportW - 48f) / pw, (viewportH - 140f) / ph).coerceIn(0.15f, 2.0f)
            zoom = fitZ
            panX = (viewportW - pw * fitZ) / 2f - placed.x.toFloat() * fitZ
            panY = (viewportH - ph * fitZ) / 2f - placed.y.toFloat() * fitZ
        }

        fun zoomAroundViewportCenter(factor: Float) {
            val next = computeCanvasZoomAroundAnchor(
                currentZoom = zoom,
                currentPanX = panX,
                currentPanY = panY,
                zoomFactor = factor,
                anchorX = viewportW / 2f,
                anchorY = viewportH / 2f,
            )
            zoom = next.zoom
            panX = next.panX
            panY = next.panY
        }

        LaunchedEffect(activeSheetId, layout, viewportW, viewportH) {
            if (!initialized && (layout.pages.isNotEmpty() || layout.notes.isNotEmpty())) {
                initialized = true
                fitAll()
            }
        }

        // 画布手势交互区（双指缩放 + 单指平移 + 长按放图钉）
        Box(
            modifier = Modifier
                .fillMaxSize()
                .clipToBounds()
                .pointerInput(activeSheetId, layout) {
                    detectTransformGestures { centroid, pan, gestureZoom, _ ->
                        val next = computeCanvasZoomAroundAnchor(
                            currentZoom = zoom,
                            currentPanX = panX,
                            currentPanY = panY,
                            zoomFactor = gestureZoom,
                            anchorX = centroid.x,
                            anchorY = centroid.y,
                            panDeltaX = pan.x,
                            panDeltaY = pan.y,
                        )
                        zoom = next.zoom
                        panX = next.panX
                        panY = next.panY
                    }
                }
                .pointerInput(activeSheetId, layout) {
                    detectTapGestures(
                        onDoubleTap = { pos ->
                            val wx = ((pos.x - panX) / zoom).toDouble()
                            val wy = ((pos.y - panY) / zoom).toDouble()
                            val hitIdx = layout.pages.indexOfFirst {
                                wx >= it.x && wx <= it.x + it.page.width && wy >= it.y && wy <= it.y + it.page.height
                            }
                            if (hitIdx >= 0) {
                                selectedPageIndex = hitIdx
                                if (!layout.pages[hitIdx].page.blank) {
                                    focusedPageIndex = hitIdx
                                } else {
                                    focusPage(hitIdx)
                                }
                            } else {
                                fitAll()
                            }
                        },
                        onLongPress = { pos ->
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            val wx = ((pos.x - panX) / zoom).toDouble()
                            val wy = ((pos.y - panY) / zoom).toDouble()
                            val hit = layout.pages.firstOrNull {
                                wx >= it.x && wx <= it.x + it.page.width && wy >= it.y && wy <= it.y + it.page.height
                            }
                            onLongPressPin(
                                CanvasPinDraft(
                                    worldX = wx,
                                    worldY = wy,
                                    page = hit?.let { CommentAnchor.Page(it.page.number, it.page.name) },
                                    path = hit?.page?.file ?: ArtifactPaths.ENTRY,
                                ),
                            )
                        },
                    )
                },
        ) {
            // 1) 底层矢量绘图：点阵网格 + 连线/箭头/矩形/椭圆/手绘笔迹
            Canvas(modifier = Modifier.fillMaxSize()) {
                // 柔和点阵画布背景
                val gridStep = (32f * zoom).coerceAtLeast(16f)
                val dotColor = if (colors.isDark) Color.White.copy(alpha = 0.08f) else Color.Black.copy(alpha = 0.07f)
                var gx = ((panX % gridStep) + gridStep) % gridStep
                while (gx < size.width) {
                    var gy = ((panY % gridStep) + gridStep) % gridStep
                    while (gy < size.height) {
                        drawCircle(dotColor, radius = 1.2f, center = Offset(gx, gy))
                        gy += gridStep
                    }
                    gx += gridStep
                }

                // 渲染几何形状与连线/手绘笔迹
                for (note in layout.notes) {
                    val strokeColor = canvasNoteColor(note.color, colors.isDark)
                    when (val k = note.kind) {
                        is CanvasNote.Kind.ShapeNote -> {
                            val ends = note.ends(pageBoxes)
                            val x1 = ends[0].toFloat() * zoom + panX
                            val y1 = ends[1].toFloat() * zoom + panY
                            val x2 = ends[2].toFloat() * zoom + panX
                            val y2 = ends[3].toFloat() * zoom + panY
                            val sw = (k.width.toFloat() * zoom).coerceAtLeast(1.5f)
                            when (k.shape) {
                                CanvasNote.Shape.RECT -> {
                                    drawRoundRect(
                                        color = strokeColor,
                                        topLeft = Offset(min(x1, x2), min(y1, y2)),
                                        size = Size(abs(x2 - x1), abs(y2 - y1)),
                                        cornerRadius = CornerRadius(6f * zoom, 6f * zoom),
                                        style = Stroke(width = sw),
                                    )
                                }
                                CanvasNote.Shape.ELLIPSE -> {
                                    drawOval(
                                        color = strokeColor,
                                        topLeft = Offset(min(x1, x2), min(y1, y2)),
                                        size = Size(abs(x2 - x1), abs(y2 - y1)),
                                        style = Stroke(width = sw),
                                    )
                                }
                                CanvasNote.Shape.LINE, CanvasNote.Shape.ARROW -> {
                                    drawLine(
                                        color = strokeColor,
                                        start = Offset(x1, y1),
                                        end = Offset(x2, y2),
                                        strokeWidth = sw,
                                        cap = StrokeCap.Round,
                                    )
                                    if (k.shape == CanvasNote.Shape.ARROW) {
                                        val len = hypot((x2 - x1).toDouble(), (y2 - y1).toDouble()).toFloat()
                                        if (len > 1f) {
                                            val dx = (x2 - x1) / len
                                            val dy = (y2 - y1) / len
                                            val tipX = x2 + dx * sw * 0.8f
                                            val tipY = y2 + dy * sw * 0.8f
                                            val baseX = x2 - dx * sw * 3.4f
                                            val baseY = y2 - dy * sw * 3.4f
                                            val arrowPath = Path().apply {
                                                moveTo(tipX, tipY)
                                                lineTo(baseX - dy * sw * 2.1f, baseY + dx * sw * 2.1f)
                                                lineTo(baseX + dy * sw * 2.1f, baseY - dx * sw * 2.1f)
                                                close()
                                            }
                                            drawPath(arrowPath, color = strokeColor)
                                        }
                                    }
                                }
                            }
                        }
                        is CanvasNote.Kind.Pen -> {
                            if (k.points.size >= 3) {
                                val path = Path()
                                val sx0 = k.points[0].toFloat() * zoom + panX
                                val sy0 = k.points[1].toFloat() * zoom + panY
                                path.moveTo(sx0, sy0)
                                var i = 3
                                while (i + 2 < k.points.size) {
                                    path.lineTo(
                                        k.points[i].toFloat() * zoom + panX,
                                        k.points[i + 1].toFloat() * zoom + panY,
                                    )
                                    i += 3
                                }
                                val sw = ((if (k.marker) k.width * 4.0 else k.width * 1.5).toFloat() * zoom).coerceAtLeast(1.5f)
                                drawPath(
                                    path = path,
                                    color = strokeColor.copy(alpha = if (k.marker) 0.35f else 1f),
                                    style = Stroke(width = sw, cap = StrokeCap.Round, join = StrokeJoin.Round),
                                )
                            }
                        }
                        else -> Unit
                    }
                }
            }

            // 2) 页面画框、便签与图钉：放入无界画布世界层，彻底绕开父 Box 屏幕宽高钳制导致放大裁切
            val livePageIndices = remember(layout.pages, selectedPageIndex, panX, panY, zoom, viewportW, viewportH) {
                val centerWorldX = ((viewportW / 2f) - panX) / zoom
                val centerWorldY = ((viewportH / 2f) - panY) / zoom
                layout.pages.indices
                    .filter { !layout.pages[it].page.blank && !layout.pages[it].page.file.isNullOrBlank() }
                    .sortedBy { idx ->
                        if (idx == selectedPageIndex) {
                            -1.0
                        } else {
                            val p = layout.pages[idx]
                            val dx = (p.x + p.page.width / 2.0) - centerWorldX
                            val dy = (p.y + p.page.height / 2.0) - centerWorldY
                            dx * dx + dy * dy
                        }
                    }
                    .take(8)
                    .toSet()
            }

            val stickyBg = if (colors.isDark) Color(0xFF5A4812) else Color(0xFFFFF0B3)
            val stickyInk = if (colors.isDark) Color(0xFFFDEEB5) else Color(0xFF4D3B00)
            val coordRegex = remember { Regex("""@\((-?\d+),(-?\d+)\)""") }

            CanvasWorldStage(modifier = Modifier.fillMaxSize()) {
                layout.pages.forEachIndexed { idx, placed ->
                    val frame = computeCanvasWorldFrameBounds(
                        worldX = placed.x,
                        worldY = placed.y,
                        worldWidth = placed.page.width,
                        worldHeight = placed.page.height,
                        zoom = zoom,
                        panX = panX,
                        panY = panY,
                    )
                    val wDp = with(density) { frame.widthPx.toDp() }
                    val isSelected = idx == selectedPageIndex
                    val drawingAgent = activeSessions.firstOrNull {
                        it.editing && (it.focus?.page == placed.page.id || it.focus?.path == placed.page.file)
                    }
                    val pageTitle = placed.page.name ?: KettuStrings.tf("Page %lld", placed.page.number)
                    val labelOffsetY = with(density) { 22.dp.roundToPx() }

                    // 画框正上方标题与尺寸（始终保持屏幕清晰字号，且宽度随完整画框尺寸铺开不提前截断）
                    if (wDp >= 64.dp) {
                        Row(
                            modifier = Modifier.canvasWorldPlacement(
                                x = frame.leftPx,
                                y = frame.topPx - labelOffsetY,
                                fixedWidthPx = frame.widthPx,
                            ),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = pageTitle,
                                style = KettuType.tag.copy(
                                    fontSize = 11.5.sp,
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                                ),
                                color = if (isSelected) colors.control else colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                            if (isSelected && wDp >= 120.dp) {
                                Text(
                                    text = "${placed.page.width.toInt()}×${placed.page.height.toInt()}",
                                    style = KettuType.tag.copy(fontSize = 10.sp),
                                    color = colors.faint,
                                    maxLines = 1,
                                )
                            }
                        }
                    }

                    Box(
                        modifier = Modifier
                            .canvasWorldPlacement(
                                x = frame.leftPx,
                                y = frame.topPx,
                                fixedWidthPx = frame.widthPx,
                                fixedHeightPx = frame.heightPx,
                            )
                            .shadow(if (isSelected) 10.dp else 4.dp, RoundedCornerShape(8.dp))
                            .clip(RoundedCornerShape(8.dp))
                            .background(if (placed.page.blank) colors.subtle else Color.White)
                            .border(
                                width = if (isSelected) 2.dp else 0.75.dp,
                                color = if (isSelected) colors.control else colors.line,
                                shape = RoundedCornerShape(8.dp),
                            )
                            .clickable {
                                if (selectedPageIndex == idx && !placed.page.blank && !placed.page.file.isNullOrBlank()) {
                                    focusedPageIndex = idx
                                } else {
                                    selectedPageIndex = idx
                                }
                            },
                    ) {
                        val pageFile = placed.page.file
                        if (!placed.page.blank && !pageFile.isNullOrBlank() && idx in livePageIndices) {
                            key(placed.page.id ?: pageFile) {
                                CanvasFramePreviewWebView(
                                    version = version,
                                    pageFile = pageFile,
                                    pageWidthCss = placed.page.width.toInt().coerceAtLeast(64),
                                    pageHeightCss = placed.page.height.toInt().coerceAtLeast(64),
                                    renderedWidthPx = frame.widthPx,
                                    renderedHeightPx = frame.heightPx,
                                    fetchFile = fetchFile,
                                    modifier = Modifier.fillMaxSize(),
                                )
                            }
                        } else {
                            Column(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .padding(10.dp),
                                verticalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                Text(
                                    text = pageTitle,
                                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = "${placed.page.width.toInt()}×${placed.page.height.toInt()}",
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                )
                                if (placed.page.blank) {
                                    Spacer(Modifier.height(4.dp))
                                    Text(
                                        text = KettuStrings.t("Drawing…"),
                                        style = KettuType.tag,
                                        color = colors.faint,
                                    )
                                }
                            }
                        }

                        // Agent 正在绘制该画框时的名牌徽章
                        if (drawingAgent != null) {
                            val aid = host.sessionSummary(drawingAgent.sessionId)?.agentId
                            Row(
                                modifier = Modifier
                                    .align(Alignment.TopEnd)
                                    .padding(6.dp)
                                    .clip(CircleShape)
                                    .background(colors.inkFill)
                                    .clickable { onOpenSession(drawingAgent.sessionId) }
                                    .padding(horizontal = 7.dp, vertical = 3.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                if (aid != null) AgentMark(agentId = aid, size = 12.dp)
                                Text(
                                    text = artifactHostAgentName(host, aid),
                                    style = KettuType.tag,
                                    color = colors.onFill,
                                )
                            }
                        }
                    }
                }

                // 3) 便签卡片与文本框节点（Sticky / Text）
                for (note in layout.notes) {
                    when (val k = note.kind) {
                        is CanvasNote.Kind.Sticky -> {
                            val sx = (k.x.toFloat() * zoom + panX).roundToInt()
                            val sy = (k.y.toFloat() * zoom + panY).roundToInt()
                            val wDp = with(density) { (k.width.toFloat() * zoom).coerceIn(64f, 420f).toDp() }
                            val hDp = with(density) { (CanvasNote.stickyHeight(k.width).toFloat() * zoom).coerceIn(48f, 360f).toDp() }
                            Box(
                                modifier = Modifier
                                    .canvasWorldPlacement(x = sx, y = sy)
                                    .widthIn(min = wDp, max = wDp)
                                    .heightIn(min = hDp)
                                    .shadow(4.dp, RoundedCornerShape(4.dp))
                                    .clip(RoundedCornerShape(4.dp))
                                    .background(stickyBg)
                                    .alpha(if (k.done) 0.6f else 1f)
                                    .padding(8.dp),
                            ) {
                                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                    Text(
                                        text = k.text,
                                        style = KettuType.facts.copy(fontSize = (13f * zoom.coerceIn(0.75f, 1.3f)).sp),
                                        color = stickyInk,
                                    )
                                    note.by?.let { by ->
                                        Text(
                                            text = by,
                                            style = KettuType.tag,
                                            color = stickyInk.copy(alpha = 0.7f),
                                        )
                                    }
                                }
                                if (k.done) {
                                    Box(
                                        modifier = Modifier
                                            .align(Alignment.TopEnd)
                                            .size(16.dp)
                                            .clip(CircleShape)
                                            .background(colors.ok),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        KettuIconView(icon = KettuIcon.Check, size = 10.dp, tint = Color.White)
                                    }
                                }
                            }
                        }
                        is CanvasNote.Kind.Text -> {
                            val sx = (k.x.toFloat() * zoom + panX).roundToInt()
                            val sy = (k.y.toFloat() * zoom + panY).roundToInt()
                            Text(
                                text = k.text,
                                fontSize = (k.size.toFloat() * zoom).coerceIn(10f, 44f).sp,
                                fontWeight = FontWeight.Medium,
                                color = canvasNoteColor(note.color, colors.isDark),
                                modifier = Modifier.canvasWorldPlacement(x = sx, y = sy),
                            )
                        }
                        else -> Unit
                    }
                }

                // 4) 画布评论图钉展示（解析 @x,y 坐标或挂靠目标页面右上角）
                threads.forEachIndexed { idx, thread ->
                    val match = coordRegex.find(thread.anchor.text)
                    val worldPos: Pair<Double, Double>? = if (match != null) {
                        match.groupValues[1].toDouble() to match.groupValues[2].toDouble()
                    } else {
                        val page = thread.anchor.page?.let { p -> layout.pages.firstOrNull { it.page.number == p.number } }
                            ?: layout.pages.firstOrNull()
                        page?.let { (it.x + it.page.width - 18.0 - (idx % 4) * 28.0) to (it.y + 18.0) }
                    }
                    if (worldPos != null) {
                        val sx = (worldPos.first.toFloat() * zoom + panX).roundToInt() - 12
                        val sy = (worldPos.second.toFloat() * zoom + panY).roundToInt() - 12
                        CommentPinBadge(
                            number = idx + 1,
                            resolved = thread.isResolved,
                            modifier = Modifier
                                .canvasWorldPlacement(x = sx, y = sy)
                                .clickable(onClick = onTapPin),
                        )
                    }
                }
            }
        }

        // 多画布 Sheet 顶部切换条
        if (document.canvases.size > 1) {
            Row(
                modifier = Modifier
                    .align(Alignment.TopCenter)
                    .padding(top = 10.dp)
                    .clip(CircleShape)
                    .background(colors.card.copy(alpha = 0.94f))
                    .border(0.5.dp, colors.line, CircleShape)
                    .horizontalScroll(rememberScrollState())
                    .padding(4.dp),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                document.canvases.forEach { sheet ->
                    val on = sheet.id == activeSheetId
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(if (on) colors.inkFill else Color.Transparent)
                            .clickable { onSelectSheet(sheet.id) }
                            .padding(horizontal = 12.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = sheet.name.ifBlank { sheet.id },
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = if (on) colors.onFill else colors.ink2,
                        )
                    }
                }
            }
        }

        // 底部悬浮控制条：缩放、Fit、页码切换与长按放图钉提示
        Row(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .padding(bottom = 14.dp, start = 16.dp, end = 16.dp)
                .shadow(6.dp, CircleShape)
                .clip(CircleShape)
                .background(colors.card)
                .border(0.5.dp, colors.line, CircleShape)
                .padding(horizontal = 10.dp, vertical = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            KettuIconView(
                icon = KettuIcon.ZoomOut,
                size = 16.dp,
                tint = colors.ink2,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable { zoomAroundViewportCenter(0.8f) }
                    .padding(6.dp),
            )
            Text(
                text = "${(zoom * 100).roundToInt()}%",
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { fitAll() }
                    .padding(horizontal = 6.dp, vertical = 4.dp),
            )
            KettuIconView(
                icon = KettuIcon.ZoomIn,
                size = 16.dp,
                tint = colors.ink2,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable { zoomAroundViewportCenter(1.25f) }
                    .padding(6.dp),
            )
            if (layout.pages.isNotEmpty()) {
                Box(Modifier.width(0.5.dp).height(16.dp).background(colors.line))
                KettuIconView(
                    icon = KettuIcon.ChevronLeft,
                    size = 15.dp,
                    tint = if (selectedPageIndex > 0) colors.ink else colors.disabled,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable(enabled = selectedPageIndex > 0) { focusPage(selectedPageIndex - 1) }
                        .padding(5.dp),
                )
                Text(
                    text = "${selectedPageIndex + 1}/${layout.pages.size}",
                    style = KettuType.tag,
                    color = colors.ink2,
                    modifier = Modifier.clickable { focusPage(selectedPageIndex) },
                )
                KettuIconView(
                    icon = KettuIcon.ChevronRight,
                    size = 15.dp,
                    tint = if (selectedPageIndex < layout.pages.lastIndex) colors.ink else colors.disabled,
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable(enabled = selectedPageIndex < layout.pages.lastIndex) { focusPage(selectedPageIndex + 1) }
                        .padding(5.dp),
                )
            }
            Box(Modifier.width(0.5.dp).height(16.dp).background(colors.line))
            Text(
                text = KettuStrings.t("Fit"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable { fitAll() }
                    .padding(horizontal = 7.dp, vertical = 4.dp),
            )
            val focusedCandidate = layout.pages.getOrNull(selectedPageIndex)
            if (focusedCandidate != null && !focusedCandidate.page.blank && !focusedCandidate.page.file.isNullOrBlank()) {
                Text(
                    text = if (KettuStrings.isChinese()) "聚焦" else "Focus",
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.primaryInk,
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(colors.primaryBg)
                        .clickable { focusedPageIndex = selectedPageIndex }
                        .padding(horizontal = 9.dp, vertical = 4.dp),
                )
            }
        }

        // 单页全屏交互聚焦层（对齐 iOS FocusedPageView：可真实点击交互、上下翻页并返回画布）
        val activeFocusIdx = focusedPageIndex
        val activeFocusPlaced = activeFocusIdx?.let { layout.pages.getOrNull(it) }
        val activeFocusFile = activeFocusPlaced?.page?.file
        if (activeFocusIdx != null && activeFocusPlaced != null && !activeFocusFile.isNullOrBlank()) {
            CanvasFocusedPageOverlay(
                version = version,
                placed = activeFocusPlaced,
                pageIndex = activeFocusIdx,
                totalPages = layout.pages.size,
                runtimeScript = runtimeScript,
                threads = threads,
                fetchFile = fetchFile,
                onRuntimeMessage = onRuntimeMessage,
                onExternalLink = onExternalLink,
                onPrev = {
                    val prev = (activeFocusIdx - 1).coerceAtLeast(0)
                    selectedPageIndex = prev
                    focusedPageIndex = prev
                },
                onNext = {
                    val next = (activeFocusIdx + 1).coerceAtMost(layout.pages.lastIndex)
                    selectedPageIndex = next
                    focusedPageIndex = next
                },
                onClose = { focusedPageIndex = null },
                modifier = Modifier.fillMaxSize(),
            )
        }
    }
}

/** 画布世界元素的无界布局指令：绕开父视口最大宽高钳制，按画布变换后的真实像素尺寸测量并按左上角摆放。 */
private data class CanvasWorldPlacement(
    val x: Int,
    val y: Int,
    val fixedWidthPx: Int? = null,
    val fixedHeightPx: Int? = null,
)

private data class CanvasWorldPlacementModifier(
    val placement: CanvasWorldPlacement,
) : ParentDataModifier {
    override fun Density.modifyParentData(parentData: Any?): Any = placement
}

private fun Modifier.canvasWorldPlacement(
    x: Int,
    y: Int,
    fixedWidthPx: Int? = null,
    fixedHeightPx: Int? = null,
): Modifier = this.then(
    CanvasWorldPlacementModifier(
        CanvasWorldPlacement(
            x = x,
            y = y,
            fixedWidthPx = fixedWidthPx,
            fixedHeightPx = fixedHeightPx,
        ),
    ),
)

/**
 * 无界画布世界层：
 * - 自身尺寸严格贴合画布可视区并通过 `clipToBounds` 裁切溢出边缘；
 * - 对内部画框、标题、便签等子项传入无上限（或指定精确像素）约束，
 *   彻底避免 Compose `Modifier.size`/`Modifier.width` 被屏幕宽高钳制导致放大裁切，
 *   同时避免 `requiredSize` 超屏时触发的自动居中偏移。
 */
@Composable
private fun CanvasWorldStage(
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    Layout(
        modifier = modifier.clipToBounds(),
        content = content,
    ) { measurables, constraints ->
        val stageWidth = constraints.maxWidth.coerceAtLeast(1)
        val stageHeight = constraints.maxHeight.coerceAtLeast(1)
        val unboundedConstraints = Constraints()
        val placements = measurables.map { measurable ->
            val spec = measurable.parentData as? CanvasWorldPlacement
            val childConstraints = when {
                spec?.fixedWidthPx != null && spec.fixedHeightPx != null ->
                    Constraints.fixed(
                        spec.fixedWidthPx.coerceAtLeast(1),
                        spec.fixedHeightPx.coerceAtLeast(1),
                    )
                spec?.fixedWidthPx != null ->
                    Constraints(
                        minWidth = spec.fixedWidthPx.coerceAtLeast(1),
                        maxWidth = spec.fixedWidthPx.coerceAtLeast(1),
                        minHeight = 0,
                        maxHeight = Constraints.Infinity,
                    )
                else -> unboundedConstraints
            }
            measurable.measure(childConstraints) to spec
        }
        layout(stageWidth, stageHeight) {
            placements.forEach { (placeable, spec) ->
                placeable.place(spec?.x ?: 0, spec?.y ?: 0)
            }
        }
    }
}

/**
 * 画布画框原生等比缩放容器：
 * - 容器自身尺寸跟随画框实时缩放像素（例如放大到 2192×1550），确保 `AndroidViewHolder` 覆盖完整画框范围，
 *   当画框大幅平移滑出屏幕左侧/顶部时，原生 `ViewGroup.getChildVisibleRect` 仍能结合 `webView` 缩放矩阵
 *   精确计算可见瓦片区域，杜绝放大拖动后的局部白块或瓦片裁切；
 * - 内部子 `WebView` 尺寸始终锁定在受限基准尺寸 `surfaceWidthPx × surfaceHeightPx`，缩放期间零 Chromium 重排；
 * - 透传全部触控事件，确保外层画布手势 100% 流畅响应。
 */
@SuppressLint("ViewConstructor", "ClickableViewAccessibility")
private class CanvasScaledWebContainer(
    context: Context,
    private val surfaceWidthPx: Int,
    private val surfaceHeightPx: Int,
    val webView: WebView,
) : ViewGroup(context) {
    init {
        clipChildren = false
        clipToPadding = false
        isClickable = false
        isFocusable = false
        isFocusableInTouchMode = false
        addView(webView, LayoutParams(surfaceWidthPx, surfaceHeightPx))
    }

    override fun dispatchTouchEvent(ev: android.view.MotionEvent?): Boolean = false

    override fun onTouchEvent(event: android.view.MotionEvent?): Boolean = false

    override fun onMeasure(widthMeasureSpec: Int, heightMeasureSpec: Int) {
        val containerWidth = MeasureSpec.getSize(widthMeasureSpec).coerceAtLeast(1)
        val containerHeight = MeasureSpec.getSize(heightMeasureSpec).coerceAtLeast(1)
        if (
            webView.measuredWidth != surfaceWidthPx ||
            webView.measuredHeight != surfaceHeightPx ||
            webView.isLayoutRequested
        ) {
            webView.measure(
                MeasureSpec.makeMeasureSpec(surfaceWidthPx, MeasureSpec.EXACTLY),
                MeasureSpec.makeMeasureSpec(surfaceHeightPx, MeasureSpec.EXACTLY),
            )
        }
        setMeasuredDimension(containerWidth, containerHeight)
    }

    override fun onLayout(changed: Boolean, l: Int, t: Int, r: Int, b: Int) {
        if (
            webView.left != 0 ||
            webView.top != 0 ||
            webView.right != surfaceWidthPx ||
            webView.bottom != surfaceHeightPx ||
            webView.isLayoutRequested
        ) {
            webView.layout(0, 0, surfaceWidthPx, surfaceHeightPx)
        }
        applyPreviewScale(r - l, b - t)
    }

    fun applyPreviewScale(containerWidthPx: Int, containerHeightPx: Int) {
        val scale = computeCanvasPreviewScale(
            containerWidthPx = containerWidthPx,
            containerHeightPx = containerHeightPx,
            surfaceWidthPx = surfaceWidthPx,
            surfaceHeightPx = surfaceHeightPx,
        )
        if (webView.pivotX != 0f) webView.pivotX = 0f
        if (webView.pivotY != 0f) webView.pivotY = 0f
        if (webView.scaleX != scale.scaleX) webView.scaleX = scale.scaleX
        if (webView.scaleY != scale.scaleY) webView.scaleY = scale.scaleY
    }
}

/**
 * 画布画框内嵌只读缩略预览 WebView：
 * - 以受限分辨率的稳定基准尺寸渲染原画板宽度，避免 0px 塌陷、高频重排与显存超限
 * - 经由原生 `CanvasScaledWebContainer` 实时等比缩放铺满完整画框尺寸，放大与超屏平移均不裁切
 * - 覆写触控分发返回 false，保证画布拖拽、双指缩放与点击/双击手势 100% 穿透
 */
@SuppressLint("SetJavaScriptEnabled", "ClickableViewAccessibility")
@Composable
private fun CanvasFramePreviewWebView(
    version: Int,
    pageFile: String,
    pageWidthCss: Int,
    pageHeightCss: Int,
    renderedWidthPx: Int,
    renderedHeightPx: Int,
    fetchFile: suspend (Int, String) -> ByteArray,
    modifier: Modifier = Modifier,
) {
    val density = LocalDensity.current
    val cleanPath = pageFile.trimStart('/').ifEmpty { ArtifactPaths.ENTRY }
    var html by remember(version, cleanPath) { mutableStateOf<String?>(null) }

    LaunchedEffect(version, cleanPath) {
        html = runCatching {
            withContext(Dispatchers.IO) {
                String(fetchFile(version, cleanPath), Charsets.UTF_8)
            }
        }.getOrNull()
    }

    val rawHtml = html
    if (rawHtml == null) {
        Box(modifier.background(Palette.colors.subtle), contentAlignment = Alignment.Center) {
            DotMatrix(size = 16.dp, color = Palette.colors.ink3, animated = true)
        }
        return
    }

    val pageUrl = remember(version, cleanPath) { buildArtifactSandboxUrl(version, cleanPath) }
    val preparedHtml = remember(rawHtml, pageWidthCss) {
        prepareCanvasFramePreviewHtml(rawHtml = rawHtml, pageWidthCss = pageWidthCss)
    }
    val surface = remember(pageWidthCss, pageHeightCss, density.density) {
        computeCanvasPreviewSurfaceSize(
            pageWidthCss = pageWidthCss,
            pageHeightCss = pageHeightCss,
            density = density.density,
        )
    }

    val currentFetchFile by rememberUpdatedState(fetchFile)
    val mainDocRef = remember {
        AtomicReference(
            ArtifactMainDocumentState(
                version = version,
                entryPath = cleanPath,
                htmlBytes = preparedHtml.toByteArray(Charsets.UTF_8),
            ),
        )
    }
    mainDocRef.set(
        ArtifactMainDocumentState(
            version = version,
            entryPath = cleanPath,
            htmlBytes = preparedHtml.toByteArray(Charsets.UTF_8),
        ),
    )

    var loadedKey by remember { mutableStateOf("") }
    var renderRecoveryNonce by remember { mutableIntStateOf(0) }

    key(renderRecoveryNonce, surface.widthPx, surface.heightPx) {
        AndroidView(
            modifier = modifier,
            factory = { ctx ->
                // 覆写触控分发返回 false，保证画布拖拽、双指缩放与点击/双击手势 100% 穿透到外层 Compose
                val previewWebView = object : WebView(ctx) {
                    override fun dispatchTouchEvent(ev: android.view.MotionEvent?): Boolean = false
                    override fun onTouchEvent(event: android.view.MotionEvent?): Boolean = false
                }.apply {
                    // 显式指定确定像素尺寸，避免默认 WRAP_CONTENT 导致 Chromium 将 html/body 高度塌陷为 0px
                    layoutParams = ViewGroup.LayoutParams(surface.widthPx, surface.heightPx)
                    setBackgroundColor(AndroidColor.TRANSPARENT)
                    isClickable = false
                    isFocusable = false
                    isFocusableInTouchMode = false
                    settings.apply {
                        javaScriptEnabled = true
                        domStorageEnabled = true
                        cacheMode = WebSettings.LOAD_NO_CACHE
                        allowFileAccess = false
                        allowContentAccess = false
                        @Suppress("DEPRECATION")
                        allowFileAccessFromFileURLs = false
                        @Suppress("DEPRECATION")
                        allowUniversalAccessFromFileURLs = false
                        mixedContentMode = WebSettings.MIXED_CONTENT_NEVER_ALLOW
                        useWideViewPort = true
                        loadWithOverviewMode = true
                        // 允许内部应用 overview/initialScale 缩放，同时禁用缩放控件并透传所有手势
                        setSupportZoom(true)
                        builtInZoomControls = false
                        displayZoomControls = false
                    }
                    isVerticalScrollBarEnabled = false
                    isHorizontalScrollBarEnabled = false
                    setInitialScale(surface.initialScalePercent)
                    webViewClient = object : WebViewClient() {
                        override fun shouldOverrideUrlLoading(view: WebView?, request: WebResourceRequest?): Boolean = true

                        override fun shouldInterceptRequest(view: WebView?, request: WebResourceRequest?): WebResourceResponse? {
                            val uri = request?.url ?: return null
                            val snapshot = mainDocRef.get()
                            return when (
                                val plan = planArtifactIntercept(
                                    scheme = uri.scheme,
                                    host = uri.host,
                                    encodedPath = uri.encodedPath,
                                    expectedVersion = snapshot.version,
                                    expectedEntryPath = snapshot.entryPath,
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
                                    artifactSecurityHeaders(isHtml = true),
                                    ByteArrayInputStream(snapshot.htmlBytes),
                                )
                                is ArtifactInterceptPlan.StaticFile -> {
                                    val bytes = runCatching {
                                        runBlocking(Dispatchers.IO) { currentFetchFile(plan.version, plan.path) }
                                    }.getOrNull() ?: return WebResourceResponse(
                                        "text/plain",
                                        "UTF-8",
                                        404,
                                        "Not Found",
                                        artifactSecurityHeaders(isHtml = false),
                                        ByteArrayInputStream(ByteArray(0)),
                                    )
                                    val mime = normalizeArtifactMimeType(ArtifactPaths.contentType(plan.path))
                                    val encoding = artifactResponseEncoding(mime)
                                    WebResourceResponse(
                                        mime,
                                        encoding,
                                        200,
                                        "OK",
                                        artifactSecurityHeaders(isHtml = ArtifactPaths.isHtml(plan.path)),
                                        ByteArrayInputStream(bytes),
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

                        override fun onRenderProcessGone(view: WebView?, detail: RenderProcessGoneDetail?): Boolean {
                            loadedKey = ""
                            renderRecoveryNonce++
                            return true
                        }
                    }
                }
                CanvasScaledWebContainer(
                    context = ctx,
                    surfaceWidthPx = surface.widthPx,
                    surfaceHeightPx = surface.heightPx,
                    webView = previewWebView,
                ).apply {
                    layoutParams = ViewGroup.LayoutParams(
                        ViewGroup.LayoutParams.MATCH_PARENT,
                        ViewGroup.LayoutParams.MATCH_PARENT,
                    )
                    applyPreviewScale(renderedWidthPx, renderedHeightPx)
                }
            },
            update = { container ->
                container.applyPreviewScale(renderedWidthPx, renderedHeightPx)
                val key = "$renderRecoveryNonce|$version|$cleanPath|${surface.widthPx}x${surface.heightPx}|${preparedHtml.hashCode()}"
                if (loadedKey != key) {
                    loadedKey = key
                    container.webView.setInitialScale(surface.initialScalePercent)
                    container.webView.loadUrl(pageUrl)
                }
            },
            onRelease = { container ->
                container.webView.stopLoading()
                container.removeView(container.webView)
                container.webView.destroy()
            },
        )
    }
}

/** 画布单页全屏聚焦交互视图（完整沙箱 WebView，支持交互点击、上下页切换与返回画布）。 */
@Composable
private fun CanvasFocusedPageOverlay(
    version: Int,
    placed: sh.kettu.kit.model.PlacedPage,
    pageIndex: Int,
    totalPages: Int,
    runtimeScript: String,
    threads: List<CommentThread>,
    fetchFile: suspend (Int, String) -> ByteArray,
    onRuntimeMessage: (String, (String) -> Unit) -> Unit,
    onExternalLink: (String) -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onClose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val pageFile = placed.page.file ?: ArtifactPaths.ENTRY
    val pageTitle = placed.page.name ?: KettuStrings.tf("Page %lld", placed.page.number)
    var html by remember(version, pageFile) { mutableStateOf<String?>(null) }

    LaunchedEffect(version, pageFile) {
        html = runCatching {
            withContext(Dispatchers.IO) {
                String(fetchFile(version, pageFile), Charsets.UTF_8)
            }
        }.getOrNull()
    }

    Column(
        modifier = modifier.background(colors.app),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .padding(horizontal = 12.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable(onClick = onClose)
                    .padding(horizontal = 10.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.ChevronLeft, size = 14.dp, tint = colors.ink)
                Text(
                    text = if (KettuStrings.isChinese()) "返回画布" else "Canvas",
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                )
            }
            Text(
                text = pageTitle,
                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (totalPages > 1) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    KettuIconView(
                        icon = KettuIcon.ChevronLeft,
                        size = 16.dp,
                        tint = if (pageIndex > 0) colors.ink else colors.disabled,
                        modifier = Modifier
                            .clip(CircleShape)
                            .clickable(enabled = pageIndex > 0, onClick = onPrev)
                            .padding(4.dp),
                    )
                    Text(
                        text = "${pageIndex + 1}/$totalPages",
                        style = KettuType.tag,
                        color = colors.ink2,
                    )
                    KettuIconView(
                        icon = KettuIcon.ChevronRight,
                        size = 16.dp,
                        tint = if (pageIndex < totalPages - 1) colors.ink else colors.disabled,
                        modifier = Modifier
                            .clip(CircleShape)
                            .clickable(enabled = pageIndex < totalPages - 1, onClick = onNext)
                            .padding(4.dp),
                    )
                }
            }
        }
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

        val contentHtml = html
        if (contentHtml == null) {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
                contentAlignment = Alignment.Center,
            ) {
                DotMatrix(size = 20.dp, color = colors.fox, animated = true)
            }
        } else {
            SandboxedArtifactWebView(
                html = contentHtml,
                version = version,
                desktopView = placed.page.width > 520.0,
                runtimeScript = runtimeScript,
                pins = ArtifactComments.pins(threads),
                fetchFile = fetchFile,
                onRuntimeMessage = onRuntimeMessage,
                onExternalLink = onExternalLink,
                entryPath = pageFile,
                fixedViewportWidth = placed.page.width.toInt(),
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth(),
            )
        }
    }
}

// ============================================================================
// Versions Sheet / Comments Sheet / Share Sheet
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun VersionsBottomSheet(
    host: HostModel,
    versions: List<VersionSummary>,
    shownVersion: Int,
    headVersion: Int?,
    inTrash: Boolean,
    onSelectVersion: (Int) -> Unit,
    onRestoreVersion: (Int) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
        ) {
            Text(
                text = KettuStrings.t("Version history"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
            Text(
                text = KettuStrings.tf("%lld versions · newest first", versions.size),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp, vertical = 3.dp),
            )
            Spacer(Modifier.height(8.dp))
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                items(versions, key = { it.version }) { ver ->
                    val selected = ver.version == shownVersion
                    val authorSummary = ver.author?.let { host.sessionSummary(it) }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .background(if (selected) colors.hover else Color.Transparent)
                            .clickable { onSelectVersion(ver.version) }
                            .padding(horizontal = 10.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(30.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = "v${ver.version}",
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink2,
                            )
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = ver.note?.takeIf { it.isNotBlank() } ?: KettuStrings.tf("Version %lld", ver.version),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                if (ver.version == headVersion) {
                                    KettuTag(text = KettuStrings.t("Latest"))
                                }
                            }
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                if (authorSummary != null) {
                                    AgentMark(agentId = authorSummary.agentId, size = 12.dp)
                                    Text(
                                        text = authorSummary.title ?: KettuStrings.t("New session"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                } else {
                                    KettuIconView(icon = KettuIcon.User, size = 12.dp, tint = colors.ink3)
                                    Text(
                                        text = if (ver.author == null) KettuStrings.t("You") else KettuStrings.t("Deleted session"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                        Text(
                            text = formatArtifactShortTime(ver.createdAt),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                        if (selected) {
                            KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                        }
                    }
                }
            }
            if (headVersion != null && shownVersion < headVersion && !inTrash) {
                Spacer(Modifier.height(12.dp))
                Text(
                    text = KettuStrings.tf(
                        "Restoring writes v%lld again as version %lld. The history is never rewritten.",
                        shownVersion,
                        headVersion + 1,
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                Spacer(Modifier.height(8.dp))
                KettuButton(
                    text = KettuStrings.t("Restore this version"),
                    icon = KettuIcon.Undo,
                    onClick = { onRestoreVersion(shownVersion) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun CommentsBottomSheet(
    app: AppModel,
    host: HostModel,
    artifactId: String,
    summary: ArtifactSummary?,
    title: String,
    headVersion: Int,
    threads: List<CommentThread>,
    activeSessions: List<ArtifactSession>,
    defaultPage: CommentAnchor.Page?,
    defaultPath: String,
    onRefreshComments: suspend () -> Unit,
    onOpenSession: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()

    var showResolved by remember { mutableStateOf(false) }
    var newCommentText by remember { mutableStateOf("") }
    var replyingThreadId by remember { mutableStateOf<String?>(null) }
    var replyDraft by remember { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    var sessionPickerExpanded by remember { mutableStateOf(false) }
    var chosenSessionId by remember { mutableStateOf<String?>(null) }

    val openThreads = remember(threads) { threads.filter { !it.isResolved } }
    val resolvedThreads = remember(threads) { threads.filter { it.isResolved } }
    val pendingThreads = remember(openThreads) { openThreads.filter { it.isPending } }

    val sendTargets = remember(hostUi.sessions, summary, activeSessions) {
        val editingIds = activeSessions.filter { it.editing }.map { it.sessionId }
        val proj = summary?.project.orEmpty()
        val author = summary?.sessionId.orEmpty()
        val preferred = ArtifactComments.sendTargets(hostUi.sessions, proj, editingIds, author)
        preferred.ifEmpty { hostUi.visibleSessions.sortedByDescending { it.updatedAt } }
    }
    val selectedSession: SessionSummary? = chosenSessionId?.let { id -> sendTargets.firstOrNull { it.id == id } }
        ?: sendTargets.firstOrNull()

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
        ) {
            // 头部：Comments + 未解决统计 + 显示已解决切换
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(text = KettuStrings.t("Comments"), style = KettuType.navTitle, color = colors.ink)
                    Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                        Text(
                            text = KettuStrings.tf("%lld open", openThreads.size),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        if (resolvedThreads.isNotEmpty()) {
                            Text("·", style = KettuType.facts, color = colors.faint)
                            Text(
                                text = if (showResolved) {
                                    KettuStrings.t("Hide resolved")
                                } else {
                                    KettuStrings.tf("Show %lld resolved", resolvedThreads.size)
                                },
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                                modifier = Modifier.clickable { showResolved = !showResolved },
                            )
                        }
                    }
                }
            }

            Spacer(Modifier.height(8.dp))

            // 评论线程列表
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = 360.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (threads.isEmpty()) {
                    item {
                        Text(
                            text = KettuStrings.t("No comments yet. Leave one on the page, and send it to an agent when you are ready."),
                            style = KettuType.facts,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 4.dp, vertical = 12.dp),
                        )
                    }
                }
                itemsIndexed(openThreads, key = { _, t -> t.id }) { idx, thread ->
                    CommentThreadRow(
                        host = host,
                        thread = thread,
                        number = idx + 1,
                        replying = replyingThreadId == thread.id,
                        replyDraft = replyDraft,
                        onReplyDraftChange = { replyDraft = it },
                        onToggleReply = {
                            replyDraft = ""
                            replyingThreadId = if (replyingThreadId == thread.id) null else thread.id
                        },
                        onSendReply = {
                            val body = replyDraft.trim()
                            if (body.isNotEmpty()) {
                                replyDraft = ""
                                replyingThreadId = null
                                scope.launch {
                                    runCatching { host.client.reply(artifactId, thread.id, body) }
                                        .onSuccess { onRefreshComments() }
                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                                }
                            }
                        },
                        onToggleResolve = {
                            scope.launch {
                                runCatching { host.client.resolve(artifactId, thread.id, !thread.isResolved) }
                                    .onSuccess { onRefreshComments() }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                            }
                        },
                    )
                }
                if (showResolved) {
                    itemsIndexed(resolvedThreads, key = { _, t -> "res_${t.id}" }) { idx, thread ->
                        CommentThreadRow(
                            host = host,
                            thread = thread,
                            number = openThreads.size + idx + 1,
                            replying = false,
                            replyDraft = "",
                            onReplyDraftChange = {},
                            onToggleReply = {},
                            onSendReply = {},
                            onToggleResolve = {
                                scope.launch {
                                    runCatching { host.client.resolve(artifactId, thread.id, false) }
                                        .onSuccess { onRefreshComments() }
                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                                }
                            },
                        )
                    }
                }
            }

            Spacer(Modifier.height(10.dp))

            // 新建评论输入框
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle)
                    .padding(start = 12.dp, end = 6.dp, top = 6.dp, bottom = 6.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(modifier = Modifier.weight(1f)) {
                    if (newCommentText.isEmpty()) {
                        Text(
                            text = KettuStrings.t("Add a comment on this page…"),
                            style = KettuType.button,
                            color = colors.faint,
                        )
                    }
                    BasicTextField(
                        value = newCommentText,
                        onValueChange = { newCommentText = it },
                        textStyle = KettuType.button.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 4,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                val canPost = newCommentText.trim().isNotEmpty()
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(if (canPost) colors.primaryBg else Color.Transparent)
                        .clickable(enabled = canPost) {
                            val body = newCommentText.trim()
                            newCommentText = ""
                            scope.launch {
                                runCatching {
                                    host.client.comment(
                                        artifactId,
                                        CommentAnchor.page(headVersion, defaultPage, defaultPath),
                                        body,
                                    )
                                }.onSuccess { onRefreshComments() }
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed")) }
                            }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.ArrowUp,
                        size = 16.dp,
                        tint = if (canPost) colors.primaryInk else colors.faint,
                    )
                }
            }

            // 底部一键 Send to session 区域
            if (pendingThreads.isNotEmpty() && selectedSession != null) {
                HorizontalDivider(color = colors.line, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 12.dp))
                Text(
                    text = KettuStrings.tf("Send %lld open comments to", pendingThreads.size),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(bottom = 8.dp),
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Box(modifier = Modifier.weight(1f)) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(44.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                                .clickable { sessionPickerExpanded = true }
                                .padding(horizontal = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            AgentMark(agentId = selectedSession.agentId, size = 16.dp)
                            Text(
                                text = selectedSession.title ?: KettuStrings.t("New session"),
                                style = KettuType.buttonSmall,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            KettuIconView(icon = KettuIcon.UpDown, size = 14.dp, tint = colors.faint)
                        }
                        DropdownMenu(
                            expanded = sessionPickerExpanded,
                            onDismissRequest = { sessionPickerExpanded = false },
                            containerColor = colors.card,
                        ) {
                            sendTargets.forEach { candidate ->
                                DropdownMenuItem(
                                    text = {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            AgentMark(agentId = candidate.agentId, size = 16.dp)
                                            Text(
                                                text = candidate.title ?: KettuStrings.t("New session"),
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    },
                                    onClick = {
                                        chosenSessionId = candidate.id
                                        sessionPickerExpanded = false
                                    },
                                )
                            }
                        }
                    }

                    KettuButton(
                        text = KettuStrings.t("Send"),
                        icon = KettuIcon.Send,
                        enabled = !sending && host.isOnline,
                        onClick = {
                            sending = true
                            scope.launch {
                                val promptText = ArtifactComments.prompt(
                                    artifactId = artifactId,
                                    title = title,
                                    version = headVersion,
                                    threads = pendingThreads,
                                )
                                runCatching {
                                    host.client.queue(selectedSession.id, listOf(UserContent.Text(promptText)))
                                    host.client.markSent(artifactId, pendingThreads.map { it.id }, selectedSession.id)
                                    onRefreshComments()
                                }.onSuccess {
                                    app.showToast(
                                        message = KettuStrings.t("Sent to session"),
                                        actionLabel = KettuStrings.t("Open"),
                                        onAction = { onOpenSession(selectedSession.id) },
                                    )
                                }.onFailure {
                                    app.showToast(it.message ?: KettuStrings.t("Failed"))
                                }
                                sending = false
                            }
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun CommentThreadRow(
    host: HostModel,
    thread: CommentThread,
    number: Int,
    replying: Boolean,
    replyDraft: String,
    onReplyDraftChange: (String) -> Unit,
    onToggleReply: () -> Unit,
    onSendReply: () -> Unit,
    onToggleResolve: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (thread.isResolved) 0.6f else 1f)
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle.copy(alpha = 0.55f))
            .padding(11.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
        verticalAlignment = Alignment.Top,
    ) {
        CommentPinBadge(number = number, resolved = thread.isResolved)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
            val anchorText = remember(thread.anchor) {
                val p = thread.anchor.page?.let { it.name ?: KettuStrings.tf("Page %lld", it.number) }
                val snippet = thread.anchor.text.takeIf { it.isNotBlank() }?.let { ArtifactComments.snippet(it) }
                listOfNotNull(p, snippet).joinToString(" › ")
            }
            if (anchorText.isNotEmpty()) {
                Text(text = anchorText, style = KettuType.tag, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
            }
            thread.comments.forEachIndexed { idx, cmt ->
                SingleCommentBlock(
                    host = host,
                    comment = cmt,
                    isReply = idx > 0,
                )
            }
            if (thread.sentAt != null && !thread.isResolved) {
                Text(
                    text = KettuStrings.t("Sent to the agent"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (!thread.isResolved) {
                    Text(
                        text = KettuStrings.t("Reply"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(6.dp))
                            .clickable(onClick = onToggleReply)
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
                Text(
                    text = if (thread.isResolved) KettuStrings.t("Reopen") else KettuStrings.t("Mark resolved"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = if (thread.isResolved) colors.control else colors.ink2,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(6.dp))
                        .clickable(onClick = onToggleResolve)
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
            if (replying) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(modifier = Modifier.weight(1f)) {
                        if (replyDraft.isEmpty()) {
                            Text(KettuStrings.t("Reply…"), style = KettuType.facts, color = colors.faint)
                        }
                        BasicTextField(
                            value = replyDraft,
                            onValueChange = onReplyDraftChange,
                            textStyle = KettuType.facts.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    KettuIconView(
                        icon = KettuIcon.ArrowUp,
                        size = 16.dp,
                        tint = if (replyDraft.trim().isNotEmpty()) colors.control else colors.faint,
                        modifier = Modifier
                            .clickable(enabled = replyDraft.trim().isNotEmpty(), onClick = onSendReply)
                            .padding(4.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun SingleCommentBlock(
    host: HostModel,
    comment: ArtifactComment,
    isReply: Boolean,
) {
    val colors = Palette.colors
    val agentId = comment.author.session?.let { host.sessionSummary(it)?.agentId }
    Row(modifier = Modifier.fillMaxWidth()) {
        if (isReply) {
            Box(
                modifier = Modifier
                    .width(2.dp)
                    .heightIn(min = 24.dp)
                    .background(colors.lineStrong, CircleShape),
            )
            Spacer(Modifier.width(8.dp))
        }
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                if (agentId != null) AgentMark(agentId = agentId, size = 13.dp)
                Text(
                    text = if (comment.byAgent) artifactHostAgentName(host, agentId) else KettuStrings.t("You"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = if (isReply) colors.ink2 else colors.ink,
                )
                Text(
                    text = formatArtifactShortTime(comment.createdAt),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            Text(
                text = comment.body,
                style = KettuType.body.copy(fontSize = 14.5.sp, lineHeight = 20.sp),
                color = if (isReply) colors.ink2 else colors.ink,
            )
        }
    }
}

@Composable
private fun CommentPinBadge(
    number: Int,
    resolved: Boolean,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(topStart = 11.dp, topEnd = 11.dp, bottomEnd = 11.dp, bottomStart = 3.dp)
    Box(
        modifier = modifier
            .size(22.dp)
            .clip(shape)
            .background(if (resolved) colors.faint else colors.control)
            .border(1.dp, Color.White.copy(alpha = 0.85f), shape),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = number.toString(),
            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold),
            color = Color.White,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ShareBottomSheet(
    app: AppModel,
    host: HostModel,
    artifactId: String,
    title: String,
    shownVersion: Int,
    headVersion: Int?,
    sharing: SharingStatus?,
    onSharingUpdated: (SharingStatus) -> Unit,
    onRequestOpenExternal: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val hostUi by host.state.collectAsState()
    val cloudEnabled = hostUi.cloudEnabled && (app.account.workspace == null || sharing?.kettu?.account != null)

    LaunchedEffect(host.id, host.isOnline) {
        if (host.isOnline) host.refreshCloudEnabled()
    }

    val page: PublishedArtifact? = sharing?.page(artifactId)
    val availableTargets = buildList {
        if (cloudEnabled && sharing?.kettu?.account != null) add(SharingTarget.KETTU)
        if (sharing?.cloudflare != null) add(SharingTarget.CLOUDFLARE)
    }
    var chosenTarget by remember(availableTargets) { mutableStateOf(availableTargets.firstOrNull() ?: SharingTarget.KETTU) }
    var chosenAccess by remember { mutableStateOf(ShareAccess.PRIVATE) }
    var busy by remember { mutableStateOf(false) }
    var copied by remember { mutableStateOf(false) }
    var visitors by remember { mutableStateOf<Int?>(null) }
    var confirmUnpublish by remember { mutableStateOf(false) }

    LaunchedEffect(page?.id, page?.access, cloudEnabled) {
        if (page != null && page.access != ShareAccess.PRIVATE &&
            (page.target != SharingTarget.KETTU || cloudEnabled)
        ) {
            visitors = runCatching { host.client.shareVisitors(page.id) }.getOrNull()
        } else {
            visitors = null
        }
    }

    fun runShare(block: suspend () -> SharingStatus) {
        busy = true
        scope.launch {
            runCatching { block() }
                .onSuccess { onSharingUpdated(it) }
                .onFailure { err ->
                    val msg = if (err is SharingFailureException) err.detailMessage ?: err.reason else err.message
                    app.showToast(msg ?: KettuStrings.t("Something went wrong. Try again."))
                }
            busy = false
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(text = KettuStrings.t("Share"), style = KettuType.navTitle, color = colors.ink)
            Text(text = title, style = KettuType.facts, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)

            if (page != null) {
                val cloudLocked = page.target == SharingTarget.KETTU && !cloudEnabled
                val locked = busy || page.otherAccount || cloudLocked
                if (cloudLocked) {
                    Text(
                        text = KettuStrings.tf(
                            "Tutti cloud is off on %@, so pages on Tutti cannot be changed here.",
                            hostUi.name,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
                if (page.target == SharingTarget.KETTU) {
                    Text(text = KettuStrings.t("Who can open"), style = KettuType.section, color = colors.ink3)
                    ShareAccessCards(
                        selected = page.access,
                        enabled = !locked,
                        onSelect = { level -> runShare { host.client.setShareAccess(artifactId, level) } },
                    )
                }

                Text(text = KettuStrings.t("Published URL"), style = KettuType.section, color = colors.ink3)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Link, size = 16.dp, tint = colors.ink3)
                    Text(
                        text = page.shortUrl,
                        style = KettuType.code,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = if (copied) KettuStrings.t("Copied") else KettuStrings.t("Copy"),
                        style = KettuType.buttonSmall,
                        color = if (copied) colors.success else colors.control,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable {
                                val text = if (page.access == ShareAccess.CODE && !page.code.isNullOrBlank()) {
                                    "${page.url}\n${KettuStrings.t("Access code")}: ${page.code}"
                                } else {
                                    page.url
                                }
                                clipboard.setText(AnnotatedString(text))
                                copied = true
                                scope.launch {
                                    delay(2000L)
                                    copied = false
                                }
                            }
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                    )
                    KettuIconView(
                        icon = KettuIcon.External,
                        size = 18.dp,
                        tint = colors.iconInk,
                        modifier = Modifier
                            .clickable {
                                scope.launch {
                                    val targetUrl = if (!cloudLocked && page.target == SharingTarget.KETTU) {
                                        runCatching { host.client.openSharedLink(artifactId) }.getOrNull() ?: page.url
                                    } else {
                                        page.url
                                    }
                                    onRequestOpenExternal(targetUrl)
                                }
                            }
                            .padding(4.dp),
                    )
                }

                // 访问码方块与重置
                if (page.access == ShareAccess.CODE && !page.code.isNullOrBlank()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(text = KettuStrings.t("Access code"), style = KettuType.rowTitle, color = colors.ink)
                        Spacer(Modifier.weight(1f))
                        Row(
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                            modifier = Modifier.clickable {
                                clipboard.setText(AnnotatedString(page.code!!))
                                app.showToast(KettuStrings.t("Copied"))
                            },
                        ) {
                            page.code!!.forEach { ch ->
                                Box(
                                    modifier = Modifier
                                        .size(width = 26.dp, height = 30.dp)
                                        .clip(RoundedCornerShape(7.dp))
                                        .background(colors.subtle),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(text = ch.toString(), style = KettuType.mono, color = colors.ink)
                                }
                            }
                        }
                        KettuButton(
                            text = KettuStrings.t("New code"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = !locked,
                            onClick = { runShare { host.client.newShareCode(artifactId) } },
                        )
                    }
                }

                if (page.access != ShareAccess.PRIVATE) {
                    Row(modifier = Modifier.fillMaxWidth(), verticalAlignment = Alignment.CenterVertically) {
                        Text(text = KettuStrings.t("Viewing now"), style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.weight(1f))
                        Text(
                            text = "${visitors ?: 0} ${KettuStrings.t("· counted, not named")}",
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    }
                }

                if (headVersion != null && page.version < headVersion && sharing?.auto?.enabled != true) {
                    KettuButton(
                        text = KettuStrings.tf("Update to version %lld", headVersion),
                        style = KettuButtonStyle.Subtle,
                        enabled = !locked,
                        onClick = { runShare { host.client.updatePublished(artifactId, headVersion) } },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }

                // 云端存储占用条
                sharing?.kettu?.storage?.takeIf { it.limit > 0 && page.target == SharingTarget.KETTU }?.let { st ->
                    val ratio = (st.used / st.limit).coerceIn(0.0, 1.0).toFloat()
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(4.dp)
                                .clip(CircleShape)
                                .background(colors.ringTrack),
                        ) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth(ratio.coerceAtLeast(0.02f))
                                    .fillMaxHeight()
                                    .clip(CircleShape)
                                    .background(colors.limitOk),
                            )
                        }
                        Text(
                            text = KettuStrings.tf("%@ of %@ cloud storage used", formatBytesShort(st.used), formatBytesShort(st.limit)),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }

                Spacer(Modifier.height(4.dp))
                KettuButton(
                    text = KettuStrings.t("Unpublish…"),
                    style = KettuButtonStyle.Danger,
                    enabled = !locked,
                    onClick = { confirmUnpublish = true },
                    modifier = Modifier.fillMaxWidth(),
                )
            } else if (availableTargets.isEmpty()) {
                Text(
                    text = if (app.account.workspace != null && sharing?.kettu?.account == null) {
                        KettuStrings.t("Connect a Cloudflare account in Settings › Sharing.")
                    } else if (!cloudEnabled) {
                        KettuStrings.tf(
                            "Tutti cloud is off on %@. Connect a Cloudflare account in Settings › Sharing to publish.",
                            hostUi.name,
                        )
                    } else {
                        KettuStrings.tf("Publishing to Kettu needs a Kettu account signed in on %@.", hostUi.name)
                    },
                    style = KettuType.body,
                    color = colors.ink3,
                )
            } else {
                if (availableTargets.size > 1) {
                    KettuSegmentedControl(
                        options = availableTargets.map {
                            it to if (it == SharingTarget.CLOUDFLARE) "Cloudflare" else "Tutti"
                        },
                        selected = chosenTarget,
                        onSelect = { chosenTarget = it },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (chosenTarget == SharingTarget.KETTU) {
                    Text(text = KettuStrings.t("Who can open"), style = KettuType.section, color = colors.ink3)
                    ShareAccessCards(
                        selected = chosenAccess,
                        enabled = !busy,
                        onSelect = { chosenAccess = it },
                    )
                } else {
                    Text(
                        text = KettuStrings.t("Pages on Cloudflare are public: anyone with the link can open them."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
                KettuButton(
                    text = if (busy) KettuStrings.t("Publishing…") else KettuStrings.t("Publish"),
                    enabled = !busy,
                    onClick = {
                        runShare {
                            host.client.publish(
                                id = artifactId,
                                version = headVersion ?: shownVersion,
                                access = chosenAccess,
                                target = chosenTarget,
                            )
                        }
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    if (confirmUnpublish) {
        AlertDialog(
            onDismissRequest = { confirmUnpublish = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Unpublish “%@”?", title), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("Its link stops working for everyone who has it. The artifact stays here."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmUnpublish = false
                        runShare { host.client.unpublish(artifactId) }
                    },
                ) {
                    Text(KettuStrings.t("Unpublish"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmUnpublish = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun ShareAccessCards(
    selected: ShareAccess,
    enabled: Boolean,
    onSelect: (ShareAccess) -> Unit,
) {
    val colors = Palette.colors
    val choices = listOf(
        Triple(ShareAccess.PRIVATE, KettuIcon.Lock, KettuStrings.t("Private") to KettuStrings.t("Only you can open it, signed in to your Kettu account.")),
        Triple(ShareAccess.CODE, KettuIcon.Key, KettuStrings.t("Access code") to KettuStrings.t("Anyone with the link and its access code can open it.")),
        Triple(ShareAccess.PUBLIC, KettuIcon.Globe, KettuStrings.t("Public") to KettuStrings.t("Anyone with the link can open it.")),
    )
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        choices.forEach { (level, icon, texts) ->
            val on = level == selected
            val shape = RoundedCornerShape(13.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(shape)
                    .background(if (on) colors.controlTint else colors.subtle.copy(alpha = 0.6f))
                    .border(if (on) 1.5.dp else 0.5.dp, if (on) colors.control else colors.line, shape)
                    .clickable(enabled = enabled && !on) { onSelect(level) }
                    .padding(horizontal = 12.dp, vertical = 11.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.Top,
            ) {
                KettuIconView(icon = icon, size = 19.dp, tint = if (on) colors.control else colors.iconInk)
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(text = texts.first, style = KettuType.rowTitle.copy(fontSize = 15.sp), color = colors.ink)
                    Text(text = texts.second, style = KettuType.facts, color = colors.ink3)
                }
                if (on) {
                    KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                }
            }
        }
    }
}

@Composable
private fun ViewerBarButton(
    icon: KettuIcon,
    active: Boolean,
    contentDescription: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(34.dp)
            .clip(CircleShape)
            .background(if (active) colors.primaryBg else colors.card)
            .border(0.5.dp, if (active) colors.control else colors.line, CircleShape)
            .clickable(onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(
            icon = icon,
            size = 17.dp,
            tint = if (active) colors.primaryInk else colors.ink,
            contentDescription = contentDescription,
        )
    }
}

private fun formatBytesShort(bytes: Double): String {
    val kb = 1024.0
    val mb = kb * 1024.0
    val gb = mb * 1024.0
    return when {
        bytes >= gb -> String.format(Locale.US, "%.1f GB", bytes / gb)
        bytes >= mb -> String.format(Locale.US, "%.1f MB", bytes / mb)
        bytes >= kb -> String.format(Locale.US, "%.0f KB", bytes / kb)
        else -> "${bytes.toLong()} B"
    }
}
