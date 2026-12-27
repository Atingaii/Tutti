package cn.sparkon.tutti.ui.requests

import android.content.ActivityNotFoundException
import android.content.Context
import android.content.Intent
import android.net.Uri
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.content.FileProvider
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionModel
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.hosts.formatByteSize
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.answerReport
import sh.kettu.kit.client.buildReport
import sh.kettu.kit.client.cloudEnabled
import sh.kettu.kit.client.submitReport
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.model.DeviceReport
import sh.kettu.kit.model.ProblemReportEntry
import sh.kettu.kit.model.ReportContext
import sh.kettu.kit.model.ReportExtra
import sh.kettu.kit.model.ReportNotBuiltException
import sh.kettu.kit.model.ReportNotSubmittedException
import sh.kettu.kit.model.ReportRange
import sh.kettu.kit.model.SubmittedReport
import sh.kettu.kit.model.ThreadRequest
import java.io.File
import java.net.URLEncoder
import java.nio.charset.StandardCharsets

/** A drafted problem report opened in the editor before sending or saving locally. */
data class ProblemReportDraft(
    val entryId: String,
    val sessionId: String,
    val description: String,
    val context: ReportContext,
)

/** Primary action shown on a drafted problem report card or editor. */
enum class ProblemReportPrimaryAction {
    SEND_TO_KETTU,
    SAVE_LOCALLY,
}

/**
 * Combines the agent's report title and details the same way desktop and iOS prefill the report editor.
 */
internal fun problemReportDraftDescription(entry: ProblemReportEntry): String {
    val title = entry.title.trim()
    val details = entry.details.trim()
    return when {
        title.isNotEmpty() && details.isNotEmpty() -> "$title\n\n$details"
        title.isNotEmpty() -> title
        else -> details
    }
}

/** Creates an editable draft from a session's agent-drafted problem report entry. */
internal fun createProblemReportDraft(
    sessionId: String,
    agentId: String?,
    entry: ProblemReportEntry,
): ProblemReportDraft = ProblemReportDraft(
    entryId = entry.id,
    sessionId = sessionId,
    description = problemReportDraftDescription(entry),
    context = ReportContext(
        sessionId = sessionId,
        agentId = agentId,
        error = entry.error,
    ),
)

/**
 * Whether a drafted problem report can only be saved locally.
 * Sending to Kettu requires this device not to be in Local mode, the host's cloud services to be enabled,
 * and the host itself to be signed in to a Kettu cloud account.
 */
internal fun problemReportSaveOnly(
    localMode: Boolean,
    hostCloudEnabled: Boolean,
    hostAccountId: String?,
): Boolean = localMode || !hostCloudEnabled || hostAccountId.isNullOrBlank()

/** Resolves which primary action button the problem report card should offer. */
internal fun problemReportPrimaryAction(
    localMode: Boolean,
    hostCloudEnabled: Boolean,
    hostAccountId: String?,
): ProblemReportPrimaryAction = if (problemReportSaveOnly(localMode, hostCloudEnabled, hostAccountId)) {
    ProblemReportPrimaryAction.SAVE_LOCALLY
} else {
    ProblemReportPrimaryAction.SEND_TO_KETTU
}

/** Whether a report submission failure indicates the host is not signed in to Kettu cloud. */
internal fun isReportSignedOutError(error: Throwable): Boolean =
    error is ReportNotSubmittedException && (error.reason == "signed_out" || error.reason == "unauthorized")

/** Translates report build/submit errors into actionable localized messages matching iOS ReportWords. */
internal fun formatProblemReportFailure(error: Throwable, hostName: String): String = when (error) {
    is ReportNotBuiltException -> if (error.reason == "too_large") {
        KettuStrings.t("The bundle is too large. Pick a shorter range or fewer extras.")
    } else {
        KettuStrings.tf("%@ couldn't pack its logs.", hostName)
    }
    is ReportNotSubmittedException -> when (error.reason) {
        "signed_out", "unauthorized" ->
            KettuStrings.tf("%@ isn't signed in to a Kettu account. Share the file instead.", hostName)
        "rate_limited" ->
            KettuStrings.t("Too many reports for now. Try again later, or share the file.")
        "too_large" ->
            KettuStrings.t("The bundle is too large to send. Share the file instead.")
        "network" ->
            KettuStrings.tf("%@ couldn't reach Kettu. Try again, or share the file.", hostName)
        else ->
            KettuStrings.t("The report wasn't sent. Try again, or share the file.")
    }
    is HostRpcException -> failureWords(error, hostName)
    else -> error.message?.takeIf { it.isNotBlank() }
        ?: KettuStrings.t("The report wasn't sent. Try again, or share the file.")
}

/** Builds a prefilled GitHub bug-report URL referencing the submitted report id. */
internal fun buildProblemReportIssueUrl(submitted: SubmittedReport): String {
    fun enc(value: String): String = URLEncoder.encode(value, StandardCharsets.UTF_8.name())
    return "https://github.com/Atingaii/Tutti/issues/new" +
        "?template=bug.yml" +
        "&version=${enc(submitted.version)}" +
        "&os=${enc(submitted.system)}" +
        "&logs=${enc("Problem report ${submitted.id}")}"
}

/**
 * Packs a drafted problem report on the host, submits it with the host's Kettu sign-in, and records
 * the `sent` outcome on the session entry. Ignores `not_found` if another device already settled it.
 */
internal suspend fun sendDraftedProblemReport(
    client: HostClient,
    sessionId: String,
    entryId: String,
    description: String,
    range: ReportRange = ReportRange.HOUR,
    extras: List<ReportExtra> = emptyList(),
    context: ReportContext? = null,
    recordOutcome: Boolean = true,
): SubmittedReport {
    val built = client.buildReport(
        description = description.trim(),
        range = range,
        extras = extras,
        context = context,
    )
    val submitted = client.submitReport(built.ref)
    if (recordOutcome) {
        try {
            client.answerReport(sessionId, entryId, ProblemReportEntry.Outcome.Sent(submitted.id))
        } catch (e: HostRpcException) {
            if (e.code != "not_found") throw e
        }
    }
    return submitted
}

/** Records that a drafted problem report was saved locally, tolerating an already-answered entry. */
internal suspend fun markProblemReportSaved(
    client: HostClient,
    sessionId: String,
    entryId: String,
) {
    try {
        client.answerReport(sessionId, entryId, ProblemReportEntry.Outcome.Saved)
    } catch (e: HostRpcException) {
        if (e.code != "not_found") throw e
    }
}

/** Writes a report zip bundle to a user-selected Storage Access Framework document URI. */
internal fun writeReportZipToUri(context: Context, uri: Uri, zip: ByteArray) {
    val output = context.contentResolver.openOutputStream(uri)
        ?: throw IllegalStateException(KettuStrings.t("Couldn't save it"))
    output.use { stream ->
        stream.write(zip)
        stream.flush()
    }
}

/** Fallback local export via the Android share sheet if no document saver is available. */
internal fun shareReportZip(context: Context, zip: ByteArray) {
    val outDir = File(context.cacheDir, "reports").apply { mkdirs() }
    val outFile = File(outDir, "kettu-report-${System.currentTimeMillis()}.zip")
    outFile.writeBytes(zip)
    val uri = FileProvider.getUriForFile(context, "${context.packageName}.fileprovider", outFile)
    val intent = Intent(Intent.ACTION_SEND).apply {
        type = "application/zip"
        putExtra(Intent.EXTRA_STREAM, uri)
        addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
    }
    context.startActivity(
        Intent.createChooser(intent, KettuStrings.t("Share diagnostic report")).apply {
            addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
        },
    )
}

/** Launches the system document saver, falling back to sharing the zip if unavailable. */
internal fun launchSaveOrShareReport(
    context: Context,
    zip: ByteArray,
    launchDocumentSaver: (defaultFilename: String) -> Unit,
    onSharedFallback: () -> Unit,
    onError: (Throwable) -> Unit,
) {
    try {
        launchDocumentSaver("kettu-report.zip")
    } catch (_: ActivityNotFoundException) {
        runCatching { shareReportZip(context, zip) }
            .onSuccess { onSharedFallback() }
            .onFailure(onError)
    }
}

/**
 * 普通会话页与 Bot 主对话共用的问题报告卡片控制器，统一处理发送、本地导出、编辑弹窗与错误回显。
 */
internal class ProblemReportCardController(
    val saveOnly: Boolean,
    val busy: String?,
    private val failureLookup: (ThreadRequest) -> String?,
    val send: (ThreadRequest.ProblemReport) -> Unit,
    val save: (ThreadRequest.ProblemReport) -> Unit,
    val openEdit: (ThreadRequest.ProblemReport) -> Unit,
    private val editSheetContent: @Composable () -> Unit,
) {
    /** 查询指定问题报告请求最近一次本地/云端操作的失败文案。 */
    fun failureFor(request: ThreadRequest): String? = failureLookup(request)

    /** 挂载问题报告编辑底部弹窗（无编辑目标时不渲染）。 */
    @Composable
    fun EditSheetHost() {
        editSheetContent()
    }
}

/**
 * 为当前会话（普通会话或 Bot 主对话）创建并维护问题报告卡片的完整交互状态。
 */
@Composable
internal fun rememberProblemReportCardController(
    app: AppModel,
    host: HostModel,
    hostState: HostUiState,
    sessionId: String?,
    sessionModel: SessionModel?,
    agentId: String?,
    isOnline: Boolean,
    localMode: Boolean,
    pendingRequests: List<ThreadRequest>,
    onOpenUrl: (String) -> Unit,
): ProblemReportCardController {
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()

    val currentSessionId by rememberUpdatedState(sessionId)
    val currentSessionModel by rememberUpdatedState(sessionModel)
    val currentAgentId by rememberUpdatedState(agentId)
    val currentHostName by rememberUpdatedState(hostState.name)

    val stateKey = "${host.id}:${sessionId.orEmpty()}"
    var hostCloudEnabled by remember(host.id) { mutableStateOf(true) }
    var hostReportSignedOut by remember(host.id, hostState.accountId) { mutableStateOf(false) }
    var editingReportRequest by remember(stateKey) { mutableStateOf<ThreadRequest.ProblemReport?>(null) }
    var problemReportBusy by remember(stateKey) { mutableStateOf<String?>(null) }
    val problemReportFailures = remember(stateKey) { mutableStateMapOf<String, String>() }
    var pendingReportSave by remember(stateKey) {
        mutableStateOf<Triple<ThreadRequest.ProblemReport, ByteArray, () -> Unit>?>(null)
    }

    val hasPendingProblemReport = pendingRequests.any { it is ThreadRequest.ProblemReport }
    LaunchedEffect(host.id, isOnline, hasPendingProblemReport, editingReportRequest != null) {
        if (!isOnline || (!hasPendingProblemReport && editingReportRequest == null)) return@LaunchedEffect
        runCatching { host.client.cloudEnabled() }.onSuccess { enabled ->
            hostCloudEnabled = enabled
        }
    }

    val reportSaveOnly = problemReportSaveOnly(
        localMode = localMode,
        hostCloudEnabled = hostCloudEnabled,
        hostAccountId = hostState.accountId,
    ) || hostReportSignedOut
    val currentSaveOnly by rememberUpdatedState(reportSaveOnly)

    val saveReportLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        val pending = pendingReportSave
        pendingReportSave = null
        if (pending == null || uri == null) {
            problemReportBusy = null
            return@rememberLauncherForActivityResult
        }
        val (reportRequest, zipBytes, onSaved) = pending
        scope.launch {
            try {
                withContext(Dispatchers.IO) { writeReportZipToUri(context, uri, zipBytes) }
                problemReportFailures.remove(reportRequest.entry.id)
                currentSessionModel?.answerRequest(reportRequest, "saved", emptyMap()) {
                    haptics.confirm()
                }
                app.showToast(KettuStrings.t("Saved locally"))
                onSaved()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                val message = e.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Couldn't save it")
                problemReportFailures[reportRequest.entry.id] = message
                app.showToast(message)
            } finally {
                problemReportBusy = null
            }
        }
    }

    fun startSaveReportZip(
        reportRequest: ThreadRequest.ProblemReport,
        zipBytes: ByteArray,
        onSaved: () -> Unit = {},
    ) {
        pendingReportSave = Triple(reportRequest, zipBytes, onSaved)
        launchSaveOrShareReport(
            context = context,
            zip = zipBytes,
            launchDocumentSaver = { filename -> saveReportLauncher.launch(filename) },
            onSharedFallback = {
                pendingReportSave = null
                problemReportBusy = null
                problemReportFailures.remove(reportRequest.entry.id)
                currentSessionModel?.answerRequest(reportRequest, "saved", emptyMap()) {
                    haptics.confirm()
                }
                onSaved()
            },
            onError = { err ->
                pendingReportSave = null
                problemReportBusy = null
                val message = err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Couldn't save it")
                problemReportFailures[reportRequest.entry.id] = message
                app.showToast(message)
            },
        )
    }

    fun sendProblemReportCard(reportRequest: ThreadRequest.ProblemReport) {
        val activeSid = currentSessionId ?: return
        val activeModel = currentSessionModel ?: return
        if (problemReportBusy != null || currentSaveOnly) return
        val entry = reportRequest.entry
        problemReportBusy = "send"
        problemReportFailures.remove(entry.id)
        scope.launch {
            try {
                val submitted = sendDraftedProblemReport(
                    client = host.client,
                    sessionId = activeSid,
                    entryId = entry.id,
                    description = problemReportDraftDescription(entry),
                    range = ReportRange.HOUR,
                    extras = emptyList(),
                    context = ReportContext(sessionId = activeSid, agentId = currentAgentId, error = entry.error),
                    recordOutcome = false,
                )
                activeModel.answerRequest(
                    reportRequest,
                    "sent",
                    mapOf("reportId" to submitted.id),
                ) {
                    haptics.confirm()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (isReportSignedOutError(e)) hostReportSignedOut = true
                problemReportFailures[entry.id] = formatProblemReportFailure(e, currentHostName)
            } finally {
                problemReportBusy = null
            }
        }
    }

    fun saveProblemReportCard(reportRequest: ThreadRequest.ProblemReport) {
        val activeSid = currentSessionId ?: return
        if (currentSessionModel == null || problemReportBusy != null) return
        val entry = reportRequest.entry
        problemReportBusy = "save"
        problemReportFailures.remove(entry.id)
        scope.launch {
            try {
                val built = host.client.buildReport(
                    description = problemReportDraftDescription(entry),
                    range = ReportRange.HOUR,
                    extras = emptyList(),
                    context = ReportContext(sessionId = activeSid, agentId = currentAgentId, error = entry.error),
                )
                startSaveReportZip(reportRequest, built.zip)
            } catch (e: CancellationException) {
                problemReportBusy = null
                throw e
            } catch (e: Throwable) {
                problemReportBusy = null
                problemReportFailures[entry.id] = formatProblemReportFailure(e, currentHostName)
            }
        }
    }

    return ProblemReportCardController(
        saveOnly = reportSaveOnly,
        busy = problemReportBusy,
        failureLookup = { req -> (req as? ThreadRequest.ProblemReport)?.let { problemReportFailures[it.entry.id] } },
        send = ::sendProblemReportCard,
        save = ::saveProblemReportCard,
        openEdit = { req ->
            problemReportFailures.remove(req.entry.id)
            editingReportRequest = req
        },
        editSheetContent = {
            val editingReport = editingReportRequest
            val activeSid = currentSessionId
            val activeModel = currentSessionModel
            if (editingReport != null && activeSid != null && activeModel != null) {
                val draft = remember(editingReport.entry.id, activeSid, currentAgentId) {
                    createProblemReportDraft(activeSid, currentAgentId, editingReport.entry)
                }
                EditProblemReportSheet(
                    draft = draft,
                    host = host,
                    hostName = hostState.name,
                    isOnline = isOnline,
                    saveOnly = reportSaveOnly,
                    onHostSignedOut = { hostReportSignedOut = true },
                    onRequestSaveZip = { zipBytes, onSaved ->
                        startSaveReportZip(editingReport, zipBytes, onSaved)
                    },
                    onReportSent = { submitted ->
                        problemReportFailures.remove(editingReport.entry.id)
                        activeModel.answerRequest(
                            editingReport,
                            "sent",
                            mapOf("reportId" to submitted.id),
                        ) {
                            haptics.confirm()
                        }
                    },
                    onCopyId = { id ->
                        clipboard.setText(AnnotatedString(id))
                        app.showToast(KettuStrings.t("Copied"))
                    },
                    onOpenUrl = onOpenUrl,
                    onDismiss = { editingReportRequest = null },
                )
            }
        },
    )
}

/**
 * Full-featured modal sheet for editing an agent-drafted problem report before sending or saving locally.
 * Mirrors iOS `ReportPage` and desktop `ReportDialog`: editable description, log time range,
 * optional sensitive extras, bundle inspection, and cloud-aware Send vs Save locally actions.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun EditProblemReportSheet(
    draft: ProblemReportDraft,
    host: HostModel,
    hostName: String,
    isOnline: Boolean,
    saveOnly: Boolean,
    onHostSignedOut: () -> Unit,
    onRequestSaveZip: (zip: ByteArray, onSaved: () -> Unit) -> Unit,
    onReportSent: (SubmittedReport) -> Unit,
    onCopyId: (String) -> Unit,
    onOpenUrl: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var description by remember(draft.entryId) { mutableStateOf(draft.description) }
    var range by remember(draft.entryId) { mutableStateOf<ReportRange>(ReportRange.HOUR) }
    var includeTitles by remember(draft.entryId) { mutableStateOf(false) }
    var includeMessages by remember(draft.entryId) { mutableStateOf(false) }
    var includeVerbose by remember(draft.entryId) { mutableStateOf(false) }
    var includeDumps by remember(draft.entryId) { mutableStateOf(false) }

    var packed by remember(draft.entryId) { mutableStateOf<DeviceReport?>(null) }
    var submitted by remember(draft.entryId) { mutableStateOf<SubmittedReport?>(null) }
    var busy by remember(draft.entryId) { mutableStateOf<String?>(null) }
    var error by remember(draft.entryId) { mutableStateOf<String?>(null) }

    fun selectedExtras(): List<ReportExtra> = buildList {
        if (includeTitles) add(ReportExtra.TITLES)
        if (includeMessages) add(ReportExtra.MESSAGES)
        if (includeVerbose) add(ReportExtra.VERBOSE)
        if (includeDumps) add(ReportExtra.DUMPS)
    }

    suspend fun ensureBuilt(): DeviceReport {
        packed?.let { return it }
        val built = host.client.buildReport(
            description = description.trim(),
            range = range,
            extras = selectedExtras(),
            context = draft.context,
        )
        packed = built
        return built
    }

    fun packAndPreview() {
        if (busy != null || description.isBlank() || !isOnline) return
        busy = "pack"
        error = null
        scope.launch {
            try {
                ensureBuilt()
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                error = formatProblemReportFailure(e, hostName)
            } finally {
                busy = null
            }
        }
    }

    fun sendReport() {
        if (busy != null || description.isBlank() || !isOnline || saveOnly) return
        busy = "send"
        error = null
        scope.launch {
            try {
                val report = ensureBuilt()
                val result = host.client.submitReport(report.ref)
                submitted = result
                onReportSent(result)
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                if (isReportSignedOutError(e)) onHostSignedOut()
                error = formatProblemReportFailure(e, hostName)
            } finally {
                busy = null
            }
        }
    }

    fun saveReportLocally() {
        if (busy != null || description.isBlank() || !isOnline) return
        busy = "save"
        error = null
        scope.launch {
            try {
                val report = ensureBuilt()
                onRequestSaveZip(report.zip) {
                    onDismiss()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (e: Throwable) {
                error = formatProblemReportFailure(e, hostName)
            } finally {
                busy = null
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .imePadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Sheet header
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Bug, size = 18.dp, tint = colors.attDot)
                    Text(
                        text = KettuStrings.t("Report a problem"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                    )
                }
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(CircleShape)
                        .background(if (colors.isDark) colors.subtle else Color.Black.copy(alpha = 0.055f))
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
                }
            }

            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            }

            val done = submitted
            val preview = packed
            when {
                done != null -> {
                    // Submitted receipt view
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.successEdge) {
                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(48.dp)
                                    .clip(CircleShape)
                                    .background(colors.successTint),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.CheckCircle, size = 26.dp, tint = colors.ok)
                            }
                            Text(
                                text = KettuStrings.tf("Sent as %@", done.id),
                                style = KettuType.navTitle,
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Name this id in an issue so it can be found."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                textAlign = TextAlign.Center,
                            )
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuButton(
                                    text = KettuStrings.t("Copy id"),
                                    icon = KettuIcon.Copy,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = { onCopyId(done.id) },
                                    modifier = Modifier.weight(1f),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Open an issue"),
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = { onOpenUrl(buildProblemReportIssueUrl(done)) },
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Done"),
                                style = KettuButtonStyle.Primary,
                                onClick = onDismiss,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }
                }

                preview != null -> {
                    // Bundle file list preview
                    Text(
                        text = KettuStrings.t("In the bundle"),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink3,
                    )
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(max = 260.dp)
                                .verticalScroll(rememberScrollState()),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            preview.files.forEachIndexed { idx, file ->
                                if (idx > 0) {
                                    HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Doc, size = 14.dp, tint = colors.ink3)
                                    Text(
                                        text = file.path,
                                        style = KettuType.code,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    Text(
                                        text = formatByteSize(file.size.toDouble()),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }
                    val totalSize = formatByteSize(preview.size.toDouble())
                    Text(
                        text = if (saveOnly) {
                            KettuStrings.tf("%@ in all. Save the bundle locally to keep or share it.", totalSize)
                        } else {
                            KettuStrings.tf(
                                "%@ in all. Sending uses %@'s Tutti account; sharing hands you the file.",
                                totalSize,
                                hostName,
                            )
                        },
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                    if (!saveOnly) {
                        KettuButton(
                            text = if (busy == "send") KettuStrings.t("Sending…") else KettuStrings.t("Send to Kettu"),
                            icon = KettuIcon.ArrowUp,
                            style = KettuButtonStyle.Primary,
                            enabled = busy == null && isOnline,
                            onClick = { sendReport() },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    } else {
                        KettuButton(
                            text = if (busy == "save") KettuStrings.t("Saving…") else KettuStrings.t("Save locally"),
                            icon = KettuIcon.Download,
                            style = KettuButtonStyle.Primary,
                            enabled = busy == null && isOnline,
                            onClick = { saveReportLocally() },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    AnswerRow {
                        KettuButton(
                            text = KettuStrings.t("Back"),
                            icon = KettuIcon.Back,
                            style = KettuButtonStyle.Subtle,
                            enabled = busy == null,
                            onClick = {
                                packed = null
                                error = null
                            },
                            modifier = Modifier.weight(1f),
                        )
                        if (!saveOnly) {
                            KettuButton(
                                text = if (busy == "save") KettuStrings.t("Saving…") else KettuStrings.t("Save locally"),
                                icon = KettuIcon.Download,
                                style = KettuButtonStyle.Subtle,
                                enabled = busy == null && isOnline,
                                onClick = { saveReportLocally() },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    }
                }

                else -> {
                    // Description editor
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = KettuStrings.t("What happened"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink3,
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.card)
                                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                                .padding(12.dp),
                        ) {
                            if (description.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("What happened, and what you expected"),
                                    style = KettuType.body,
                                    color = colors.faint,
                                )
                            }
                            BasicTextField(
                                value = description,
                                onValueChange = {
                                    description = it
                                    packed = null
                                    error = null
                                },
                                textStyle = KettuType.body.copy(color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                minLines = 4,
                                maxLines = 10,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    }

                    // Log range selector
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = KettuStrings.t("Logs from"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink3,
                        )
                        KettuSegmentedControl(
                            options = listOf(
                                ReportRange.HOUR to KettuStrings.t("Last hour"),
                                ReportRange.TODAY to KettuStrings.t("Today"),
                                ReportRange.TWO_DAYS to KettuStrings.t("Two days"),
                            ),
                            selected = range,
                            onSelect = {
                                range = it
                                packed = null
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }

                    // Optional sensitive extras
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = KettuStrings.t("Also include"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink3,
                        )
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            ReportExtraToggleRow(
                                title = KettuStrings.t("Session titles and project paths"),
                                checked = includeTitles,
                                onCheckedChange = { includeTitles = it; packed = null },
                            )
                            HorizontalDivider(
                                modifier = Modifier.padding(vertical = 8.dp),
                                color = colors.lineSubtle,
                                thickness = 0.5.dp,
                            )
                            ReportExtraToggleRow(
                                title = KettuStrings.t("Recent messages with agents"),
                                checked = includeMessages,
                                onCheckedChange = { includeMessages = it; packed = null },
                            )
                            HorizontalDivider(
                                modifier = Modifier.padding(vertical = 8.dp),
                                color = colors.lineSubtle,
                                thickness = 0.5.dp,
                            )
                            ReportExtraToggleRow(
                                title = KettuStrings.t("Detailed records"),
                                checked = includeVerbose,
                                onCheckedChange = { includeVerbose = it; packed = null },
                            )
                            HorizontalDivider(
                                modifier = Modifier.padding(vertical = 8.dp),
                                color = colors.lineSubtle,
                                thickness = 0.5.dp,
                            )
                            ReportExtraToggleRow(
                                title = KettuStrings.t("Crash dumps"),
                                checked = includeDumps,
                                onCheckedChange = { includeDumps = it; packed = null },
                            )
                        }
                        Text(
                            text = KettuStrings.tf(
                                "Messages, detailed records and crash dumps may hold prompts, code and keys. %@ packs its own logs, and you see what is in them before anything is sent.",
                                hostName,
                            ),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }

                    // Primary submit/save + Pack preview buttons
                    val canAct = description.isNotBlank() && isOnline && busy == null
                    if (saveOnly) {
                        KettuButton(
                            text = if (busy == "save") KettuStrings.t("Saving…") else KettuStrings.t("Save locally"),
                            icon = KettuIcon.Download,
                            style = KettuButtonStyle.Primary,
                            enabled = canAct,
                            onClick = { saveReportLocally() },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    } else {
                        KettuButton(
                            text = if (busy == "send") KettuStrings.t("Sending…") else KettuStrings.t("Send to Kettu"),
                            icon = KettuIcon.ArrowUp,
                            style = KettuButtonStyle.Primary,
                            enabled = canAct,
                            onClick = { sendReport() },
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    KettuButton(
                        text = if (busy == "pack") {
                            KettuStrings.tf("Packing on %@…", hostName)
                        } else {
                            KettuStrings.t("Pack the logs")
                        },
                        icon = KettuIcon.Package,
                        style = KettuButtonStyle.Subtle,
                        enabled = canAct,
                        onClick = { packAndPreview() },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
            Spacer(Modifier.height(4.dp))
        }
    }
}

@Composable
private fun ReportExtraToggleRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .kettuSwitchRow(
                checked = checked,
                onCheckedChange = onCheckedChange,
            ),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = title,
            style = KettuType.body.copy(fontSize = 14.5.sp),
            color = Palette.colors.ink,
            modifier = Modifier.weight(1f),
        )
        KettuSwitch(
            checked = checked,
            onCheckedChange = onCheckedChange,
            decorative = true,
        )
    }
}
