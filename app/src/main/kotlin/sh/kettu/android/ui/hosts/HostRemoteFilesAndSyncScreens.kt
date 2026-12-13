package cn.sparkon.tutti.ui.hosts

import android.content.Context
import android.content.Intent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.settings.formatByteSize
import cn.sparkon.tutti.ui.settings.formatPlanStorage
import sh.kettu.kit.client.approveSyncKeyHandoff
import sh.kettu.kit.client.archiveFiles
import sh.kettu.kit.client.downloadFileToDir
import sh.kettu.kit.client.fsDelete
import sh.kettu.kit.client.fsListDir
import sh.kettu.kit.client.fsMkdir
import sh.kettu.kit.client.fsRead
import sh.kettu.kit.client.fsRoots
import sh.kettu.kit.client.rejectSyncKeyHandoff
import sh.kettu.kit.client.requestSyncKeyHandoff
import sh.kettu.kit.client.resolveSyncGateItems
import sh.kettu.kit.client.setSyncAutoTrustHandoff
import sh.kettu.kit.client.setSyncBackend
import sh.kettu.kit.client.setSyncDomain
import sh.kettu.kit.client.setSyncEnabled
import sh.kettu.kit.client.setSyncRequireExecutableGate
import sh.kettu.kit.client.syncNow
import sh.kettu.kit.client.syncStatus
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.HostConfigSyncState
import sh.kettu.kit.model.HostFsEntry
import sh.kettu.kit.model.HostFsListDirResult
import sh.kettu.kit.model.HostFsRoot
import sh.kettu.kit.model.HostSyncKeyHandoffRequest
import sh.kettu.kit.model.HostSyncPendingApproval
import java.io.File
import java.util.UUID

// ============================================================================
// 通用文件导出/分享辅助 + 主机全盘文件浏览页 + E2EE 云同步管理页
// ============================================================================

/** 通过系统分享或外部应用打开下载好的本地临时文件。 */
internal fun shareOrOpenExportedFile(
    context: Context,
    file: File,
    mimeType: String? = null,
    preferOpen: Boolean = false,
) {
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val resolvedMime = mimeType?.takeIf { it.isNotBlank() } ?: "*/*"
    if (preferOpen && resolvedMime != "application/octet-stream" && resolvedMime != "*/*") {
        val viewIntent = Intent(Intent.ACTION_VIEW).apply {
            setDataAndType(uri, resolvedMime)
            addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION or Intent.FLAG_ACTIVITY_NEW_TASK)
        }
        val opened = runCatching {
            context.startActivity(Intent.createChooser(viewIntent, file.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK))
        }.isSuccess
        if (opened) return
    }
    val sendIntent = Intent(Intent.ACTION_SEND).apply {
        type = resolvedMime
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_TITLE, file.name)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(
        Intent.createChooser(sendIntent, file.name).addFlags(Intent.FLAG_ACTIVITY_NEW_TASK),
    )
}

/** 将 ZIP 字节写入应用缓存目录并唤起系统分享/保存。 */
internal suspend fun shareArchiveBytes(
    context: Context,
    filename: String,
    bytes: ByteArray,
) {
    val safeName = filename.replace('/', '_').replace('\\', '_').ifBlank { "archive.zip" }
    val outFile = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "kettu-zip-${UUID.randomUUID()}").apply { mkdirs() }
        File(dir, safeName).apply { writeBytes(bytes) }
    }
    shareOrOpenExportedFile(context, outFile, mimeType = "application/zip", preferOpen = false)
}

@Composable
internal fun HostFileBrowserScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()

    var roots by remember { mutableStateOf<List<HostFsRoot>>(emptyList()) }
    var currentDir by remember { mutableStateOf<HostFsListDirResult?>(null) }
    var includeHidden by remember { mutableStateOf(false) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    var viewingTextFile by remember { mutableStateOf<Pair<String, String>?>(null) }
    var showNewFolderDialog by remember { mutableStateOf(false) }
    var newFolderName by remember { mutableStateOf("") }
    var pendingDelete by remember { mutableStateOf<HostFsEntry?>(null) }

    suspend fun openDir(path: String) {
        loading = true
        error = null
        runCatching {
            currentDir = host.client.fsListDir(path, includeHidden = includeHidden)
        }.onFailure { error = it.message ?: KettuStrings.t("Could not open folder") }
        loading = false
    }

    suspend fun loadRoots() {
        loading = true
        error = null
        runCatching {
            val res = host.client.fsRoots()
            roots = res.roots
            val first = res.roots.firstOrNull()
            if (first != null && currentDir == null) {
                currentDir = host.client.fsListDir(first.path, includeHidden = includeHidden)
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Host file browsing is not supported by this host.") }
        loading = false
    }

    LaunchedEffect(host.id) { loadRoots() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = if (KettuStrings.isChinese()) "主机文件" else "Host files",
            subtitle = currentDir?.path ?: hostUi.name,
            subtitlePlatform = if (currentDir?.path == null) hostUi.platform else null,
            onBack = {
                val parent = currentDir?.parent
                if (parent != null) {
                    scope.launch { openDir(parent) }
                } else {
                    onBack()
                }
            },
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .clickable(enabled = !busy && currentDir != null) {
                                includeHidden = !includeHidden
                                currentDir?.path?.let { p -> scope.launch { openDir(p) } }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = if (includeHidden) KettuIcon.Eye else KettuIcon.EyeOff,
                            size = 16.dp,
                            tint = colors.ink,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .clickable(enabled = !busy && currentDir != null) {
                                newFolderName = ""
                                showNewFolderDialog = true
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.FolderAdd, size = 16.dp, tint = colors.ink)
                    }
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (roots.isNotEmpty()) {
                item {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        roots.take(4).forEach { root ->
                            val selected = currentDir?.path == root.path
                            Text(
                                text = root.label,
                                style = KettuType.tag.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
                                color = if (selected) colors.primaryInk else colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(if (selected) colors.primaryBg else colors.card)
                                    .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
                                    .clickable { scope.launch { openDir(root.path) } }
                                    .padding(horizontal = 10.dp, vertical = 6.dp),
                            )
                        }
                    }
                }
            }

            if (loading) {
                item {
                    Box(modifier = Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 18.dp, color = colors.control)
                    }
                }
            } else {
                val entries = currentDir?.entries.orEmpty()
                if (entries.isEmpty()) {
                    item {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = if (KettuStrings.isChinese()) "当前目录为空" else "Empty folder",
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                } else {
                    items(entries, key = { it.path }) { entry ->
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            padding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
                        ) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !busy) {
                                        if (entry.isDirectory) {
                                            scope.launch { openDir(entry.path) }
                                        } else {
                                            scope.launch {
                                                busy = true
                                                error = null
                                                runCatching {
                                                    when (val content = host.client.fsRead(entry.path)) {
                                                        is FileContent.Text -> viewingTextFile = entry.name to content.text
                                                        else -> {
                                                            val (file, _, mime) = host.client.downloadFileToDir(
                                                                cacheRoot = context.cacheDir,
                                                                path = entry.path,
                                                            )
                                                            shareOrOpenExportedFile(context, file, mime, preferOpen = true)
                                                        }
                                                    }
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        }
                                    },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(
                                    icon = if (entry.isDirectory) KettuIcon.Folder else KettuIcon.File,
                                    size = 18.dp,
                                    tint = if (entry.isDirectory) colors.primaryInk else colors.ink3,
                                )
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = entry.name,
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (!entry.isDirectory) {
                                        Text(
                                            text = formatByteSize(entry.size),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                }
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(enabled = !busy) {
                                            scope.launch {
                                                busy = true
                                                error = null
                                                runCatching {
                                                    if (entry.isDirectory) {
                                                        val zip = host.client.archiveFiles(
                                                            paths = listOf(entry.path),
                                                            filename = "${entry.name}.zip",
                                                        )
                                                        shareArchiveBytes(context, zip.filename, zip.bytes)
                                                    } else {
                                                        val (file, _, mime) = host.client.downloadFileToDir(
                                                            cacheRoot = context.cacheDir,
                                                            path = entry.path,
                                                        )
                                                        shareOrOpenExportedFile(context, file, mime, preferOpen = false)
                                                    }
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = if (entry.isDirectory) KettuIcon.Archive else KettuIcon.Download,
                                        size = 16.dp,
                                        tint = colors.ink2,
                                    )
                                }
                                Box(
                                    modifier = Modifier
                                        .size(32.dp)
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(enabled = !busy) { pendingDelete = entry },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(icon = KettuIcon.Trash, size = 15.dp, tint = colors.danger)
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    viewingTextFile?.let { (name, text) ->
        AlertDialog(
            onDismissRequest = { viewingTextFile = null },
            title = { Text(text = name, maxLines = 1, overflow = TextOverflow.Ellipsis) },
            text = {
                SelectionContainer {
                    Text(
                        text = text.take(12_000),
                        style = KettuType.facts,
                        color = colors.ink,
                        modifier = Modifier.verticalScroll(rememberScrollState()),
                    )
                }
            },
            confirmButton = {
                TextButton(onClick = { viewingTextFile = null }) {
                    Text(KettuStrings.t("Done"))
                }
            },
        )
    }

    if (showNewFolderDialog) {
        AlertDialog(
            onDismissRequest = { showNewFolderDialog = false },
            title = { Text(if (KettuStrings.isChinese()) "新建文件夹" else "New folder") },
            text = {
                OutlinedTextField(
                    value = newFolderName,
                    onValueChange = { newFolderName = it },
                    singleLine = true,
                    placeholder = { Text(if (KettuStrings.isChinese()) "文件夹名称" else "Folder name") },
                )
            },
            confirmButton = {
                TextButton(
                    enabled = newFolderName.trim().isNotEmpty() && !busy,
                    onClick = {
                        val base = currentDir?.path ?: return@TextButton
                        val name = newFolderName.trim()
                        showNewFolderDialog = false
                        scope.launch {
                            busy = true
                            runCatching {
                                val sep = if (base.contains('\\')) '\\' else '/'
                                val nextPath = base.trimEnd('/', '\\') + sep + name
                                host.client.fsMkdir(nextPath)
                                openDir(base)
                            }.onFailure { error = it.message }
                            busy = false
                        }
                    },
                ) {
                    Text(if (KettuStrings.isChinese()) "创建" else "Create")
                }
            },
            dismissButton = {
                TextButton(onClick = { showNewFolderDialog = false }) {
                    Text(KettuStrings.t("Cancel"))
                }
            },
        )
    }

    pendingDelete?.let { entry ->
        AlertDialog(
            onDismissRequest = { pendingDelete = null },
            title = { Text(if (KettuStrings.isChinese()) "删除 ${entry.name}？" else "Delete ${entry.name}?") },
            text = {
                Text(
                    if (KettuStrings.isChinese()) "可用时会移入主机回收站。" else "Moves this item to Trash on the host when available.",
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val dirPath = currentDir?.path
                        pendingDelete = null
                        scope.launch {
                            busy = true
                            runCatching {
                                host.client.fsDelete(entry.path, trash = true)
                                if (dirPath != null) openDir(dirPath)
                            }.onFailure { error = it.message }
                            busy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.danger)
                }
            },
            dismissButton = {
                TextButton(onClick = { pendingDelete = null }) {
                    Text(KettuStrings.t("Cancel"))
                }
            },
        )
    }
}

private val CORE_SYNC_DOMAIN_KEYS: List<Pair<String, () -> String>> = listOf(
    "settings" to { KettuStrings.t("Settings & preferences") },
    "themes" to { KettuStrings.t("Themes") },
    "skills" to { KettuStrings.t("Skills") },
    "mcp" to { KettuStrings.t("MCP servers") },
    "workflows" to { KettuStrings.t("Workflows") },
    "commands-roles" to { KettuStrings.t("Slash commands & roles") },
    "plugins" to { KettuStrings.t("Plugins") },
    "memory" to { KettuStrings.t("Memory (global, project & bot)") },
    "secrets" to { KettuStrings.t("Credentials vault (E2EE)") },
    "hosts-network" to { KettuStrings.t("Hosts & relay preferences") },
    "tasks-board" to { KettuStrings.t("Projects & scripts metadata") },
    "client-prefs" to { KettuStrings.t("Cross-platform UI preferences") },
)

private val OPTIONAL_SYNC_DOMAIN_KEYS: List<Pair<String, () -> String>> = listOf(
    "botPersonas" to { KettuStrings.t("Bot personas") },
    "routines" to { KettuStrings.t("Routines templates") },
    "sshBookmarks" to { KettuStrings.t("SSH server bookmarks") },
    "modelProviders" to { KettuStrings.t("Model providers") },
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HostCloudSyncScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current

    var sync by remember(host.id) { mutableStateOf<HostConfigSyncState?>(null) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var busy by remember(host.id) { mutableStateOf(false) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var showApproveSheet by remember { mutableStateOf(false) }
    var showKeyHandoffSheet by remember { mutableStateOf(false) }
    var showPeerPicker by remember { mutableStateOf(false) }

    suspend fun reload() {
        loading = sync == null
        error = null
        runCatching {
            sync = host.client.syncStatus()
        }.onFailure { error = it.message ?: KettuStrings.t("Cloud Sync is not supported by this host.") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val ev = HostAdminEvent.fromJson(obj)
            if (ev is HostAdminEvent.SyncChanged) {
                sync = ev.state
            }
        }
    }

    fun mutate(block: suspend () -> HostConfigSyncState) {
        scope.launch {
            busy = true
            error = null
            runCatching { sync = block() }
                .onFailure { error = it.message }
            busy = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Cloud sync"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                if (busy || sync?.status == "syncing") {
                    Box(modifier = Modifier.size(38.dp), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 14.dp, color = colors.control)
                    }
                } else {
                    KettuButton(
                        text = KettuStrings.t("Sync now"),
                        compact = true,
                        enabled = !busy && sync?.enabled == true && sync?.keyInitialized == true,
                        onClick = { mutate { host.client.syncNow() } },
                    )
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading && sync == null) {
                item {
                    Box(modifier = Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        DotMatrix(size = 18.dp, color = colors.control)
                    }
                }
            } else if (sync != null) {
                val st = sync!!

                // 1. Status & master toggle
                item(key = "sync_status") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        if (st.keyInitialized) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = KettuStrings.t("End-to-end encrypted cloud sync"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = syncStatusSummary(st),
                                        style = KettuType.facts,
                                        color = if (st.status == "error") colors.dangerStrong else colors.ink3,
                                    )
                                }
                                KettuSwitch(
                                    checked = st.enabled,
                                    enabled = !busy,
                                    onCheckedChange = { on -> mutate { host.client.setSyncEnabled(on) } },
                                )
                            }
                            if (!st.error.isNullOrBlank()) {
                                Spacer(Modifier.height(8.dp))
                                HostBanner(text = st.error!!, tone = "danger")
                            }
                        } else {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    text = KettuStrings.tf("Master key not initialized on %@", hostUi.name),
                                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.tf(
                                        "Initialize end-to-end encrypted Cloud sync on %@ in Settings › Cloud sync, or transfer the key from an online paired computer.",
                                        hostUi.name,
                                    ),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                if (st.onlinePeers.isNotEmpty()) {
                                    KettuButton(
                                        text = KettuStrings.t("Transfer key from paired computer"),
                                        icon = KettuIcon.Key,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = {
                                            if (st.onlinePeers.size > 1) {
                                                showPeerPicker = true
                                            } else {
                                                mutate {
                                                    host.client.requestSyncKeyHandoff(st.onlinePeers.firstOrNull()?.hostId).also {
                                                        app.showToast(KettuStrings.t("Key transfer requested"))
                                                    }
                                                }
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // 2. Pending approvals (executable gate, 6-digit SAS key handoff, conflicts)
                if (st.pendingAttentionCount > 0) {
                    item(key = "sync_pending") {
                        KettuSectionHeader(title = KettuStrings.t("Needs review"), count = st.pendingAttentionCount)
                        Spacer(Modifier.height(4.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            st.activeHandoff?.let { handoff ->
                                HostBanner(
                                    title = KettuStrings.t("Verify encryption key transfer"),
                                    text = KettuStrings.tf(
                                        "%@ requested your sync key (%@). Compare code %@ before approving.",
                                        handoff.peerDeviceName,
                                        handoff.viaLabel.ifBlank { "Relay" },
                                        formatSasCode(handoff.sasCode),
                                    ),
                                    icon = KettuIcon.Key,
                                    tone = "warn",
                                    actionLabel = KettuStrings.t("Verify"),
                                    onAction = { showKeyHandoffSheet = true },
                                )
                            }

                            if (st.activePendingApprovals.isNotEmpty()) {
                                HostBanner(
                                    title = KettuStrings.tf("%lld executable items awaiting approval", st.activePendingApprovals.size),
                                    text = KettuStrings.t("Synced MCP servers, workflows, or native plugins stay paused until approved."),
                                    icon = KettuIcon.Shield,
                                    tone = "warn",
                                    actionLabel = KettuStrings.t("Review"),
                                    onAction = { showApproveSheet = true },
                                )
                            }

                            if (st.conflicts.isNotEmpty()) {
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    Text(
                                        text = KettuStrings.tf("%lld sync conflicts", st.conflicts.size),
                                        style = KettuType.rowTitle,
                                        color = colors.warning,
                                    )
                                    st.conflicts.take(5).forEach { conflict ->
                                        Spacer(Modifier.height(6.dp))
                                        Text(
                                            text = "${conflict.title} · ${conflict.domain}",
                                            style = KettuType.facts,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = "${conflict.localDeviceName} vs ${conflict.remoteDeviceName}",
                                            style = KettuType.tag,
                                            color = colors.ink3,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 3. Encrypted Vault Storage & Key Fingerprint
                item(key = "sync_vault_storage") {
                    KettuSectionHeader(title = KettuStrings.t("Encrypted vault"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val quota = st.quotaBytes?.takeIf { it > 0L }
                        if (quota != null) {
                            val fraction = (st.usedBytes.toFloat() / quota.toFloat()).coerceIn(0f, 1f)
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(text = KettuStrings.t("Cloud storage"), style = KettuType.rowTitle, color = colors.ink)
                                Text(text = formatPlanStorage(st.usedBytes, quota), style = KettuType.facts, color = colors.ink2)
                            }
                            Spacer(Modifier.height(6.dp))
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(6.dp)
                                    .clip(RoundedCornerShape(999.dp))
                                    .background(colors.ringTrack),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth(fraction.coerceAtLeast(if (st.usedBytes > 0L) 0.03f else 0f))
                                        .height(6.dp)
                                        .clip(RoundedCornerShape(999.dp))
                                        .background(if (fraction >= 0.9f) colors.limitBad else colors.limitOk),
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuTag(text = KettuStrings.tf("%lld objects", st.objectCount), color = colors.ink2, background = colors.subtle)
                            KettuTag(text = KettuStrings.tf("%lld domains", st.syncedDomainCount), color = colors.ink2, background = colors.subtle)
                            if (st.vaultGeneration > 0) {
                                KettuTag(text = "v${st.vaultGeneration}", color = colors.ink2, background = colors.subtle)
                            }
                        }
                        st.keyFingerprint?.takeIf { it.isNotBlank() }?.let { fp ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        clipboard.setText(AnnotatedString(fp))
                                        app.showToast(KettuStrings.t("Copied"))
                                    },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(text = KettuStrings.t("Key fingerprint"), style = KettuType.facts, color = colors.ink3)
                                    Text(text = fp, style = KettuType.code.copy(fontSize = 12.sp), color = colors.ink)
                                }
                                KettuIconView(icon = KettuIcon.Copy, size = 15.dp, tint = colors.ink3)
                            }
                        }
                    }
                }

                // 4. Storage backend selector
                if (st.availableBackends.isNotEmpty()) {
                    item(key = "sync_backends") {
                        KettuSectionHeader(title = KettuStrings.t("Storage backend"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            st.availableBackends.forEachIndexed { idx, opt ->
                                if (idx > 0) HostCardDivider()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = !busy) { mutate { host.client.setSyncBackend(opt.id) } }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = opt.name.ifBlank { opt.id }, style = KettuType.rowTitle, color = colors.ink)
                                        opt.description?.takeIf { it.isNotBlank() }?.let { d ->
                                            Text(text = d, style = KettuType.facts, color = colors.ink3)
                                        }
                                    }
                                    if (st.backendId == opt.id) {
                                        KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.control)
                                    }
                                }
                            }
                        }
                    }
                }

                // 5. Security & Trust toggles
                item(key = "sync_trust") {
                    KettuSectionHeader(title = KettuStrings.t("Security & trust"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Auto-trust paired key transfer"),
                            subtitle = KettuStrings.t("Allow already paired computers on your account to request the sync key seamlessly"),
                            checked = st.effectiveAutoTrustHandoff,
                            enabled = !busy,
                            onCheckedChange = { on -> mutate { host.client.setSyncAutoTrustHandoff(on) } },
                        )
                        Spacer(Modifier.height(10.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        HostSwitchRow(
                            title = KettuStrings.t("Require approval for executable configs"),
                            subtitle = KettuStrings.t("Pause newly synced MCP commands, native plugins, and workflows until reviewed"),
                            checked = st.effectiveRequireExecutableGate,
                            enabled = !busy,
                            onCheckedChange = { on -> mutate { host.client.setSyncRequireExecutableGate(on) } },
                        )
                    }
                }

                // 6. Synced domains (core + optional, including Memory)
                if (st.keyInitialized) {
                    item(key = "sync_core_domains") {
                        val knownCore = CORE_SYNC_DOMAIN_KEYS.map { (k, fn) -> k to fn() }
                        val extraCore = st.coreDomains.keys
                            .filter { k -> knownCore.none { it.first == k } }
                            .map { it to it }
                        val allCore = knownCore + extraCore

                        KettuSectionHeader(title = KettuStrings.t("Synced domains"), count = allCore.count { st.coreDomains[it.first] == true })
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            allCore.forEachIndexed { idx, (key, label) ->
                                if (idx > 0) HostCardDivider()
                                val checked = st.coreDomains[key] ?: false
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text(text = label, style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.weight(1f))
                                    KettuSwitch(
                                        checked = checked,
                                        enabled = !busy && st.enabled,
                                        onCheckedChange = { on -> mutate { host.client.setSyncDomain(key, on) } },
                                    )
                                }
                            }
                        }
                    }

                    item(key = "sync_optional_domains") {
                        val knownOpt = OPTIONAL_SYNC_DOMAIN_KEYS.map { (k, fn) -> k to fn() }
                        val extraOpt = st.optionalDomains.keys
                            .filter { k -> knownOpt.none { it.first == k } }
                            .map { it to it }
                        val allOpt = knownOpt + extraOpt

                        KettuSectionHeader(title = KettuStrings.t("Optional domains"), count = allOpt.count { st.optionalDomains[it.first] == true })
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            allOpt.forEachIndexed { idx, (key, label) ->
                                if (idx > 0) HostCardDivider()
                                val checked = st.optionalDomains[key] ?: false
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 14.dp, vertical = 10.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text(text = label, style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.weight(1f))
                                    KettuSwitch(
                                        checked = checked,
                                        enabled = !busy && st.enabled,
                                        onCheckedChange = { on -> mutate { host.client.setSyncDomain(key, on) } },
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }

    // Executable config approval sheet
    if (showApproveSheet && sync != null) {
        SyncApproveExecutableSheet(
            hostName = hostUi.name,
            items = sync!!.activePendingApprovals,
            onResolve = { approveIds, rejectIds ->
                showApproveSheet = false
                mutate {
                    host.client.resolveSyncGateItems(approveIds = approveIds, rejectIds = rejectIds).also {
                        app.showToast(KettuStrings.t("Sync items updated"))
                    }
                }
            },
            onDismiss = { showApproveSheet = false },
        )
    }

    // 6-digit SAS key transfer verification sheet
    val activeHandoff = sync?.activeHandoff
    if (showKeyHandoffSheet && activeHandoff != null) {
        SyncKeyHandoffVerifySheet(
            hostName = hostUi.name,
            handoff = activeHandoff,
            onApprove = {
                showKeyHandoffSheet = false
                mutate {
                    host.client.approveSyncKeyHandoff(activeHandoff.requestId).also {
                        app.showToast(KettuStrings.t("Key transfer approved"))
                    }
                }
            },
            onReject = {
                showKeyHandoffSheet = false
                mutate {
                    host.client.rejectSyncKeyHandoff(activeHandoff.requestId).also {
                        app.showToast(KettuStrings.t("Key transfer rejected"))
                    }
                }
            },
            onDismiss = { showKeyHandoffSheet = false },
        )
    }

    // Peer picker for requesting key handoff when multiple peers are online
    if (showPeerPicker && sync != null) {
        AlertDialog(
            onDismissRequest = { showPeerPicker = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Choose source computer"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    sync!!.onlinePeers.forEach { peer ->
                        KettuButton(
                            text = peer.name.ifBlank { peer.hostId },
                            style = KettuButtonStyle.Subtle,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                showPeerPicker = false
                                mutate {
                                    host.client.requestSyncKeyHandoff(peer.hostId).also {
                                        app.showToast(KettuStrings.t("Key transfer requested"))
                                    }
                                }
                            },
                        )
                    }
                }
            },
            confirmButton = {},
            dismissButton = {
                TextButton(onClick = { showPeerPicker = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SyncApproveExecutableSheet(
    hostName: String,
    items: List<HostSyncPendingApproval>,
    onResolve: (approveIds: List<String>, rejectIds: List<String>) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var selectedIds by remember(items) { mutableStateOf(items.map { it.id }.toSet()) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 22.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.t("Approve synced executables"), style = KettuType.navTitle, color = colors.ink)
            Text(
                text = KettuStrings.tf("Review executable items synced to %@ before they are allowed to run.", hostName),
                style = KettuType.facts,
                color = colors.ink3,
            )
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                items.forEach { item ->
                    val checked = item.id in selectedIds
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(text = item.summary.ifBlank { item.itemId }, style = KettuType.rowTitle, color = colors.ink)
                                Text(text = "${item.kind} · ${item.domain}", style = KettuType.tag, color = colors.ink3)
                            }
                            KettuSwitch(
                                checked = checked,
                                onCheckedChange = { on ->
                                    selectedIds = if (on) selectedIds + item.id else selectedIds - item.id
                                },
                            )
                        }
                        item.fullCommandLine?.let { cmd ->
                            Spacer(Modifier.height(6.dp))
                            SelectionContainer {
                                Text(
                                    text = cmd,
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.ink2,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clip(RoundedCornerShape(8.dp))
                                        .background(colors.codeBlock)
                                        .padding(8.dp),
                                )
                            }
                        }
                    }
                }
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                KettuButton(
                    text = KettuStrings.t("Reject all"),
                    style = KettuButtonStyle.Danger,
                    modifier = Modifier.weight(1f),
                    onClick = { onResolve(emptyList(), items.map { it.id }) },
                )
                KettuButton(
                    text = KettuStrings.t("Approve selected"),
                    enabled = selectedIds.isNotEmpty(),
                    modifier = Modifier.weight(1f),
                    onClick = {
                        val approve = items.filter { it.id in selectedIds }.map { it.id }
                        val reject = items.filter { it.id !in selectedIds }.map { it.id }
                        onResolve(approve, reject)
                    },
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SyncKeyHandoffVerifySheet(
    hostName: String,
    handoff: HostSyncKeyHandoffRequest,
    onApprove: () -> Unit,
    onReject: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 18.dp)
                .padding(bottom = 24.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.t("Verify encryption key transfer"), style = KettuType.navTitle, color = colors.ink)
            Text(
                text = KettuStrings.tf(
                    "Confirm that %@ and %@ both show the exact 6-digit code below before sending your Cloud Sync master key.",
                    hostName,
                    handoff.peerDeviceName,
                ),
                style = KettuType.facts,
                color = colors.ink2,
            )
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(14.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(14.dp))
                    .padding(vertical = 18.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = formatSasCode(handoff.sasCode),
                    style = KettuType.mono.copy(fontSize = 28.sp, fontWeight = FontWeight.SemiBold, letterSpacing = 4.sp),
                    color = colors.ink,
                )
            }
            if (handoff.viaLabel.isNotBlank()) {
                Text(
                    text = KettuStrings.tf("Channel: %@", handoff.viaLabel),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                KettuButton(
                    text = KettuStrings.t("Reject"),
                    style = KettuButtonStyle.Danger,
                    modifier = Modifier.weight(1f),
                    onClick = onReject,
                )
                KettuButton(
                    text = KettuStrings.t("Approve"),
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.weight(1f),
                    onClick = onApprove,
                )
            }
        }
    }
}

private fun formatSasCode(raw: String): String {
    val digits = raw.filter { !it.isWhitespace() }
    return if (digits.length == 6) "${digits.substring(0, 3)} ${digits.substring(3)}" else raw
}

private fun syncStatusSummary(st: HostConfigSyncState): String = when (st.status) {
    "syncing" -> KettuStrings.t("Syncing…")
    "error" -> st.error ?: KettuStrings.t("Sync error")
    "disabled" -> KettuStrings.t("Off")
    else -> if (st.enabled) {
        if (st.relayPushEnabled) KettuStrings.t("Synced · Live push active") else KettuStrings.t("Synced")
    } else {
        KettuStrings.t("Off")
    }
}
