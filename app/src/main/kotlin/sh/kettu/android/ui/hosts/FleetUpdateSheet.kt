package cn.sparkon.tutti.ui.hosts

import android.content.ClipData
import android.content.ClipboardManager
import android.content.Context
import android.os.Build
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.LinearProgressIndicator
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.BuildConfig
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.AppUpdateState
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuBrandIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import sh.kettu.kit.model.FleetHostPhase
import sh.kettu.kit.model.FleetHostSkipReason
import sh.kettu.kit.model.FleetHostSnapshot
import sh.kettu.kit.model.FleetOverallPhase
import sh.kettu.kit.model.FleetUpdateStrategy
import sh.kettu.kit.model.FleetUpdateSummary
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.UpdateConfirmationAction
import sh.kettu.kit.remote.KnownHost

/**
 * Top banner shown on [HostsListScreen] whenever paired computers (or this Android device) have
 * updates available or an active multi-host update batch is in progress.
 */
@Composable
fun FleetUpdateBanner(
    summary: FleetUpdateSummary,
    localUpdateState: AppUpdateState,
    onOpen: () -> Unit,
    onUpdateAll: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val hasLocalUpdate = localUpdateState is AppUpdateState.Available ||
        localUpdateState is AppUpdateState.ReadyToInstall ||
        localUpdateState is AppUpdateState.NeedsInstallPermission
    val version = summary.highestTargetVersion
        ?: (localUpdateState as? AppUpdateState.Available)?.release?.version
        ?: (localUpdateState as? AppUpdateState.ReadyToInstall)?.release?.version
        ?: ""

    val title = when (summary.overallPhase) {
        FleetOverallPhase.Checking -> KettuStrings.t("Checking computers for updates…")
        FleetOverallPhase.Available -> KettuStrings.tf(
            "^[%lld computer](inflect: true) can update to %@",
            summary.triggerableCount,
            version,
        )
        FleetOverallPhase.Running -> KettuStrings.tf(
            "Updating computers · %lld/%lld",
            summary.updatedCount,
            summary.primaryHosts.size,
        )
        FleetOverallPhase.Attention -> KettuStrings.tf(
            "^[%lld computer](inflect: true) needs attention",
            summary.attentionCount + summary.failedCount,
        )
        FleetOverallPhase.Done -> KettuStrings.tf(
            "^[%lld computer](inflect: true) updated to %@",
            summary.updatedCount,
            version,
        )
        FleetOverallPhase.Idle -> if (hasLocalUpdate) {
            KettuStrings.tf("This Android device can update to %@", version)
        } else {
            KettuStrings.t("All computers are up to date")
        }
    }

    val subtitle = when (summary.overallPhase) {
        FleetOverallPhase.Checking -> KettuStrings.t("Checking online computers in parallel.")
        FleetOverallPhase.Available -> KettuStrings.t("Busy computers finish running turns first by default.")
        FleetOverallPhase.Running -> KettuStrings.t("Downloads and restarts run in parallel across online computers.")
        FleetOverallPhase.Attention -> KettuStrings.t("Other computers continue updating normally.")
        FleetOverallPhase.Done -> KettuStrings.t("Sessions come back automatically after restarting.")
        FleetOverallPhase.Idle -> if (hasLocalUpdate) {
            KettuStrings.t("Review and install the updated Android APK.")
        } else {
            KettuStrings.t("Nothing pending.")
        }
    }

    KettuCard(
        modifier = modifier.fillMaxWidth(),
        borderColor = if (summary.overallPhase == FleetOverallPhase.Attention) colors.attRing else colors.line,
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (summary.overallPhase == FleetOverallPhase.Running || summary.overallPhase == FleetOverallPhase.Checking) {
                Box(
                    modifier = Modifier.size(34.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    DotMatrix(
                        size = 22.dp,
                        color = if (summary.overallPhase == FleetOverallPhase.Checking) colors.ink3 else colors.fox,
                    )
                }
            } else {
                KettuBrandIcon(size = 34.dp)
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        if (summary.overallPhase == FleetOverallPhase.Running || summary.overallPhase == FleetOverallPhase.Attention) {
            Spacer(Modifier.height(10.dp))
            LinearProgressIndicator(
                progress = { maxOf(0.05f, summary.progress) },
                modifier = Modifier
                    .fillMaxWidth()
                    .height(4.dp)
                    .clip(RoundedCornerShape(999.dp)),
                color = if (summary.overallPhase == FleetOverallPhase.Attention) colors.attDot else colors.primaryInk,
                trackColor = colors.subtle,
                strokeCap = StrokeCap.Round,
            )
        }

        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = KettuStrings.t("Review"),
                onClick = onOpen,
                style = KettuButtonStyle.Subtle,
                compact = true,
                modifier = Modifier.weight(1f),
            )
            if (summary.overallPhase == FleetOverallPhase.Available && summary.triggerableCount > 0) {
                KettuButton(
                    text = KettuStrings.tf("Update all (%lld)", summary.triggerableCount),
                    onClick = onUpdateAll,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

/**
 * Interactive bottom sheet content orchestrating updates across all paired computers from Android,
 * paired with a local Android APK row that installs only after remote updates are dispatched.
 */
@Composable
fun FleetUpdateSheetContent(
    app: AppModel,
    hosts: List<HostModel>,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val fleetState by app.fleetUpdates.state.collectAsState()
    val localUpdateState by app.updater.state.collectAsState()
    val localAvailableRelease by app.updater.availableRelease.collectAsState()

    // Subscribe to every host's state so per-host progress and reconnects recompose immediately.
    hosts.forEach { host -> host.state.collectAsState() }

    // Periodic clock tick for evaluating the 90-second restart timeout hint.
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        app.fleetUpdates.bind(hosts)
        while (true) {
            delay(5_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    val summary = app.fleetUpdates.summary(hosts = hosts, controllerState = fleetState, nowMs = nowMs)
    val currentDeviceId = remember(app) {
        runCatching { KnownHost.deviceId(app.deviceKeyStore.key().publicKey) }.getOrNull()
    }
    var showSkipped by remember { mutableStateOf(false) }
    var copiedHostId by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp),
    ) {
        // Header row: title + refresh button (with 3x3 DotMatrix while checking) + close.
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(bottom = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Text(
                text = KettuStrings.t("Update all clients"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            if (fleetState.checkingAll) {
                Box(modifier = Modifier.size(36.dp), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 15.dp, color = colors.ink3)
                }
            } else {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    onClick = { app.fleetUpdates.checkAll(hosts) },
                    contentDescription = KettuStrings.t("Check all updates"),
                )
            }
            HostTopBarIconButton(
                icon = KettuIcon.Close,
                onClick = onDismiss,
                contentDescription = KettuStrings.t("Close"),
            )
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f, fill = false)
                .heightIn(max = 520.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Strategy selector while updates are ready to start.
            if (summary.overallPhase == FleetOverallPhase.Available && summary.primaryHosts.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = KettuStrings.t("When a computer has running sessions"),
                        style = KettuType.section,
                        color = colors.ink3,
                    )
                    KettuSegmentedControl(
                        options = listOf(
                            FleetUpdateStrategy.WhenIdle to KettuStrings.t("When idle"),
                            FleetUpdateStrategy.Now to KettuStrings.t("Restart now"),
                            FleetUpdateStrategy.DownloadOnly to KettuStrings.t("Download only"),
                        ),
                        selected = fleetState.strategy,
                        onSelect = { app.fleetUpdates.setStrategy(it) },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    Text(
                        text = KettuStrings.t("Computers with unsaved files are never restarted automatically."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }

            // Primary paired computers section.
            if (summary.primaryHosts.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = KettuStrings.tf(
                                "Computers · %lld/%lld",
                                summary.updatedCount,
                                summary.primaryHosts.size,
                            ),
                            style = KettuType.section,
                            color = colors.ink3,
                            modifier = Modifier.weight(1f),
                        )
                        summary.highestTargetVersion?.let { ver ->
                            Text(text = ver, style = KettuType.code, color = colors.ink3)
                        }
                    }

                    KettuCard(padding = PaddingValues(0.dp)) {
                        summary.primaryHosts.forEachIndexed { index, item ->
                            val host = hosts.firstOrNull { it.id == item.id }
                            if (host != null) {
                                FleetHostRow(
                                    item = item,
                                    host = host,
                                    currentDeviceId = currentDeviceId,
                                    onUpdateOne = { app.fleetUpdates.updateOne(host, joinBatch = true) },
                                    onRestartNow = { app.fleetUpdates.restartNow(host) },
                                    onConfirm = { reqId, action -> app.fleetUpdates.confirm(host, reqId, action) },
                                    onSkip = { app.fleetUpdates.skip(host) },
                                    onReconnect = { host.remote?.retry() },
                                )
                                if (index < summary.primaryHosts.lastIndex) {
                                    HorizontalDivider(
                                        color = colors.lineSubtle,
                                        thickness = 0.5.dp,
                                        modifier = Modifier.padding(horizontal = 14.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Local Android device section: installed last so remote dispatches are never interrupted.
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Text(
                    text = KettuStrings.t("This device"),
                    style = KettuType.section,
                    color = colors.ink3,
                )
                LocalAndroidUpdateCard(
                    state = localUpdateState,
                    availableRelease = localAvailableRelease,
                    remoteBusy = summary.overallPhase == FleetOverallPhase.Running ||
                        summary.overallPhase == FleetOverallPhase.Checking,
                    onInstall = {
                        val state = localUpdateState
                        when (state) {
                            is AppUpdateState.Available -> app.updater.downloadAndInstall(state.release)
                            is AppUpdateState.ReadyToInstall -> app.updater.retryInstall()
                            is AppUpdateState.NeedsInstallPermission -> app.updater.openInstallPermissionSettings()
                            is AppUpdateState.Failed -> app.updater.retryInstall()
                            else -> localAvailableRelease?.let { app.updater.downloadAndInstall(it) }
                        }
                    },
                    onCancelDownload = { app.updater.cancelDownload() },
                )
            }

            // Collapsed skipped section (offline, up-to-date, legacy daemon with `kettu update` copy).
            if (summary.skippedHosts.isNotEmpty()) {
                KettuCard(padding = PaddingValues(0.dp)) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showSkipped = !showSkipped }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                    ) {
                        Text(
                            text = KettuStrings.tf("Not included (%lld)", summary.skippedHosts.size),
                            style = KettuType.buttonSmall,
                            color = colors.ink2,
                            modifier = Modifier.weight(1f),
                        )
                        KettuIconView(
                            icon = if (showSkipped) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                            size = 16.dp,
                            tint = colors.ink3,
                        )
                    }
                    AnimatedVisibility(visible = showSkipped) {
                        Column {
                            summary.skippedHosts.forEachIndexed { index, item ->
                                HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
                                SkippedHostRow(
                                    item = item,
                                    copied = copiedHostId == item.id,
                                    onCopy = { cmd ->
                                        copyCommandToClipboard(context, cmd)
                                        copiedHostId = item.id
                                    },
                                )
                                if (index == summary.skippedHosts.lastIndex) {
                                    Spacer(Modifier.height(2.dp))
                                }
                            }
                        }
                    }
                }
            }
        }

        Spacer(Modifier.height(12.dp))

        // Bottom primary action bar.
        FleetBottomActionBar(
            summary = summary,
            localUpdateState = localUpdateState,
            localAvailableRelease = localAvailableRelease,
            onStartAll = { app.fleetUpdates.startUpdateAll(hosts) },
            onRetryFailed = { app.fleetUpdates.retryFailed(hosts) },
            onCancelRemaining = { app.fleetUpdates.cancelRemaining(hosts) },
            onInstallLocal = {
                val rel = localAvailableRelease
                when (val st = localUpdateState) {
                    is AppUpdateState.Available -> app.updater.downloadAndInstall(st.release)
                    is AppUpdateState.ReadyToInstall -> app.updater.retryInstall()
                    is AppUpdateState.NeedsInstallPermission -> app.updater.openInstallPermissionSettings()
                    else -> if (rel != null) app.updater.downloadAndInstall(rel)
                }
            },
            onContinueInBackground = onDismiss,
            onDone = {
                app.fleetUpdates.dismissCompleted(hosts)
                onDismiss()
            },
        )
        Spacer(Modifier.height(10.dp))
    }
}

@Composable
private fun FleetHostRow(
    item: FleetHostSnapshot,
    host: HostModel,
    currentDeviceId: String?,
    onUpdateOne: () -> Unit,
    onRestartNow: () -> Unit,
    onConfirm: (String, UpdateConfirmationAction) -> Unit,
    onSkip: () -> Unit,
    onReconnect: () -> Unit,
) {
    val colors = Palette.colors
    val versionLine = when {
        item.phase == FleetHostPhase.Updated -> KettuStrings.tf("%@ · Reconnected", item.currentVersion)
        item.targetVersion != null && item.targetVersion != item.currentVersion ->
            "${item.currentVersion} → ${item.targetVersion}"
        else -> item.currentVersion
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                HostSystemIcon(system = item.platform, size = 18.dp, tint = colors.ink)
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = item.name,
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = versionLine,
                    style = KettuType.code,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            FleetHostTrailingStatus(
                item = item,
                onUpdateOne = onUpdateOne,
                onRestartNow = onRestartNow,
            )
        }

        // Inline detail banner or progress bar per host phase.
        when (val phase = item.phase) {
            is FleetHostPhase.Downloading -> {
                LinearProgressIndicator(
                    progress = { (phase.percent / 100f).coerceIn(0.03f, 1f) },
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(4.dp)
                        .clip(RoundedCornerShape(999.dp)),
                    color = colors.primaryInk,
                    trackColor = colors.subtle,
                    strokeCap = StrokeCap.Round,
                )
            }

            FleetHostPhase.WaitingForIdle -> {
                FleetInlineBanner(
                    icon = KettuIcon.Clock,
                    tint = colors.warning,
                    background = colors.warningTint,
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = KettuStrings.tf(
                                "Restarts automatically after ^[%lld session](inflect: true) finish.",
                                maxOf(item.busySessions, 1),
                            ),
                            style = KettuType.facts,
                            color = colors.warning,
                            modifier = Modifier.weight(1f),
                        )
                        KettuButton(
                            text = KettuStrings.t("Restart now"),
                            onClick = onRestartNow,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                        )
                    }
                }
            }

            FleetHostPhase.AwaitingHostConfirmation -> {
                val isWin = item.hostConfirmation?.kind == HostUpdateStatus.HostConfirmation.Kind.WindowsSystem ||
                    item.hostConfirmation?.platform == "win32"
                FleetInlineBanner(
                    icon = KettuIcon.Shield,
                    tint = colors.att,
                    background = colors.attTint,
                ) {
                    Text(
                        text = if (isWin) {
                            KettuStrings.tf(
                                "Approve the Windows UAC / SmartScreen prompt on %@ to finish installing.",
                                item.name,
                            )
                        } else {
                            KettuStrings.tf(
                                "Approve the system authorization prompt on %@ to continue.",
                                item.name,
                            )
                        },
                        style = KettuType.facts,
                        color = colors.att,
                    )
                }
            }

            FleetHostPhase.AwaitingConfirmation -> {
                val conf = item.confirmation
                if (conf != null) {
                    val canAnswer = conf.canAnswer(currentDeviceId ?: host.ownDeviceId)
                    if (item.unsavedFiles > 0) {
                        FleetInlineBanner(
                            icon = KettuIcon.Alert,
                            tint = colors.danger,
                            background = colors.dangerTint,
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    text = KettuStrings.tf(
                                        "%@ has ^[%lld unsaved file](inflect: true). Save on the computer first, skip it, or restart without saving.",
                                        item.name,
                                        item.unsavedFiles,
                                    ),
                                    style = KettuType.facts,
                                    color = colors.danger,
                                )
                                if (canAnswer) {
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        KettuButton(
                                            text = KettuStrings.t("Skip"),
                                            onClick = onSkip,
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                        )
                                        if (conf.allowsNow) {
                                            KettuButton(
                                                text = KettuStrings.t("Restart without saving"),
                                                onClick = { onConfirm(conf.requestId, UpdateConfirmationAction.NOW) },
                                                style = KettuButtonStyle.Danger,
                                                compact = true,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    } else if (canAnswer) {
                        FleetInlineBanner(
                            icon = KettuIcon.Alert,
                            tint = colors.warning,
                            background = colors.warningTint,
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    text = KettuStrings.tf(
                                        "Work is still running on %@. Choose when to restart.",
                                        item.name,
                                    ),
                                    style = KettuType.facts,
                                    color = colors.warning,
                                )
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    if (conf.allowsWhenIdle) {
                                        KettuButton(
                                            text = KettuStrings.t("When idle"),
                                            onClick = { onConfirm(conf.requestId, UpdateConfirmationAction.WHEN_IDLE) },
                                            style = KettuButtonStyle.Primary,
                                            compact = true,
                                        )
                                    }
                                    if (conf.allowsNow) {
                                        KettuButton(
                                            text = KettuStrings.t("Restart now"),
                                            onClick = { onConfirm(conf.requestId, UpdateConfirmationAction.NOW) },
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                        )
                                    }
                                    KettuButton(
                                        text = KettuStrings.t("Skip"),
                                        onClick = onSkip,
                                        style = KettuButtonStyle.Ghost,
                                        compact = true,
                                    )
                                }
                            }
                        }
                    } else {
                        FleetInlineBanner(
                            icon = KettuIcon.Info,
                            tint = colors.ink2,
                            background = colors.subtle,
                        ) {
                            Text(
                                text = KettuStrings.tf(
                                    "Waiting for confirmation on %@.",
                                    conf.initiator.deviceName ?: item.name,
                                ),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                    }
                }
            }

            FleetHostPhase.Restarting -> {
                if (item.restartTimedOut) {
                    FleetInlineBanner(
                        icon = KettuIcon.Clock,
                        tint = colors.warning,
                        background = colors.warningTint,
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(
                                text = KettuStrings.tf(
                                    "Taking longer than usual. Check %@ for a system prompt.",
                                    item.name,
                                ),
                                style = KettuType.facts,
                                color = colors.warning,
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = KettuStrings.t("Reconnect"),
                                onClick = onReconnect,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                            )
                        }
                    }
                }
            }

            FleetHostPhase.Failed -> {
                FleetInlineBanner(
                    icon = KettuIcon.AlertCircle,
                    tint = colors.danger,
                    background = colors.dangerTint,
                ) {
                    Text(
                        text = item.error ?: KettuStrings.t("Update failed. Other computers continue normally."),
                        style = KettuType.facts,
                        color = colors.danger,
                    )
                }
            }

            else -> Unit
        }
    }
}

@Composable
private fun FleetHostTrailingStatus(
    item: FleetHostSnapshot,
    onUpdateOne: () -> Unit,
    onRestartNow: () -> Unit,
) {
    val colors = Palette.colors
    when (val phase = item.phase) {
        FleetHostPhase.Available -> {
            if (item.busySessions > 0) {
                KettuTag(
                    text = KettuStrings.tf("^[%lld running](inflect: true)", item.busySessions),
                    color = colors.warning,
                    background = colors.warningTint,
                )
            } else {
                KettuButton(
                    text = KettuStrings.t("Update"),
                    onClick = onUpdateOne,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                )
            }
        }

        is FleetHostPhase.Downloading -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 13.dp, color = colors.fox)
                Text(text = "${phase.percent}%", style = KettuType.code, color = colors.ink2)
            }
        }

        FleetHostPhase.Ready -> {
            KettuButton(
                text = KettuStrings.t("Restart"),
                onClick = onRestartNow,
                style = KettuButtonStyle.Subtle,
                compact = true,
            )
        }

        FleetHostPhase.WaitingForIdle -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 13.dp, color = colors.ink3)
                Text(text = KettuStrings.t("Waiting"), style = KettuType.facts, color = colors.warning)
            }
        }

        FleetHostPhase.AwaitingHostConfirmation -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 13.dp, color = colors.fox)
                KettuTag(
                    text = KettuStrings.t("Confirm on host"),
                    color = colors.att,
                    background = colors.attTint,
                )
            }
        }

        FleetHostPhase.AwaitingConfirmation -> {
            KettuTag(
                text = if (item.unsavedFiles > 0) KettuStrings.t("Unsaved files") else KettuStrings.t("Needs confirm (tag)"),
                color = if (item.unsavedFiles > 0) colors.danger else colors.att,
                background = if (item.unsavedFiles > 0) colors.dangerTint else colors.attTint,
            )
        }

        FleetHostPhase.Restarting -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 13.dp, color = colors.fox)
                Text(text = KettuStrings.t("Restarting…"), style = KettuType.facts, color = colors.ink2)
            }
        }

        FleetHostPhase.Updated -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                KettuIconView(icon = KettuIcon.CheckCircle, size = 15.dp, tint = colors.success)
                Text(
                    text = KettuStrings.t("Updated"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.success,
                )
            }
        }

        FleetHostPhase.Failed -> {
            KettuButton(
                text = KettuStrings.t("Retry"),
                onClick = onUpdateOne,
                style = KettuButtonStyle.Primary,
                compact = true,
            )
        }

        FleetHostPhase.Checking -> {
            DotMatrix(size = 13.dp, color = colors.ink3)
        }

        FleetHostPhase.Skipped -> Unit
    }
}

@Composable
private fun LocalAndroidUpdateCard(
    state: AppUpdateState,
    availableRelease: sh.kettu.kit.update.AndroidReleaseInfo?,
    remoteBusy: Boolean,
    onInstall: () -> Unit,
    onCancelDownload: () -> Unit,
) {
    val colors = Palette.colors
    val deviceLabel = remember { Build.MODEL?.takeIf { it.isNotBlank() } ?: "Android" }
    val targetVersion = when (state) {
        is AppUpdateState.Available -> state.release.version
        is AppUpdateState.Downloading -> state.release.version
        is AppUpdateState.Verifying -> state.release.version
        is AppUpdateState.ReadyToInstall -> state.release.version
        is AppUpdateState.NeedsInstallPermission -> state.release.version
        is AppUpdateState.Failed -> state.release?.version
        else -> availableRelease?.version
    }

    val subtitle = when (state) {
        is AppUpdateState.Checking -> KettuStrings.t("Checking Android release…")
        is AppUpdateState.Downloading -> "${BuildConfig.VERSION_NAME} → ${state.release.version}"
        is AppUpdateState.Verifying -> KettuStrings.t("Verifying APK checksum…")
        is AppUpdateState.NeedsInstallPermission -> KettuStrings.t("Allow app installs from Kettu to continue")
        is AppUpdateState.ReadyToInstall -> "${BuildConfig.VERSION_NAME} → ${state.release.version}"
        is AppUpdateState.Available -> if (remoteBusy) {
            KettuStrings.tf("%@ → %@ · Installs last after computers settle", BuildConfig.VERSION_NAME, state.release.version)
        } else {
            "${BuildConfig.VERSION_NAME} → ${state.release.version}"
        }
        is AppUpdateState.Failed -> state.message
        else -> if (targetVersion != null) {
            "${BuildConfig.VERSION_NAME} → $targetVersion"
        } else {
            KettuStrings.tf("Android %@ · Up to date", BuildConfig.VERSION_NAME)
        }
    }

    KettuCard {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Phone, size = 18.dp, tint = colors.ink)
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = deviceLabel,
                        style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    KettuTag(text = KettuStrings.t("This device"))
                }
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = if (state is AppUpdateState.Failed) colors.danger else colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            when (state) {
                is AppUpdateState.Checking -> DotMatrix(size = 13.dp, color = colors.ink3)
                is AppUpdateState.Downloading -> {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        DotMatrix(size = 13.dp, color = colors.fox)
                        Text(
                            text = "${(state.progress * 100f).toInt()}%",
                            style = KettuType.code,
                            color = colors.ink2,
                        )
                    }
                }
                is AppUpdateState.Verifying -> DotMatrix(size = 13.dp, color = colors.fox)
                is AppUpdateState.NeedsInstallPermission -> {
                    KettuButton(
                        text = KettuStrings.t("Allow"),
                        onClick = onInstall,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                    )
                }
                is AppUpdateState.ReadyToInstall -> {
                    KettuButton(
                        text = KettuStrings.t("Install"),
                        onClick = onInstall,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = !remoteBusy,
                    )
                }
                is AppUpdateState.Available -> {
                    KettuButton(
                        text = KettuStrings.t("Update"),
                        onClick = onInstall,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = !remoteBusy,
                    )
                }
                is AppUpdateState.Failed -> {
                    KettuButton(
                        text = KettuStrings.t("Retry"),
                        onClick = onInstall,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                    )
                }
                else -> {
                    if (targetVersion != null) {
                        KettuButton(
                            text = KettuStrings.t("Update"),
                            onClick = onInstall,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = !remoteBusy,
                        )
                    } else {
                        KettuIconView(icon = KettuIcon.CheckCircle, size = 16.dp, tint = colors.success)
                    }
                }
            }
        }

        if (state is AppUpdateState.Downloading) {
            Spacer(Modifier.height(8.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                LinearProgressIndicator(
                    progress = { maxOf(0.03f, state.progress) },
                    modifier = Modifier
                        .weight(1f)
                        .height(4.dp)
                        .clip(RoundedCornerShape(999.dp)),
                    color = colors.primaryInk,
                    trackColor = colors.subtle,
                    strokeCap = StrokeCap.Round,
                )
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    onClick = onCancelDownload,
                    style = KettuButtonStyle.Ghost,
                    compact = true,
                )
            }
        }
    }
}

@Composable
private fun SkippedHostRow(
    item: FleetHostSnapshot,
    copied: Boolean,
    onCopy: (String) -> Unit,
) {
    val colors = Palette.colors
    val reason = when (item.skipReason) {
        FleetHostSkipReason.Offline -> KettuStrings.t("Offline")
        FleetHostSkipReason.UpToDate -> KettuStrings.t("Up to date")
        FleetHostSkipReason.Development -> KettuStrings.t("Development build")
        FleetHostSkipReason.PackageManager -> KettuStrings.t("Managed by package manager")
        FleetHostSkipReason.LinkOnly -> KettuStrings.t("Manual DMG download required")
        FleetHostSkipReason.ManualDaemon -> KettuStrings.t("Legacy daemon · run kettu update")
        null -> KettuStrings.t("Up to date")
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = item.name,
                style = KettuType.rowTitle,
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = reason,
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        val cmd = item.manualCommand
        if (cmd != null) {
            KettuButton(
                text = if (copied) KettuStrings.t("Copied") else cmd,
                icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                onClick = { onCopy(cmd) },
                style = KettuButtonStyle.Subtle,
                compact = true,
            )
        } else {
            Text(text = item.currentVersion, style = KettuType.code, color = colors.ink3)
        }
    }
}

@Composable
private fun FleetInlineBanner(
    icon: KettuIcon,
    tint: Color,
    background: Color,
    content: @Composable () -> Unit,
) {
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(background)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 16.dp,
            tint = tint,
            modifier = Modifier.padding(top = 1.dp),
        )
        Box(modifier = Modifier.weight(1f)) {
            content()
        }
    }
}

@Composable
private fun FleetBottomActionBar(
    summary: FleetUpdateSummary,
    localUpdateState: AppUpdateState,
    localAvailableRelease: sh.kettu.kit.update.AndroidReleaseInfo?,
    onStartAll: () -> Unit,
    onRetryFailed: () -> Unit,
    onCancelRemaining: () -> Unit,
    onInstallLocal: () -> Unit,
    onContinueInBackground: () -> Unit,
    onDone: () -> Unit,
) {
    val localVersion = when (localUpdateState) {
        is AppUpdateState.Available -> localUpdateState.release.version
        is AppUpdateState.ReadyToInstall -> localUpdateState.release.version
        is AppUpdateState.NeedsInstallPermission -> localUpdateState.release.version
        else -> localAvailableRelease?.version
    }
    val localReadyToTrigger = localVersion != null &&
        localUpdateState !is AppUpdateState.Downloading &&
        localUpdateState !is AppUpdateState.Verifying

    when {
        summary.overallPhase == FleetOverallPhase.Available && summary.triggerableCount > 0 -> {
            KettuButton(
                text = KettuStrings.tf("Update all computers (%lld)", summary.triggerableCount),
                onClick = onStartAll,
                style = KettuButtonStyle.Primary,
                modifier = Modifier.fillMaxWidth(),
            )
        }

        summary.overallPhase == FleetOverallPhase.Attention && summary.failedCount > 0 -> {
            KettuButton(
                text = KettuStrings.tf("Retry failed (%lld)", summary.failedCount),
                onClick = onRetryFailed,
                style = KettuButtonStyle.Primary,
                modifier = Modifier.fillMaxWidth(),
            )
        }

        summary.overallPhase == FleetOverallPhase.Running -> {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    onClick = onCancelRemaining,
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Continue in background"),
                    onClick = onContinueInBackground,
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.weight(1.4f),
                )
            }
        }

        (summary.overallPhase == FleetOverallPhase.Done || summary.overallPhase == FleetOverallPhase.Idle) &&
            localReadyToTrigger -> {
            // Remote hosts have settled; safely offer to install this Android device's APK last.
            KettuButton(
                text = KettuStrings.tf("Update this Android (%@)", localVersion),
                onClick = onInstallLocal,
                style = KettuButtonStyle.Primary,
                modifier = Modifier.fillMaxWidth(),
            )
        }

        summary.overallPhase == FleetOverallPhase.Done -> {
            KettuButton(
                text = KettuStrings.t("Done"),
                onClick = onDone,
                style = KettuButtonStyle.Primary,
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

private fun copyCommandToClipboard(context: Context, command: String) {
    val cm = context.getSystemService(Context.CLIPBOARD_SERVICE) as? ClipboardManager ?: return
    cm.setPrimaryClip(ClipData.newPlainText("Tutti update command", command))
}
