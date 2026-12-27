package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.BuildConfig
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.withLock
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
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
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import sh.kettu.kit.client.clearVerboseRecords
import sh.kettu.kit.client.restartNormally
import sh.kettu.kit.client.startDiagnosticsRecording
import sh.kettu.kit.client.stopDiagnosticsRecording
import sh.kettu.kit.client.updateHostSettings
import sh.kettu.kit.model.HostDebugStatus
import sh.kettu.kit.model.HostDetails
import sh.kettu.kit.model.HostDiagnosticsStatus
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostSettingsPatch
import sh.kettu.kit.model.ReportRecording
import sh.kettu.kit.remote.RelayRegionService
import kotlin.math.floor

/**
 * Diagnostics and read-only Debug mode sections shown inside a host's Settings page.
 *
 * Exposes reproduction recording with live 1-second timer, 24-hour Detailed records toggle with
 * hours remaining and delete action, copyable host logs path, and read-only Debug mode status with
 * open debugging ports and normal restart on desktop hosts. Enabling debug mode stays strictly
 * local to the host computer and is never offered remotely.
 */
@Composable
internal fun HostDiagnosticsSection(
    app: AppModel,
    host: HostModel,
    details: HostDetails?,
    settings: HostSettings,
    diagnostics: HostDiagnosticsStatus?,
    onSettingsUpdated: (HostSettings) -> Unit,
    onDiagnosticsUpdated: (HostDiagnosticsStatus) -> Unit,
    onError: (String) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    isOnline: Boolean = host.isOnline,
    isCurrentHost: () -> Boolean = { true },
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val hostUi by host.state.collectAsState()

    val supported = details?.diagnostics == true || diagnostics != null
    if (!supported) return

    var recordingBusy by remember(host.id) { mutableStateOf(false) }
    var verboseOverlay by remember(host.id) { mutableStateOf(OptimisticOverlayState<Double?>(null)) }
    val verboseMutex = remember(host.id) { Mutex() }
    var clearingVerbose by remember(host.id) { mutableStateOf(false) }
    var restarting by remember(host.id) { mutableStateOf(false) }
    var confirmClearVerbose by remember(host.id) { mutableStateOf(false) }
    var confirmRestartNormal by remember(host.id) { mutableStateOf(false) }
    var copiedKey by remember(host.id) { mutableStateOf<String?>(null) }

    // 1-second clock tick while recording, 60-second tick otherwise for verbose countdown
    var nowMs by remember(host.id) { mutableLongStateOf(System.currentTimeMillis()) }
    val isRecording = diagnostics?.recording != null
    LaunchedEffect(host.id, isRecording) {
        while (isActive) {
            nowMs = System.currentTimeMillis()
            delay(if (isRecording) 1_000L else 60_000L)
        }
    }

    fun copyValue(key: String, text: String) {
        clipboard.setText(AnnotatedString(text))
        copiedKey = key
        app.showToast(KettuStrings.t("Copied"))
        scope.launch {
            delay(1_500L)
            if (copiedKey == key) copiedKey = null
        }
    }

    Column(verticalArrangement = Arrangement.spacedBy(14.dp)) {
        // 1. Diagnostics card
        Column {
            KettuSectionHeader(title = KettuStrings.t("Diagnostics"))
            Spacer(Modifier.height(4.dp))
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                var needsDivider = false

                // Record steps to reproduce
                if (diagnostics != null && diagnostics.canRecord) {
                    needsDivider = true
                    RecordStepsBlock(
                        recording = diagnostics.recording,
                        nowMs = hostUi.hostNow(nowMs),
                        busy = recordingBusy,
                        online = isOnline,
                        onStart = {
                            if (recordingBusy || !isOnline) return@RecordStepsBlock
                            val targetHost = host
                            recordingBusy = true
                            scope.launch {
                                runCatching {
                                    val updated = targetHost.client.startDiagnosticsRecording()
                                    if (!isCurrentHost()) return@runCatching
                                    onDiagnosticsUpdated(updated)
                                    targetHost.applyDiagnosticsStatus(updated)
                                }.onFailure {
                                    if (isCurrentHost()) {
                                        onError(it.message ?: KettuStrings.t("Could not start recording"))
                                    }
                                }
                                if (isCurrentHost()) recordingBusy = false
                            }
                        },
                        onStopAndReport = {
                            if (recordingBusy || !isOnline) return@RecordStepsBlock
                            val targetHost = host
                            recordingBusy = true
                            scope.launch {
                                runCatching {
                                    val result = targetHost.client.stopDiagnosticsRecording()
                                    if (!isCurrentHost()) return@runCatching
                                    val updatedStatus = diagnostics.copy(recording = null)
                                    onDiagnosticsUpdated(updatedStatus)
                                    targetHost.applyDiagnosticsStatus(updatedStatus)
                                    val span = result.span
                                    if (span != null) {
                                        onNavigate(
                                            AppRoute.HostManage(
                                                hostId = targetHost.id,
                                                page = HostManagePage.ReportProblem,
                                                recordedFrom = span.from,
                                                recordedTo = span.to,
                                            ),
                                        )
                                    }
                                }.onFailure {
                                    if (isCurrentHost()) {
                                        onError(it.message ?: KettuStrings.t("Could not stop recording"))
                                    }
                                }
                                if (isCurrentHost()) recordingBusy = false
                            }
                        },
                    )
                }

                // Detailed records (24h verbose toggle + hours remaining + Delete records)
                if (needsDivider) {
                    Spacer(Modifier.height(12.dp))
                    HostCardDivider(startIndent = 0.dp)
                    Spacer(Modifier.height(12.dp))
                }
                needsDivider = true
                val rawDiagSettings = settings.diagnostics ?: HostSettings.Diagnostics()
                val effectiveVerboseUntil = verboseOverlay.effectiveOver(rawDiagSettings.verboseUntil)
                val diagSettings = rawDiagSettings.copy(verboseUntil = effectiveVerboseUntil)
                val verboseOn = diagSettings.isVerboseActive(hostUi.hostNow(nowMs))
                val hoursLeft = diagSettings.verboseHoursLeft(hostUi.hostNow(nowMs))
                val canClearVerbose = diagnostics?.canClearVerbose == true

                val onToggleVerbose: (Boolean) -> Unit = { enable ->
                    if (isOnline) {
                        val targetHost = host
                        val until = if (enable) {
                            floor(hostUi.hostNow()) + HostSettings.Diagnostics.VERBOSE_DURATION_MS
                        } else {
                            null
                        }
                        val (nextOverlay, token) = verboseOverlay.begin("verboseUntil") { until }
                        verboseOverlay = nextOverlay
                        scope.launch {
                            verboseMutex.withLock {
                                runCatching {
                                    val updated = targetHost.client.updateHostSettings(HostSettingsPatch().verboseUntil(until))
                                    if (!isCurrentHost()) return@runCatching
                                    verboseOverlay = verboseOverlay.commit(
                                        key = "verboseUntil",
                                        token = token,
                                        updatedServerValue = updated.diagnostics?.verboseUntil,
                                    )
                                    onSettingsUpdated(updated)
                                }.onFailure { err ->
                                    if (!isCurrentHost()) return@onFailure
                                    verboseOverlay = verboseOverlay.rollback("verboseUntil", token)
                                    onError(err.message ?: KettuStrings.t("Could not save setting"))
                                }
                            }
                        }
                    }
                }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = verboseOn,
                                enabled = isOnline,
                                onCheckedChange = onToggleVerbose,
                            ),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Detailed records"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t(
                                    "Also records the full messages with agents: prompts, code and tool output, with any keys an agent read. Turns off after 24 hours.",
                                ),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        KettuSwitch(
                            checked = verboseOn,
                            enabled = isOnline,
                            onCheckedChange = onToggleVerbose,
                            decorative = true,
                        )
                    }

                    if (verboseOn && hoursLeft != null) {
                        Text(
                            text = KettuStrings.tf("%lld hours left", hoursLeft),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    } else if (!verboseOn && canClearVerbose) {
                        KettuButton(
                            text = if (clearingVerbose) KettuStrings.t("Deleting…") else KettuStrings.t("Delete records"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = isOnline && !clearingVerbose && !verboseOverlay.hasPending,
                            onClick = { confirmClearVerbose = true },
                        )
                    }
                }

                // Logs path (copyable)
                val logsPath = details?.logsPath?.takeIf { it.isNotBlank() }
                if (logsPath != null) {
                    Spacer(Modifier.height(12.dp))
                    HostCardDivider(startIndent = 0.dp)
                    Spacer(Modifier.height(12.dp))
                    CopyableDiagnosticsRow(
                        label = KettuStrings.t("Logs"),
                        value = logsPath,
                        copied = copiedKey == "logs",
                        onCopy = { copyValue("logs", logsPath) },
                    )
                }

                // Redacted Android <-> host connection diagnostics summary for weak-network troubleshooting
                Spacer(Modifier.height(12.dp))
                HostCardDivider(startIndent = 0.dp)
                Spacer(Modifier.height(12.dp))
                val regionSnapshot by app.regionSnapshot.collectAsState()
                val connSummary = remember(hostUi, regionSnapshot, nowMs) {
                    buildConnectionDiagnosticsSummary(
                        host = host,
                        hostUi = hostUi,
                        regionSnapshot = regionSnapshot,
                        main = app.regions.main,
                        nowMs = nowMs,
                    )
                }
                CopyableDiagnosticsRow(
                    label = if (KettuStrings.isChinese()) "连接诊断摘要" else "Connection diagnostics",
                    value = connSummary.displayLine,
                    copied = copiedKey == "conn_diag",
                    onCopy = { copyValue("conn_diag", connSummary.clipboardReport) },
                )

                // Report a problem shortcut
                Spacer(Modifier.height(12.dp))
                HostCardDivider(startIndent = 0.dp)
                Spacer(Modifier.height(4.dp))
                HostNavRow(
                    title = KettuStrings.t("Report a problem"),
                    icon = KettuIcon.Bug,
                    enabled = isOnline,
                    onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.ReportProblem)) },
                )
            }
        }

        // 2. Debug mode card (strictly read-only + Restart normally on desktop hosts when on)
        if (diagnostics != null) {
            Column {
                KettuSectionHeader(title = KettuStrings.t("Debug mode"))
                Spacer(Modifier.height(4.dp))
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    if (!diagnostics.debug.on) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = KettuStrings.t("Debug mode"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            KettuTag(
                                text = KettuStrings.t("Off"),
                                color = colors.ink3,
                                background = colors.subtle,
                            )
                        }
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.Top,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = KettuStrings.t("Debug mode"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.t(
                                            "On until Tutti restarts. The ports are also listed in debug-ports.json in the logs folder.",
                                        ),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                                KettuTag(
                                    text = KettuStrings.t("On"),
                                    color = colors.warning,
                                    background = colors.warningTint,
                                )
                            }

                            if (diagnostics.canRestartNormally) {
                                KettuButton(
                                    text = if (restarting) KettuStrings.t("Restarting…") else KettuStrings.t("Restart normally"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !restarting && isOnline,
                                    onClick = { confirmRestartNormal = true },
                                )
                            }

                            if (diagnostics.showsDebugPorts) {
                                if (diagnostics.showsCDP) {
                                    HostCardDivider(startIndent = 0.dp)
                                    val cdpNote = when (diagnostics.debug.cdp) {
                                        HostDebugStatus.CDP.Pipe -> KettuStrings.t("Over a pipe")
                                        HostDebugStatus.CDP.Failed -> KettuStrings.t("Not open; the port may be taken")
                                        is HostDebugStatus.CDP.Port, null -> null
                                    }
                                    DebugPortRow(
                                        name = KettuStrings.t("DevTools Protocol"),
                                        value = diagnostics.debug.cdpAddress,
                                        note = cdpNote,
                                        isWarning = diagnostics.debug.cdp == HostDebugStatus.CDP.Failed,
                                        copied = copiedKey == "cdp",
                                        onCopy = { value -> copyValue("cdp", value) },
                                    )
                                }
                                diagnostics.debug.inspectors.forEach { inspector ->
                                    HostCardDivider(startIndent = 0.dp)
                                    val key = "inspector:${inspector.name}"
                                    DebugPortRow(
                                        name = inspector.name,
                                        value = inspector.url,
                                        note = null,
                                        isWarning = false,
                                        copied = copiedKey == key,
                                        onCopy = { value -> copyValue(key, value) },
                                    )
                                }
                            }
                        }
                    }
                }
                Spacer(Modifier.height(6.dp))
                Column(
                    modifier = Modifier.padding(horizontal = 4.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    if (!diagnostics.debug.on) {
                        Text(
                            text = KettuStrings.tf(
                                "Opens debugging ports on %@ for one run, so a developer can look into Tutti while it works.",
                                hostUi.name,
                            ),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        Text(
                            text = KettuStrings.tf("Debug mode can only be turned on from %@.", hostUi.name),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    } else if (!diagnostics.canRestartNormally) {
                        Text(
                            text = KettuStrings.tf("Restart Kettu on %@ to turn debug mode off.", hostUi.name),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }

    if (confirmClearVerbose) {
        AlertDialog(
            onDismissRequest = { confirmClearVerbose = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete records"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("Delete saved detailed diagnostic records from this computer?"),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmClearVerbose = false
                        if (!isOnline) return@TextButton
                        val targetHost = host
                        clearingVerbose = true
                        scope.launch {
                            runCatching {
                                targetHost.client.clearVerboseRecords()
                                if (isCurrentHost()) {
                                    app.showToast(KettuStrings.t("Detailed records deleted"))
                                }
                            }.onFailure {
                                if (isCurrentHost()) {
                                    onError(it.message ?: KettuStrings.t("Could not delete records"))
                                }
                            }
                            if (isCurrentHost()) clearingVerbose = false
                        }
                    },
                ) { Text(KettuStrings.t("Delete"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClearVerbose = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    if (confirmRestartNormal) {
        AlertDialog(
            onDismissRequest = { confirmRestartNormal = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Restart normally"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("Restart Kettu on %@ without debug mode?", hostUi.name),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRestartNormal = false
                        if (!isOnline) return@TextButton
                        val targetHost = host
                        val targetName = hostUi.name
                        restarting = true
                        scope.launch {
                            runCatching {
                                targetHost.client.restartNormally()
                                if (isCurrentHost()) {
                                    app.showToast(KettuStrings.tf("Restarting %@ normally…", targetName))
                                }
                            }.onFailure {
                                if (isCurrentHost()) {
                                    onError(it.message ?: KettuStrings.t("Could not restart"))
                                }
                            }
                            if (isCurrentHost()) restarting = false
                        }
                    },
                ) { Text(KettuStrings.t("Restart normally"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRestartNormal = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

/**
 * Live recording and debug mode banners shown on the Host dashboard while either state is active.
 */
@Composable
internal fun HostDiagnosticsBanners(
    host: HostModel,
    diagnostics: HostDiagnosticsStatus?,
    onError: (String) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    modifier: Modifier = Modifier,
) {
    if (diagnostics == null || (diagnostics.recording == null && !diagnostics.debug.on)) return
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostUi by host.state.collectAsState()
    var stopping by remember(host.id) { mutableStateOf(false) }

    var nowMs by remember(host.id) { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(host.id, diagnostics.recording != null) {
        if (diagnostics.recording == null) return@LaunchedEffect
        while (isActive) {
            nowMs = System.currentTimeMillis()
            delay(1_000L)
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        diagnostics.recording?.let { recording ->
            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                borderColor = colors.dangerBorder,
                backgroundColor = colors.dangerTint,
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Record, size = 16.dp, tint = colors.dangerStrong)
                    Text(
                        text = KettuStrings.t("Recording steps to reproduce"),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = recording.elapsedText(hostUi.hostNow(nowMs)),
                        style = KettuType.code.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.dangerStrong,
                    )
                }
                if (diagnostics.canRecord) {
                    Spacer(Modifier.height(8.dp))
                    KettuButton(
                        text = if (stopping) KettuStrings.t("Stopping…") else KettuStrings.t("Stop and report"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = !stopping && host.isOnline,
                        onClick = {
                            if (stopping) return@KettuButton
                            stopping = true
                            scope.launch {
                                runCatching {
                                    val result = host.client.stopDiagnosticsRecording()
                                    host.applyDiagnosticsStatus(diagnostics.copy(recording = null))
                                    val span = result.span
                                    if (span != null) {
                                        onNavigate(
                                            AppRoute.HostManage(
                                                hostId = host.id,
                                                page = HostManagePage.ReportProblem,
                                                recordedFrom = span.from,
                                                recordedTo = span.to,
                                            ),
                                        )
                                    }
                                }.onFailure { onError(it.message ?: KettuStrings.t("Could not stop recording")) }
                                stopping = false
                            }
                        },
                    )
                }
            }
        }

        if (diagnostics.debug.on) {
            HostBanner(
                title = KettuStrings.tf("%@ is running in debug mode.", hostUi.name),
                text = if (diagnostics.canRestartNormally) {
                    KettuStrings.t("View open debugging ports or restart normally.")
                } else {
                    KettuStrings.t("View open debugging ports.")
                },
                icon = KettuIcon.Bug,
                tone = "warn",
                actionLabel = KettuStrings.t("Details"),
                onAction = { onNavigate(AppRoute.HostSettings(host.id)) },
            )
        }
    }
}

@Composable
private fun RecordStepsBlock(
    recording: ReportRecording?,
    nowMs: Double,
    busy: Boolean,
    online: Boolean,
    onStart: () -> Unit,
    onStopAndReport: () -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = KettuStrings.t("Record steps to reproduce"),
                style = KettuType.rowTitle,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t(
                    "Turns on detailed records while you repeat the problem, for up to 30 minutes, then opens a report of just that time.",
                ),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }

        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (recording != null) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(colors.dangerStrong),
                    )
                    Text(
                        text = recording.elapsedText(nowMs),
                        style = KettuType.code.copy(fontSize = 13.sp),
                        color = colors.ink2,
                    )
                }
                Spacer(Modifier.weight(1f))
                if (busy) {
                    DotMatrix(size = 14.dp, color = colors.dangerStrong, animated = true)
                }
                KettuButton(
                    text = KettuStrings.t("Stop and report"),
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = !busy && online,
                    onClick = onStopAndReport,
                )
            } else {
                if (busy) {
                    DotMatrix(size = 14.dp, color = colors.ink2, animated = true)
                }
                KettuButton(
                    text = KettuStrings.t("Start recording"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = !busy && online,
                    onClick = onStart,
                )
            }
        }
    }
}

@Composable
private fun CopyableDiagnosticsRow(
    label: String,
    value: String,
    copied: Boolean,
    onCopy: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(text = label, style = KettuType.rowTitle, color = colors.ink)
            SelectionContainer {
                Text(
                    text = value,
                    style = KettuType.code.copy(fontSize = 12.5.sp),
                    color = colors.ink2,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(RoundedCornerShape(8.dp))
                .background(colors.subtle)
                .clickable(onClick = onCopy),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                size = 15.dp,
                tint = if (copied) colors.success else colors.ink2,
            )
        }
    }
}

@Composable
private fun DebugPortRow(
    name: String,
    value: String?,
    note: String?,
    isWarning: Boolean,
    copied: Boolean,
    onCopy: (String) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(text = name, style = KettuType.rowTitle, color = colors.ink)
            if (value != null) {
                SelectionContainer {
                    Text(
                        text = value,
                        style = KettuType.code.copy(fontSize = 12.5.sp),
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            } else {
                Text(
                    text = note ?: KettuStrings.t("Waiting for the port…"),
                    style = KettuType.facts,
                    color = if (isWarning) colors.warning else colors.ink3,
                )
            }
        }
        if (value != null) {
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.subtle)
                    .clickable { onCopy(value) },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                    size = 15.dp,
                    tint = if (copied) colors.success else colors.ink2,
                )
            }
        }
    }
}

private data class ConnectionDiagnosticsSummary(
    val displayLine: String,
    val clipboardReport: String,
)

private fun buildConnectionDiagnosticsSummary(
    host: HostModel,
    hostUi: HostUiState,
    regionSnapshot: RelayRegionService.Snapshot,
    main: String,
    nowMs: Long,
): ConnectionDiagnosticsSummary {
    val visual = hostUi.effectiveLinkVisual(nowMs)
    val routeLabel = hostUi.displayConnectionShort(regionSnapshot, main)
        .ifBlank { hostUi.displayReachLabel(regionSnapshot, main) }
        .ifBlank { visual.name }
    val syncTs = host.lastLiveSyncTimestampMs
    val syncAgeSec = if (syncTs > 0L) ((nowMs - syncTs) / 1000L).coerceAtLeast(0L) else null
    val syncDisplay = when {
        syncAgeSec == null -> if (KettuStrings.isChinese()) "未同步" else "Not synced"
        syncAgeSec < 60L -> if (KettuStrings.isChinese()) "${syncAgeSec}秒前同步" else "Synced ${syncAgeSec}s ago"
        else -> {
            val mins = syncAgeSec / 60L
            if (KettuStrings.isChinese()) "${mins}分钟前同步" else "Synced ${mins}m ago"
        }
    }
    val displayParts = buildList {
        add(routeLabel)
        add(syncDisplay)
        if (hostUi.retryAttempt > 0 && visual != cn.sparkon.tutti.ui.common.HostLinkVisual.Online) {
            add(if (KettuStrings.isChinese()) "重试 #${hostUi.retryAttempt}" else "Retry #${hostUi.retryAttempt}")
        }
        hostUi.failureReason?.rawValue?.let { add(it) }
    }
    val report = buildString {
        appendLine("Tutti Android ${BuildConfig.VERSION_NAME} (${BuildConfig.VERSION_CODE})")
        appendLine("hostPlatform=${hostUi.platform ?: "unknown"} hostVersion=${hostUi.effectiveVersion ?: "unknown"}")
        appendLine("state=${visual.name} route=$routeLabel hasStandby=${host.remote?.hasStandby == true}")
        appendLine("relayPref=${hostUi.relayRoutePreference.rawValue.substringBefore(":")} officialActive=${hostUi.officialRelayActive} ownRelay=${hostUi.ownRelay != null}")
        appendLine("retryAttempt=${hostUi.retryAttempt} failure=${hostUi.failureReason?.rawValue ?: "none"} closing=${hostUi.closingReason?.rawValue ?: "none"}")
        append("lastLiveSyncAgeSec=${syncAgeSec?.toString() ?: "none"}")
    }
    return ConnectionDiagnosticsSummary(
        displayLine = displayParts.joinToString(" · "),
        clipboardReport = report,
    )
}
