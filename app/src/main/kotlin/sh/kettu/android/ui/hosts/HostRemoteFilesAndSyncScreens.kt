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
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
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
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.settings.formatByteSize
import cn.sparkon.tutti.ui.settings.formatPlanStorage
import sh.kettu.kit.client.archiveFiles
import sh.kettu.kit.client.downloadFileToDir
import sh.kettu.kit.client.fsDelete
import sh.kettu.kit.client.fsListDir
import sh.kettu.kit.client.fsMkdir
import sh.kettu.kit.client.fsRead
import sh.kettu.kit.client.fsRoots
import sh.kettu.kit.client.syncRequestKeyHandoff
import sh.kettu.kit.client.syncSetAutoTrustPairedKeyHandoff
import sh.kettu.kit.client.syncSetBackend
import sh.kettu.kit.client.syncSetDomains
import sh.kettu.kit.client.syncSetEnabled
import sh.kettu.kit.client.syncSetRequireExecutableGate
import sh.kettu.kit.client.syncState
import sh.kettu.kit.client.syncTrigger
import sh.kettu.kit.model.FileContent
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.HostConfigSyncState
import sh.kettu.kit.model.HostFsEntry
import sh.kettu.kit.model.HostFsListDirResult
import sh.kettu.kit.model.HostFsRoot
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
                        CircularProgressIndicator(color = colors.control)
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

private val CORE_SYNC_DOMAINS: List<Pair<String, String>> = listOf(
    "settings" to "Settings / 设置",
    "mcp" to "MCP",
    "skills" to "Skills",
    "plugins" to "Plugins / 插件",
    "workflows" to "Workflows / 工作流",
    "routines" to "Routines / 定时任务",
    "agents" to "Agents / 智能体",
    "themes" to "Themes / 主题",
    "memory" to "Memory / 记忆",
    "hosts-network" to "Hosts & Relay / 主机与中继",
    "tasks-board" to "Tasks / 任务看板",
    "client-prefs" to "Client Prefs / 客户端偏好",
)

private val OPTIONAL_SYNC_DOMAINS: List<Pair<String, String>> = listOf(
    "secrets" to "Secrets Vault / 密钥保险库",
    "providers" to "API Providers / 模型服务商",
    "ssh" to "SSH Vault / SSH 凭据",
    "bots" to "Bots / 机器人",
)

@Composable
internal fun HostCloudSyncScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var sync by remember { mutableStateOf<HostConfigSyncState?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = sync == null
        error = null
        runCatching {
            sync = host.client.syncState()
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
            title = if (KettuStrings.isChinese()) "云与同步" else "Cloud & Sync",
            subtitle = hostUi.name,
            onBack = onBack,
            trailing = {
                KettuButton(
                    text = if (KettuStrings.isChinese()) "立即同步" else "Sync now",
                    compact = true,
                    enabled = !busy && sync?.enabled == true && sync?.hasKey == true,
                    onClick = { mutate { host.client.syncTrigger() } },
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading && sync == null) {
                item {
                    Box(modifier = Modifier.fillMaxWidth().padding(32.dp), contentAlignment = Alignment.Center) {
                        CircularProgressIndicator(color = colors.control)
                    }
                }
            } else if (sync != null) {
                val st = sync!!
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = if (KettuStrings.isChinese()) "端到端加密云同步" else "E2EE Cloud Sync",
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = if (KettuStrings.isChinese()) {
                                        "Free (1 GB) / Pro (20 GB) / 自建 Relay / 插件全开放，密钥永不离开设备。"
                                    } else {
                                        "Unlocked across Free (1 GB), Pro (20 GB), self-hosted relay & plugins."
                                    },
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = st.enabled,
                                enabled = !busy,
                                onCheckedChange = { on -> mutate { host.client.syncSetEnabled(on) } },
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp), verticalAlignment = Alignment.CenterVertically) {
                            KettuTag(text = st.status)
                            st.quotaBytes?.takeIf { it > 0L }?.let { quota ->
                                KettuTag(text = formatPlanStorage(st.usedBytes, quota))
                            }
                            st.keyFingerprint?.takeIf { it.isNotBlank() }?.let { fp ->
                                KettuTag(text = fp.take(16))
                            }
                        }
                        if (!st.hasKey) {
                            Spacer(Modifier.height(10.dp))
                            KettuButton(
                                text = if (KettuStrings.isChinese()) "从已配对电脑传输主密钥" else "Transfer key from paired computer",
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                enabled = !busy,
                                onClick = {
                                    scope.launch {
                                        busy = true
                                        runCatching {
                                            host.client.syncRequestKeyHandoff(st.onlinePeers.firstOrNull()?.deviceId)
                                            app.showToast(if (KettuStrings.isChinese()) "已发起密钥交接请求" else "Key handoff requested")
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                }

                if (st.backends.isNotEmpty()) {
                    item {
                        KettuSectionHeader(title = if (KettuStrings.isChinese()) "存储后端" else "Storage backend")
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            st.backends.forEachIndexed { idx, opt ->
                                if (idx > 0) HostCardDivider()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = !busy && opt.available) {
                                            mutate { host.client.syncSetBackend(opt.id) }
                                        }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = opt.label, style = KettuType.rowTitle, color = colors.ink)
                                        opt.detail?.takeIf { it.isNotBlank() }?.let { d ->
                                            Text(text = d, style = KettuType.facts, color = colors.ink3)
                                        }
                                    }
                                    if (st.backend == opt.id) {
                                        KettuTag(text = if (KettuStrings.isChinese()) "当前" else "Active")
                                    }
                                }
                            }
                        }
                    }
                }

                item {
                    KettuSectionHeader(title = if (KettuStrings.isChinese()) "已配对设备信任" else "Paired device trust")
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = if (KettuStrings.isChinese()) "自动信任已配对设备密钥交接" else "Auto-trust paired key handoff",
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            KettuSwitch(
                                checked = st.autoTrustPairedKeyHandoff,
                                enabled = !busy,
                                onCheckedChange = { on -> mutate { host.client.syncSetAutoTrustPairedKeyHandoff(on) } },
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = if (KettuStrings.isChinese()) "可执行配置项需确认" else "Require approval for executables",
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            KettuSwitch(
                                checked = st.requireExecutableGate,
                                enabled = !busy,
                                onCheckedChange = { on -> mutate { host.client.syncSetRequireExecutableGate(on) } },
                            )
                        }
                    }
                }

                item {
                    KettuSectionHeader(title = if (KettuStrings.isChinese()) "同步域" else "Synced domains")
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        (CORE_SYNC_DOMAINS + OPTIONAL_SYNC_DOMAINS).forEachIndexed { idx, (id, label) ->
                            if (idx > 0) HostCardDivider()
                            val checked = id in st.domains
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
                                    enabled = !busy,
                                    onCheckedChange = { on ->
                                        val next = if (on) (st.domains + id).distinct() else st.domains.filterNot { it == id }
                                        mutate { host.client.syncSetDomains(next) }
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}
