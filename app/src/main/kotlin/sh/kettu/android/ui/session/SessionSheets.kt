package cn.sparkon.tutti.ui.session

import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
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
import kotlinx.serialization.encodeToString
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.resolveExportFileInDir
import cn.sparkon.tutti.ui.common.sanitizeExportFileName
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.turnsText
import sh.kettu.kit.client.branches
import sh.kettu.kit.client.delegate
import sh.kettu.kit.client.delegateAgents
import sh.kettu.kit.client.forkSession
import sh.kettu.kit.client.recordRemoteDelegation
import sh.kettu.kit.client.switchBranch
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.DelegateTargetAgent
import sh.kettu.kit.model.ForkWorktreeMode
import sh.kettu.kit.model.NewWorktree
import sh.kettu.kit.model.OutlineEntry
import sh.kettu.kit.model.RemoteDelegationRecord
import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.SessionBranchNode
import sh.kettu.kit.model.SessionBranchesResult
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionView
import sh.kettu.kit.model.SessionViewer
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.plainText
import java.io.File
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import java.util.UUID

// ============================================================================
// 1. Session Outline Sheet (`g3-session/outline.html`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class, ExperimentalFoundationApi::class)
@Composable
internal fun SessionOutlineSheet(
    entries: List<OutlineEntry>,
    onSelect: (OutlineEntry) -> Unit,
    onCopied: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val clipboard = LocalClipboardManager.current
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var query by remember { mutableStateOf("") }

    val filtered = remember(entries, query) {
        val q = query.trim().lowercase(Locale.ROOT)
        if (q.isEmpty()) {
            entries.mapIndexed { idx, item -> (idx + 1) to item }
        } else {
            entries.mapIndexedNotNull { idx, item ->
                val hay = buildString {
                    item.title?.let { append(it).append(' ') }
                    append(item.text).append(' ')
                    item.body?.let { append(it) }
                }.lowercase(Locale.ROOT)
                if (q in hay) (idx + 1) to item else null
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.Outline,
                title = KettuStrings.t("Outline"),
                subtitle = if (entries.isNotEmpty()) {
                    KettuStrings.tf("%lld messages", entries.size)
                } else {
                    null
                },
                onClose = onDismiss,
            )

            OutlineFilterBar(
                query = query,
                onQueryChange = { query = it },
                placeholder = KettuStrings.t("Filter messages…"),
            )

            if (entries.isEmpty()) {
                SheetEmptyState(
                    icon = KettuIcon.Outline,
                    title = KettuStrings.t("No messages yet"),
                )
            } else if (filtered.isEmpty()) {
                SheetEmptyState(
                    icon = KettuIcon.Search,
                    title = KettuStrings.t("No matching messages"),
                )
            } else {
                LazyColumn(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 440.dp)
                        .sheetProtectedBody(),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    itemsIndexed(filtered, key = { _, pair -> pair.second.entryId }) { _, (number, entry) ->
                        val headline = entry.title?.takeIf { it.isNotBlank() } ?: entry.text
                        val subtitle = entry.at?.takeIf { it > 0.0 }?.let { formatOutlineClock(it) }
                        val shape = RoundedCornerShape(12.dp)
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(shape)
                                .background(colors.card)
                                .border(0.5.dp, colors.lineSubtle, shape)
                                .combinedClickable(
                                    onClick = {
                                        onSelect(entry)
                                        onDismiss()
                                    },
                                    onLongClick = {
                                        clipboard.setText(AnnotatedString(entry.body ?: entry.text))
                                        onCopied()
                                    },
                                )
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .padding(top = 1.dp)
                                    .size(22.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = number.toString(),
                                    style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold).tabular,
                                    color = colors.ink2,
                                )
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Text(
                                    text = headline.ifBlank { KettuStrings.t("Message") },
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (subtitle != null) {
                                    Text(
                                        text = subtitle,
                                        style = KettuType.tag.tabular,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            KettuIconView(
                                icon = KettuIcon.ChevronRight,
                                size = 14.dp,
                                tint = colors.faint,
                                modifier = Modifier.padding(top = 4.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

private fun formatOutlineClock(epochMs: Double): String = runCatching {
    DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(epochMs.toLong()))
}.getOrDefault("")

// ============================================================================
// 2. Session Branches Sheet (`g3-session/branches.html`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SessionBranchesSheet(
    host: HostModel,
    sessionId: String,
    isRunning: Boolean,
    isOnline: Boolean,
    initialResult: SessionBranchesResult?,
    onSwitched: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var result by remember(sessionId) { mutableStateOf(initialResult) }
    var loading by remember(sessionId) { mutableStateOf(initialResult == null) }
    var switchingId by remember(sessionId) { mutableStateOf<String?>(null) }
    var errorText by remember(sessionId) { mutableStateOf<String?>(null) }

    LaunchedEffect(sessionId, isOnline) {
        if (!isOnline) {
            loading = false
            return@LaunchedEffect
        }
        loading = result == null
        runCatching { host.client.branches(sessionId) }
            .onSuccess {
                result = it
                errorText = null
            }
            .onFailure { err ->
                if (result == null) errorText = err.message ?: KettuStrings.t("Couldn't load branches")
            }
        loading = false
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 24.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.Branch,
                title = KettuStrings.t("Branches"),
                subtitle = result?.branchCount?.takeIf { it > 0 }?.let {
                    KettuStrings.tf("%lld branches", it)
                },
                onClose = onDismiss,
            )

            if (isRunning) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.warningTint)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                        .padding(horizontal = 12.dp, vertical = 9.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.AlertCircle, size = 15.dp, tint = colors.warning)
                    Text(
                        text = KettuStrings.t("Finish or stop the current turn before switching branches."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
            }

            errorText?.let { err ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.dangerTint)
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.dangerStrong)
                    Text(text = err, style = KettuType.facts, color = colors.dangerStrong)
                }
            }

            when {
                loading -> {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 32.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                    }
                }
                result?.nodes.isNullOrEmpty() -> {
                    SheetEmptyState(
                        icon = KettuIcon.Branch,
                        title = KettuStrings.t("No branches yet"),
                    )
                }
                else -> {
                    val nodes = result!!.nodes
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(max = 420.dp)
                            .sheetProtectedBody()
                            .verticalScroll(rememberScrollState()),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        nodes.forEach { node ->
                            val isBusy = switchingId == node.id
                            val canSwitch = !isRunning && isOnline && switchingId == null && !node.isCurrent
                            BranchNodeRow(
                                node = node,
                                busy = isBusy,
                                enabled = canSwitch,
                                onClick = {
                                    switchingId = node.id
                                    errorText = null
                                    scope.launch {
                                        runCatching { host.client.switchBranch(sessionId, node.id) }
                                            .onSuccess { updated ->
                                                result = updated
                                                switchingId = null
                                                onSwitched()
                                                onDismiss()
                                            }
                                            .onFailure { err ->
                                                switchingId = null
                                                errorText = err.message ?: KettuStrings.t("Couldn't switch branch")
                                            }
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
private fun BranchNodeRow(
    node: SessionBranchNode,
    busy: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val indent = (node.depth.coerceIn(0, 5) * 14).dp
    val shape = RoundedCornerShape(14.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = indent)
            .clip(shape)
            .background(if (node.isCurrent) colors.primaryBg else colors.card)
            .border(
                width = if (node.isCurrent) 1.dp else 0.5.dp,
                color = if (node.isCurrent) colors.control.copy(alpha = 0.4f) else colors.line,
                shape = shape,
            )
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(8.dp)
                .clip(CircleShape)
                .background(
                    when {
                        node.isCurrent -> colors.control
                        node.onActivePath -> colors.ok
                        else -> colors.lineStrong
                    },
                ),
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
                    text = node.label?.takeIf { it.isNotBlank() }
                        ?: node.preview.ifBlank { KettuStrings.t("Branch") },
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (node.isCurrent) {
                    KettuTag(
                        text = KettuStrings.t("Current"),
                        color = colors.primaryInk,
                        background = colors.control.copy(alpha = 0.14f),
                    )
                }
            }
            val meta = buildList {
                if (node.turnCount > 0) {
                    add(turnsText(node.turnCount))
                }
                node.timestamp?.takeIf { it > 0.0 }?.let { add(formatOutlineClock(it)) }
            }.joinToString(" · ")
            if (node.label != null && node.preview.isNotBlank()) {
                Text(
                    text = node.preview,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (meta.isNotEmpty()) {
                Text(
                    text = meta,
                    style = KettuType.tag.tabular,
                    color = colors.ink3,
                )
            }
        }
        if (busy) {
            DotMatrix(size = 12.dp, color = colors.control, animated = true)
        } else if (!node.isCurrent) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

// ============================================================================
// 3. Session Export Sheet (`g3-session/export.html` — Markdown & JSON share/save)
// ============================================================================

internal enum class SessionExportFormat(val ext: String, val mime: String) {
    MARKDOWN("md", "text/markdown"),
    JSON("json", "application/json"),
}

internal fun buildSessionExportMarkdown(
    title: String,
    hostName: String,
    agentName: String,
    entries: List<ThreadEntry>,
): String = buildString {
    append("# ").append(title.ifBlank { "Conversation" }).append("\n\n")
    append("_").append(agentName).append(" · ").append(hostName).append("_\n\n")
    for (entry in entries) {
        when (entry) {
            is ThreadEntry.User -> {
                if (entry.entry.kettuEvent?.isKettuDivider == true) continue
                val text = entry.entry.content.plainText().trim()
                if (text.isNotEmpty()) {
                    append("## You\n\n").append(text).append("\n\n")
                }
            }
            is ThreadEntry.Agent -> {
                val text = ReplyCard.plain(entry.entry.markdown).trim()
                if (text.isNotEmpty()) {
                    append("## ").append(agentName).append("\n\n").append(text).append("\n\n")
                }
            }
            is ThreadEntry.Decision -> {
                val d = entry.entry
                append("> **Decision:** ").append(d.title)
                d.answer?.let { ans ->
                    val picked = ans.optionId?.let { oid -> d.options.firstOrNull { it.id == oid } }
                    val summary = when {
                        picked != null -> "Picked ${d.shortLabel(picked)} (${picked.label})"
                        !ans.note.isNullOrBlank() -> "${ans.kind.rawValue}: ${ans.note}"
                        else -> ans.kind.rawValue
                    }
                    append(" — ").append(summary)
                }
                append("\n\n")
            }
            else -> Unit
        }
    }
}.trimEnd() + "\n"

private val ExportPrettyJson = Json { prettyPrint = true }

internal fun buildSessionExportJson(
    sessionId: String,
    title: String,
    hostName: String,
    agentId: String,
    agentName: String,
    entries: List<ThreadEntry>,
): String {
    val serializedEntries = entries.mapNotNull { entry ->
        when (entry) {
            is ThreadEntry.User -> buildJsonObject {
                put("id", entry.id)
                put("role", "user")
                entry.entry.at?.let { put("at", it) }
                put("text", entry.entry.content.plainText())
            }
            is ThreadEntry.Agent -> buildJsonObject {
                put("id", entry.id)
                put("role", "agent")
                entry.entry.at?.let { put("at", it) }
                put("markdown", entry.entry.markdown)
            }
            is ThreadEntry.Tool -> buildJsonObject {
                put("id", entry.id)
                put("role", "tool")
                put("title", entry.entry.title)
                put("kind", entry.entry.toolKind.rawValue)
                put("status", entry.entry.status.rawValue)
            }
            is ThreadEntry.Decision -> buildJsonObject {
                put("id", entry.id)
                put("role", "decision")
                put("title", entry.entry.title)
                put("status", entry.entry.status.rawValue)
                entry.entry.answer?.let { ans ->
                    put("answerKind", ans.kind.rawValue)
                    ans.optionId?.let { put("optionId", it) }
                    ans.note?.let { put("note", it) }
                }
            }
            else -> null
        }
    }
    val doc = buildJsonObject {
        put("sessionId", sessionId)
        put("title", title)
        put("host", hostName)
        put("agentId", agentId)
        put("agentName", agentName)
        put("exportedAt", System.currentTimeMillis())
        put("messages", JsonArray(serializedEntries))
    }
    return ExportPrettyJson.encodeToString(JsonObject.serializer(), doc) + "\n"
}

internal fun buildSessionExportFilename(title: String, format: SessionExportFormat): String =
    sanitizeExportFileName(
        rawName = title,
        extension = format.ext,
        defaultStem = "conversation",
    )

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SessionExportSheet(
    sessionId: String,
    title: String,
    hostName: String,
    agentId: String,
    agentName: String,
    entries: List<ThreadEntry>,
    onToast: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var format by remember { mutableStateOf(SessionExportFormat.MARKDOWN) }
    val exportedText = remember(format, sessionId, title, hostName, agentId, agentName, entries) {
        when (format) {
            SessionExportFormat.MARKDOWN -> buildSessionExportMarkdown(title, hostName, agentName, entries)
            SessionExportFormat.JSON -> buildSessionExportJson(sessionId, title, hostName, agentId, agentName, entries)
        }
    }
    val safeFilename = remember(title, format) {
        buildSessionExportFilename(title, format)
    }

    val saveLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("*/*"),
    ) { uri ->
        if (uri == null) return@rememberLauncherForActivityResult
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(exportedText.toByteArray(Charsets.UTF_8))
                    } ?: error("Cannot open output stream")
                }
            }.onSuccess {
                onToast(KettuStrings.t("Saved"))
                onDismiss()
            }.onFailure { err ->
                onToast(err.message ?: KettuStrings.t("Couldn't save file"))
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.Share,
                title = KettuStrings.t("Export conversation"),
                subtitle = safeFilename,
                onClose = onDismiss,
            )

            KettuSegmentedControl(
                options = listOf(
                    SessionExportFormat.MARKDOWN to KettuStrings.t("Markdown"),
                    SessionExportFormat.JSON to "JSON",
                ),
                selected = format,
                onSelect = { format = it },
                modifier = Modifier.fillMaxWidth(),
            )

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 140.dp, max = 260.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.codeBlock)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                    .verticalScroll(rememberScrollState())
                    .padding(12.dp),
            ) {
                SelectionContainer {
                    Text(
                        text = exportedText.take(8000) + if (exportedText.length > 8000) "\n…" else "",
                        style = KettuType.code.copy(fontSize = 12.sp),
                        color = colors.threadInk,
                    )
                }
            }

            Text(
                text = if (format == SessionExportFormat.MARKDOWN) {
                    KettuStrings.t("Thinking, tool outputs, and raw images are left out of Markdown export.")
                } else {
                    KettuStrings.t("Includes structured messages, tool summaries, and recorded decisions as JSON.")
                },
                style = KettuType.tag,
                color = colors.ink3,
            )

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuButton(
                    text = KettuStrings.t("Copy"),
                    icon = KettuIcon.Copy,
                    style = KettuButtonStyle.Subtle,
                    onClick = {
                        clipboard.setText(AnnotatedString(exportedText))
                        onToast(KettuStrings.t("Copied"))
                    },
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Save"),
                    icon = KettuIcon.Download,
                    style = KettuButtonStyle.Subtle,
                    onClick = { saveLauncher.launch(safeFilename) },
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Share"),
                    icon = KettuIcon.Share,
                    style = KettuButtonStyle.Primary,
                    onClick = {
                        scope.launch {
                            runCatching {
                                shareTextFile(context, safeFilename, format.mime, exportedText)
                            }.onFailure { err ->
                                onToast(err.message ?: KettuStrings.t("Couldn't share file"))
                            }
                        }
                    },
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

private suspend fun shareTextFile(context: Context, filename: String, mimeType: String, content: String) {
    val file = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "shared-exports")
        val ext = filename.substringAfterLast('.', "").ifBlank { "txt" }
        val safeName = sanitizeExportFileName(
            rawName = filename,
            extension = ext,
            defaultStem = "conversation",
            lastSegmentOnly = true,
        )
        resolveExportFileInDir(dir, safeName).apply { writeText(content, Charsets.UTF_8) }
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = mimeType
        putExtra(Intent.EXTRA_STREAM, uri)
        putExtra(Intent.EXTRA_TEXT, content.take(4000))
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, null))
}

// ============================================================================
// 4. Fork Worktree Choice Sheet (`g3-session/fork.html`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ForkChoiceSheet(
    host: HostModel,
    sessionId: String,
    entryId: String?,
    projectName: String,
    hostName: String,
    isOnline: Boolean,
    onForked: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    var busyMode by remember { mutableStateOf<ForkWorktreeMode?>(null) }
    var errorText by remember { mutableStateOf<String?>(null) }

    fun runFork(mode: ForkWorktreeMode) {
        if (busyMode != null || !isOnline) return
        busyMode = mode
        errorText = null
        scope.launch {
            try {
                val created = host.client.forkSession(sessionId, entryId = entryId, worktree = mode)
                host.refreshAll()
                onDismiss()
                onForked(created.id)
            } catch (e: HostRpcException) {
                if (e.code == "invalid_params") {
                    runCatching { host.client.fork(sessionId, entryId = entryId) }
                        .onSuccess { created ->
                            host.refreshAll()
                            onDismiss()
                            onForked(created.id)
                        }
                        .onFailure { err ->
                            errorText = err.message ?: KettuStrings.t("Fork failed")
                        }
                } else {
                    errorText = e.message ?: KettuStrings.t("Fork failed")
                }
            } catch (e: Throwable) {
                errorText = e.message ?: KettuStrings.t("Fork failed")
            } finally {
                busyMode = null
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.GitFork,
                title = if (entryId == null) KettuStrings.t("Fork session") else KettuStrings.t("Fork from here"),
                subtitle = null,
                onClose = onDismiss,
            )

            Surface(
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    ForkChoiceRow(
                        icon = KettuIcon.Branch,
                        title = KettuStrings.t("Fork in a new worktree"),
                        subtitle = KettuStrings.t("Its own folder and a new branch"),
                        busy = busyMode == ForkWorktreeMode.NEW,
                        enabled = busyMode == null && isOnline,
                        onClick = { runFork(ForkWorktreeMode.NEW) },
                    )
                    HorizontalDivider(
                        color = colors.lineSubtle,
                        thickness = 0.5.dp,
                        modifier = Modifier.padding(start = 50.dp),
                    )
                    ForkChoiceRow(
                        icon = KettuIcon.Folder,
                        title = KettuStrings.t("Fork in the same worktree"),
                        subtitle = KettuStrings.t("Shares this session’s folder and branch"),
                        busy = busyMode == ForkWorktreeMode.SAME,
                        enabled = busyMode == null && isOnline,
                        onClick = { runFork(ForkWorktreeMode.SAME) },
                    )
                }
            }

            errorText?.let { err ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 14.dp, tint = colors.dangerStrong)
                    Text(text = err, style = KettuType.facts, color = colors.dangerStrong)
                }
            }

            Text(
                text = if (entryId == null) {
                    KettuStrings.tf(
                        "A new session in %@ on %@, with this conversation so far. It opens when it is ready.",
                        projectName,
                        hostName,
                    )
                } else {
                    KettuStrings.tf(
                        "A new session in %@ on %@, with the conversation up to this reply. It opens when it is ready.",
                        projectName,
                        hostName,
                    )
                },
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
    }
}

@Composable
private fun ForkChoiceRow(
    icon: KettuIcon,
    title: String,
    subtitle: String,
    busy: Boolean,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        KettuIconView(icon = icon, size = 19.dp, tint = colors.ink2)
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(text = title, style = KettuType.rowTitle.copy(fontSize = 15.sp), color = colors.ink)
            Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
        }
        if (busy) {
            DotMatrix(size = 12.dp, color = colors.control, animated = true)
        } else {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

// ============================================================================
// 5. Continue on Another Computer / Delegate Sheet (`g3-session/offline-continue.html`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SessionDelegateSheet(
    app: AppModel,
    originHost: HostModel,
    sessionId: String,
    summary: SessionSummary?,
    sessionView: SessionView?,
    entries: List<ThreadEntry>,
    onOpened: (SessionRef) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val appState by app.state.collectAsState()
    val originHostState by originHost.state.collectAsState()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    val allHosts = appState.hosts
    val hostStates = allHosts.associate { it.id to it.state.collectAsState().value }
    val sortedHosts = remember(allHosts, hostStates, originHost.id) {
        val online = allHosts.filter { hostStates[it.id]?.linkVisual == HostLinkVisual.Online }
        val offline = allHosts.filter { hostStates[it.id]?.linkVisual != HostLinkVisual.Online }
        online.filter { it.id != originHost.id } + online.filter { it.id == originHost.id } + offline
    }

    var selectedHostId by remember {
        mutableStateOf(
            sortedHosts.firstOrNull { hostStates[it.id]?.linkVisual == HostLinkVisual.Online }?.id ?: originHost.id,
        )
    }
    val targetHost = allHosts.firstOrNull { it.id == selectedHostId }
    val targetHostState = targetHost?.let { hostStates[it.id] }
    val targetProjects = remember(targetHostState) {
        targetHostState?.projects?.filter { it.archivedAt == null }.orEmpty()
    }
    var sameHostDelegateAgents by remember { mutableStateOf<List<DelegateTargetAgent>>(emptyList()) }

    val originProjectPath = summary?.projectPath ?: sessionView?.projectPath
    val originProjectName = remember(originProjectPath, originHostState.projects) {
        originProjectPath?.let { path ->
            originHostState.projects.firstOrNull { it.path == path }?.name
                ?: path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
        }
    }

    var selectedProjectPath by remember { mutableStateOf<String?>(null) }
    var selectedAgentId by remember { mutableStateOf("") }
    var separateWorktree by remember { mutableStateOf(true) }
    var includeContext by remember { mutableStateOf(true) }
    var carriedContext by remember {
        mutableStateOf(buildCarriedContext(summary, sessionView, entries))
    }
    var showProjectMenu by remember { mutableStateOf(false) }
    var showAgentMenu by remember { mutableStateOf(false) }
    var submitting by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    val targetAgents = remember(targetHost, targetHostState, sameHostDelegateAgents) {
        if (targetHost == null || targetHostState == null) {
            emptyList()
        } else if (targetHost.id == originHost.id && sameHostDelegateAgents.isNotEmpty()) {
            sameHostDelegateAgents.filter { it.status == "ready" }.map { it.id to it.name }
        } else {
            targetHostState.agents
                .filter { it.disabled != true && it.uninstalled != true && it.registered != false }
                .map { it.id to it.name }
        }
    }

    LaunchedEffect(originHost.id, originHostState.linkVisual) {
        if (originHostState.linkVisual == HostLinkVisual.Online) {
            runCatching { originHost.client.delegateAgents(sessionId) }
                .onSuccess { res ->
                    if (res.canDelegate) sameHostDelegateAgents = res.agents
                }
        }
    }

    LaunchedEffect(selectedHostId, targetProjects, targetAgents) {
        val matchingProject = originProjectName?.let { name ->
            targetProjects.firstOrNull { it.name == name }?.path
        }
        if (selectedProjectPath == null || targetProjects.none { it.path == selectedProjectPath }) {
            selectedProjectPath = matchingProject
                ?: if (selectedHostId == originHost.id && summary?.scratch != true) originProjectPath else null
                ?: targetProjects.firstOrNull()?.path
        }
        val currentAgent = sessionView?.agentId ?: summary?.agentId
        if (selectedAgentId.isEmpty() || targetAgents.none { it.first == selectedAgentId }) {
            selectedAgentId = currentAgent?.takeIf { id -> targetAgents.any { it.first == id } }
                ?: targetAgents.firstOrNull()?.first.orEmpty()
        }
    }

    val canSubmit = !submitting &&
        targetHost != null &&
        targetHostState?.linkVisual == HostLinkVisual.Online &&
        selectedAgentId.isNotEmpty() &&
        (!includeContext || carriedContext.isNotBlank())

    fun submit() {
        val destHost = targetHost ?: return
        val destState = targetHostState ?: return
        if (!canSubmit) return
        submitting = true
        errorText = null
        val sessionTitleStr = summary?.title?.takeIf { it.isNotBlank() }
            ?: sessionView?.title?.takeIf { it.isNotBlank() }
            ?: KettuStrings.t("Continued session")
        val promptText = if (includeContext && carriedContext.isNotBlank()) {
            carriedContext.trim()
        } else {
            KettuStrings.tf("Continue the work from session \"%@\".", sessionTitleStr)
        }
        val content = listOf<UserContent>(UserContent.Text(promptText))
        val sameHostDirect = destHost.id == originHost.id &&
            selectedProjectPath == originProjectPath &&
            !separateWorktree

        scope.launch {
            try {
                val created = if (sameHostDirect) {
                    // The same work handed over again after a lost answer gets the session the first try made.
                    originHost.sendOnce.send(
                        place = "delegate",
                        to = sessionId,
                        sent = listOf(selectedAgentId, sessionTitleStr, promptText),
                        untilAnswered = true,
                    ) { requestId ->
                        originHost.client.delegate(
                            sessionId = sessionId,
                            agentId = selectedAgentId,
                            content = content,
                            title = sessionTitleStr,
                            requestId = requestId,
                        )
                    }
                } else {
                    val worktreeSpec = if (separateWorktree && !selectedProjectPath.isNullOrBlank()) {
                        NewWorktree(base = "HEAD")
                    } else {
                        null
                    }
                    val started = destHost.client.createSession(
                        agentId = selectedAgentId,
                        projectPath = selectedProjectPath,
                        prompt = content,
                        worktree = worktreeSpec,
                    )
                    if (originHostState.linkVisual == HostLinkVisual.Online) {
                        val destProjectName = selectedProjectPath?.let { p ->
                            destState.projects.firstOrNull { it.path == p }?.name
                                ?: p.trimEnd('/', '\\').substringAfterLast('/')
                        }
                        val destAgentName = targetAgents.firstOrNull { it.first == selectedAgentId }?.second
                            ?: selectedAgentId
                        runCatching {
                            originHost.client.recordRemoteDelegation(
                                RemoteDelegationRecord(
                                    sessionId = sessionId,
                                    delegationId = UUID.randomUUID().toString(),
                                    phase = "started",
                                    targetHostId = destHost.id,
                                    targetHostName = destState.name,
                                    targetHostPlatform = destState.platform,
                                    targetSessionId = started.id,
                                    targetProjectPath = selectedProjectPath,
                                    targetProjectName = destProjectName,
                                    targetAgentId = selectedAgentId,
                                    targetAgentName = destAgentName,
                                    targetTitle = started.title ?: sessionTitleStr,
                                    promptPreview = promptText.take(200),
                                    at = System.currentTimeMillis().toDouble(),
                                ),
                            )
                        }
                    }
                    started
                }
                destHost.refreshAll()
                onDismiss()
                onOpened(SessionRef(destHost.id, created.id))
            } catch (e: Throwable) {
                errorText = (if (sameHostDirect) originHost.sendFailureWords(e) else e.message)
                    ?: KettuStrings.t("Couldn't continue on target computer")
            } finally {
                submitting = false
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.Swap,
                title = KettuStrings.t("Continue on another computer"),
                subtitle = KettuStrings.tf("From %@", originHostState.name),
                onClose = onDismiss,
            )

            Text(
                text = KettuStrings.t("Starts a normal session on a paired computer under your Kettu account. Its result or failure reports back here."),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )

            errorText?.let { err ->
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    modifier = Modifier.padding(horizontal = 4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.dangerStrong)
                    Text(text = err, style = KettuType.facts, color = colors.dangerStrong)
                }
            }

            Text(
                text = KettuStrings.t("Target computer"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )

            Surface(
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    sortedHosts.forEachIndexed { idx, h ->
                        val hs = hostStates[h.id]
                        val online = hs?.linkVisual == HostLinkVisual.Online
                        val selected = selectedHostId == h.id
                        if (idx > 0) {
                            HorizontalDivider(
                                color = colors.lineSubtle,
                                thickness = 0.5.dp,
                                modifier = Modifier.padding(start = 54.dp),
                            )
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .alpha(if (online) 1f else 0.45f)
                                .clickable(enabled = online) { selectedHostId = h.id }
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(RoundedCornerShape(9.dp))
                                    .background(colors.subtle),
                                contentAlignment = Alignment.Center,
                            ) {
                                HostSystemIcon(
                                    system = hs?.platform,
                                    size = 16.dp,
                                    tint = colors.ink2,
                                )
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = hs?.name ?: h.id,
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (online) KettuStrings.t("Online") else KettuStrings.t("Offline"),
                                    style = KettuType.tag,
                                    color = if (online) colors.ok else colors.ink3,
                                )
                            }
                            if (selected) {
                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                            }
                        }
                    }
                }
            }

            Surface(
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    // Project picker row
                    Box {
                        val projLabel = selectedProjectPath?.let { path ->
                            targetProjects.firstOrNull { it.path == path }?.name
                                ?: path.trimEnd('/', '\\').substringAfterLast('/')
                        } ?: KettuStrings.t("No project")
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { showProjectMenu = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = KettuStrings.t("Target project"),
                                style = KettuType.body.copy(fontSize = 15.sp),
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Folder, size = 14.dp, tint = colors.ink2)
                                Text(
                                    text = projLabel,
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                KettuIconView(icon = KettuIcon.UpDown, size = 12.dp, tint = colors.faint)
                            }
                        }
                        DropdownMenu(
                            expanded = showProjectMenu,
                            onDismissRequest = { showProjectMenu = false },
                        ) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("No project"), color = colors.ink) },
                                onClick = {
                                    selectedProjectPath = null
                                    showProjectMenu = false
                                },
                            )
                            targetProjects.forEach { proj ->
                                DropdownMenuItem(
                                    text = { Text(proj.name, color = colors.ink) },
                                    onClick = {
                                        selectedProjectPath = proj.path
                                        showProjectMenu = false
                                    },
                                )
                            }
                        }
                    }

                    HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(start = 14.dp))

                    // Agent picker row
                    Box {
                        val agentLabel = targetAgents.firstOrNull { it.first == selectedAgentId }?.second
                            ?: selectedAgentId.ifBlank { KettuStrings.t("Choose agent") }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = targetAgents.isNotEmpty()) { showAgentMenu = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = KettuStrings.t("Target agent"),
                                style = KettuType.body.copy(fontSize = 15.sp),
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                if (selectedAgentId.isNotEmpty()) {
                                    AgentMark(agentId = selectedAgentId, size = 15.dp)
                                }
                                Text(
                                    text = agentLabel,
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                KettuIconView(icon = KettuIcon.UpDown, size = 12.dp, tint = colors.faint)
                            }
                        }
                        DropdownMenu(
                            expanded = showAgentMenu,
                            onDismissRequest = { showAgentMenu = false },
                        ) {
                            targetAgents.forEach { (id, name) ->
                                DropdownMenuItem(
                                    text = { Text(name, color = colors.ink) },
                                    onClick = {
                                        selectedAgentId = id
                                        showAgentMenu = false
                                    },
                                )
                            }
                        }
                    }

                    if (!selectedProjectPath.isNullOrBlank()) {
                        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(start = 14.dp))
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = separateWorktree,
                                    onCheckedChange = { separateWorktree = it },
                                )
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = KettuStrings.t("Start in a separate Git worktree"),
                                    style = KettuType.body.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Isolate edits on a new branch without touching the main checkout."),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = separateWorktree,
                                onCheckedChange = { separateWorktree = it },
                                decorative = true,
                            )
                        }
                    }
                }
            }

            Surface(
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = includeContext,
                                onCheckedChange = { includeContext = it },
                            )
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Include context from this session"),
                                style = KettuType.body.copy(fontSize = 15.sp),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Review and edit the exact context before sending."),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                        KettuSwitch(
                            checked = includeContext,
                            onCheckedChange = { includeContext = it },
                            decorative = true,
                        )
                    }
                    if (includeContext) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 14.dp, end = 14.dp, bottom = 14.dp)
                                .heightIn(min = 104.dp, max = 180.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .padding(10.dp),
                        ) {
                            BasicTextField(
                                value = carriedContext,
                                onValueChange = { carriedContext = it },
                                textStyle = KettuType.facts.copy(fontSize = 14.sp, color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }
            }

            KettuButton(
                text = if (targetHostState != null) {
                    KettuStrings.tf("Continue on %@", targetHostState.name)
                } else {
                    KettuStrings.t("Continue")
                },
                style = KettuButtonStyle.Primary,
                loading = submitting,
                enabled = canSubmit,
                onClick = ::submit,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

private fun buildCarriedContext(
    summary: SessionSummary?,
    sessionView: SessionView?,
    entries: List<ThreadEntry>,
): String {
    val title = summary?.title?.takeIf { it.isNotBlank() }
        ?: sessionView?.title?.takeIf { it.isNotBlank() }
        ?: "this session"
    val recent = entries.asReversed().mapNotNull { entry ->
        when (entry) {
            is ThreadEntry.User -> entry.entry.content.plainText().trim().takeIf { it.isNotEmpty() }?.let { "User: ${it.take(280)}" }
            is ThreadEntry.Agent -> entry.entry.markdown.trim().takeIf { it.isNotEmpty() }?.let { "Assistant: ${it.take(360)}" }
            else -> null
        }
    }.take(4).asReversed()
    return buildString {
        append("Continue the work from session \"$title\".")
        if (recent.isNotEmpty()) {
            append("\n\nRecent context:\n")
            recent.forEach { append("- ").append(it.replace("\n", " ")).append("\n") }
        }
    }.trim()
}

// ============================================================================
// 6. Session Viewers Sheet & Floating Glass Status Pills (`g3-session`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun SessionViewersSheet(
    viewers: List<SessionViewer>,
    fallbackNames: List<String>,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            SheetHeaderRow(
                icon = KettuIcon.Eye,
                title = KettuStrings.t("Also open on"),
                subtitle = KettuStrings.t("Active devices viewing this session"),
                onClose = onDismiss,
            )
            Surface(
                shape = RoundedCornerShape(16.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    if (viewers.isNotEmpty()) {
                        viewers.forEachIndexed { idx, viewer ->
                            if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Devices, size = 16.dp, tint = colors.ink2)
                                Text(
                                    text = viewer.name?.takeIf { it.isNotBlank() }
                                        ?: viewer.id?.takeIf { it.isNotBlank() }
                                        ?: viewer.kind,
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                Box(
                                    modifier = Modifier
                                        .size(7.dp)
                                        .clip(CircleShape)
                                        .background(colors.online),
                                )
                            }
                        }
                    } else {
                        fallbackNames.forEachIndexed { idx, name ->
                            if (idx > 0) HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Devices, size = 16.dp, tint = colors.ink2)
                                Text(
                                    text = name,
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

/** Floating glass capsule shown under the session top bar for viewers or offline status. */
@Composable
internal fun SessionGlassHeaderPill(
    icon: KettuIcon,
    text: String,
    iconTint: androidx.compose.ui.graphics.Color = Palette.colors.ink2,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = CircleShape
    Row(
        modifier = modifier
            .kettuGlass(shape = shape, style = KettuGlassStyle.Surface)
            .clip(shape)
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 12.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        KettuIconView(icon = icon, size = 13.dp, tint = iconTint)
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        if (actionLabel != null && onAction != null) {
            Text(
                text = "·",
                style = KettuType.tag,
                color = colors.faint,
            )
            Text(
                text = actionLabel,
                style = KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.primaryInk,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(onClick = onAction)
                    .padding(horizontal = 4.dp, vertical = 1.dp),
            )
        }
    }
}

// ============================================================================
// Shared Sheet Helpers
// ============================================================================

@Composable
private fun SheetHeaderRow(
    icon: KettuIcon,
    title: String,
    subtitle: String?,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = icon, size = 19.dp, tint = colors.ink2)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = title,
                style = KettuType.navTitle,
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (!subtitle.isNullOrBlank()) {
                Text(
                    text = subtitle,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Box(
            modifier = Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(colors.subtle)
                .clickable(onClick = onClose),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink2)
        }
    }
}

@Composable
private fun OutlineFilterBar(
    query: String,
    onQueryChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(40.dp)
            .clip(shape)
            .background(colors.subtle)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
        Box(modifier = Modifier.weight(1f)) {
            if (query.isEmpty()) {
                Text(placeholder, style = KettuType.facts.copy(fontSize = 14.5.sp), color = colors.faint)
            }
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                singleLine = true,
                textStyle = KettuType.facts.copy(fontSize = 14.5.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (query.isNotEmpty()) {
            KettuIconView(
                icon = KettuIcon.XCircle,
                size = 15.dp,
                tint = colors.faint,
                modifier = Modifier.clickable { onQueryChange("") },
            )
        }
    }
}

@Composable
private fun SheetEmptyState(
    icon: KettuIcon,
    title: String,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = icon, size = 24.dp, tint = colors.faint)
        Text(text = title, style = KettuType.facts, color = colors.ink3)
    }
}
