package cn.sparkon.tutti.ui.files

import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import android.widget.MediaController
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.viewinterop.AndroidView
import androidx.lifecycle.Lifecycle
import androidx.lifecycle.LifecycleEventObserver
import androidx.lifecycle.compose.LocalLifecycleOwner
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.system.ApkInstallFailureReason
import cn.sparkon.tutti.system.ApkInstaller
import cn.sparkon.tutti.system.FocusManagedVideoView
import cn.sparkon.tutti.system.ApkValidationResult
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.FileViewerTarget
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.LazyKettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LinkTapDecision
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.createRemoteMediaViewerImage
import cn.sparkon.tutti.ui.common.findCaseInsensitiveMatchSpans
import cn.sparkon.tutti.ui.common.formatApkSize
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.resolveFileViewerTarget
import cn.sparkon.tutti.ui.common.routeLinkTap
import cn.sparkon.tutti.ui.common.shareImage
import cn.sparkon.tutti.ui.hosts.shareArchiveBytes
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import cn.sparkon.tutti.ui.main.RegisterTabletWorkbenchHeader
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.main.TabletWorkbenchHeaderAction
import sh.kettu.kit.client.archiveFiles
import sh.kettu.kit.client.createFile
import sh.kettu.kit.client.deleteFiles
import sh.kettu.kit.client.downloadFileToDir
import sh.kettu.kit.client.fileDiff
import sh.kettu.kit.client.files
import sh.kettu.kit.client.gitChanges
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.isTrashUnavailable
import sh.kettu.kit.client.readFile
import sh.kettu.kit.client.readMedia
import sh.kettu.kit.client.renameFile
import sh.kettu.kit.client.searchFiles
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.str
import sh.kettu.kit.highlight.CodeHighlighter
import sh.kettu.kit.highlight.CodeLanguage
import sh.kettu.kit.highlight.HighlightSpan
import sh.kettu.kit.highlight.HighlightTokenType
import sh.kettu.kit.model.ChangeStatus
import sh.kettu.kit.model.CodeChanges
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.FileList
import sh.kettu.kit.model.FileMatch
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.FileTree
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.MediaRead
import sh.kettu.kit.model.PathFilter
import sh.kettu.kit.model.TextLines
import java.io.File
import java.util.Locale

// ============================================================================
// Project File Browser (with CRUD) & Syntax-Highlighted File Viewer / Editor
// (1:1 parity with hi-fi `g6-workbench` & iOS PR #222 FilesPage / FilePreview)
// ============================================================================

private enum class FilesScopeTab { Changes, All }

private data class NewItemRequest(
    val folderPath: String,
    val isFolder: Boolean,
)

private data class PendingFileTarget(
    val path: String,
    val isFolder: Boolean,
)

/**
 * Project file tree panel with file/folder CRUD (`files.create`, `files.rename`, `files.delete`),
 * `Changes (N) | All files` scope toggle, `?` full-text search grouped by file, hidden-files toggle,
 * ZIP download, and optional session mention support (works directly from a Project without a session).
 */
@OptIn(ExperimentalFoundationApi::class, ExperimentalMaterial3Api::class)
@Composable
fun FilesPanelScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    sessionRef: SessionRef? = null,
    onMentionPath: ((String) -> Unit)? = null,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()

    var fileList by remember(host.id, projectPath) { mutableStateOf<FileList?>(null) }
    var gitStatusByPath by remember(host.id, projectPath) { mutableStateOf<Map<String, ChangeStatus>>(emptyMap()) }
    var dirtyFolders by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var openFolders by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var showHidden by remember(host.id, projectPath) { mutableStateOf(false) }
    var scopeTab by remember(host.id, projectPath) { mutableStateOf(FilesScopeTab.All) }
    var loading by remember(host.id, projectPath) { mutableStateOf(true) }
    var loadError by remember(host.id, projectPath) { mutableStateOf<String?>(null) }
    var archivingZip by remember { mutableStateOf(false) }
    var moreMenuOpen by remember { mutableStateOf(false) }

    var query by remember { mutableStateOf("") }
    var contentMatches by remember { mutableStateOf<List<FileMatch>>(emptyList()) }
    var contentTruncated by remember { mutableStateOf(false) }
    var searchingContent by remember { mutableStateOf(false) }
    var searchError by remember { mutableStateOf<String?>(null) }

    // CRUD modals & dialogs
    var newItemRequest by remember { mutableStateOf<NewItemRequest?>(null) }
    var renameTarget by remember { mutableStateOf<PendingFileTarget?>(null) }
    var renameDraft by remember { mutableStateOf("") }
    var deleteTarget by remember { mutableStateOf<PendingFileTarget?>(null) }
    var permanentDeleteTarget by remember { mutableStateOf<PendingFileTarget?>(null) }
    var crudBusy by remember { mutableStateOf(false) }
    var editingNewFile by rememberSaveable(host.id, projectPath) { mutableStateOf<String?>(null) }
    var newFileDraftId by rememberSaveable(host.id, projectPath) { mutableStateOf<String?>(null) }

    suspend fun loadFiles() {
        loading = fileList == null
        loadError = null
        runCatching {
            val list = host.client.files(projectPath)
            fileList = list
            val status = runCatching { host.client.gitStatus(projectPath) }.getOrNull()
            val changes = runCatching { host.client.gitChanges(projectPath) }.getOrDefault(emptyList())
            val mapped = LinkedHashMap<String, ChangeStatus>()
            val folders = HashSet<String>()
            for (ch in changes) {
                val rel = status?.projectRelative(ch.path) ?: ch.path
                mapped[rel] = ch.status
                folders.addAll(FilePath.foldersAbove(rel))
            }
            gitStatusByPath = mapped
            dirtyFolders = folders
        }.onFailure { err ->
            loadError = err.message ?: KettuStrings.t("Couldn't list the files")
        }
        loading = false
    }

    LaunchedEffect(host.id, projectPath) {
        loadFiles()
    }

    // Open newly created file directly in the monospace editor
    val openNewFile = editingNewFile
    if (openNewFile != null) {
        val activeNewDraftId = newFileDraftId ?: FileEditorDraftStore.newDraftId().also { newFileDraftId = it }
        FileEditorScreen(
            app = app,
            host = host,
            projectPath = projectPath,
            filePath = openNewFile,
            initialText = "",
            initialVersion = null,
            draftId = activeNewDraftId,
            onSaved = { _, _, closeEditor ->
                scope.launch { loadFiles() }
                if (closeEditor) {
                    editingNewFile = null
                    newFileDraftId = null
                    onNavigate(AppRoute.FileViewer(host.id, projectPath, openNewFile, null))
                }
            },
            onDismiss = {
                editingNewFile = null
                newFileDraftId = null
                scope.launch { loadFiles() }
            },
        )
        return
    }

    val isContentSearch = query.startsWith("?")
    val contentQuery = remember(query) { query.removePrefix("?").trim() }
    val isFiltering = query.isNotBlank()

    LaunchedEffect(isContentSearch, contentQuery, host.id, projectPath) {
        if (!isContentSearch || contentQuery.length < 2) {
            contentMatches = emptyList()
            contentTruncated = false
            searchingContent = false
            searchError = null
            return@LaunchedEffect
        }
        searchingContent = true
        searchError = null
        delay(240)
        runCatchingActive {
            val res = host.client.searchFiles(projectPath, contentQuery)
            contentMatches = res.matches
            contentTruncated = res.truncated
        }.onFailure { err ->
            searchError = err.message ?: KettuStrings.t("Search failed")
        }
        searchingContent = false
    }

    val allPaths = remember(fileList?.paths, showHidden) {
        val raw = fileList?.paths.orEmpty()
        if (showHidden) raw else raw.filterNot(::isHiddenPath)
    }
    val changedPaths = remember(gitStatusByPath, allPaths) {
        val changedSet = gitStatusByPath.keys
        changedSet.sortedBy { it.lowercase(Locale.ROOT) }
    }
    val tree = remember(allPaths) { FileTree(allPaths) }
    val visibleRows = remember(tree, openFolders) { tree.rows(openFolders) }
    val pathMatches = remember(allPaths, query, isContentSearch) {
        if (isContentSearch || query.isBlank()) null else PathFilter.filter(query, allPaths, limit = 150)
    }
    val groupedContentMatches = remember(contentMatches) {
        contentMatches.groupBy { it.path }.entries.toList()
    }
    val hostUi by host.state.collectAsState()
    val projectName = hostUi.projectName(projectPath).ifBlank { projectPath.substringAfterLast('/').ifBlank { projectPath } }

    fun copyAbsolutePath(relativePath: String) {
        val full = FilePath.joinHostPath(projectPath, relativePath)
        clipboard.setText(AnnotatedString(full))
        app.showToast(KettuStrings.t("Path copied"))
    }

    fun mentionInConversation(relativePath: String) {
        if (onMentionPath != null) {
            onMentionPath(relativePath)
            onBack()
            return
        }
        val ref = sessionRef ?: return
        val session = host.sessionModel(ref.sessionId)
        val cur = session.state.value.draft
        val token = "@$relativePath "
        val next = if (cur.isEmpty() || cur.last().isWhitespace()) cur + token else "$cur $token"
        session.updateDraft(next)
        app.showToast(KettuStrings.t("Added to message"))
        onBack()
    }

    fun shareItem(target: PendingFileTarget) {
        scope.launch {
            archivingZip = true
            runCatching {
                if (target.isFolder) {
                    val zipName = "${FilePath.name(target.path)}.zip"
                    val zip = host.client.archiveFiles(
                        paths = listOf(target.path),
                        projectPath = projectPath,
                        filename = zipName,
                    )
                    shareArchiveBytes(context, zip.filename, zip.bytes)
                } else {
                    val (file, _, mime) = host.client.downloadFileToDir(
                        cacheRoot = context.cacheDir,
                        path = target.path,
                        projectPath = projectPath,
                        hostId = host.id,
                    )
                    shareOrOpenExportedFile(context, file, mime, preferOpen = false)
                }
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Download failed"))
            }
            archivingZip = false
        }
    }

    fun installApkItem(target: PendingFileTarget) {
        if (target.isFolder || archivingZip) return
        scope.launch {
            archivingZip = true
            runCatching {
                val (file, name, mime) = host.client.downloadFileToDir(
                    cacheRoot = context.cacheDir,
                    path = target.path,
                    projectPath = projectPath,
                    hostId = host.id,
                )
                app.apkInstaller.requestInstall(file = file, displayName = name, mimeType = mime)
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Download failed"))
            }
            archivingZip = false
        }
    }

    val moreDropdownMenu: @Composable () -> Unit = {
        DropdownMenu(
            expanded = moreMenuOpen,
            onDismissRequest = { moreMenuOpen = false },
            modifier = Modifier.background(colors.card),
        ) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("New file"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.FileAdd, size = 17.dp, tint = colors.iconInk) },
                onClick = {
                    moreMenuOpen = false
                    newItemRequest = NewItemRequest(folderPath = "", isFolder = false)
                },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("New folder"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.FolderAdd, size = 17.dp, tint = colors.iconInk) },
                onClick = {
                    moreMenuOpen = false
                    newItemRequest = NewItemRequest(folderPath = "", isFolder = true)
                },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Show hidden files"), style = KettuType.body, color = colors.ink) },
                leadingIcon = {
                    KettuIconView(
                        icon = if (showHidden) KettuIcon.Check else KettuIcon.Eye,
                        size = 17.dp,
                        tint = if (showHidden) colors.control else colors.iconInk,
                    )
                },
                onClick = {
                    moreMenuOpen = false
                    showHidden = !showHidden
                },
            )
            if (openFolders.isNotEmpty()) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Collapse all"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Shrink, size = 17.dp, tint = colors.iconInk) },
                    onClick = {
                        moreMenuOpen = false
                        openFolders = emptySet()
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Download as ZIP…"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 17.dp, tint = colors.iconInk) },
                enabled = !archivingZip,
                onClick = {
                    moreMenuOpen = false
                    scope.launch {
                        archivingZip = true
                        runCatching {
                            val zip = host.client.archiveFiles(
                                paths = listOf("."),
                                projectPath = projectPath,
                                filename = "$projectName.zip",
                            )
                            shareArchiveBytes(context, zip.filename, zip.bytes)
                        }.onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Download failed"))
                        }
                        archivingZip = false
                    }
                },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Refresh"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Refresh, size = 17.dp, tint = colors.iconInk) },
                onClick = {
                    moreMenuOpen = false
                    scope.launch { loadFiles() }
                },
            )
        }
    }

    RegisterTabletWorkbenchHeader(
        enabled = embedded,
        subtitle = projectName,
        actions = listOf(
            TabletWorkbenchHeaderAction(
                id = "files_more",
                icon = KettuIcon.More,
                contentDescription = KettuStrings.t("More"),
                onClick = { moreMenuOpen = true },
                menuContent = moreDropdownMenu,
            ),
        ),
    )

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = KettuStrings.t("Files"),
                subtitle = projectName,
                onBack = onBack,
                trailing = {
                    Box {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { moreMenuOpen = true },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.More, size = 18.dp, tint = colors.ink)
                        }
                        moreDropdownMenu()
                    }
                },
            )
        }

        // Search bar + Changes (N) / All files segmented control (collapses while filtering)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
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
                KettuIconView(
                    icon = if (isContentSearch) KettuIcon.FolderSearch else KettuIcon.Search,
                    size = 16.dp,
                    tint = colors.ink3,
                )
                Box(modifier = Modifier.weight(1f)) {
                    if (query.isEmpty()) {
                        Text(
                            text = KettuStrings.t("Filter, or ? to search in files"),
                            style = KettuType.body,
                            color = colors.faint,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = { query = it },
                        singleLine = true,
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (query.isNotEmpty()) {
                    KettuIconView(
                        icon = KettuIcon.XCircle,
                        size = 16.dp,
                        tint = colors.ink3,
                        modifier = Modifier.clickable { query = "" },
                    )
                }
            }

            if (!isFiltering && changedPaths.isNotEmpty()) {
                KettuSegmentedControl(
                    options = listOf(
                        FilesScopeTab.Changes to "${KettuStrings.t("Changes")} (${changedPaths.size})",
                        FilesScopeTab.All to KettuStrings.t("All files"),
                    ),
                    selected = scopeTab,
                    onSelect = { scopeTab = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            loadError != null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                        Text(text = loadError.orEmpty(), style = KettuType.body, color = colors.ink3)
                        KettuButton(
                            text = KettuStrings.t("Try again"),
                            compact = true,
                            onClick = { scope.launch { loadFiles() } },
                        )
                    }
                }
            }
            isContentSearch -> {
                when {
                    contentQuery.length < 2 -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(
                                text = KettuStrings.t("Type at least 2 characters after ? to search inside files"),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                    searchingContent -> {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                        }
                    }
                    searchError != null -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(text = searchError.orEmpty(), style = KettuType.body, color = colors.dangerStrong)
                        }
                    }
                    contentMatches.isEmpty() -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(text = KettuStrings.t("No matches found"), style = KettuType.body, color = colors.ink3)
                        }
                    }
                    else -> {
                        LazyColumn(
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(bottom = 24.dp),
                        ) {
                            item(key = "match_banner") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(colors.subtle)
                                        .padding(horizontal = 16.dp, vertical = 7.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    Text(
                                        text = if (contentTruncated) {
                                            KettuStrings.tf("%lld+ matches in %lld files", contentMatches.size, groupedContentMatches.size)
                                        } else {
                                            KettuStrings.tf("%lld matches in %lld files", contentMatches.size, groupedContentMatches.size)
                                        },
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            groupedContentMatches.forEach { (matchPath, fileMatches) ->
                                item(key = "hdr:$matchPath") {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .background(colors.desk)
                                            .clickable {
                                                onNavigate(AppRoute.FileViewer(host.id, projectPath, matchPath, fileMatches.first().line))
                                            }
                                            .padding(horizontal = 16.dp, vertical = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        KettuIconView(icon = fileIconForPath(matchPath), size = 16.dp, tint = colors.iconInk)
                                        Text(
                                            text = FilePath.name(matchPath),
                                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        val folder = FilePath.folder(matchPath)
                                        if (folder.isNotEmpty()) {
                                            Text(
                                                text = folder,
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                        } else {
                                            Spacer(Modifier.weight(1f))
                                        }
                                        KettuTag(text = fileMatches.size.toString(), color = colors.ink2, background = colors.subtle)
                                    }
                                }
                                itemsIndexed(fileMatches, key = { idx, m -> "match:${m.path}:${m.line}:$idx" }) { _, match ->
                                    ContentMatchLineRow(
                                        match = match,
                                        query = contentQuery,
                                        onClick = {
                                            onNavigate(AppRoute.FileViewer(host.id, projectPath, match.path, match.line))
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }
            pathMatches != null -> {
                val hits = pathMatches.matches
                if (hits.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Text(text = KettuStrings.t("No matching files"), style = KettuType.body, color = colors.ink3)
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(vertical = 4.dp),
                    ) {
                        items(LazyListKeyUtils.deduplicateByKey(hits) { it.path }, key = { "hit:${it.path}" }) { hit ->
                            var menuOpen by remember(hit.path) { mutableStateOf(false) }
                            val target = PendingFileTarget(hit.path, isFolder = false)
                            Box {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .combinedClickable(
                                            onClick = { onNavigate(AppRoute.FileViewer(host.id, projectPath, hit.path, null)) },
                                            onLongClick = {
                                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                menuOpen = true
                                            },
                                        )
                                        .padding(horizontal = 16.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = fileIconForPath(hit.path), size = 18.dp, tint = colors.iconInk)
                                    Text(
                                        text = highlightPositions(hit.path, hit.positions, colors),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    gitStatusByPath[hit.path]?.let { GitStatusBadge(status = it) }
                                }
                                FileContextDropdown(
                                    expanded = menuOpen,
                                    target = target,
                                    canMention = sessionRef != null || onMentionPath != null,
                                    onDismiss = { menuOpen = false },
                                    onNewFile = { newItemRequest = NewItemRequest(FilePath.folder(hit.path), false) },
                                    onNewFolder = { newItemRequest = NewItemRequest(FilePath.folder(hit.path), true) },
                                    onCopyPath = { copyAbsolutePath(hit.path) },
                                    onCopyRelative = {
                                        clipboard.setText(AnnotatedString(hit.path))
                                        app.showToast(KettuStrings.t("Path copied"))
                                    },
                                    onMention = { mentionInConversation(hit.path) },
                                    onShare = { shareItem(target) },
                                    onRename = {
                                        renameTarget = target
                                        renameDraft = FilePath.name(target.path)
                                    },
                                    onDelete = { deleteTarget = target },
                                )
                            }
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 44.dp))
                        }
                    }
                }
            }
            scopeTab == FilesScopeTab.Changes && changedPaths.isNotEmpty() -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(vertical = 4.dp),
                ) {
                    items(LazyListKeyUtils.deduplicateByKey(changedPaths) { it }, key = { "chg:$it" }) { relPath ->
                        val status = gitStatusByPath[relPath]
                        var menuOpen by remember(relPath) { mutableStateOf(false) }
                        val target = PendingFileTarget(relPath, isFolder = false)
                        Box {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .combinedClickable(
                                        onClick = { onNavigate(AppRoute.FileViewer(host.id, projectPath, relPath, null)) },
                                        onLongClick = {
                                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                            menuOpen = true
                                        },
                                    )
                                    .padding(horizontal = 16.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(
                                    icon = fileIconForPath(relPath),
                                    size = 18.dp,
                                    tint = status?.let { gitStatusColor(it, colors) } ?: colors.iconInk,
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = FilePath.name(relPath),
                                        style = KettuType.rowTitle,
                                        color = if (status == ChangeStatus.DELETED) colors.ink3 else colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    val dir = FilePath.folder(relPath)
                                    if (dir.isNotEmpty()) {
                                        Text(
                                            text = dir,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                                status?.let { GitStatusBadge(status = it) }
                            }
                            FileContextDropdown(
                                expanded = menuOpen,
                                target = target,
                                canMention = sessionRef != null || onMentionPath != null,
                                onDismiss = { menuOpen = false },
                                onNewFile = { newItemRequest = NewItemRequest(FilePath.folder(relPath), false) },
                                onNewFolder = { newItemRequest = NewItemRequest(FilePath.folder(relPath), true) },
                                onCopyPath = { copyAbsolutePath(relPath) },
                                onCopyRelative = {
                                    clipboard.setText(AnnotatedString(relPath))
                                    app.showToast(KettuStrings.t("Path copied"))
                                },
                                onMention = { mentionInConversation(relPath) },
                                onInstallApk = if (ApkInstaller.isApkFile(target.path)) {
                                    { installApkItem(target) }
                                } else {
                                    null
                                },
                                onShare = { shareItem(target) },
                                onRename = {
                                    renameTarget = target
                                    renameDraft = FilePath.name(target.path)
                                },
                                onDelete = { deleteTarget = target },
                            )
                        }
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 44.dp))
                    }
                }
            }
            visibleRows.isEmpty() -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        KettuIconView(icon = KettuIcon.Folder, size = 32.dp, tint = colors.faint)
                        Text(text = KettuStrings.t("No files in this project"), style = KettuType.body, color = colors.ink3)
                        KettuButton(
                            text = KettuStrings.t("New file"),
                            icon = KettuIcon.FileAdd,
                            compact = true,
                            onClick = { newItemRequest = NewItemRequest("", false) },
                        )
                    }
                }
            }
            else -> {
                val visibleRowKeys = remember(visibleRows) {
                    LazyListKeyUtils.uniqueScopedKeys("tree", visibleRows) {
                        "${if (it.isFolder) "d" else "f"}:${it.id}"
                    }
                }
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(vertical = 4.dp),
                ) {
                    itemsIndexed(visibleRows, key = { idx, _ -> visibleRowKeys[idx] }) { _, row ->
                        val isOpen = row.isFolder && row.path in openFolders
                        var menuOpen by remember(row.id) { mutableStateOf(false) }
                        val target = PendingFileTarget(row.path, row.isFolder)
                        Box {
                            FileTreeRowItem(
                                row = row,
                                isOpen = isOpen,
                                gitStatus = gitStatusByPath[row.path],
                                folderHasChanges = row.isFolder && row.path in dirtyFolders,
                                onClick = {
                                    if (row.isFolder) {
                                        openFolders = if (isOpen) openFolders - row.path else openFolders + row.path
                                    } else {
                                        onNavigate(AppRoute.FileViewer(host.id, projectPath, row.path, null))
                                    }
                                },
                                onLongClick = {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    menuOpen = true
                                },
                            )
                            FileContextDropdown(
                                expanded = menuOpen,
                                target = target,
                                canMention = sessionRef != null || onMentionPath != null,
                                onDismiss = { menuOpen = false },
                                onNewFile = {
                                    val parent = if (row.isFolder) row.path else FilePath.folder(row.path)
                                    newItemRequest = NewItemRequest(parent, false)
                                },
                                onNewFolder = {
                                    val parent = if (row.isFolder) row.path else FilePath.folder(row.path)
                                    newItemRequest = NewItemRequest(parent, true)
                                },
                                onCopyPath = { copyAbsolutePath(row.path) },
                                onCopyRelative = {
                                    clipboard.setText(AnnotatedString(row.path))
                                    app.showToast(KettuStrings.t("Path copied"))
                                },
                                onMention = { mentionInConversation(row.path) },
                                onInstallApk = if (!row.isFolder && ApkInstaller.isApkFile(target.path)) {
                                    { installApkItem(target) }
                                } else {
                                    null
                                },
                                onShare = { shareItem(target) },
                                onRename = {
                                    renameTarget = target
                                    renameDraft = FilePath.name(target.path)
                                },
                                onDelete = { deleteTarget = target },
                            )
                        }
                    }
                    if (fileList?.truncated == true) {
                        item(key = "truncated_notice") {
                            Text(
                                text = KettuStrings.t("Showing first files only — use filter to find others"),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 12.dp),
                            )
                        }
                    }
                }
            }
        }
    }

    // New File / New Folder modal bottom sheet
    val createReq = newItemRequest
    if (createReq != null) {
        ModalBottomSheet(
            onDismissRequest = { if (!crudBusy) newItemRequest = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            NewFileItemSheet(
                parentFolder = createReq.folderPath,
                isFolder = createReq.isFolder,
                existingPaths = fileList?.paths.orEmpty().toSet(),
                busy = crudBusy,
                onCancel = { newItemRequest = null },
                onCreate = { fullRelPath, folder ->
                    scope.launch {
                        crudBusy = true
                        runCatching {
                            host.client.createFile(projectPath, fullRelPath, folder = folder)
                            newItemRequest = null
                            FilePath.foldersAbove(fullRelPath).forEach { openFolders = openFolders + it }
                            loadFiles()
                            if (!folder) {
                                newFileDraftId = FileEditorDraftStore.newDraftId()
                                editingNewFile = fullRelPath
                            } else {
                                openFolders = openFolders + fullRelPath
                                app.showToast(KettuStrings.t("Folder created"))
                            }
                        }.onFailure { err ->
                            app.showToast(err.message ?: KettuStrings.t("Couldn't create item"))
                        }
                        crudBusy = false
                    }
                },
            )
        }
    }

    // Rename dialog
    val renaming = renameTarget
    if (renaming != null) {
        val trimmed = renameDraft.trim()
        val valid = trimmed.isNotEmpty() && '/' !in trimmed && '\\' !in trimmed && trimmed != FilePath.name(renaming.path)
        AlertDialog(
            onDismissRequest = { if (!crudBusy) renameTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = if (renaming.isFolder) KettuStrings.t("Rename folder") else KettuStrings.t("Rename file"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                OutlinedTextField(
                    value = renameDraft,
                    onValueChange = { renameDraft = it },
                    singleLine = true,
                    placeholder = { Text(FilePath.name(renaming.path)) },
                    modifier = Modifier.fillMaxWidth(),
                )
            },
            confirmButton = {
                TextButton(
                    enabled = valid && !crudBusy,
                    onClick = {
                        val parent = FilePath.folder(renaming.path)
                        val dest = if (parent.isEmpty()) trimmed else "$parent/$trimmed"
                        scope.launch {
                            crudBusy = true
                            runCatching {
                                host.client.renameFile(projectPath, renaming.path, dest)
                                renameTarget = null
                                loadFiles()
                                app.showToast(KettuStrings.t("Renamed"))
                            }.onFailure { err ->
                                app.showToast(err.message ?: KettuStrings.t("Rename failed"))
                            }
                            crudBusy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Rename"), color = if (valid) colors.control else colors.disabled)
                }
            },
            dismissButton = {
                TextButton(enabled = !crudBusy, onClick = { renameTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Delete to Trash confirmation dialog
    val deleting = deleteTarget
    if (deleting != null) {
        AlertDialog(
            onDismissRequest = { if (!crudBusy) deleteTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete %@?", FilePath.name(deleting.path)),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = if (deleting.isFolder) {
                        KettuStrings.t("This folder and everything in it will be moved to the Trash on the computer.")
                    } else {
                        KettuStrings.t("This file will be moved to the Trash on the computer.")
                    },
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = !crudBusy,
                    onClick = {
                        scope.launch {
                            crudBusy = true
                            try {
                                host.client.deleteFiles(projectPath, listOf(deleting.path), permanently = false)
                                deleteTarget = null
                                loadFiles()
                                app.showToast(KettuStrings.t("Moved to Trash"))
                            } catch (e: HostRpcException) {
                                deleteTarget = null
                                if (e.isTrashUnavailable) {
                                    permanentDeleteTarget = deleting
                                } else {
                                    app.showToast(e.message ?: KettuStrings.t("Delete failed"))
                                }
                            } catch (e: Throwable) {
                                deleteTarget = null
                                app.showToast(e.message ?: KettuStrings.t("Delete failed"))
                            }
                            crudBusy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(enabled = !crudBusy, onClick = { deleteTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Permanent delete fallback when Trash is unavailable
    val permDeleting = permanentDeleteTarget
    if (permDeleting != null) {
        AlertDialog(
            onDismissRequest = { if (!crudBusy) permanentDeleteTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete %@ for good?", FilePath.name(permDeleting.path)),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.t("Trash isn’t available on this volume. Deleting removes it permanently and can’t be undone."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = !crudBusy,
                    onClick = {
                        scope.launch {
                            crudBusy = true
                            runCatching {
                                host.client.deleteFiles(projectPath, listOf(permDeleting.path), permanently = true)
                                permanentDeleteTarget = null
                                loadFiles()
                                app.showToast(KettuStrings.t("Deleted"))
                            }.onFailure { err ->
                                permanentDeleteTarget = null
                                app.showToast(err.message ?: KettuStrings.t("Delete failed"))
                            }
                            crudBusy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete for good"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(enabled = !crudBusy, onClick = { permanentDeleteTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun NewFileItemSheet(
    parentFolder: String,
    isFolder: Boolean,
    existingPaths: Set<String>,
    busy: Boolean,
    onCancel: () -> Unit,
    onCreate: (fullRelPath: String, folder: Boolean) -> Unit,
) {
    val colors = Palette.colors
    var name by remember { mutableStateOf("") }
    val trimmed = name.trim().trimStart('/')
    val fullPath = if (parentFolder.isEmpty()) trimmed else "$parentFolder/$trimmed"
    val exists = trimmed.isNotEmpty() && fullPath in existingPaths
    val invalid = trimmed.isEmpty() || trimmed.contains("..") || trimmed.contains('\\') || exists

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .padding(horizontal = 20.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = if (isFolder) KettuStrings.t("New folder") else KettuStrings.t("New file"),
            style = KettuType.navTitle,
            color = colors.ink,
        )
        if (parentFolder.isNotEmpty()) {
            Text(
                text = KettuStrings.tf("In %@", parentFolder),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        OutlinedTextField(
            value = name,
            onValueChange = { name = it },
            singleLine = true,
            label = { Text(if (isFolder) KettuStrings.t("Folder name") else KettuStrings.t("File name")) },
            placeholder = { Text(if (isFolder) "components" else "notes.md") },
            isError = exists,
            supportingText = if (exists) {
                { Text(KettuStrings.t("An item with this name already exists"), color = colors.dangerStrong) }
            } else {
                null
            },
            modifier = Modifier.fillMaxWidth(),
        )
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuButton(
                text = KettuStrings.t("Cancel"),
                style = KettuButtonStyle.Subtle,
                enabled = !busy,
                onClick = onCancel,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("Create"),
                style = KettuButtonStyle.Primary,
                enabled = !invalid && !busy,
                onClick = { onCreate(fullPath, isFolder) },
                modifier = Modifier.weight(1f),
            )
        }
        Spacer(Modifier.height(8.dp))
    }
}

@Composable
private fun FileContextDropdown(
    expanded: Boolean,
    target: PendingFileTarget,
    canMention: Boolean,
    onDismiss: () -> Unit,
    onNewFile: () -> Unit,
    onNewFolder: () -> Unit,
    onCopyPath: () -> Unit,
    onCopyRelative: () -> Unit,
    onMention: () -> Unit,
    onInstallApk: (() -> Unit)? = null,
    onShare: () -> Unit,
    onRename: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = Palette.colors
    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
        modifier = Modifier.background(colors.card),
    ) {
        if (target.isFolder) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("New file"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.FileAdd, size = 16.dp, tint = colors.iconInk) },
                onClick = { onDismiss(); onNewFile() },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("New folder"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.FolderAdd, size = 16.dp, tint = colors.iconInk) },
                onClick = { onDismiss(); onNewFolder() },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }
        if (canMention && !target.isFolder) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Mention in the conversation"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.At, size = 16.dp, tint = colors.control) },
                onClick = { onDismiss(); onMention() },
            )
        }
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Copy path"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.iconInk) },
            onClick = { onDismiss(); onCopyPath() },
        )
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Copy relative path"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Link, size = 16.dp, tint = colors.iconInk) },
            onClick = { onDismiss(); onCopyRelative() },
        )
        if (!target.isFolder && onInstallApk != null) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Install app"), style = KettuType.body, color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Package, size = 16.dp, tint = colors.control) },
                onClick = { onDismiss(); onInstallApk() },
            )
        }
        DropdownMenuItem(
            text = {
                Text(
                    text = if (target.isFolder) KettuStrings.t("Download as ZIP…") else KettuStrings.t("Share…"),
                    style = KettuType.body,
                    color = colors.ink,
                )
            },
            leadingIcon = {
                KettuIconView(
                    icon = if (target.isFolder) KettuIcon.Archive else KettuIcon.Share,
                    size = 16.dp,
                    tint = colors.iconInk,
                )
            },
            onClick = { onDismiss(); onShare() },
        )
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Rename"), style = KettuType.body, color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Rename, size = 16.dp, tint = colors.iconInk) },
            onClick = { onDismiss(); onRename() },
        )
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Delete"), style = KettuType.body, color = colors.dangerStrong) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong) },
            onClick = { onDismiss(); onDelete() },
        )
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun FileTreeRowItem(
    row: FileTree.Row,
    isOpen: Boolean,
    gitStatus: ChangeStatus?,
    folderHasChanges: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
) {
    val colors = Palette.colors
    val indent = (14 + row.depth * 18).dp
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
            .padding(start = indent, end = 16.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (row.isFolder) {
            KettuIconView(
                icon = if (isOpen) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                size = 14.dp,
                tint = colors.ink3,
            )
            KettuIconView(
                icon = if (isOpen) KettuIcon.FolderOpen else KettuIcon.Folder,
                size = 18.dp,
                tint = if (folderHasChanges) colors.fox else colors.control,
            )
        } else {
            Spacer(Modifier.width(14.dp))
            KettuIconView(
                icon = fileIconForPath(row.path),
                size = 18.dp,
                tint = gitStatus?.let { gitStatusColor(it, colors) } ?: colors.iconInk,
            )
        }

        Text(
            text = FilePath.name(row.path),
            style = KettuType.rowTitle.copy(fontWeight = if (row.isFolder) FontWeight.Medium else FontWeight.Normal),
            color = if (gitStatus == ChangeStatus.DELETED) colors.ink3 else colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )

        if (gitStatus != null) {
            GitStatusBadge(status = gitStatus)
        } else if (folderHasChanges) {
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(colors.fox.copy(alpha = 0.8f)),
            )
        }
    }
}

@Composable
private fun ContentMatchLineRow(
    match: FileMatch,
    query: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val highlighted = remember(match.text, query, colors.isDark) {
        val trimmed = match.text.trim()
        buildAnnotatedString {
            append(trimmed)
            if (query.isNotEmpty()) {
                val style = SpanStyle(background = colors.searchMark, fontWeight = FontWeight.SemiBold)
                for (span in findCaseInsensitiveMatchSpans(trimmed, listOf(query), Locale.ROOT)) {
                    addStyle(style, span.start, span.end)
                }
            }
        }
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 7.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuTag(
            text = "${match.line}",
            color = colors.control,
            background = colors.controlTint,
        )
        Text(
            text = highlighted,
            style = KettuType.code,
            color = colors.ink2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 52.dp))
}

private fun isHiddenPath(path: String): Boolean =
    path.split('/').any { seg -> seg.startsWith(".") && seg.length > 1 }

// ============================================================================
// Syntax-Highlighted File Viewer, Media/Video Preview & Floating Edit Capsule
// ============================================================================

/**
 * Project file viewer with syntax highlighting, Git gutter marks (`CodeChanges`),
 * Markdown/HTML/SVG preview toggle, floating bottom glass capsule (`Changes` / `Edit`),
 * inline monospace [FileEditorScreen], zoomable image preview, landscape video playback, and download/share.
 */
@Composable
fun FileViewerScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    filePath: String,
    initialLine: Int? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    startInEditMode: Boolean = false,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    val viewerTarget = remember(projectPath, filePath) {
        resolveFileViewerTarget(projectPath = projectPath, filePath = filePath)
    }
    val effectiveProjectPath = (viewerTarget as? FileViewerTarget.Valid)?.projectPath ?: projectPath
    val effectiveFilePath = (viewerTarget as? FileViewerTarget.Valid)?.relativePath ?: filePath

    var content by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<FileContent?>(null) }
    var imageBitmap by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<ImageBitmap?>(null) }
    var imageBytes by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<ByteArray?>(null) }
    var localMediaFile by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<File?>(null) }
    var svgMediaText by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<String?>(null) }
    var codeChanges by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf(CodeChanges()) }
    var hasGitDiff by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf(false) }
    var loading by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf(true) }
    var downloadingFile by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf(false) }
    var downloadedApk by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<DownloadedApkRecord?>(null) }
    var apkDownloadProgress by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<Pair<Long, Long>?>(null) }
    var apkError by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<String?>(null) }
    var errorText by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<String?>(null) }
    var editing by rememberSaveable(host.id, effectiveProjectPath, effectiveFilePath) {
        mutableStateOf(startInEditMode)
    }
    var editorDraftId by rememberSaveable(host.id, effectiveProjectPath, effectiveFilePath) {
        mutableStateOf(if (startInEditMode) FileEditorDraftStore.newDraftId() else null)
    }
    val editorDraftStore = app.fileEditorDrafts

    fun shareExistingOrDownloadFile(preferOpen: Boolean) {
        if (viewerTarget is FileViewerTarget.Invalid) {
            app.showToast(KettuStrings.t(viewerTarget.messageKey))
            return
        }
        if (downloadingFile) return
        val existingApk = downloadedApk
        if (!preferOpen && existingApk != null && existingApk.file.isFile) {
            runCatching {
                shareOrOpenExportedFile(context, existingApk.file, existingApk.mimeType, preferOpen = false)
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Unable to share file"))
            }
            return
        }
        scope.launch {
            downloadingFile = true
            runCatching {
                val (file, _, mime) = host.client.downloadFileToDir(
                    cacheRoot = context.cacheDir,
                    path = effectiveFilePath,
                    projectPath = effectiveProjectPath,
                    hostId = host.id,
                )
                shareOrOpenExportedFile(context, file, mime, preferOpen = preferOpen)
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Download failed"))
            }
            downloadingFile = false
        }
    }

    fun downloadAndShareFile(preferOpen: Boolean) = shareExistingOrDownloadFile(preferOpen)

    fun downloadApkForInstallOrShare() {
        if (viewerTarget is FileViewerTarget.Invalid) {
            val message = KettuStrings.t(viewerTarget.messageKey)
            apkError = message
            app.showToast(message)
            return
        }
        if (downloadingFile) return
        scope.launch {
            downloadingFile = true
            apkError = null
            apkDownloadProgress = null
            runCatching {
                val (file, name, mime) = host.client.downloadFileToDir(
                    cacheRoot = context.cacheDir,
                    path = effectiveFilePath,
                    projectPath = effectiveProjectPath,
                    hostId = host.id,
                    onProgress = { received, total ->
                        scope.launch { apkDownloadProgress = received to total }
                    },
                )
                val resolvedMime = mime.takeIf { ApkInstaller.isApkMimeType(it) } ?: ApkInstaller.APK_MIME_TYPE
                val validation = withContext(Dispatchers.IO) {
                    ApkInstaller.validateApkFile(
                        file = file,
                        allowedRoots = listOf(context.cacheDir),
                        mimeType = resolvedMime,
                        requireApkArchive = true,
                    )
                }
                when (validation) {
                    is ApkValidationResult.Valid -> {
                        downloadedApk = DownloadedApkRecord(
                            file = validation.canonicalFile,
                            displayName = name,
                            mimeType = resolvedMime,
                            sizeBytes = validation.sizeBytes,
                        )
                    }
                    is ApkValidationResult.Invalid -> {
                        downloadedApk = null
                        apkError = validation.message
                        app.showToast(validation.message)
                    }
                }
            }.onFailure { err ->
                val message = err.message ?: KettuStrings.t("Download failed")
                apkError = message
                app.showToast(message)
            }
            apkDownloadProgress = null
            downloadingFile = false
        }
    }

    fun installDownloadedApk() {
        val apk = downloadedApk
        if (apk == null || !apk.file.isFile) {
            downloadedApk = null
            val message = ApkInstaller.failureMessage(ApkInstallFailureReason.FILE_MISSING)
            apkError = message
            app.showToast(message)
            return
        }
        apkError = null
        app.apkInstaller.requestInstall(
            file = apk.file,
            displayName = apk.displayName,
            mimeType = apk.mimeType,
        )
    }

    val previewKind = remember(effectiveFilePath) { filePreviewKind(effectiveFilePath) }
    var showPreview by remember(effectiveFilePath, initialLine, previewKind) {
        mutableStateOf(
            previewKind != null && initialLine == null && app.preferFilePreview(previewKind),
        )
    }
    var previewFailureReason by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<String?>(null) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var viewingImages by remember(host.id, effectiveProjectPath, effectiveFilePath) { mutableStateOf<Pair<List<ViewerImage>, Int>?>(null) }

    fun handlePreviewLink(url: String) {
        when (
            val decision = routeLinkTap(
                rawUrl = url,
                projectPath = effectiveProjectPath,
                relativeToFile = effectiveFilePath,
                allowOutOfProjectMedia = false,
            )
        ) {
            is LinkTapDecision.OpenProjectFile -> {
                onNavigate(AppRoute.FileViewer(host.id, decision.projectPath ?: effectiveProjectPath, decision.relativePath, decision.line))
            }
            is LinkTapDecision.OpenMediaImage -> {
                val viewerImage = createRemoteMediaViewerImage(
                    host = host,
                    projectPath = decision.projectPath ?: effectiveProjectPath,
                    path = decision.path,
                    title = decision.title,
                    sessionId = null,
                )
                viewingImages = listOf(viewerImage) to 0
            }
            is LinkTapDecision.OpenMediaFile -> {
                app.showToast(KettuStrings.t("This file is outside the project."))
            }
            is LinkTapDecision.OpenKettuUri -> {
                app.handleIncomingUri(Uri.parse(decision.uri), preferredHostId = host.id)
            }
            is LinkTapDecision.ConfirmExternalUrl -> {
                pendingExternalUrl = decision.url
            }
            is LinkTapDecision.ShowNotice -> {
                app.showToast(KettuStrings.t(decision.messageKey))
            }
            LinkTapDecision.Ignore -> Unit
        }
    }

    suspend fun loadFile(silent: Boolean = false) {
        if (viewerTarget is FileViewerTarget.Invalid) {
            if (!silent) {
                errorText = KettuStrings.t(viewerTarget.messageKey)
            }
            loading = false
            return
        }
        if (!silent) {
            loading = true
            errorText = null
            previewFailureReason = null
            svgMediaText = null
            localMediaFile = null
            downloadedApk = null
            apkDownloadProgress = null
            apkError = null
        }
        runCatchingActive {
            val loaded = host.client.readFile(effectiveProjectPath, effectiveFilePath)
            if (silent && loaded != content) {
                downloadedApk = null
                apkError = null
            }
            content = loaded
            if (loaded is FileContent.Media) {
                when (loaded.media.kind) {
                    MediaKind.IMAGE -> {
                        val read = runCatchingActive { host.client.readMedia(effectiveProjectPath, effectiveFilePath) }.getOrNull()
                        if (read is MediaRead.Granted) {
                            imageBytes = read.bytes
                            if (previewKind == FilePreviewKind.SVG || loaded.media.mimeType.equals("image/svg+xml", ignoreCase = true)) {
                                val decodedSvg = withContext(Dispatchers.Default) {
                                    decodeUtf8SvgOrNull(read.bytes)
                                }
                                if (decodedSvg != null) {
                                    svgMediaText = decodedSvg
                                }
                            } else {
                                imageBitmap = withContext(Dispatchers.Default) {
                                    decodeSampledImageBitmap(read.bytes)
                                }
                            }
                        }
                    }
                    MediaKind.VIDEO, MediaKind.AUDIO -> {
                        val downloaded = runCatchingActive {
                            host.client.downloadFileToDir(
                                cacheRoot = context.cacheDir,
                                path = effectiveFilePath,
                                projectPath = effectiveProjectPath,
                                hostId = host.id,
                            ).first
                        }.getOrNull()
                        localMediaFile = downloaded
                    }
                    else -> Unit
                }
            }
            if (loaded is FileContent.Text) {
                val diff = runCatchingActive { host.client.fileDiff(effectiveProjectPath, effectiveFilePath, oldPath = null) }.getOrNull()
                if (diff != null && !diff.binary && !diff.tooLarge && diff.oldText != diff.newText) {
                    val computed = withContext(Dispatchers.Default) {
                        LineDiff.compute(diff.oldText, diff.newText, context = 0)
                    }
                    hasGitDiff = computed.insertions > 0 || computed.deletions > 0
                    codeChanges = CodeChanges.from(computed)
                } else {
                    hasGitDiff = false
                    codeChanges = CodeChanges()
                }
            }
        }.onFailure { err ->
            if (!silent) errorText = err.message ?: KettuStrings.t("Couldn't open this file")
        }
        loading = false
    }

    LaunchedEffect(host.id, effectiveProjectPath, effectiveFilePath) {
        loadFile(silent = false)
    }

    // Auto-reload when the file changes externally on the computer while viewing (not editing)
    LaunchedEffect(host.id, effectiveProjectPath, effectiveFilePath, editing) {
        if (editing || viewerTarget is FileViewerTarget.Invalid) return@LaunchedEffect
        host.channel.events.collect { raw ->
            val type = raw.payload.str("type") ?: raw.name
            if (type == "git.changed" && !editing) {
                loadFile(silent = true)
            }
        }
    }

    var savedWhileEditing by remember(host.id, effectiveProjectPath, effectiveFilePath, editing) { mutableStateOf(false) }
    val textContent = content as? FileContent.Text
    val activeDraftId = if (editing) {
        editorDraftId ?: FileEditorDraftStore.newDraftId().also { editorDraftId = it }
    } else {
        null
    }
    val hasOfflineRestorableDraft = editing &&
        textContent == null &&
        !loading &&
        activeDraftId != null &&
        remember(activeDraftId, host.id, effectiveProjectPath, effectiveFilePath, loading) {
            editorDraftStore.hasMatchingDraft(activeDraftId, host.id, effectiveProjectPath, effectiveFilePath)
        }
    if (editing && (textContent != null || hasOfflineRestorableDraft)) {
        FileEditorScreen(
            app = app,
            host = host,
            projectPath = effectiveProjectPath,
            filePath = effectiveFilePath,
            initialText = textContent?.text.orEmpty(),
            initialVersion = textContent?.version,
            codeChanges = codeChanges,
            draftId = activeDraftId,
            hostLoaded = textContent != null,
            onSaved = { updatedText, newVersion, closeEditor ->
                val currentText = content as? FileContent.Text ?: textContent
                if (currentText != null) {
                    content = currentText.copy(
                        text = updatedText,
                        version = newVersion,
                        size = updatedText.toByteArray(Charsets.UTF_8).size,
                    )
                }
                if (closeEditor) {
                    editing = false
                    editorDraftId = null
                    scope.launch { loadFile(silent = true) }
                } else {
                    savedWhileEditing = true
                }
            },
            onDismiss = {
                val needsRefresh = savedWhileEditing
                editing = false
                editorDraftId = null
                if (needsRefresh) {
                    scope.launch { loadFile(silent = true) }
                }
            },
        )
        return
    }

    val fileName = remember(effectiveFilePath) { FilePath.name(effectiveFilePath.replace('\\', '/')) }
    val folderSubtitle = remember(effectiveFilePath, effectiveProjectPath) {
        FilePath.folder(effectiveFilePath.replace('\\', '/'))
            .ifEmpty { effectiveProjectPath.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\') }
    }
    val mediaContent = content as? FileContent.Media
    val isApkFile = remember(effectiveFilePath, mediaContent) {
        ApkInstaller.isApkFile(effectiveFilePath, mediaContent?.media?.mimeType)
    }
    val effectiveSourceText = textContent?.text ?: svgMediaText
    val effectiveSizeBytes = textContent?.size ?: mediaContent?.media?.size
    val maxPreviewBytes = previewKind?.let(FilePreviewLimits::maxBytesFor)
    val previewLimitMessage = if (
        maxPreviewBytes != null &&
        effectiveSizeBytes != null &&
        effectiveSizeBytes > maxPreviewBytes
    ) {
        KettuStrings.tf(
            "File is too large for web preview (%@, limit %@). Showing source instead.",
            formatByteSize(effectiveSizeBytes),
            formatByteSize(maxPreviewBytes),
        )
    } else {
        null
    }
    val exceedsPreviewLimit = previewLimitMessage != null
    val canTogglePreview = previewKind != null && effectiveSourceText != null
    val isPreviewRendered = canTogglePreview && showPreview && !exceedsPreviewLimit && previewFailureReason == null
    val isPlayableMedia = mediaContent?.media?.kind == MediaKind.VIDEO || mediaContent?.media?.kind == MediaKind.AUDIO

    AllowLandscapeEffect(enabled = (isPreviewRendered && previewKind != FilePreviewKind.MARKDOWN) || isPlayableMedia)

    val canEdit = textContent?.editable == true
    val showBottomCapsule = !loading && errorText == null && (canEdit || hasGitDiff)

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        SecondaryTopBar(
            title = fileName,
            subtitle = folderSubtitle,
            onBack = onBack,
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (previewKind != null && effectiveSourceText != null) {
                        Text(
                            text = if (isPreviewRendered) KettuStrings.t("Source (code)") else KettuStrings.t("Preview"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(colors.primaryBg)
                                .clickable {
                                    if (!isPreviewRendered && previewLimitMessage != null) {
                                        app.showToast(previewLimitMessage)
                                    } else {
                                        val nextPreview = !isPreviewRendered
                                        if (nextPreview) previewFailureReason = null
                                        showPreview = nextPreview
                                        app.setPreferFilePreview(previewKind, nextPreview)
                                    }
                                }
                                .padding(horizontal = 10.dp, vertical = 6.dp),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable(enabled = !downloadingFile) { downloadAndShareFile(preferOpen = false) },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Share, size = 16.dp, tint = colors.ink)
                    }
                }
            },
        )

        // Compact metadata bar
        val detectedLang = remember(effectiveFilePath) { CodeLanguage.fromPath(effectiveFilePath) }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = detectedLang?.id?.uppercase(Locale.ROOT) ?: FilePath.name(effectiveFilePath.replace('\\', '/')).substringAfterLast('.', "FILE").uppercase(Locale.ROOT),
                style = KettuType.tag,
                color = colors.ink3,
            )
            if (effectiveSizeBytes != null) {
                Text(
                    text = formatByteSize(effectiveSizeBytes),
                    style = KettuType.tag,
                    color = colors.faint,
                )
            }
            Spacer(Modifier.weight(1f))
            Text(
                text = KettuStrings.t("Copy path"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable {
                        val fullPath = FilePath.joinHostPath(effectiveProjectPath, effectiveFilePath)
                        clipboard.setText(AnnotatedString(fullPath))
                        app.showToast(KettuStrings.t("Path copied"))
                    }
                    .padding(horizontal = 6.dp, vertical = 3.dp),
            )
            if (effectiveSourceText != null) {
                Text(
                    text = KettuStrings.t("Copy all"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable {
                            clipboard.setText(AnnotatedString(effectiveSourceText))
                            app.showToast(KettuStrings.t("Copied"))
                        }
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                )
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
            when {
                loading -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                    }
                }
                errorText != null -> {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                            SelectionContainer {
                                Text(text = errorText.orEmpty(), style = KettuType.body, color = colors.ink3)
                            }
                            KettuButton(text = KettuStrings.t("Try again"), compact = true, onClick = { scope.launch { loadFile() } })
                        }
                    }
                }
                effectiveSourceText != null -> {
                    val fallbackReason = when {
                        !showPreview -> null
                        previewLimitMessage != null -> previewLimitMessage
                        previewFailureReason != null ->
                            KettuStrings.tf(
                                "Preview could not be rendered (%@). Showing source instead.",
                                previewFailureReason.orEmpty(),
                            )
                        else -> null
                    }

                    if (isPreviewRendered && previewKind == FilePreviewKind.MARKDOWN) {
                        val bottomPad = if (showBottomCapsule) 84.dp else 20.dp
                        if (effectiveSourceText.length > LARGE_MARKDOWN_VIRTUALIZE_CHARS) {
                            LazyKettuMarkdown(
                                markdown = effectiveSourceText,
                                onLinkClick = ::handlePreviewLink,
                                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = bottomPad),
                                modifier = Modifier.fillMaxSize(),
                            )
                        } else {
                            Column(
                                modifier = Modifier
                                    .fillMaxSize()
                                    .verticalScroll(rememberScrollState())
                                    .padding(start = 16.dp, end = 16.dp, top = 16.dp, bottom = bottomPad),
                            ) {
                                KettuMarkdown(
                                    markdown = effectiveSourceText,
                                    onLinkClick = ::handlePreviewLink,
                                )
                            }
                        }
                    } else if (isPreviewRendered && (previewKind == FilePreviewKind.HTML || previewKind == FilePreviewKind.SVG)) {
                        FilePreviewWebView(
                            kind = previewKind,
                            host = host,
                            projectPath = effectiveProjectPath,
                            filePath = effectiveFilePath,
                            sourceText = effectiveSourceText,
                            onNavigateLink = { nav ->
                                when (nav) {
                                    is PreviewNavigationDecision.OpenProjectFile -> {
                                        onNavigate(AppRoute.FileViewer(host.id, effectiveProjectPath, nav.relativePath, null))
                                    }
                                    is PreviewNavigationDecision.OpenKettuUri -> {
                                        app.handleIncomingUri(Uri.parse(nav.uri), preferredHostId = host.id)
                                    }
                                    is PreviewNavigationDecision.ConfirmExternalUrl -> {
                                        pendingExternalUrl = nav.url
                                    }
                                    PreviewNavigationDecision.AllowInPageAnchor,
                                    PreviewNavigationDecision.Block,
                                    -> Unit
                                }
                            },
                            onRenderFailed = { reason ->
                                previewFailureReason = reason
                            },
                            modifier = Modifier.fillMaxSize(),
                        )
                    } else {
                        Column(modifier = Modifier.fillMaxSize()) {
                            if (fallbackReason != null) {
                                FilePreviewFallbackBanner(
                                    reason = fallbackReason,
                                    canRetry = !exceedsPreviewLimit && previewFailureReason != null,
                                    onRetry = { previewFailureReason = null },
                                )
                            }
                            HighlightedCodeScroller(
                                code = effectiveSourceText,
                                language = detectedLang,
                                codeChanges = codeChanges,
                                initialLine = initialLine,
                                bottomPadding = if (showBottomCapsule) 84.dp else 16.dp,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .weight(1f),
                            )
                        }
                    }
                }
                mediaContent != null -> {
                    val media = mediaContent.media
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .background(if (media.kind == MediaKind.VIDEO) Color.Black else colors.desk)
                            .padding(if (media.kind == MediaKind.VIDEO) 0.dp else 16.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        when {
                            imageBitmap != null -> {
                                Image(
                                    bitmap = imageBitmap!!,
                                    contentDescription = media.name,
                                    contentScale = ContentScale.Fit,
                                    modifier = Modifier
                                        .fillMaxSize()
                                        .clickable {
                                            val bytes = imageBytes
                                            if (bytes != null) {
                                                viewingImages = listOf(
                                                    ViewerImage(
                                                        id = effectiveFilePath,
                                                        mimeType = media.mimeType,
                                                        title = media.name,
                                                        bytes = bytes,
                                                        load = { bytes },
                                                    ),
                                                ) to 0
                                            }
                                        },
                                )
                            }
                            (media.kind == MediaKind.VIDEO || media.kind == MediaKind.AUDIO) && localMediaFile != null -> {
                                InlineMediaPlayer(
                                    file = localMediaFile!!,
                                    isAudio = media.kind == MediaKind.AUDIO,
                                    title = media.name,
                                    subtitle = "${media.mimeType} · ${formatByteSize(media.size)}",
                                    onSaveOrShare = { downloadAndShareFile(preferOpen = false) },
                                )
                            }
                            else -> {
                                if (isApkFile) {
                                    ApkFileActionPane(
                                        fileName = media.name,
                                        remoteSizeBytes = media.size.toLong(),
                                        downloading = downloadingFile,
                                        downloadProgress = apkDownloadProgress,
                                        downloadedApk = downloadedApk,
                                        errorMessage = apkError,
                                        onDownload = { downloadApkForInstallOrShare() },
                                        onInstall = { installDownloadedApk() },
                                        onShare = { shareExistingOrDownloadFile(preferOpen = false) },
                                    )
                                } else {
                                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                                        Text(text = media.name, style = KettuType.rowTitle, color = colors.ink)
                                        Spacer(Modifier.height(4.dp))
                                        Text(
                                            text = "${media.mimeType} · ${formatByteSize(media.size)}",
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                        Spacer(Modifier.height(10.dp))
                                        KettuButton(
                                            text = if (downloadingFile) KettuStrings.t("Downloading…") else KettuStrings.t("Download / Open"),
                                            compact = true,
                                            enabled = !downloadingFile,
                                            onClick = { downloadAndShareFile(preferOpen = true) },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
                content is FileContent.Binary -> {
                    val bin = content as FileContent.Binary
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        if (isApkFile) {
                            ApkFileActionPane(
                                fileName = fileName,
                                remoteSizeBytes = bin.size.toLong(),
                                downloading = downloadingFile,
                                downloadProgress = apkDownloadProgress,
                                downloadedApk = downloadedApk,
                                errorMessage = apkError,
                                onDownload = { downloadApkForInstallOrShare() },
                                onInstall = { installDownloadedApk() },
                                onShare = { shareExistingOrDownloadFile(preferOpen = false) },
                            )
                        } else {
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuIconView(icon = KettuIcon.File, size = 32.dp, tint = colors.faint)
                                Text(text = KettuStrings.t("Binary file"), style = KettuType.navTitle, color = colors.ink)
                                Text(text = formatByteSize(bin.size), style = KettuType.facts, color = colors.ink3)
                                KettuButton(
                                    text = if (downloadingFile) KettuStrings.t("Downloading…") else KettuStrings.t("Download / Open"),
                                    compact = true,
                                    enabled = !downloadingFile,
                                    onClick = { downloadAndShareFile(preferOpen = true) },
                                )
                            }
                        }
                    }
                }
                content is FileContent.TooLarge -> {
                    val large = content as FileContent.TooLarge
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        if (isApkFile) {
                            ApkFileActionPane(
                                fileName = fileName,
                                remoteSizeBytes = large.size.toLong(),
                                downloading = downloadingFile,
                                downloadProgress = apkDownloadProgress,
                                downloadedApk = downloadedApk,
                                errorMessage = apkError,
                                onDownload = { downloadApkForInstallOrShare() },
                                onInstall = { installDownloadedApk() },
                                onShare = { shareExistingOrDownloadFile(preferOpen = false) },
                            )
                        } else {
                            Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuIconView(icon = KettuIcon.AlertCircle, size = 32.dp, tint = colors.warning)
                                SelectionContainer {
                                    Column(
                                        horizontalAlignment = Alignment.CenterHorizontally,
                                        verticalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        Text(text = KettuStrings.t("File is too large to preview"), style = KettuType.navTitle, color = colors.ink)
                                        Text(
                                            text = KettuStrings.tf("%@ (limit %@)", formatByteSize(large.size), formatByteSize(large.limit)),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                }
                                KettuButton(
                                    text = if (downloadingFile) KettuStrings.t("Downloading…") else KettuStrings.t("Download file"),
                                    compact = true,
                                    enabled = !downloadingFile,
                                    onClick = { downloadAndShareFile(preferOpen = false) },
                                )
                            }
                        }
                    }
                }
                else -> {
                    Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                        Text(text = KettuStrings.t("Unsupported file format"), style = KettuType.body, color = colors.ink3)
                    }
                }
            }

            // Floating bottom glass capsule: Changes | Edit (hi-fi D3)
            if (showBottomCapsule) {
                Row(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .padding(bottom = 16.dp)
                        .kettuGlass(shape = CircleShape, style = KettuGlassStyle.Surface)
                        .padding(horizontal = 6.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    if (hasGitDiff) {
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable { onNavigate(AppRoute.DiffViewer(host.id, effectiveProjectPath, effectiveFilePath)) }
                                .padding(horizontal = 14.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.GitCompare, size = 15.dp, tint = colors.ink)
                            Text(
                                text = KettuStrings.t("Changes"),
                                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                        }
                    }
                    if (canEdit) {
                        Row(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.primaryBg)
                                .clickable {
                                    if (editorDraftId == null) {
                                        editorDraftId = FileEditorDraftStore.newDraftId()
                                    }
                                    editing = true
                                }
                                .padding(horizontal = 16.dp, vertical = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Edit, size = 15.dp, tint = colors.primaryInk)
                            Text(
                                text = KettuStrings.t("Edit"),
                                style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.primaryInk,
                            )
                        }
                    }
                }
            }
        }
    }

    val gallery = viewingImages
    if (gallery != null) {
        ImageViewerDialog(
            images = gallery.first,
            startIndex = gallery.second,
            title = KettuStrings.t("Image"),
            onShare = { bytes, mimeType -> scope.launch { shareImage(context, bytes, mimeType) } },
            onDismiss = { viewingImages = null },
        )
    }

    if (pendingExternalUrl != null) {
        val url = pendingExternalUrl!!
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                }.onFailure {
                    app.showToast(KettuStrings.t("Cannot open link"))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

/** Native Android media player for remote project video & audio files (supports landscape rotation & save/share). */
@Composable
internal fun InlineMediaPlayer(
    file: File,
    isAudio: Boolean,
    title: String,
    subtitle: String,
    onSaveOrShare: () -> Unit,
) {
    val colors = Palette.colors
    var videoViewRef by remember(file, isAudio) { mutableStateOf<FocusManagedVideoView?>(null) }

    val lifecycleOwner = LocalLifecycleOwner.current
    DisposableEffect(lifecycleOwner) {
        val observer = LifecycleEventObserver { _, event ->
            if (event == Lifecycle.Event.ON_STOP) {
                videoViewRef?.onHostStopped()
            }
        }
        lifecycleOwner.lifecycle.addObserver(observer)
        onDispose { lifecycleOwner.lifecycle.removeObserver(observer) }
    }

    DisposableEffect(file, isAudio) {
        onDispose {
            runCatching { videoViewRef?.stopPlayback() }
            videoViewRef?.releaseAudioFocus()
            videoViewRef = null
        }
    }

    Box(modifier = Modifier.fillMaxSize()) {
        if (isAudio) {
            Column(
                modifier = Modifier
                    .align(Alignment.Center)
                    .padding(24.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(64.dp)
                        .clip(RoundedCornerShape(18.dp))
                        .background(colors.primaryBg),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Music, size = 30.dp, tint = colors.primaryInk)
                }
                Text(text = title, style = KettuType.navTitle, color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
                key(file, isAudio) {
                    AndroidView(
                        factory = { ctx ->
                            FocusManagedVideoView(context = ctx, isVideo = false).apply {
                                val controller = MediaController(ctx)
                                controller.setAnchorView(this)
                                setMediaController(controller)
                                setVideoPath(file.absolutePath)
                                setOnPreparedListener { start() }
                                videoViewRef = this
                            }
                        },
                        onRelease = { it.stopPlayback() },
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(64.dp),
                    )
                }
            }
        } else {
            key(file, isAudio) {
                AndroidView(
                    factory = { ctx ->
                        FocusManagedVideoView(context = ctx, isVideo = true).apply {
                            val controller = MediaController(ctx)
                            controller.setAnchorView(this)
                            setMediaController(controller)
                            setVideoPath(file.absolutePath)
                            setOnPreparedListener { mp ->
                                mp.isLooping = false
                                start()
                            }
                            videoViewRef = this
                        }
                    },
                    onRelease = { it.stopPlayback() },
                    modifier = Modifier
                        .fillMaxSize()
                        .align(Alignment.Center),
                )
            }
        }
        Row(
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(14.dp)
                .kettuGlass(shape = CircleShape, style = KettuGlassStyle.Surface)
                .clickable(onClick = onSaveOrShare)
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            KettuIconView(icon = KettuIcon.Download, size = 15.dp, tint = colors.ink)
            Text(text = KettuStrings.t("Save"), style = KettuType.tag.copy(fontWeight = FontWeight.Medium), color = colors.ink)
        }
    }
}

/** Banner displayed above source code when HTML/SVG web preview falls back due to size or render errors. */
@Composable
private fun FilePreviewFallbackBanner(
    reason: String,
    canRetry: Boolean,
    onRetry: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.warningTint)
            .padding(horizontal = 14.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.warning)
        SelectionContainer(modifier = Modifier.weight(1f)) {
            Text(
                text = reason,
                style = KettuType.facts,
                color = colors.ink,
            )
        }
        if (canRetry) {
            Text(
                text = KettuStrings.t("Try again"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.control,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(onClick = onRetry)
                    .padding(horizontal = 6.dp, vertical = 4.dp),
            )
        }
    }
    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
}

/** Decodes raw media bytes into UTF-8 SVG text when valid and containing an `<svg` root element. */
private fun decodeUtf8SvgOrNull(bytes: ByteArray): String? {
    if (bytes.isEmpty()) return null
    val decoded = runCatching {
        java.nio.charset.StandardCharsets.UTF_8.newDecoder()
            .onMalformedInput(java.nio.charset.CodingErrorAction.REPORT)
            .onUnmappableCharacter(java.nio.charset.CodingErrorAction.REPORT)
            .decode(java.nio.ByteBuffer.wrap(bytes))
            .toString()
    }.getOrNull() ?: return null
    return decoded.takeIf { it.contains("<svg", ignoreCase = true) }
}

/**
 * Multi-language syntax-highlighted source code viewer with line numbers,
 * Git diff gutter marks (green bar + red deletion indicator), horizontal/vertical scroll, and initial-line jump.
 */
@Composable
private fun HighlightedCodeScroller(
    code: String,
    language: CodeLanguage?,
    codeChanges: CodeChanges,
    initialLine: Int?,
    bottomPadding: androidx.compose.ui.unit.Dp = 16.dp,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val listState = rememberLazyListState()
    val hScroll = rememberScrollState()

    val plainLines = remember(code) { buildPlainAnnotatedLines(code) }
    var highlightedLines by remember(code, language, colors.isDark) {
        mutableStateOf(
            if (code.length <= ASYNC_HIGHLIGHT_THRESHOLD_CHARS && language != null) {
                buildHighlightedLines(code, language, colors)
            } else {
                plainLines
            },
        )
    }
    LaunchedEffect(code, language, colors.isDark) {
        if (language != null && code.length in (ASYNC_HIGHLIGHT_THRESHOLD_CHARS + 1)..MAX_FULL_HIGHLIGHT_CHARS) {
            highlightedLines = withContext(Dispatchers.Default) {
                buildHighlightedLines(code, language, colors)
            }
        } else if (language == null || code.length > MAX_FULL_HIGHLIGHT_CHARS) {
            highlightedLines = plainLines
        }
    }
    val gutterDigits = remember(highlightedLines.size) {
        highlightedLines.size.coerceAtLeast(1).toString().length.coerceAtLeast(3)
    }

    LaunchedEffect(initialLine, highlightedLines.size) {
        if (initialLine != null && initialLine in 1..highlightedLines.size) {
            listState.scrollToItem((initialLine - 4).coerceAtLeast(0))
        }
    }

    SelectionContainer {
        LazyColumn(
            state = listState,
            modifier = modifier
                .background(colors.codeBlock)
                .horizontalScroll(hScroll),
            contentPadding = PaddingValues(top = 10.dp, bottom = bottomPadding),
        ) {
            itemsIndexed(highlightedLines, key = { idx, _ -> idx }) { idx, lineText ->
                val lineNumber = idx + 1
                val isTarget = initialLine == lineNumber
                val isChanged = lineNumber in codeChanges.changed
                val hasRemovedBefore = lineNumber in codeChanges.removedBefore
                val rowBg = when {
                    isTarget -> colors.searchMark.copy(alpha = 0.28f)
                    isChanged -> colors.diffAdd.copy(alpha = 0.42f)
                    else -> Color.Transparent
                }
                Row(
                    modifier = Modifier
                        .background(rowBg)
                        .padding(end = 20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Git diff gutter marker
                    Box(modifier = Modifier.width(6.dp).height(20.dp)) {
                        if (isChanged) {
                            Box(
                                modifier = Modifier
                                    .width(3.dp)
                                    .height(20.dp)
                                    .background(colors.added),
                            )
                        } else if (hasRemovedBefore) {
                            Canvas(modifier = Modifier.size(6.dp).align(Alignment.TopStart)) {
                                val p = Path().apply {
                                    moveTo(0f, 0f)
                                    lineTo(size.width, size.height / 2f)
                                    lineTo(0f, size.height)
                                    close()
                                }
                                drawPath(p, colors.removed)
                            }
                        }
                    }
                    Text(
                        text = lineNumber.toString().padStart(gutterDigits, ' '),
                        style = KettuType.code,
                        color = if (isTarget) colors.control else colors.faint,
                        textAlign = TextAlign.End,
                        modifier = Modifier.padding(start = 6.dp, end = 12.dp),
                    )
                    Text(
                        text = lineText,
                        style = KettuType.code,
                        color = colors.ink,
                        softWrap = false,
                        maxLines = 1,
                    )
                }
            }
        }
    }
}

// ============================================================================
// Shared Syntax Highlighting & Git Status Badge Helpers (used by Files & Changes)
// ============================================================================

private const val LARGE_MARKDOWN_VIRTUALIZE_CHARS = 8_000
private const val ASYNC_HIGHLIGHT_THRESHOLD_CHARS = 20_000
private const val MAX_FULL_HIGHLIGHT_CHARS = 120_000
private const val MAX_DISPLAY_LINE_CHARS = 4_000
private const val MAX_FILE_IMAGE_SIDE_PX = 2048

/** Decodes an image byte array downsampled to fit [maxSidePx], preventing OOM on multi-megapixel files. */
private fun decodeSampledImageBitmap(bytes: ByteArray, maxSidePx: Int = MAX_FILE_IMAGE_SIDE_PX): ImageBitmap? {
    if (bytes.isEmpty()) return null
    val bounds = BitmapFactory.Options().apply { inJustDecodeBounds = true }
    BitmapFactory.decodeByteArray(bytes, 0, bytes.size, bounds)
    if (bounds.outWidth <= 0 || bounds.outHeight <= 0) return null
    var sampleSize = 1
    while (bounds.outWidth / sampleSize > maxSidePx || bounds.outHeight / sampleSize > maxSidePx) {
        sampleSize *= 2
    }
    val opts = BitmapFactory.Options().apply {
        inSampleSize = sampleSize
    }
    return runCatching {
        BitmapFactory.decodeByteArray(bytes, 0, bytes.size, opts)?.asImageBitmap()
    }.getOrNull()
}

private fun buildPlainAnnotatedLines(code: String): List<AnnotatedString> {
    val normalized = if ('\r' in code) code.replace("\r\n", "\n").replace('\r', '\n') else code
    val rawLines = TextLines.split(normalized)
    if (rawLines.isEmpty()) return listOf(AnnotatedString(""))
    return rawLines.map { line ->
        if (line.length > MAX_DISPLAY_LINE_CHARS) {
            AnnotatedString(line.substring(0, MAX_DISPLAY_LINE_CHARS) + "\u2026")
        } else {
            AnnotatedString(line)
        }
    }
}

/** Splits highlighted source code into per-line `AnnotatedString`s preserving multi-line spans. */
internal fun buildHighlightedLines(
    code: String,
    language: CodeLanguage?,
    colors: KettuColors,
): List<AnnotatedString> {
    val normalized = if ('\r' in code) code.replace("\r\n", "\n").replace('\r', '\n') else code
    if (language == null || normalized.length > MAX_FULL_HIGHLIGHT_CHARS) {
        return buildPlainAnnotatedLines(normalized)
    }
    val rawLines = TextLines.split(normalized)
    if (rawLines.isEmpty()) return listOf(AnnotatedString(""))
    // Skip full-file lexer on minified single-line bundles to prevent UI freeze and giant span arrays.
    if (rawLines.any { it.length > MAX_DISPLAY_LINE_CHARS }) {
        return buildPlainAnnotatedLines(normalized)
    }
    val spans = CodeHighlighter.highlight(normalized, language)
    val styleTable = cachedHighlightStyles(colors)

    val out = ArrayList<AnnotatedString>(rawLines.size)
    var lineStart = 0
    var spanIdx = 0
    for (line in rawLines) {
        val lineEnd = lineStart + line.length
        while (spanIdx < spans.size && spans[spanIdx].end <= lineStart) spanIdx++

        val annotated = buildAnnotatedString {
            append(line)
            var k = spanIdx
            while (k < spans.size && spans[k].start < lineEnd) {
                val sp = spans[k]
                val s = (sp.start - lineStart).coerceIn(0, line.length)
                val e = (sp.end - lineStart).coerceIn(0, line.length)
                if (e > s) {
                    addStyle(styleTable[sp.type.ordinal], s, e)
                }
                if (sp.end > lineEnd) break
                k++
            }
        }
        out.add(annotated)
        lineStart = lineEnd + 1
    }
    return out
}

/** Highlights a complete code block into a single `AnnotatedString` (reused by Markdown code cards). */
internal fun highlightCodeBlock(
    code: String,
    language: CodeLanguage?,
    colors: KettuColors,
): AnnotatedString {
    if (code.isEmpty() || language == null || code.length > MAX_FULL_HIGHLIGHT_CHARS) return AnnotatedString(code)
    val spans: List<HighlightSpan> = CodeHighlighter.highlight(code, language)
    if (spans.isEmpty()) return AnnotatedString(code)
    val styleTable = cachedHighlightStyles(colors)
    return buildAnnotatedString {
        append(code)
        for (sp in spans) {
            val s = sp.start.coerceIn(0, code.length)
            val e = sp.end.coerceIn(0, code.length)
            if (e > s) addStyle(styleTable[sp.type.ordinal], s, e)
        }
    }
}

/** Highlights a single line of code (used by DiffViewerScreen). */
internal fun highlightSingleLine(
    line: String,
    language: CodeLanguage?,
    colors: KettuColors,
): AnnotatedString {
    if (line.isEmpty() || language == null || line.length > MAX_DISPLAY_LINE_CHARS) return AnnotatedString(line)
    val spans: List<HighlightSpan> = CodeHighlighter.highlight(line, language)
    if (spans.isEmpty()) return AnnotatedString(line)
    val styleTable = cachedHighlightStyles(colors)
    return buildAnnotatedString {
        append(line)
        for (sp in spans) {
            val s = sp.start.coerceIn(0, line.length)
            val e = sp.end.coerceIn(0, line.length)
            if (e > s) addStyle(styleTable[sp.type.ordinal], s, e)
        }
    }
}

private data class HighlightStyleCacheKey(val isDark: Boolean, val ink2: Color)

private val highlightStyleTableCache =
    java.util.concurrent.ConcurrentHashMap<HighlightStyleCacheKey, Array<SpanStyle>>()

private fun cachedHighlightStyles(colors: KettuColors): Array<SpanStyle> =
    highlightStyleTableCache.computeIfAbsent(HighlightStyleCacheKey(colors.isDark, colors.ink2)) {
        Array(HighlightTokenType.entries.size) { ordinal ->
            highlightSpanStyle(HighlightTokenType.entries[ordinal], colors)
        }
    }

private fun highlightSpanStyle(type: HighlightTokenType, colors: KettuColors): SpanStyle {
    return when (type) {
        HighlightTokenType.KEYWORD -> SpanStyle(
            color = colors.syntaxKeyword,
            fontWeight = FontWeight.Medium,
        )
        HighlightTokenType.TYPE -> SpanStyle(
            color = colors.syntaxType,
        )
        HighlightTokenType.STRING -> SpanStyle(
            color = colors.syntaxString,
        )
        HighlightTokenType.NUMBER -> SpanStyle(
            color = colors.syntaxNumber,
        )
        HighlightTokenType.COMMENT -> SpanStyle(
            color = colors.syntaxComment,
            fontStyle = FontStyle.Italic,
        )
        HighlightTokenType.FUNCTION -> SpanStyle(
            color = colors.syntaxFunction,
        )
        HighlightTokenType.PROPERTY -> SpanStyle(
            color = colors.syntaxNumber,
        )
        HighlightTokenType.OPERATOR -> SpanStyle(
            color = colors.syntaxKeyword,
        )
        HighlightTokenType.PUNCTUATION -> SpanStyle(color = colors.ink2)
        HighlightTokenType.TAG -> SpanStyle(
            color = colors.added,
        )
        HighlightTokenType.ATTR -> SpanStyle(
            color = colors.syntaxFunction,
        )
    }
}

@Composable
internal fun GitStatusBadge(status: ChangeStatus) {
    val colors = Palette.colors
    val letter = when (status) {
        ChangeStatus.MODIFIED -> "M"
        ChangeStatus.ADDED -> "A"
        ChangeStatus.DELETED -> "D"
        ChangeStatus.RENAMED -> "R"
        ChangeStatus.COPIED -> "C"
        ChangeStatus.UNTRACKED -> "?"
        ChangeStatus.CONFLICTED -> "!"
        ChangeStatus.TYPECHANGE -> "T"
        ChangeStatus.OTHER -> "•"
    }
    val fg = gitStatusColor(status, colors)
    KettuTag(
        text = letter,
        color = fg,
        background = fg.copy(alpha = 0.12f),
    )
}

internal fun gitStatusColor(status: ChangeStatus, colors: KettuColors): Color = when (status) {
    ChangeStatus.MODIFIED, ChangeStatus.TYPECHANGE -> colors.warning
    ChangeStatus.ADDED, ChangeStatus.UNTRACKED -> colors.added
    ChangeStatus.DELETED, ChangeStatus.CONFLICTED -> colors.removed
    ChangeStatus.RENAMED, ChangeStatus.COPIED -> colors.violet
    ChangeStatus.OTHER -> colors.ink3
}

private data class DownloadedApkRecord(
    val file: File,
    val displayName: String,
    val mimeType: String,
    val sizeBytes: Long,
)

@Composable
private fun ApkFileActionPane(
    fileName: String,
    remoteSizeBytes: Long,
    downloading: Boolean,
    downloadProgress: Pair<Long, Long>?,
    downloadedApk: DownloadedApkRecord?,
    errorMessage: String?,
    onDownload: () -> Unit,
    onInstall: () -> Unit,
    onShare: () -> Unit,
) {
    val colors = Palette.colors
    val readyApk = downloadedApk?.takeIf { it.file.isFile }
    val sizeLabel = formatApkSize(readyApk?.sizeBytes ?: remoteSizeBytes)

    Column(
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
        modifier = Modifier.fillMaxWidth(),
    ) {
        Box(
            modifier = Modifier
                .size(56.dp)
                .clip(RoundedCornerShape(16.dp))
                .background(colors.primaryBg),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Package, size = 28.dp, tint = colors.primaryInk)
        }

        SelectionContainer {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = fileName,
                    style = KettuType.navTitle,
                    color = colors.ink,
                    textAlign = TextAlign.Center,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = when {
                        readyApk != null && sizeLabel.isNotBlank() ->
                            KettuStrings.tf("Downloaded · %@", sizeLabel)
                        readyApk != null ->
                            KettuStrings.t("Downloaded")
                        sizeLabel.isNotBlank() ->
                            "${KettuStrings.t("Android package (APK)")} · $sizeLabel"
                        else ->
                            KettuStrings.t("Android package (APK)")
                    },
                    style = KettuType.facts,
                    color = colors.ink3,
                    textAlign = TextAlign.Center,
                )
            }
        }

        if (downloading && downloadProgress != null) {
            val (received, total) = downloadProgress
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(6.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 24.dp),
            ) {
                if (total > 0L) {
                    val fraction = (received.toFloat() / total.toFloat()).coerceIn(0f, 1f)
                    LinearProgressIndicator(
                        progress = { fraction },
                        color = colors.control,
                        trackColor = colors.subtle,
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(5.dp)
                            .clip(RoundedCornerShape(999.dp)),
                    )
                    Text(
                        text = "${formatApkSize(received)} / ${formatApkSize(total)}",
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                } else if (received > 0L) {
                    Text(
                        text = formatApkSize(received),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
            }
        }

        if (!errorMessage.isNullOrBlank()) {
            Row(
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.dangerTint)
                    .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(12.dp))
                    .padding(12.dp),
            ) {
                KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.dangerStrong)
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Text(
                        text = errorMessage,
                        style = KettuType.facts,
                        color = colors.dangerStrong,
                    )
                }
            }
        }

        if (readyApk != null) {
            Text(
                text = KettuStrings.t("Ready to install or share"),
                style = KettuType.tag,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
            Row(
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                KettuButton(
                    text = KettuStrings.t("Install app"),
                    icon = KettuIcon.Package,
                    compact = true,
                    enabled = !downloading,
                    onClick = onInstall,
                )
                KettuButton(
                    text = KettuStrings.t("Share"),
                    icon = KettuIcon.Share,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = !downloading,
                    onClick = onShare,
                )
            }
        } else {
            KettuButton(
                text = if (downloading) KettuStrings.t("Downloading…") else KettuStrings.t("Download file"),
                icon = KettuIcon.Download,
                compact = true,
                enabled = !downloading,
                onClick = onDownload,
            )
        }
    }
}

private fun fileIconForPath(path: String): KettuIcon {
    val lower = path.lowercase(Locale.ROOT)
    return when {
        FilePath.isImage(path) -> KettuIcon.Image
        FilePath.isPlayable(path) -> KettuIcon.Video
        lower.endsWith(".apk") -> KettuIcon.Package
        lower.endsWith(".md") || lower.endsWith(".txt") -> KettuIcon.Doc
        lower.endsWith(".pdf") -> KettuIcon.Pdf
        lower.endsWith(".ts") || lower.endsWith(".tsx") -> KettuIcon.Typescript
        CodeLanguage.fromPath(path) != null -> KettuIcon.SourceCode
        else -> KettuIcon.File
    }
}

private fun highlightPositions(path: String, positions: List<Int>, colors: KettuColors): AnnotatedString {
    val posSet = positions.toHashSet()
    return buildAnnotatedString {
        var cpIdx = 0
        var i = 0
        while (i < path.length) {
            val cp = path.codePointAt(i)
            val count = Character.charCount(cp)
            val start = length
            append(path, i, i + count)
            if (cpIdx in posSet) {
                addStyle(SpanStyle(color = colors.control, fontWeight = FontWeight.SemiBold), start, length)
            }
            cpIdx++
            i += count
        }
    }
}

private fun formatByteSize(bytes: Int): String = when {
    bytes < 1024 -> "$bytes B"
    bytes < 1024 * 1024 -> String.format(Locale.US, "%.1f KB", bytes / 1024.0)
    else -> String.format(Locale.US, "%.1f MB", bytes / (1024.0 * 1024.0))
}
