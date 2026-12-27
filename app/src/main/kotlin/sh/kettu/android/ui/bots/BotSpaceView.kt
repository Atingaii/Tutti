package cn.sparkon.tutti.ui.bots

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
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
import androidx.compose.ui.layout.ContentScale
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import coil.compose.AsyncImage
import coil.request.ImageRequest
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.ApkInstaller
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.BoundedFileRead
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.readPickedUriBounded
import cn.sparkon.tutti.ui.common.shareImage
import cn.sparkon.tutti.ui.files.InlineMediaPlayer
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import sh.kettu.kit.client.downloadFileToDir
import sh.kettu.kit.client.downloadMediaToDir
import sh.kettu.kit.client.readMediaWithFallback
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWorkspaceEntry
import sh.kettu.kit.model.BotWorkspaceFileContent
import sh.kettu.kit.model.FilePath
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.MediaRead
import sh.kettu.kit.remote.MAX_UPLOAD_BYTES
import java.io.File

/**
 * Dedicated Bot Space browser matching iOS `BotSpaceView` (`BotSpaceAndRecordViews.swift`):
 * - Path & total size summary card with Reveal on host (`bots.workspaceReveal`)
 * - 3 non-empty partition sections: `Notes`, `From you` (with system file picker upload `bots.spaceAdd`), `Temp` (with Clean `bots.workspaceClean`)
 * - Read-only file preview sheet (`bots.workspaceRead`) + Android system share
 */
@Composable
fun BotSpaceView(
    app: AppModel,
    host: HostModel,
    bot: BotView,
    uploadTrigger: Int,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    var space by remember(host.id, bot.id) { mutableStateOf<BotSpaceList?>(null) }
    var loading by remember(host.id, bot.id) { mutableStateOf(true) }
    var uploading by remember { mutableStateOf(false) }
    var cleaning by remember { mutableStateOf(false) }
    var confirmCleanTemp by remember { mutableStateOf(false) }
    var previewEntry by remember { mutableStateOf<BotWorkspaceEntry?>(null) }
    var error by remember { mutableStateOf<String?>(null) }

    fun reload() {
        if (!isOnline) {
            loading = false
            return
        }
        scope.launch {
            loading = true
            error = null
            host.botSpaceList(bot.id)
                .onSuccess { space = it }
                .onFailure { error = it.message ?: KettuStrings.t("Failed to load space") }
            loading = false
        }
    }

    LaunchedEffect(host.id, bot.id, isOnline) {
        reload()
    }

    val filePicker = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.OpenDocument(),
    ) { uri: Uri? ->
        if (uri == null) return@rememberLauncherForActivityResult
        uploading = true
        error = null
        scope.launch {
            val readResult = withContext(Dispatchers.IO) {
                readPickedUriBounded(
                    context = context,
                    uri = uri,
                    maxBytes = MAX_UPLOAD_BYTES,
                    fallbackName = "upload.bin",
                )
            }
            when (readResult) {
                is BoundedFileRead.Ok -> {
                    host.botSpaceAdd(bot.id, readResult.name, readResult.bytes)
                        .onSuccess {
                            app.showToast(KettuStrings.tf("Added %@", readResult.name))
                            reload()
                        }
                        .onFailure { err ->
                            error = err.message ?: KettuStrings.t("Upload failed")
                        }
                }
                is BoundedFileRead.TooLarge -> {
                    app.showToast(KettuStrings.tf("%@ exceeds the 20 MB limit.", readResult.name))
                }
                is BoundedFileRead.Unreadable -> {
                    error = readResult.cause?.message ?: KettuStrings.t("Failed to read selected file")
                }
            }
            uploading = false
        }
    }

    fun launchPicker() {
        runCatching { filePicker.launch(arrayOf("*/*")) }
            .onFailure { app.showToast(KettuStrings.t("No file picker is available on this device.")) }
    }

    LaunchedEffect(uploadTrigger) {
        if (uploadTrigger > 0 && isOnline && !uploading) {
            launchPicker()
        }
    }

    val current = space
    val hasAnyFiles = current != null && current.totalFileCount > 0

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(horizontal = 16.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Summary card
        item(key = "space_summary") {
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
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
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.FolderOpen, size = 20.dp, tint = colors.control)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = current?.displayPath?.takeIf { it.isNotBlank() } ?: KettuStrings.tf("%@’s files", bot.name),
                                style = KettuType.code.copy(fontSize = 12.5.sp),
                                color = colors.ink,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val count = current?.totalFileCount ?: 0
                            val sizeText = BotV2Labels.formatBytes(current?.totalBytes ?: 0L)
                            Text(
                                text = KettuStrings.tf("%lld files · %@", count.toLong(), sizeText),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }

                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuButton(
                            text = if (uploading) KettuStrings.t("Uploading…") else KettuStrings.t("Add file"),
                            icon = KettuIcon.Plus,
                            style = KettuButtonStyle.Primary,
                            compact = true,
                            enabled = isOnline && !uploading,
                            modifier = Modifier.weight(1f),
                            onClick = ::launchPicker,
                        )
                        KettuButton(
                            text = KettuStrings.t("Reveal on computer"),
                            icon = KettuIcon.External,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = isOnline,
                            modifier = Modifier.weight(1f),
                            onClick = {
                                scope.launch {
                                    host.botWorkspaceReveal(bot.id)
                                        .onSuccess { ok ->
                                            if (ok) app.showToast(KettuStrings.tf("Revealed on %@", hostState.name))
                                        }
                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                }
                            },
                        )
                    }
                }
            }
        }

        if (!error.isNullOrBlank()) {
            item(key = "space_error") {
                Surface(
                    shape = RoundedCornerShape(12.dp),
                    color = colors.dangerTint,
                    border = BorderStroke(0.5.dp, colors.dangerBorder),
                ) {
                    Text(
                        text = error!!,
                        style = KettuType.facts,
                        color = colors.dangerStrong,
                        modifier = Modifier.padding(12.dp),
                    )
                }
            }
        }

        if (loading && current == null) {
            item(key = "space_loading") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 32.dp),
                    horizontalArrangement = Arrangement.Center,
                ) {
                    DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                }
            }
        } else if (!hasAnyFiles) {
            item(key = "space_empty") {
                BotDetailEmptyStage(
                    icon = KettuIcon.Folder,
                    title = KettuStrings.t("No files yet"),
                    subtitle = KettuStrings.tf(
                        "Files %@ writes or reference documents you upload for it appear here.",
                        bot.name,
                    ),
                )
            }
        } else {
            val nonNull = current!!
            if (nonNull.notes.isNotEmpty()) {
                item(key = "space_notes") {
                    BotSpacePartitionCard(
                        title = KettuStrings.t("Notes"),
                        entries = nonNull.notes,
                        onOpen = { previewEntry = it },
                    )
                }
            }
            if (nonNull.inbox.isNotEmpty()) {
                item(key = "space_inbox") {
                    BotSpacePartitionCard(
                        title = KettuStrings.t("From you"),
                        entries = nonNull.inbox,
                        onOpen = { previewEntry = it },
                    )
                }
            }
            if (nonNull.temp.isNotEmpty()) {
                item(key = "space_temp") {
                    BotSpacePartitionCard(
                        title = KettuStrings.t("Temp"),
                        entries = nonNull.temp,
                        headerTrailing = if (isOnline) {
                            {
                                Text(
                                    text = if (cleaning) KettuStrings.t("Cleaning…") else KettuStrings.t("Clean"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.dangerStrong,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(7.dp))
                                        .clickable(enabled = !cleaning) { confirmCleanTemp = true }
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                )
                            }
                        } else null,
                        onOpen = { previewEntry = it },
                    )
                }
            }
        }
    }

    if (confirmCleanTemp) {
        AlertDialog(
            onDismissRequest = { confirmCleanTemp = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Clean temporary files?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("Deletes all scratch files in Temp. Notes and uploaded files stay untouched."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { confirmCleanTemp = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmCleanTemp = false
                        cleaning = true
                        scope.launch {
                            host.botWorkspaceClean(bot.id, path = "tmp")
                                .onSuccess { removed ->
                                    app.showToast(KettuStrings.tf("Cleaned %lld files", removed.toLong()))
                                    reload()
                                }
                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Clean failed")) }
                            cleaning = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Clean"), color = colors.dangerStrong)
                }
            },
        )
    }

    previewEntry?.let { entry ->
        BotSpaceFilePreviewSheet(
            app = app,
            host = host,
            botId = bot.id,
            entry = entry,
            onDismiss = { previewEntry = null },
        )
    }
}

@Composable
private fun BotSpacePartitionCard(
    title: String,
    entries: List<BotWorkspaceEntry>,
    headerTrailing: (@Composable () -> Unit)? = null,
    onOpen: (BotWorkspaceEntry) -> Unit,
) {
    val colors = Palette.colors
    BotFormSectionCard(
        title = "$title (${entries.size})",
        headerTrailing = headerTrailing,
    ) {
        entries.forEachIndexed { idx, entry ->
            val isFolder = entry.kind == BotWorkspaceEntry.Kind.FOLDER
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(enabled = !isFolder) { onOpen(entry) }
                    .padding(horizontal = 14.dp, vertical = 11.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(
                    icon = if (isFolder) KettuIcon.Folder else KettuIcon.File,
                    size = 17.dp,
                    tint = if (isFolder) colors.control else colors.ink2,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = entry.name,
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val meta = buildList {
                        if (isFolder && entry.itemCount != null) {
                            add(KettuStrings.tf("%lld items", entry.itemCount!!.toLong()))
                        } else {
                            add(BotV2Labels.formatBytes(entry.size))
                        }
                        val rel = BotV2Labels.formatRelativeTime(entry.updatedAt)
                        if (rel.isNotBlank()) add(rel)
                    }.joinToString(" · ")
                    Text(text = meta, style = KettuType.tag, color = colors.ink3)
                }
                if (!isFolder) {
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                }
            }
            if (idx < entries.lastIndex) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                    modifier = Modifier.padding(start = 42.dp),
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotSpaceFilePreviewSheet(
    app: AppModel,
    host: HostModel,
    botId: String,
    entry: BotWorkspaceEntry,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    var content by remember(entry.path) { mutableStateOf<BotWorkspaceFileContent?>(null) }
    var loading by remember(entry.path) { mutableStateOf(true) }
    var error by remember(entry.path) { mutableStateOf<String?>(null) }
    var imageBytes by remember(entry.path) { mutableStateOf<ByteArray?>(null) }
    var localMediaFile by remember(entry.path) { mutableStateOf<File?>(null) }
    var mediaLoading by remember(entry.path) { mutableStateOf(false) }
    var downloading by remember(entry.path) { mutableStateOf(false) }
    var actionError by remember(entry.path) { mutableStateOf<String?>(null) }
    var viewingImageFullscreen by remember(entry.path) { mutableStateOf(false) }

    val mediaKind = remember(content, entry.path) {
        content?.mediaFile?.kind ?: FilePath.mediaKind(entry.path)
    }
    val workspaceRoot = remember(content) { content?.workspacePath?.takeIf { it.isNotBlank() } }
    val resolvedMime = remember(content, entry.path) {
        content?.mediaFile?.mimeType?.takeIf { it.isNotBlank() } ?: inferBotWorkspaceMime(entry.path)
    }

    LaunchedEffect(botId, entry.path) {
        loading = true
        error = null
        imageBytes = null
        localMediaFile = null
        actionError = null
        host.botWorkspaceRead(botId, entry.path)
            .onSuccess { loaded ->
                content = loaded
                if (loaded.binary) {
                    val kind = loaded.mediaFile?.kind ?: FilePath.mediaKind(entry.path)
                    val wsRoot = loaded.workspacePath?.takeIf { it.isNotBlank() }
                    when (kind) {
                        MediaKind.IMAGE -> {
                            mediaLoading = true
                            val bytes = if (wsRoot != null) {
                                when (val r = runCatching { host.client.readMediaWithFallback(wsRoot, entry.path) }.getOrNull()) {
                                    is MediaRead.Granted -> r.bytes.takeIf { it.isNotEmpty() }
                                    else -> null
                                }
                            } else {
                                null
                            } ?: if (wsRoot != null) {
                                runCatching {
                                    host.client.downloadFileToDir(
                                        cacheRoot = File(context.cacheDir, "bot-space"),
                                        path = entry.path,
                                        projectPath = wsRoot,
                                        hostId = host.id,
                                    ).first.readBytes()
                                }.getOrNull()
                            } else {
                                null
                            }
                            imageBytes = bytes
                            mediaLoading = false
                        }
                        MediaKind.AUDIO, MediaKind.VIDEO -> {
                            if (wsRoot != null) {
                                mediaLoading = true
                                val downloaded = runCatching {
                                    host.client.downloadMediaToDir(
                                        cacheRoot = File(context.cacheDir, "bot-space"),
                                        projectPath = wsRoot,
                                        path = entry.path,
                                    ).first
                                }.getOrNull() ?: runCatching {
                                    host.client.downloadFileToDir(
                                        cacheRoot = File(context.cacheDir, "bot-space"),
                                        path = entry.path,
                                        projectPath = wsRoot,
                                        hostId = host.id,
                                    ).first
                                }.getOrNull()
                                localMediaFile = downloaded
                                mediaLoading = false
                            }
                        }
                        else -> Unit
                    }
                }
            }
            .onFailure { error = it.message ?: KettuStrings.t("Failed to load file") }
        loading = false
    }

    fun downloadAndOpenBinary(preferOpen: Boolean, installApk: Boolean = false) {
        if (downloading) return
        val wsRoot = workspaceRoot
        if (wsRoot == null) {
            actionError = KettuStrings.t("Download unavailable on this host version")
            return
        }
        downloading = true
        actionError = null
        scope.launch {
            runCatching {
                val existing = localMediaFile?.takeIf { it.exists() && it.length() > 0L }
                val (file, mime) = if (existing != null) {
                    existing to resolvedMime
                } else {
                    val (downloaded, _, serverMime) = host.client.downloadFileToDir(
                        cacheRoot = File(context.cacheDir, "bot-space"),
                        path = entry.path,
                        projectPath = wsRoot,
                        hostId = host.id,
                    )
                    localMediaFile = downloaded
                    downloaded to (serverMime.ifBlank { resolvedMime })
                }
                if (installApk) {
                    app.apkInstaller.requestInstall(file = file, displayName = entry.name, mimeType = mime)
                } else {
                    shareOrOpenExportedFile(context, file, mime, preferOpen = preferOpen)
                }
            }.onFailure { err ->
                actionError = err.message ?: KettuStrings.t("Download failed")
            }
            downloading = false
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
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = entry.name,
                        style = KettuType.navTitle.copy(fontSize = 16.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = "${entry.path} · ${BotV2Labels.formatBytes(entry.size)}",
                        style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                val textBody = content?.content
                if (!textBody.isNullOrEmpty() && content?.binary != true) {
                    TextButton(
                        onClick = {
                            val sendIntent = Intent(Intent.ACTION_SEND).apply {
                                type = "text/plain"
                                putExtra(Intent.EXTRA_SUBJECT, entry.name)
                                putExtra(Intent.EXTRA_TEXT, textBody)
                            }
                            runCatching {
                                context.startActivity(Intent.createChooser(sendIntent, entry.name))
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Share"), color = colors.control)
                    }
                }
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Done"), color = colors.ink2)
                }
            }

            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            when {
                loading -> {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(160.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                    }
                }

                !error.isNullOrBlank() -> {
                    Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
                }

                content?.binary == true -> {
                    when {
                        mediaLoading -> {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(200.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                            }
                        }
                        mediaKind == MediaKind.IMAGE && imageBytes != null -> {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .height(280.dp)
                                        .clip(RoundedCornerShape(12.dp))
                                        .background(colors.subtle)
                                        .clickable { viewingImageFullscreen = true },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    AsyncImage(
                                        model = ImageRequest.Builder(context).data(imageBytes).crossfade(false).build(),
                                        contentDescription = entry.name,
                                        contentScale = ContentScale.Fit,
                                        modifier = Modifier.fillMaxSize(),
                                    )
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuButton(
                                        text = KettuStrings.t("Open"),
                                        icon = KettuIcon.Expand,
                                        style = KettuButtonStyle.Primary,
                                        compact = true,
                                        onClick = { viewingImageFullscreen = true },
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Share"),
                                        icon = KettuIcon.Share,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = {
                                            val data = imageBytes ?: return@KettuButton
                                            scope.launch { shareImage(context, data, resolvedMime) }
                                        },
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                        }
                        (mediaKind == MediaKind.AUDIO || mediaKind == MediaKind.VIDEO) && localMediaFile != null -> {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(if (mediaKind == MediaKind.VIDEO) 300.dp else 220.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.subtle),
                            ) {
                                InlineMediaPlayer(
                                    file = localMediaFile!!,
                                    isAudio = mediaKind == MediaKind.AUDIO,
                                    title = entry.name,
                                    subtitle = BotV2Labels.formatBytes(entry.size),
                                    onSaveOrShare = {
                                        shareOrOpenExportedFile(context, localMediaFile!!, resolvedMime, preferOpen = false)
                                    },
                                )
                            }
                        }
                        else -> {
                            val isPdf = entry.name.endsWith(".pdf", ignoreCase = true) ||
                                resolvedMime.equals("application/pdf", ignoreCase = true)
                            val isApk = ApkInstaller.isApkFile(entry.name, resolvedMime)
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(14.dp))
                                    .background(colors.subtle)
                                    .padding(18.dp),
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(
                                    icon = when {
                                        isApk -> KettuIcon.Package
                                        isPdf -> KettuIcon.Pdf
                                        else -> KettuIcon.File
                                    },
                                    size = 30.dp,
                                    tint = if (isApk) colors.primaryInk else colors.ink2,
                                )
                                Text(
                                    text = entry.name,
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = "${BotV2Labels.formatBytes(entry.size)} · $resolvedMime",
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                                if (!actionError.isNullOrBlank()) {
                                    Text(text = actionError!!, style = KettuType.tag, color = colors.dangerStrong)
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuButton(
                                        text = when {
                                            downloading -> KettuStrings.t("Downloading…")
                                            isApk -> KettuStrings.t("Install app")
                                            else -> KettuStrings.t("Open")
                                        },
                                        icon = if (isApk) KettuIcon.Package else KettuIcon.External,
                                        style = KettuButtonStyle.Primary,
                                        compact = true,
                                        enabled = !downloading && workspaceRoot != null,
                                        onClick = { downloadAndOpenBinary(preferOpen = true, installApk = isApk) },
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Share"),
                                        icon = KettuIcon.Share,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !downloading && workspaceRoot != null,
                                        onClick = { downloadAndOpenBinary(preferOpen = false) },
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                        }
                    }
                }

                else -> {
                    val fileContent = content
                    if (fileContent?.truncated == true) {
                        BotMiniTag(
                            text = KettuStrings.t("Preview truncated"),
                            fg = colors.att,
                            bg = colors.attTint,
                        )
                    }
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .height(360.dp)
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.codeBlock)
                            .verticalScroll(rememberScrollState())
                            .padding(12.dp),
                    ) {
                        SelectionContainer {
                            Text(
                                text = fileContent?.content.orEmpty().ifEmpty { KettuStrings.t("(Empty file)") },
                                style = KettuType.code.copy(fontSize = 12.5.sp, lineHeight = 18.sp),
                                color = colors.ink,
                            )
                        }
                    }
                }
            }
        }
    }

    if (viewingImageFullscreen && imageBytes != null) {
        val viewerImage = remember(entry.path, imageBytes) {
            ViewerImage(
                id = "botspace:$botId:${entry.path}",
                mimeType = resolvedMime,
                title = entry.name,
                load = { imageBytes!! },
            )
        }
        ImageViewerDialog(
            images = listOf(viewerImage),
            startIndex = 0,
            title = entry.name,
            onShare = { bytes, mime -> scope.launch { shareImage(context, bytes, mime) } },
            onDismiss = { viewingImageFullscreen = false },
        )
    }
}

private fun inferBotWorkspaceMime(path: String): String = when (path.substringAfterLast('.', "").lowercase()) {
    "pdf" -> "application/pdf"
    "png" -> "image/png"
    "jpg", "jpeg" -> "image/jpeg"
    "gif" -> "image/gif"
    "webp" -> "image/webp"
    "svg" -> "image/svg+xml"
    "mp4", "m4v" -> "video/mp4"
    "mov" -> "video/quicktime"
    "webm" -> "video/webm"
    "mp3" -> "audio/mpeg"
    "wav" -> "audio/wav"
    "m4a", "aac" -> "audio/mp4"
    "ogg" -> "audio/ogg"
    "zip" -> "application/zip"
    "apk" -> ApkInstaller.APK_MIME_TYPE
    "docx" -> "application/vnd.openxmlformats-officedocument.wordprocessingml.document"
    "xlsx" -> "application/vnd.openxmlformats-officedocument.spreadsheetml.sheet"
    "pptx" -> "application/vnd.openxmlformats-officedocument.presentationml.presentation"
    else -> "application/octet-stream"
}
