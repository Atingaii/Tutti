package cn.sparkon.tutti.ui.bots

import android.content.Context
import android.content.Intent
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.sanitizeExportFileName
import cn.sparkon.tutti.ui.common.writeExportFileSafely
import sh.kettu.kit.model.BotExportResult
import sh.kettu.kit.model.BotView
import java.io.File

/**
 * Dual-section Bot deletion sheet matching iOS `BotDeleteSheet.swift`:
 * - Explicitly contrasts `Will be deleted` vs `Will stay` (`keepSessions` toggle)
 * - Offers one-tap `.zip` backup export (`bots.export`) before deleting
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotDeleteSheet(
    bot: BotView,
    host: HostModel,
    onDeleted: () -> Unit,
    onToast: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()

    var keepSessions by remember(bot.id) { mutableStateOf(true) }
    var exporting by remember { mutableStateOf(false) }
    var exported by remember { mutableStateOf(false) }
    var deleting by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var pendingExport by remember { mutableStateOf<BotExportResult?>(null) }

    val saveLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        val payload = pendingExport
        pendingExport = null
        if (payload == null || uri == null) {
            exporting = false
            return@rememberLauncherForActivityResult
        }
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { out ->
                        out.write(payload.bytes)
                    } ?: error("Cannot open output stream")
                }
            }.onSuccess {
                exported = true
                haptics.confirm()
                onToast(KettuStrings.t("Backup exported"))
            }.onFailure { err ->
                haptics.reject()
                error = err.message ?: KettuStrings.t("Couldn't save it")
            }
            exporting = false
        }
    }

    fun startExport() {
        if (exporting || deleting || !host.isOnline) return
        exporting = true
        error = null
        val fallbackStem = bot.handle.ifBlank { bot.id }.ifBlank { "bot-backup" }
        scope.launch {
            host.exportBot(bot.id)
                .onSuccess { result ->
                    val safeName = sanitizeExportFileName(
                        rawName = result.fileName,
                        extension = "zip",
                        defaultStem = fallbackStem,
                        lastSegmentOnly = true,
                    )
                    pendingExport = result
                    runCatching {
                        saveLauncher.launch(safeName)
                    }.onFailure {
                        pendingExport = null
                        shareBotExportZip(context, result, fallbackStem = fallbackStem)
                            .onSuccess {
                                exported = true
                                haptics.confirm()
                                onToast(KettuStrings.t("Backup ready to share"))
                            }
                            .onFailure { err ->
                                haptics.reject()
                                error = err.message ?: KettuStrings.t("Couldn't save it")
                            }
                        exporting = false
                    }
                }
                .onFailure { err ->
                    exporting = false
                    haptics.reject()
                    error = err.message ?: KettuStrings.t("Export failed")
                }
        }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!deleting && !exporting) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 40.dp,
                    botId = bot.id,
                    host = host,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = KettuStrings.tf("Delete %@?", bot.name),
                        style = KettuType.navTitle.copy(fontSize = 17.sp),
                        color = colors.ink,
                    )
                    if (bot.handle.isNotBlank()) {
                        Text(text = "@${bot.handle}", style = KettuType.tag, color = colors.ink3)
                    }
                }
                TextButton(enabled = !deleting && !exporting, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            // Will be deleted section
            BotFormSectionCard(title = KettuStrings.t("Will be deleted")) {
                DeleteImpactRow(
                    icon = KettuIcon.Doc,
                    text = KettuStrings.t("Bot profile, ROLE.md, resource grants, and webhook/channel bindings"),
                    danger = true,
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                DeleteImpactRow(
                    icon = KettuIcon.Brain,
                    text = KettuStrings.t("Bot shared memory and Space files"),
                    danger = true,
                )
                if (!keepSessions) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    DeleteImpactRow(
                        icon = KettuIcon.Chat,
                        text = KettuStrings.t("All Bot chats and dispatched work sessions"),
                        danger = true,
                    )
                }
            }

            // Will stay section
            BotFormSectionCard(title = KettuStrings.t("Will stay")) {
                DeleteImpactRow(
                    icon = KettuIcon.Folder,
                    text = KettuStrings.t("Your project folders, git branches, and code on disk"),
                    danger = false,
                )
                if (keepSessions) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    DeleteImpactRow(
                        icon = KettuIcon.Chat,
                        text = KettuStrings.t("Existing work session transcripts (converted to regular history)"),
                        danger = false,
                    )
                }
            }

            // Keep existing sessions toggle
            Surface(
                modifier = Modifier.fillMaxWidth(),
                shape = RoundedCornerShape(14.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .kettuSwitchRow(
                            checked = keepSessions,
                            onCheckedChange = { keepSessions = it },
                        )
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.t("Keep existing sessions"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("Preserves work transcripts after this Bot is deleted."),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    KettuSwitch(checked = keepSessions, onCheckedChange = { keepSessions = it }, decorative = true)
                }
            }

            // Optional .zip backup before delete
            KettuButton(
                text = when {
                    exporting -> KettuStrings.t("Exporting backup…")
                    exported -> KettuStrings.t("Backup exported (.zip)")
                    else -> KettuStrings.t("Export .zip backup first")
                },
                icon = if (exported) KettuIcon.Check else KettuIcon.Download,
                style = KettuButtonStyle.Subtle,
                enabled = host.isOnline && !exporting && !deleting,
                modifier = Modifier.fillMaxWidth(),
                onClick = ::startExport,
            )

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
            }

            KettuButton(
                text = if (deleting) KettuStrings.t("Deleting…") else KettuStrings.t("Delete Bot"),
                icon = KettuIcon.Trash,
                style = KettuButtonStyle.Danger,
                enabled = host.isOnline && !deleting && !exporting,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    haptics.reject()
                    deleting = true
                    error = null
                    scope.launch {
                        host.deleteBot(bot.id, keepSessions = keepSessions)
                            .onSuccess {
                                deleting = false
                                onDeleted()
                            }
                            .onFailure { err ->
                                deleting = false
                                haptics.reject()
                                error = err.message ?: KettuStrings.t("Delete failed")
                            }
                    }
                },
            )
        }
    }
}

@Composable
private fun DeleteImpactRow(
    icon: KettuIcon,
    text: String,
    danger: Boolean,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 15.dp,
            tint = if (danger) colors.dangerStrong else colors.success,
            modifier = Modifier.padding(top = 2.dp),
        )
        Text(text = text, style = KettuType.facts, color = colors.ink2, modifier = Modifier.weight(1f))
    }
}

internal fun writeBotExportZipFile(
    dir: File,
    fileName: String,
    bytes: ByteArray,
    fallbackStem: String = "bot-backup",
): File = writeExportFileSafely(
    dir = dir,
    rawName = fileName,
    extension = "zip",
    defaultStem = fallbackStem,
    bytes = bytes,
    lastSegmentOnly = true,
)

internal suspend fun shareBotExportZip(
    context: Context,
    export: BotExportResult,
    fallbackStem: String = "bot-backup",
): Result<Unit> = runCatching {
    val file = withContext(Dispatchers.IO) {
        val dir = File(context.cacheDir, "bot_exports")
        writeBotExportZipFile(dir, export.fileName, export.bytes, fallbackStem = fallbackStem)
    }
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", file)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "application/zip"
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(Intent.createChooser(intent, file.name))
}
