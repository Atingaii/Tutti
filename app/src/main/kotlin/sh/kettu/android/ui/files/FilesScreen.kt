package cn.sparkon.tutti.ui.files

import android.content.Intent
import android.graphics.BitmapFactory
import android.net.Uri
import androidx.compose.foundation.Image
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.ImageBitmap
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.asImageBitmap
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuColors
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AllowLandscapeEffect
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LinkTapDecision
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.createRemoteMediaViewerImage
import cn.sparkon.tutti.ui.common.routeLinkTap
import cn.sparkon.tutti.ui.common.shareImage
import cn.sparkon.tutti.ui.hosts.shareArchiveBytes
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.client.archiveFiles
import sh.kettu.kit.client.downloadFileToDir
import sh.kettu.kit.client.fileDiff
import sh.kettu.kit.client.files
import sh.kettu.kit.client.gitChanges
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.readFile
import sh.kettu.kit.client.readMedia
import sh.kettu.kit.client.searchFiles
import sh.kettu.kit.highlight.CodeHighlighter
import sh.kettu.kit.highlight.CodeLanguage
import sh.kettu.kit.highlight.HighlightSpan
import sh.kettu.kit.highlight.HighlightTokenType
import sh.kettu.kit.model.ChangeStatus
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
import java.util.Locale

// ============================================================================
// 项目文件树与语法高亮文件查看器（1:1 复刻 iOS FilesPage / FilePreview）
// ============================================================================

private enum class FileSearchMode { Path, Content }

/**
 * 项目文件面板。
 *
 * 展示可展开/折叠的项目目录树（目录优先、字母序），在文件右侧标示 Git 状态色标（M / A / ? / D），
 * 支持顶部搜索栏进行路径模糊过滤，或以 `?` 开头 / 切换「Search content」调用 `host.client.searchFiles` 检索文件内容。
 */
@Composable
fun FilesPanelScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var archivingZip by remember { mutableStateOf(false) }

    var fileList by remember(host.id, projectPath) { mutableStateOf<FileList?>(null) }
    var gitStatusByPath by remember(host.id, projectPath) { mutableStateOf<Map<String, ChangeStatus>>(emptyMap()) }
    var dirtyFolders by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var openFolders by remember(host.id, projectPath) { mutableStateOf<Set<String>>(emptySet()) }
    var loading by remember(host.id, projectPath) { mutableStateOf(true) }
    var loadError by remember(host.id, projectPath) { mutableStateOf<String?>(null) }

    var query by remember { mutableStateOf("") }
    var searchMode by remember { mutableStateOf(FileSearchMode.Path) }
    var contentMatches by remember { mutableStateOf<List<FileMatch>>(emptyList()) }
    var contentTruncated by remember { mutableStateOf(false) }
    var searchingContent by remember { mutableStateOf(false) }
    var searchError by remember { mutableStateOf<String?>(null) }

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

    // 判定当前实际搜索模式：输入以 `?` 开头强制进入全文内容检索
    val effectiveContentMode = searchMode == FileSearchMode.Content || query.startsWith("?")
    val effectiveContentQuery = remember(query) {
        if (query.startsWith("?")) query.removePrefix("?").trim() else query.trim()
    }

    // 防抖调用主机文件内容检索（files.search）
    LaunchedEffect(effectiveContentMode, effectiveContentQuery, host.id, projectPath) {
        if (!effectiveContentMode || effectiveContentQuery.length < 2) {
            contentMatches = emptyList()
            contentTruncated = false
            searchingContent = false
            searchError = null
            return@LaunchedEffect
        }
        searchingContent = true
        searchError = null
        delay(260)
        runCatching {
            val res = host.client.searchFiles(projectPath, effectiveContentQuery)
            contentMatches = res.matches
            contentTruncated = res.truncated
        }.onFailure { err ->
            searchError = err.message ?: KettuStrings.t("Search failed")
        }
        searchingContent = false
    }

    val tree = remember(fileList?.paths) {
        fileList?.let { FileTree(it.paths) }
    }
    val visibleRows = remember(tree, openFolders) {
        tree?.rows(openFolders).orEmpty()
    }
    val pathMatches = remember(fileList?.paths, query, effectiveContentMode) {
        if (effectiveContentMode || query.isBlank() || fileList == null) {
            null
        } else {
            PathFilter.filter(query, fileList!!.paths, limit = 150)
        }
    }

    val projectName = remember(projectPath) { projectPath.substringAfterLast('/').ifBlank { projectPath } }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        SecondaryTopBar(
            title = KettuStrings.t("Files"),
            subtitle = projectName,
            onBack = onBack,
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp), verticalAlignment = Alignment.CenterVertically) {
                    if (openFolders.isNotEmpty()) {
                        Box(
                            modifier = Modifier
                                .size(36.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { openFolders = emptySet() },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.Shrink, size = 16.dp, tint = colors.ink)
                        }
                    }
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable(enabled = !archivingZip) {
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
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink)
                    }
                    Box(
                        modifier = Modifier
                            .size(36.dp)
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable { scope.launch { loadFiles() } },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink)
                    }
                }
            },
        )

        // 搜索栏与「路径 / 搜索内容」模式切换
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
                    icon = if (effectiveContentMode) KettuIcon.FolderSearch else KettuIcon.Search,
                    size = 16.dp,
                    tint = colors.ink3,
                )
                Box(modifier = Modifier.weight(1f)) {
                    if (query.isEmpty()) {
                        Text(
                            text = if (searchMode == FileSearchMode.Content) {
                                KettuStrings.t("Search inside files…")
                            } else {
                                KettuStrings.t("Filter files or prefix ? for content…")
                            },
                            style = KettuType.facts,
                            color = colors.faint,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = { query = it },
                        singleLine = true,
                        textStyle = KettuType.facts.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (query.isNotEmpty()) {
                    KettuIconView(
                        icon = KettuIcon.Close,
                        size = 15.dp,
                        tint = colors.ink3,
                        modifier = Modifier.clickable { query = "" },
                    )
                }
            }

            KettuSegmentedControl(
                options = listOf(
                    FileSearchMode.Path to KettuStrings.t("Files"),
                    FileSearchMode.Content to KettuStrings.t("Search content"),
                ),
                selected = if (effectiveContentMode) FileSearchMode.Content else FileSearchMode.Path,
                onSelect = { next ->
                    searchMode = next
                    if (next == FileSearchMode.Path && query.startsWith("?")) {
                        query = query.removePrefix("?")
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
        }

        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        // 列表主体
        when {
            loading && fileList == null -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.control)
                }
            }
            loadError != null && fileList == null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
                        SelectionContainer {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(text = KettuStrings.t("Couldn't list the files"), style = KettuType.navTitle, color = colors.ink)
                                Text(text = loadError.orEmpty(), style = KettuType.facts, color = colors.ink3)
                            }
                        }
                        KettuButton(
                            text = KettuStrings.t("Try again"),
                            compact = true,
                            onClick = { scope.launch { loadFiles() } },
                        )
                    }
                }
            }
            effectiveContentMode -> {
                // 全文内容检索结果视图
                when {
                    effectiveContentQuery.length < 2 -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(
                                text = KettuStrings.t("Type at least 2 characters to search file contents."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                    searchingContent -> {
                        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                            CircularProgressIndicator(color = colors.control)
                        }
                    }
                    searchError != null -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            SelectionContainer {
                                Text(text = searchError.orEmpty(), style = KettuType.facts, color = colors.dangerStrong)
                            }
                        }
                    }
                    contentMatches.isEmpty() -> {
                        Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                            Text(
                                text = KettuStrings.t("No matches found"),
                                style = KettuType.body,
                                color = colors.ink3,
                            )
                        }
                    }
                    else -> {
                        LazyColumn(
                            modifier = Modifier.fillMaxSize(),
                            contentPadding = PaddingValues(vertical = 8.dp),
                        ) {
                            if (contentTruncated) {
                                item {
                                    Text(
                                        text = KettuStrings.t("Showing first matches. Refine your query for more."),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                                    )
                                }
                            }
                            items(contentMatches, key = { "${it.path}:${it.line}:${it.text.hashCode()}" }) { match ->
                                ContentMatchRow(
                                    match = match,
                                    query = effectiveContentQuery,
                                    onClick = {
                                        onNavigate(AppRoute.FileViewer(host.id, projectPath, match.path, line = match.line))
                                    },
                                )
                            }
                        }
                    }
                }
            }
            pathMatches != null -> {
                // 路径模糊过滤结果
                if (pathMatches.matches.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Text(text = KettuStrings.t("No matching files"), style = KettuType.body, color = colors.ink3)
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(vertical = 6.dp),
                    ) {
                        items(pathMatches.matches, key = { it.path }) { match ->
                            val status = gitStatusByPath[match.path]
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        onNavigate(AppRoute.FileViewer(host.id, projectPath, match.path, line = null))
                                    }
                                    .padding(horizontal = 16.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(icon = fileIconForPath(match.path), size = 18.dp, tint = colors.ink2)
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = highlightPositions(match.path, match.positions, colors),
                                        style = KettuType.code,
                                        color = colors.ink,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (status != null) {
                                    GitStatusBadge(status = status)
                                }
                            }
                        }
                    }
                }
            }
            else -> {
                // 默认可折叠目录树视图
                if (visibleRows.isEmpty()) {
                    Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                        Text(text = KettuStrings.t("This folder is empty"), style = KettuType.body, color = colors.ink3)
                    }
                } else {
                    LazyColumn(
                        modifier = Modifier.fillMaxSize(),
                        contentPadding = PaddingValues(vertical = 6.dp),
                    ) {
                        if (fileList?.truncated == true) {
                            item(key = "truncated_banner") {
                                Text(
                                    text = KettuStrings.t("Large repository — showing indexed files."),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                                )
                            }
                        }
                        items(visibleRows, key = { it.id }) { row ->
                            val isOpen = row.isFolder && row.path in openFolders
                            val status = if (!row.isFolder) gitStatusByPath[row.path] else null
                            val folderHasChanges = row.isFolder && row.path in dirtyFolders
                            FileTreeRowItem(
                                row = row,
                                isOpen = isOpen,
                                gitStatus = status,
                                folderHasChanges = folderHasChanges,
                                onClick = {
                                    if (row.isFolder) {
                                        openFolders = if (isOpen) openFolders - row.path else openFolders + row.path
                                    } else {
                                        onNavigate(AppRoute.FileViewer(host.id, projectPath, row.path, line = null))
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun FileTreeRowItem(
    row: FileTree.Row,
    isOpen: Boolean,
    gitStatus: ChangeStatus?,
    folderHasChanges: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val indent = (14 + row.depth * 18).dp
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(start = indent, end = 16.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (row.isFolder) {
            KettuIconView(
                icon = if (isOpen) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                size = 13.dp,
                tint = colors.ink3,
            )
            KettuIconView(
                icon = if (isOpen) KettuIcon.FolderOpen else KettuIcon.Folder,
                size = 18.dp,
                tint = colors.folder,
            )
        } else {
            Spacer(Modifier.width(13.dp))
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
private fun ContentMatchRow(
    match: FileMatch,
    query: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val highlighted = remember(match.text, query, colors.isDark) {
        buildAnnotatedString {
            append(match.text.trim())
            if (query.isNotEmpty()) {
                val plain = toString().lowercase(Locale.ROOT)
                val q = query.lowercase(Locale.ROOT)
                var idx = plain.indexOf(q)
                while (idx >= 0) {
                    addStyle(
                        SpanStyle(background = colors.searchMark, fontWeight = FontWeight.SemiBold),
                        idx,
                        idx + q.length,
                    )
                    idx = plain.indexOf(q, idx + q.length)
                }
            }
        }
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 16.dp, vertical = 9.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = match.path,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            KettuTag(
                text = ":${match.line}",
                color = colors.control,
                background = colors.controlTint,
            )
        }
        Text(
            text = highlighted,
            style = KettuType.code,
            color = colors.ink2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
    }
    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 16.dp))
}

// ============================================================================
// 语法高亮文件查看器（FileViewerScreen）
// ============================================================================

/**
 * 项目文件查看器。
 *
 * 使用 `:kettu-kit` 的 `CodeHighlighter` 提供 18 种语言无 JNI 语法高亮、等宽行号、Git 增删左侧色条、
 * 横纵平滑滚动与 `initialLine` 自动定位；Markdown 文件支持「Preview / Source」切换；
 * 同时支持图片媒体文件预览与复制路径 / 复制全文操作。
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
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()

    var content by remember(host.id, projectPath, filePath) { mutableStateOf<FileContent?>(null) }
    var imageBitmap by remember(host.id, projectPath, filePath) { mutableStateOf<ImageBitmap?>(null) }
    var svgMediaText by remember(host.id, projectPath, filePath) { mutableStateOf<String?>(null) }
    var lineMarks by remember(host.id, projectPath, filePath) { mutableStateOf<Map<Int, DiffLine.Kind>>(emptyMap()) }
    var hasGitDiff by remember(host.id, projectPath, filePath) { mutableStateOf(false) }
    var loading by remember(host.id, projectPath, filePath) { mutableStateOf(true) }
    var downloadingFile by remember(host.id, projectPath, filePath) { mutableStateOf(false) }
    var errorText by remember(host.id, projectPath, filePath) { mutableStateOf<String?>(null) }

    fun downloadAndShareFile(preferOpen: Boolean) {
        if (downloadingFile) return
        scope.launch {
            downloadingFile = true
            runCatching {
                val (file, _, mime) = host.client.downloadFileToDir(
                    cacheRoot = context.cacheDir,
                    path = filePath,
                    projectPath = projectPath,
                )
                shareOrOpenExportedFile(context, file, mime, preferOpen = preferOpen)
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Download failed"))
            }
            downloadingFile = false
        }
    }

    val previewKind = remember(filePath) { filePreviewKind(filePath) }
    var showPreview by remember(filePath, initialLine, previewKind) {
        mutableStateOf(
            previewKind != null && initialLine == null && app.preferFilePreview(previewKind),
        )
    }
    var previewFailureReason by remember(host.id, projectPath, filePath) { mutableStateOf<String?>(null) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var viewingImages by remember(host.id, projectPath, filePath) { mutableStateOf<Pair<List<ViewerImage>, Int>?>(null) }

    fun handlePreviewLink(url: String) {
        when (
            val decision = routeLinkTap(
                rawUrl = url,
                projectPath = projectPath,
                relativeToFile = filePath,
                allowOutOfProjectMedia = false,
            )
        ) {
            is LinkTapDecision.OpenProjectFile -> {
                onNavigate(AppRoute.FileViewer(host.id, projectPath, decision.relativePath, decision.line))
            }
            is LinkTapDecision.OpenMediaImage -> {
                val viewerImage = createRemoteMediaViewerImage(
                    host = host,
                    projectPath = projectPath,
                    path = decision.path,
                    title = decision.title,
                    sessionId = null,
                )
                viewingImages = listOf(viewerImage) to 0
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

    suspend fun loadFile() {
        loading = true
        errorText = null
        previewFailureReason = null
        svgMediaText = null
        runCatching {
            val loaded = host.client.readFile(projectPath, filePath)
            content = loaded
            if (loaded is FileContent.Media && loaded.media.kind == MediaKind.IMAGE) {
                val read = runCatching { host.client.readMedia(projectPath, filePath) }.getOrNull()
                if (read is MediaRead.Granted) {
                    if (previewKind == FilePreviewKind.SVG || loaded.media.mimeType.equals("image/svg+xml", ignoreCase = true)) {
                        val decodedSvg = withContext(Dispatchers.Default) {
                            decodeUtf8SvgOrNull(read.bytes)
                        }
                        if (decodedSvg != null) {
                            svgMediaText = decodedSvg
                        }
                    } else {
                        imageBitmap = withContext(Dispatchers.Default) {
                            BitmapFactory.decodeByteArray(read.bytes, 0, read.bytes.size)?.asImageBitmap()
                        }
                    }
                }
            }
            if (loaded is FileContent.Text) {
                // 异步拉取该文件的 Git Diff 以渲染左侧增删色条
                val diff = runCatching { host.client.fileDiff(projectPath, filePath, oldPath = null) }.getOrNull()
                if (diff != null && !diff.binary && !diff.tooLarge && diff.oldText != diff.newText) {
                    val computed = withContext(Dispatchers.Default) {
                        LineDiff.compute(diff.oldText, diff.newText, context = 0)
                    }
                    hasGitDiff = computed.insertions > 0 || computed.deletions > 0
                    val marks = HashMap<Int, DiffLine.Kind>()
                    var lastNewLine = 1
                    for (dl in computed.lines) {
                        when (dl.kind) {
                            DiffLine.Kind.ADDED -> {
                                val ln = dl.newNumber ?: continue
                                marks[ln] = DiffLine.Kind.ADDED
                                lastNewLine = ln
                            }
                            DiffLine.Kind.REMOVED -> {
                                // 将删除点标示在紧邻的新文件行号上
                                marks.putIfAbsent(lastNewLine, DiffLine.Kind.REMOVED)
                            }
                            DiffLine.Kind.CONTEXT -> {
                                dl.newNumber?.let { lastNewLine = it }
                            }
                        }
                    }
                    lineMarks = marks
                }
            }
        }.onFailure { err ->
            errorText = err.message ?: KettuStrings.t("Couldn't open this file")
        }
        loading = false
    }

    LaunchedEffect(host.id, projectPath, filePath) {
        loadFile()
    }

    val fileName = remember(filePath) { FilePath.name(filePath) }
    val folderSubtitle = remember(filePath) { FilePath.folder(filePath).ifEmpty { projectPath.substringAfterLast('/') } }
    val textContent = content as? FileContent.Text
    val mediaContent = content as? FileContent.Media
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

    AllowLandscapeEffect(enabled = isPreviewRendered && previewKind != FilePreviewKind.MARKDOWN)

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
                        KettuIconView(icon = KettuIcon.Download, size = 16.dp, tint = colors.ink)
                    }
                    if (hasGitDiff) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.card)
                                .border(0.5.dp, colors.line, CircleShape)
                                .clickable { onNavigate(AppRoute.DiffViewer(host.id, projectPath, filePath)) },
                            contentAlignment = Alignment.Center,
                        ) {
                            KettuIconView(icon = KettuIcon.GitCompare, size = 16.dp, tint = colors.control)
                        }
                    }
                }
            },
        )

        // Utility bar (copy path, copy all, detected language, size)
        val detectedLang = remember(filePath) { CodeLanguage.fromPath(filePath) }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = detectedLang?.id?.uppercase(Locale.ROOT) ?: FilePath.name(filePath).substringAfterLast('.', "FILE").uppercase(Locale.ROOT),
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
                        clipboard.setText(AnnotatedString(filePath))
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

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.control)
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
                    Column(
                        modifier = Modifier
                            .fillMaxSize()
                            .verticalScroll(rememberScrollState())
                            .padding(16.dp),
                    ) {
                        KettuMarkdown(
                            markdown = effectiveSourceText,
                            onLinkClick = ::handlePreviewLink,
                        )
                    }
                } else if (isPreviewRendered && (previewKind == FilePreviewKind.HTML || previewKind == FilePreviewKind.SVG)) {
                    FilePreviewWebView(
                        kind = previewKind,
                        host = host,
                        projectPath = projectPath,
                        filePath = filePath,
                        sourceText = effectiveSourceText,
                        onNavigateLink = { nav ->
                            when (nav) {
                                is PreviewNavigationDecision.OpenProjectFile -> {
                                    onNavigate(AppRoute.FileViewer(host.id, projectPath, nav.relativePath, null))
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
                            lineMarks = lineMarks,
                            initialLine = initialLine,
                            modifier = Modifier
                                .fillMaxWidth()
                                .weight(1f),
                        )
                    }
                }
            }
            content is FileContent.Media -> {
                val media = (content as FileContent.Media).media
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .background(colors.desk)
                        .padding(16.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (imageBitmap != null) {
                        Image(
                            bitmap = imageBitmap!!,
                            contentDescription = media.name,
                            contentScale = ContentScale.Fit,
                            modifier = Modifier.fillMaxSize(),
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
                                text = if (downloadingFile) KettuStrings.t("Downloading…") else if (KettuStrings.isChinese()) "下载 / 打开" else "Download / Open",
                                compact = true,
                                enabled = !downloadingFile,
                                onClick = { downloadAndShareFile(preferOpen = true) },
                            )
                        }
                    }
                }
            }
            content is FileContent.Binary -> {
                val bin = content as FileContent.Binary
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuIconView(icon = KettuIcon.File, size = 32.dp, tint = colors.faint)
                        Text(text = KettuStrings.t("Binary file"), style = KettuType.navTitle, color = colors.ink)
                        Text(text = formatByteSize(bin.size), style = KettuType.facts, color = colors.ink3)
                        KettuButton(
                            text = if (downloadingFile) KettuStrings.t("Downloading…") else if (KettuStrings.isChinese()) "下载 / 打开" else "Download / Open",
                            compact = true,
                            enabled = !downloadingFile,
                            onClick = { downloadAndShareFile(preferOpen = true) },
                        )
                    }
                }
            }
            content is FileContent.TooLarge -> {
                val large = content as FileContent.TooLarge
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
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
                            text = if (downloadingFile) KettuStrings.t("Downloading…") else if (KettuStrings.isChinese()) "下载文件" else "Download file",
                            compact = true,
                            enabled = !downloadingFile,
                            onClick = { downloadAndShareFile(preferOpen = false) },
                        )
                    }
                }
            }
            else -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("Unsupported file format"), style = KettuType.body, color = colors.ink3)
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
 * 带行号、Git 增删色条、横纵滚动与初始行定位的多语言高亮源码视图。
 */
@Composable
private fun HighlightedCodeScroller(
    code: String,
    language: CodeLanguage?,
    lineMarks: Map<Int, DiffLine.Kind>,
    initialLine: Int?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val listState = rememberLazyListState()
    val hScroll = rememberScrollState()

    val highlightedLines = remember(code, language, colors.isDark) {
        buildHighlightedLines(code, language, colors)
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
            contentPadding = PaddingValues(vertical = 10.dp),
        ) {
            itemsIndexed(highlightedLines, key = { idx, _ -> idx }) { idx, lineText ->
                val lineNumber = idx + 1
                val isTarget = initialLine == lineNumber
                val mark = lineMarks[lineNumber]
                val rowBg = when {
                    isTarget -> colors.searchMark.copy(alpha = 0.28f)
                    mark == DiffLine.Kind.ADDED -> colors.diffAdd.copy(alpha = 0.45f)
                    else -> Color.Transparent
                }
                Row(
                    modifier = Modifier
                        .background(rowBg)
                        .padding(end = 20.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    // Git 增删左侧色条
                    Box(
                        modifier = Modifier
                            .width(3.dp)
                            .height(20.dp)
                            .background(
                                when (mark) {
                                    DiffLine.Kind.ADDED -> colors.added
                                    DiffLine.Kind.REMOVED -> colors.removed
                                    else -> Color.Transparent
                                },
                            ),
                    )
                    // 等宽行号
                    Text(
                        text = lineNumber.toString().padStart(gutterDigits, ' '),
                        style = KettuType.code,
                        color = if (isTarget) colors.control else colors.faint,
                        textAlign = TextAlign.End,
                        modifier = Modifier.padding(start = 8.dp, end = 12.dp),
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
// 语法高亮逐行拆分与通用样式映射（供 Files / Changes 共用）
// ============================================================================

/** 将整段源码经 `CodeHighlighter` 高亮后按行切分为逐行 `AnnotatedString`（保证多行注释/字符串跨行准确）。 */
internal fun buildHighlightedLines(
    code: String,
    language: CodeLanguage?,
    colors: KettuColors,
): List<AnnotatedString> {
    val normalized = code.replace("\r\n", "\n").replace('\r', '\n')
    val spans = CodeHighlighter.highlight(normalized, language)
    val rawLines = TextLines.split(normalized)
    if (rawLines.isEmpty()) return listOf(AnnotatedString(""))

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
                    addStyle(highlightSpanStyle(sp.type, colors), s, e)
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

/** 对整段代码块执行语法高亮并返回单个 `AnnotatedString`（供 Markdown 代码块卡片复用）。 */
internal fun highlightCodeBlock(
    code: String,
    language: CodeLanguage?,
    colors: KettuColors,
): AnnotatedString {
    if (code.isEmpty() || language == null) return AnnotatedString(code)
    val spans: List<HighlightSpan> = CodeHighlighter.highlight(code, language)
    if (spans.isEmpty()) return AnnotatedString(code)
    return buildAnnotatedString {
        append(code)
        for (sp in spans) {
            val s = sp.start.coerceIn(0, code.length)
            val e = sp.end.coerceIn(0, code.length)
            if (e > s) addStyle(highlightSpanStyle(sp.type, colors), s, e)
        }
    }
}

/** 对单行代码快速执行语法高亮（用于 Diff 查看器或日志片段）。 */
internal fun highlightSingleLine(
    line: String,
    language: CodeLanguage?,
    colors: KettuColors,
): AnnotatedString {
    if (line.isEmpty() || language == null) return AnnotatedString(line)
    val spans: List<HighlightSpan> = CodeHighlighter.highlight(line, language)
    return buildAnnotatedString {
        append(line)
        for (sp in spans) {
            val s = sp.start.coerceIn(0, line.length)
            val e = sp.end.coerceIn(0, line.length)
            if (e > s) addStyle(highlightSpanStyle(sp.type, colors), s, e)
        }
    }
}

private fun highlightSpanStyle(type: HighlightTokenType, colors: KettuColors): SpanStyle {
    val isDark = colors.isDark
    return when (type) {
        HighlightTokenType.KEYWORD -> SpanStyle(
            color = if (isDark) Color(0xFFFF7B72) else Color(0xFFCF222E),
            fontWeight = FontWeight.Medium,
        )
        HighlightTokenType.TYPE -> SpanStyle(
            color = if (isDark) Color(0xFFFFA657) else Color(0xFF953800),
        )
        HighlightTokenType.STRING -> SpanStyle(
            color = if (isDark) Color(0xFFA5D6FF) else Color(0xFF0A3069),
        )
        HighlightTokenType.NUMBER -> SpanStyle(
            color = if (isDark) Color(0xFF79C0FF) else Color(0xFF0550AE),
        )
        HighlightTokenType.COMMENT -> SpanStyle(
            color = if (isDark) Color(0xFF8B949E) else Color(0xFF6E7781),
            fontStyle = FontStyle.Italic,
        )
        HighlightTokenType.FUNCTION -> SpanStyle(
            color = if (isDark) Color(0xFFD2A8FF) else Color(0xFF8250DF),
        )
        HighlightTokenType.PROPERTY -> SpanStyle(
            color = if (isDark) Color(0xFF79C0FF) else Color(0xFF0550AE),
        )
        HighlightTokenType.OPERATOR -> SpanStyle(
            color = if (isDark) Color(0xFFFF7B72) else Color(0xFFCF222E),
        )
        HighlightTokenType.PUNCTUATION -> SpanStyle(color = colors.ink2)
        HighlightTokenType.TAG -> SpanStyle(
            color = if (isDark) Color(0xFF7EE787) else Color(0xFF116329),
        )
        HighlightTokenType.ATTR -> SpanStyle(
            color = if (isDark) Color(0xFFD2A8FF) else Color(0xFF8250DF),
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

private fun fileIconForPath(path: String): KettuIcon {
    val lower = path.lowercase(Locale.ROOT)
    return when {
        FilePath.isImage(path) -> KettuIcon.Image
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
