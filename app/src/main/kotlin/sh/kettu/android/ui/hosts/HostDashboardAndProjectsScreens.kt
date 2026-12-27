package cn.sparkon.tutti.ui.hosts

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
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
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.StrokeJoin
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUpdateBadge
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.shouldApplyDeferredNavigation
import java.util.concurrent.atomic.AtomicBoolean
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.bots.BotWorkAttributionChip
import cn.sparkon.tutti.ui.bots.resolveBotSessionSourceLabel
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AttentionCountBadge
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.PinActionRunner
import cn.sparkon.tutti.ui.common.PinPlacesBottomSheet
import cn.sparkon.tutti.ui.common.PinSheetRequest
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.ProjectIconPickerSheet
import cn.sparkon.tutti.ui.common.showsComputerPinPlace
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlaceOption
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.buildPinMenuSpec
import cn.sparkon.tutti.ui.remotedesktop.RemoteDesktopHostNavEntry
import cn.sparkon.tutti.ui.remotedesktop.rememberRemoteDesktopStatus
import cn.sparkon.tutti.ui.remotedesktop.remoteDesktopPathText
import sh.kettu.kit.client.addProject
import sh.kettu.kit.client.completePath
import sh.kettu.kit.client.diagnosticsStatus
import sh.kettu.kit.client.gitStatus
import sh.kettu.kit.client.remoteStatus
import sh.kettu.kit.client.removeProject
import sh.kettu.kit.client.routines
import sh.kettu.kit.client.setWorktreeSettings
import sh.kettu.kit.client.syncStatus
import sh.kettu.kit.client.updateHostSettings
import sh.kettu.kit.client.usageTotal
import sh.kettu.kit.client.worktreeSettings
import sh.kettu.kit.model.BranchName
import sh.kettu.kit.model.HostBattery
import sh.kettu.kit.model.HostConfigSyncState
import sh.kettu.kit.model.HostLoad
import sh.kettu.kit.model.HostPowerLoad
import sh.kettu.kit.model.HostSettingsPatch
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.LiveLoad
import sh.kettu.kit.model.ProjectIcon
import sh.kettu.kit.model.LoadLevel
import sh.kettu.kit.model.PathCompletion
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectWorktreeSettings
import sh.kettu.kit.model.RemoteAccessStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SessionWork
import sh.kettu.kit.model.UsageTotal
import sh.kettu.kit.model.waitsForTasks
import sh.kettu.kit.model.work
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.HostRelayPreference
import sh.kettu.kit.remote.OwnRelay
import java.text.SimpleDateFormat
import java.util.Calendar
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

// ============================================================================
// 4. HostDashboardScreen：单台电脑主机仪表盘（实时负载 4 格卡 + 完整管理入口）
// ============================================================================

@Composable
fun HostDashboardScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenProviders: (() -> Unit)? = null,
    onOpenSshServers: (() -> Unit)? = null,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val online = hostUi.linkVisual == HostLinkVisual.Online
    val visualLink = hostUi.effectiveLinkVisual()
    val details = hostUi.hostDetails
    val updates = hostUi.updateStatus
    val updateBadge = hostUi.updateBadge()

    var remote by remember(host.id) { mutableStateOf<RemoteAccessStatus?>(null) }
    var syncState by remember(host.id) { mutableStateOf<HostConfigSyncState?>(null) }
    var todayUsage by remember(host.id) { mutableStateOf<UsageTotal?>(null) }
    var activeRoutinesCount by remember(host.id) { mutableStateOf<Int?>(null) }
    val remoteDesktopStatus = rememberRemoteDesktopStatus(host = host, online = online)
    var showOverflowMenu by remember { mutableStateOf(false) }
    var showRenameDialog by remember { mutableStateOf(false) }
    var renameDraft by remember(host.id) { mutableStateOf(hostUi.name) }
    var confirmForget by remember { mutableStateOf(false) }
    var revoking by remember(host.id) { mutableStateOf(false) }
    val boundOwner = hostUi.accountId?.takeIf { app.account.workspace != null }
    val revokeLabel = if (KettuStrings.isChinese()) "撤销访问" else "Revoke access"
    // Local overlay sub-navigation for Model Providers & SSH Servers until Integration wires routes.
    var localSubScreen by remember(host.id) { mutableStateOf<String?>(null) }

    if (localSubScreen == "providers") {
        BackHandler { localSubScreen = null }
        ModelProvidersScreen(
            app = app,
            host = host,
            onBack = { localSubScreen = null },
            onNavigate = onNavigate,
        )
        return
    }
    if (localSubScreen == "ssh") {
        BackHandler { localSubScreen = null }
        SshServersScreen(
            app = app,
            host = host,
            onBack = { localSubScreen = null },
        )
        return
    }

    // 进入仪表盘自动监听实时系统负载，离开自动停止释放租约
    DisposableEffect(host.id) {
        host.startWatchingLoad()
        onDispose { host.stopWatchingLoad() }
    }

    LaunchedEffect(host.id, online) {
        if (!online) return@LaunchedEffect
        host.refreshUpdateAdminState()
        runCatching { host.client.remoteStatus() }.onSuccess { remote = it }
        runCatching { host.client.syncStatus() }.onSuccess { syncState = it }
        runCatching {
            val cal = Calendar.getInstance().apply {
                set(Calendar.HOUR_OF_DAY, 0)
                set(Calendar.MINUTE, 0)
                set(Calendar.SECOND, 0)
                set(Calendar.MILLISECOND, 0)
            }
            host.client.usageTotal(from = cal.timeInMillis.toDouble(), to = System.currentTimeMillis().toDouble())
        }.onSuccess { todayUsage = it }
        runCatching { host.client.routines() }.onSuccess { list ->
            activeRoutinesCount = list.routines.count { it.state.rawValue == "on" }
        }
        if (hostUi.hostDetails?.diagnostics != false) {
            runCatching { host.client.diagnosticsStatus() }.onSuccess { status ->
                host.applyDiagnosticsStatus(status)
            }
        }
    }

    val pendingUpdateVersion = remember(updates, hostUi.updateReadyVersion) {
        when (val st = updates?.state) {
            is HostUpdateStatus.State.Ready -> if (updates.dismissed != st.version) st.version else null
            is HostUpdateStatus.State.Available -> if (updates.dismissed != st.version) st.version else null
            else -> hostUi.updateReadyVersion
        }
    }

    val activeSessions = remember(hostUi.sessions) { hostUi.visibleSessions }
    val archivedCount = remember(hostUi.sessions) { hostUi.archivedSessions.size }
    val syncPendingCount = syncState?.pendingAttentionCount ?: 0

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = hostUi.name,
            titlePlatform = hostUi.platform,
            subtitle = hostUi.displayReachLabel(regionSnapshot, app.regions.main).ifBlank { null },
            onBack = onBack,
            trailing = {
                Box {
                    HostTopBarIconButton(
                        icon = KettuIcon.More,
                        onClick = { showOverflowMenu = true },
                        contentDescription = KettuStrings.t("More"),
                    )
                    DropdownMenu(
                        expanded = showOverflowMenu,
                        onDismissRequest = { showOverflowMenu = false },
                        containerColor = colors.card,
                    ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("New session here"), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 18.dp, tint = colors.ink2) },
                            enabled = online,
                            onClick = {
                                showOverflowMenu = false
                                onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = host.id)))
                            },
                        )
                        if (remoteDesktopStatus?.isReady == true) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Remote desktop"), color = colors.ink) },
                                leadingIcon = { KettuIconView(icon = KettuIcon.Computer, size = 18.dp, tint = colors.control) },
                                enabled = online,
                                onClick = {
                                    showOverflowMenu = false
                                    onNavigate(AppRoute.RemoteDesktop(host.id))
                                },
                            )
                        }
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Rename…"), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 18.dp, tint = colors.ink2) },
                            onClick = {
                                showOverflowMenu = false
                                renameDraft = hostUi.name
                                showRenameDialog = true
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Reconnect"), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Refresh, size = 18.dp, tint = colors.ink2) },
                            enabled = host.remote != null,
                            onClick = {
                                showOverflowMenu = false
                                host.remote?.retry()
                                app.showToast(KettuStrings.t("Reconnecting…"))
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(if (boundOwner == null) KettuStrings.t("Remove from this device…") else revokeLabel, color = colors.dangerStrong) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Unlink, size = 18.dp, tint = colors.dangerStrong) },
                            onClick = {
                                showOverflowMenu = false
                                confirmForget = true
                            },
                        )
                    }
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 12.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // 顶部主机信息卡
            item {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(50.dp)
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.subtle),
                            contentAlignment = Alignment.Center,
                        ) {
                            HostSystemIcon(system = hostUi.platform, size = 26.dp, tint = colors.ink)
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                            Text(
                                text = hostUi.name,
                                style = KettuType.navTitle.copy(fontSize = 18.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val sysLabel = details?.system ?: platformDisplayName(hostUi.platform)
                            val verLabel = hostUi.effectiveVersion
                            Text(
                                text = listOfNotNull(sysLabel, verLabel?.let { "Tutti $it" }).joinToString(" · "),
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                ConnectionStatusDot(state = visualLink, size = 7.dp)
                                Text(
                                    text = when {
                                        !online && hostUi.isActivelyRestartingForUpdate() ->
                                            KettuStrings.t("Restarting to install update…")
                                        hostUi.linkVisual == HostLinkVisual.Online ->
                                            hostUi.displayReachLabel(regionSnapshot, app.regions.main).ifBlank { KettuStrings.t("Online") }
                                        hostUi.linkVisual == HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
                                        hostUi.linkVisual == HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
                                        hostUi.linkVisual == HostLinkVisual.Failed -> hostUi.displayNotice() ?: KettuStrings.t("Couldn't connect")
                                        else -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
                                    },
                                    style = KettuType.facts,
                                    color = if (online) colors.ink2 else colors.ink3,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (hostUi.canRetry && host.remote != null && !hostUi.isActivelyRestartingForUpdate()) {
                            KettuButton(
                                text = KettuStrings.t("Retry"),
                                icon = KettuIcon.Refresh,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = { host.remote.retry() },
                            )
                        }
                    }

                    Spacer(Modifier.height(14.dp))
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Spacer(Modifier.height(12.dp))

                    // 三格会话快速计数条（Running / Needs you / All）
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        DashboardFigureTile(
                            count = hostUi.runningCount,
                            label = KettuStrings.t("Running"),
                            accent = if (hostUi.runningCount > 0) colors.fox else colors.ink,
                            modifier = Modifier.weight(1f),
                            onClick = { onNavigate(AppRoute.HostSessions(host.id, "running")) },
                        )
                        DashboardFigureTile(
                            count = hostUi.waitingCount,
                            label = KettuStrings.t("Needs you"),
                            accent = if (hostUi.waitingCount > 0) colors.att else colors.ink,
                            modifier = Modifier.weight(1f),
                            onClick = { onNavigate(AppRoute.HostSessions(host.id, "waiting")) },
                        )
                        DashboardFigureTile(
                            count = activeSessions.size,
                            label = KettuStrings.t("All"),
                            accent = colors.ink,
                            modifier = Modifier.weight(1f),
                            onClick = { onNavigate(AppRoute.HostSessions(host.id, "all")) },
                        )
                    }
                }
            }

            // Live diagnostics banners (active reproduction recording or debug mode)
            val liveDiagnostics = hostUi.diagnosticsStatus
            if (liveDiagnostics != null && (liveDiagnostics.recording != null || liveDiagnostics.debug.on)) {
                item {
                    HostDiagnosticsBanners(
                        host = host,
                        diagnostics = liveDiagnostics,
                        onError = { msg -> app.showToast(msg) },
                        onNavigate = onNavigate,
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }

            // 更新生命周期与离线提示横幅（更新重启期间展示温和重连提示，而非通用离线告警）
            val activePhase = updates?.effectivePhase
            if (hostUi.isRestartingForUpdate) {
                item {
                    HostBanner(
                        title = KettuStrings.tf("%@ is restarting to install an update.", hostUi.name),
                        text = KettuStrings.t("This device will reconnect automatically once it finishes."),
                        icon = KettuIcon.Refresh,
                        tone = "info",
                        actionLabel = KettuStrings.t("Details"),
                        onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            } else {
                val completed = hostUi.completedUpdate
                if (completed != null) {
                    item {
                        HostBanner(
                            title = KettuStrings.tf("Updated to Kettu %@", completed.toVersion),
                            text = KettuStrings.tf("Upgraded from %@ on %@.", completed.fromVersion, hostUi.name),
                            icon = KettuIcon.CheckCircle,
                            tone = "ok",
                            onDismiss = { host.dismissCompletedUpdate() },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                } else if (activePhase == HostUpdateStatus.Phase.AwaitingHostConfirmation) {
                    item {
                        HostBanner(
                            title = KettuStrings.tf("Confirm on %@", hostUi.name),
                            text = KettuStrings.t("Installer needs system confirmation on the computer"),
                            icon = KettuIcon.Shield,
                            tone = "fox",
                            actionLabel = KettuStrings.t("Details"),
                            onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                } else if (activePhase == HostUpdateStatus.Phase.AwaitingConfirmation) {
                    item {
                        HostBanner(
                            title = KettuStrings.t("Confirm update"),
                            text = KettuStrings.tf("Work is still running on %@", hostUi.name),
                            icon = KettuIcon.Alert,
                            tone = "fox",
                            actionLabel = KettuStrings.t("Confirm"),
                            onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                } else if (activePhase == HostUpdateStatus.Phase.WaitingForIdle) {
                    item {
                        HostBanner(
                            text = KettuStrings.t("Waiting to restart"),
                            icon = KettuIcon.Clock,
                            tone = "info",
                            actionLabel = KettuStrings.t("Details"),
                            onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                } else if (activePhase == HostUpdateStatus.Phase.Downloading) {
                    val pct = (updates.downloadPercent ?: 0.0).roundToInt()
                    val target = updates.targetVersion ?: ""
                    item {
                        HostBanner(
                            text = KettuStrings.tf("Downloading %@ (%lld%%)", target, pct),
                            icon = KettuIcon.Download,
                            tone = "info",
                            actionLabel = KettuStrings.t("Details"),
                            onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                } else if (!pendingUpdateVersion.isNullOrBlank()) {
                    item {
                        HostBanner(
                            text = KettuStrings.tf("Kettu %@ is ready to install on %@", pendingUpdateVersion, hostUi.name),
                            icon = KettuIcon.Download,
                            tone = "info",
                            actionLabel = KettuStrings.t("Update"),
                            onAction = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                }

                // 离线提示横幅（非更新重启期展示）
                if (!online) {
                    item {
                        val notice = hostUi.displayNotice()
                        val bannerText = if (!notice.isNullOrBlank()) {
                            "$notice\n${KettuStrings.tf("You can still read saved sessions. Management actions wait until %@ is back.", hostUi.name)}"
                        } else {
                            KettuStrings.tf("You can still read saved sessions. Management actions wait until %@ is back.", hostUi.name)
                        }
                        HostBanner(
                            text = bannerText,
                            icon = KettuIcon.WifiOff,
                            tone = "warn",
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }
                }
            }

            // Active route, failover status, Remote Desktop path, and per-host route override (three-tier + dual-relay).
            if (host.remote != null || hostUi.ownRelay != null || hostUi.ownRelays.isNotEmpty()) {
                item(key = "host_connection_detail") {
                    val routeStatus = remember(hostUi, regionSnapshot, app.regions.main) {
                        RelayDisplay.computeHostDetailRouteStatus(
                            hostUi = hostUi,
                            snapshot = regionSnapshot,
                            main = app.regions.main,
                        )
                    }
                    val availablePathsText = RelayDisplay.formatHostAvailablePaths(hostUi)
                    val directAddr = hostUi.primaryDirectAddress
                    val deviceName = hostUi.deviceName?.trim()?.takeIf { it.isNotEmpty() }
                    val ownOnlyHost = (hostUi.ownRelay != null || hostUi.ownRelays.isNotEmpty()) && !hostUi.usesKettuRelay

                    KettuSectionHeader(title = KettuStrings.t("Connection"))
                    Spacer(Modifier.height(4.dp))

                    // Live failover banner when active priority tier != primary.
                    if (routeStatus.isFallback && routeStatus.fallbackReason != null) {
                        HostBanner(
                            title = KettuStrings.tf("Failover active · #%lld", routeStatus.activeRank ?: 2),
                            text = routeStatus.fallbackReason,
                            icon = KettuIcon.Alert,
                            tone = "warn",
                            modifier = Modifier
                                .padding(horizontal = 16.dp)
                                .padding(bottom = 8.dp),
                        )
                    }

                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        padding = PaddingValues(0.dp),
                    ) {
                        // Active route row with live primary/fallback pill
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = KettuStrings.t("Current route"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                Text(
                                    text = routeStatus.activeLabel,
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (hostUi.linkVisual == HostLinkVisual.Online) {
                                val badgeText = when {
                                    hostUi.reach is HostReach.Direct -> KettuStrings.t("Direct")
                                    routeStatus.isFallback -> KettuStrings.tf("Fallback #%lld", routeStatus.activeRank ?: 2)
                                    routeStatus.activeRank == 1 -> KettuStrings.t("Primary")
                                    else -> KettuStrings.t("Online")
                                }
                                KettuTag(
                                    text = badgeText,
                                    color = if (routeStatus.isFallback) colors.warning else colors.success,
                                    background = if (routeStatus.isFallback) colors.warningTint else colors.successTint,
                                )
                            }
                        }
                        HostCardDivider()
                        HostConnectionDetailRow(
                            label = KettuStrings.t("Available paths"),
                            value = availablePathsText,
                        )
                        if (hostUi.hasConfigurableRoutes) {
                            HostCardDivider()
                            HostConnectionDetailRow(
                                label = KettuStrings.t("Route chain"),
                                value = routeStatus.normalPreviewText,
                            )
                        }
                        remoteDesktopPathText(routeStatus, remoteDesktopStatus)?.let { path ->
                            HostCardDivider()
                            HostConnectionDetailRow(
                                label = KettuStrings.t("Remote Desktop path"),
                                value = path,
                                muted = !routeStatus.rdAllowed,
                            )
                        }
                        if (directAddr != null) {
                            HostCardDivider()
                            HostConnectionDetailRow(
                                label = KettuStrings.t("Direct address"),
                                value = "${directAddr.host}:${directAddr.port}",
                                mono = true,
                            )
                        }
                        if (deviceName != null) {
                            HostCardDivider()
                            HostConnectionDetailRow(
                                label = KettuStrings.t("This device"),
                                value = deviceName,
                            )
                        }
                        if (ownOnlyHost) {
                            HostCardDivider()
                            HostConnectionDetailRow(
                                label = KettuStrings.t("Kettu account"),
                                value = KettuStrings.t("Not needed"),
                                muted = true,
                            )
                        }
                    }

                    // Per-host route override picker (`Follow host` / `Auto` / `Prefer ...`)
                    if (hostUi.hasConfigurableRoutes) {
                        Spacer(Modifier.height(10.dp))
                        val overrideMode = when {
                            hostUi.relayRoutePreference == HostRelayPreference.FOLLOW -> "follow"
                            hostUi.relayRoutePreference == HostRelayPreference.AUTO -> "auto"
                            else -> "prefer"
                        }
                        val preferChoices = remember(hostUi) {
                            buildList<Pair<HostRelayPreference, String>> {
                                for (own in hostUi.ownRelays) {
                                    val label = own.name?.takeIf { it.isNotBlank() } ?: OwnRelay.name(own.url)
                                    add(HostRelayPreference.PreferOwn(own.url) to label)
                                }
                                val legacyOwn = hostUi.ownRelay
                                if (hostUi.ownRelays.isEmpty() && legacyOwn != null) {
                                    add(HostRelayPreference.PreferOwn(legacyOwn) to (hostUi.ownRelayName ?: OwnRelay.name(legacyOwn)))
                                }
                                val groups = hostUi.relayGroups
                                if (groups != null) {
                                    if (sh.kettu.kit.remote.RelayGroup.OFFICIAL in groups) {
                                        add(HostRelayPreference.PREFER_OFFICIAL to KettuStrings.t("Official relay"))
                                    }
                                    if (sh.kettu.kit.remote.RelayGroup.COMMUNITY in groups) {
                                        add(HostRelayPreference.PREFER_COMMUNITY to KettuStrings.t("Community pool"))
                                    }
                                } else if (hostUi.usesKettuRelay) {
                                    add(HostRelayPreference.PREFER_OFFICIAL to KettuStrings.t("Official relay"))
                                }
                            }
                        }

                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            padding = PaddingValues(14.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Route override for this device"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            Spacer(Modifier.height(8.dp))
                            KettuSegmentedControl(
                                options = listOf(
                                    "follow" to KettuStrings.t("Follow host"),
                                    "auto" to KettuStrings.t("Auto"),
                                    "prefer" to KettuStrings.t("Prefer"),
                                ),
                                selected = overrideMode,
                                onSelect = { selected ->
                                    when (selected) {
                                        "follow" -> host.setRelayRoutePreference(HostRelayPreference.FOLLOW)
                                        "auto" -> host.setRelayRoutePreference(HostRelayPreference.AUTO)
                                        "prefer" -> {
                                            val defaultTarget = preferChoices.firstOrNull()?.first
                                                ?: HostRelayPreference.PREFER_OFFICIAL
                                            if (!hostUi.relayRoutePreference.isPreferOverride) {
                                                host.setRelayRoutePreference(defaultTarget)
                                            }
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )

                            if (overrideMode == "prefer" && preferChoices.isNotEmpty()) {
                                Spacer(Modifier.height(10.dp))
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    preferChoices.forEach { (prefValue, label) ->
                                        val isChosen = when {
                                            hostUi.relayRoutePreference == prefValue -> true
                                            hostUi.relayRoutePreference == HostRelayPreference.OWN &&
                                                prefValue is HostRelayPreference.PreferOwn &&
                                                prefValue.origin == hostUi.ownRelay -> true
                                            hostUi.relayRoutePreference == HostRelayPreference.OFFICIAL &&
                                                prefValue == HostRelayPreference.PREFER_OFFICIAL -> true
                                            else -> false
                                        }
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(10.dp))
                                                .background(if (isChosen) colors.primaryBg else colors.subtle)
                                                .clickable { host.setRelayRoutePreference(prefValue) }
                                                .padding(horizontal = 12.dp, vertical = 9.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(
                                                text = label,
                                                style = KettuType.facts.copy(
                                                    fontWeight = if (isChosen) FontWeight.SemiBold else FontWeight.Normal,
                                                ),
                                                color = if (isChosen) colors.primaryInk else colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            if (isChosen) {
                                                KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.primaryInk)
                                            }
                                        }
                                    }
                                }
                            }

                            Spacer(Modifier.height(8.dp))
                            val helperText = when (hostUi.relayRoutePreference) {
                                HostRelayPreference.FOLLOW -> KettuStrings.t(
                                    "Follows this computer's relay order and routing policy. Direct LAN always takes priority.",
                                )
                                HostRelayPreference.AUTO -> KettuStrings.t(
                                    "Automatically picks the lowest-latency stable path among this computer's enabled relays.",
                                )
                                else -> KettuStrings.t(
                                    "Prioritizes the selected relay on this device and automatically fails over to remaining tiers if unreachable.",
                                )
                            }
                            Text(
                                text = helperText,
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }

                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = KettuStrings.tf(
                            "On the local network this %@ switches to a direct connection by itself.",
                            if (KettuStrings.isChinese()) "设备" else "device",
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 20.dp),
                    )
                }
            }

            // 4 格实时系统负载卡 + 电池条（点击进入 HostLoadScreen）
            if (online) {
                item {
                    KettuSectionHeader(
                        title = KettuStrings.t("Load"),
                        trailing = {
                            Text(
                                text = KettuStrings.t("Details"),
                                style = KettuType.buttonSmall,
                                color = colors.primaryInk,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { onNavigate(AppRoute.HostLoad(host.id)) }
                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                            )
                        },
                    )
                    Spacer(Modifier.height(4.dp))
                    HostLoadOverviewCard(
                        load = hostUi.load,
                        onClick = { onNavigate(AppRoute.HostLoad(host.id)) },
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
                }
            }

            // 分组 1：Sessions（全部 / 运行中 / 已归档）
            item {
                KettuSectionHeader(title = KettuStrings.t("Sessions"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = KettuStrings.t("All sessions"),
                        icon = KettuIcon.Sessions,
                        value = activeSessions.size.toString(),
                        badgeCount = hostUi.waitingCount,
                        onClick = { onNavigate(AppRoute.HostSessions(host.id, "all")) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Running sessions"),
                        icon = KettuIcon.Play,
                        iconTint = if (hostUi.runningCount > 0) colors.fox else colors.iconInk,
                        value = hostUi.runningCount.toString(),
                        onClick = { onNavigate(AppRoute.HostSessions(host.id, "running")) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Archived sessions"),
                        icon = KettuIcon.Archive,
                        value = archivedCount.toString(),
                        onClick = { onNavigate(AppRoute.ArchivedSessions(host.id)) },
                    )
                }
            }

            // 分组 2：工作区与能力（Projects / Agents / Harnesses / Marketplace / Routines / Usage）
            item {
                KettuSectionHeader(title = KettuStrings.t("Workspace & Tools"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = KettuStrings.t("Projects"),
                        icon = KettuIcon.Folder,
                        value = hostUi.projects.count { !it.missing }.toString(),
                        onClick = { onNavigate(AppRoute.HostProjects(host.id)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Agents"),
                        icon = KettuIcon.Bot,
                        value = hostUi.agents.size.toString(),
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Agents)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Harnesses"),
                        icon = KettuIcon.Package,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Harnesses)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Marketplace"),
                        icon = KettuIcon.Marketplace,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Discover)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Routines"),
                        icon = KettuIcon.Routines,
                        value = activeRoutinesCount?.let {
                            if (it == 0) KettuStrings.t("None (value)") else KettuStrings.tf("%lld on", it)
                        },
                        enabled = online,
                        onClick = { onNavigate(AppRoute.Routines(host.id)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Usage"),
                        icon = KettuIcon.Usage,
                        value = todayUsage?.let { formatCompactTokens(it.total) + " " + KettuStrings.t("today") },
                        enabled = online,
                        onClick = { onNavigate(AppRoute.Usage(host.id)) },
                    )
                }
            }

            // Section: On this computer (Model providers, SSH servers, Cloud sync, Memory, Remote access)
            item {
                KettuSectionHeader(title = KettuStrings.t("On this computer"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = KettuStrings.t("Model providers"),
                        icon = KettuIcon.Chip,
                        enabled = online,
                        onClick = {
                            if (onOpenProviders != null) onOpenProviders() else localSubScreen = "providers"
                        },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("SSH servers"),
                        icon = KettuIcon.Server,
                        enabled = online,
                        onClick = {
                            if (onOpenSshServers != null) onOpenSshServers() else localSubScreen = "ssh"
                        },
                    )
                    if (app.account.workspace == null || hostUi.accountId == null) {
                        HostCardDivider()
                        HostNavRow(
                            title = KettuStrings.t("Cloud sync"),
                            icon = KettuIcon.Cloud,
                            tagText = if (syncPendingCount > 0) KettuStrings.tf("%lld pending", syncPendingCount) else null,
                            tagColor = colors.warning,
                            tagBg = colors.warningTint,
                            enabled = online,
                            onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.CloudSync)) },
                        )
                    }
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Memory"),
                        icon = KettuIcon.Memory,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Memory)) },
                    )
                    if (remoteDesktopStatus?.isOffered == true) {
                        HostCardDivider()
                        RemoteDesktopHostNavEntry(
                            status = remoteDesktopStatus,
                            hostName = hostUi.name,
                            online = online,
                            onOpenViewer = { onNavigate(AppRoute.RemoteDesktop(host.id)) },
                        )
                    }
                    if (app.account.workspace == null || hostUi.accountId == null) {
                        HostCardDivider()
                        HostNavRow(
                            title = KettuStrings.t("Remote access"),
                            icon = KettuIcon.Devices,
                            value = remote?.let { KettuStrings.tf("%lld devices", it.devices.size) },
                            enabled = online,
                            onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.RemoteAccess)) },
                        )
                    }
                }
            }

            // Section: Manage (Files, Notifications, Settings, Sharing, Computer use, Updates, Report a problem)
            item {
                KettuSectionHeader(title = KettuStrings.t("Manage"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = KettuStrings.t("Browse files"),
                        icon = KettuIcon.FolderOpen,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.HostFiles)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Notifications"),
                        icon = KettuIcon.Bell,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostNotifications(host.id)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Settings"),
                        subtitle = KettuStrings.t("General, Git, terminal, proxy & diagnostics"),
                        icon = KettuIcon.Settings,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostSettings(host.id)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Sharing"),
                        icon = KettuIcon.Share,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Sharing)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Computer use"),
                        icon = KettuIcon.Cursor,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.ComputerUse)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Updates"),
                        icon = KettuIcon.Download,
                        tagText = updateBadge?.label,
                        tagColor = if (updateBadge?.tone == HostUpdateBadge.Tone.Fox) colors.att else colors.primaryInk,
                        tagBg = if (updateBadge?.tone == HostUpdateBadge.Tone.Fox) colors.attTint else colors.primaryBg,
                        enabled = online || hostUi.isRestartingForUpdate,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Updates)) },
                    )
                    HostCardDivider()
                    HostNavRow(
                        title = KettuStrings.t("Report a problem"),
                        icon = KettuIcon.Bug,
                        enabled = online,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.ReportProblem)) },
                    )
                }
            }

            // 危险区：忘记此电脑（二次确认后移除）
            item {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = if (boundOwner == null) KettuStrings.t("Forget computer") else revokeLabel,
                        subtitle = if (boundOwner == null) {
                            KettuStrings.t("Removes this computer and its local cache from this device. Sessions stay on the computer.")
                        } else if (KettuStrings.isChinese()) "断开账号所有客户端的连接，保留电脑上的会话。"
                        else "Disconnect all clients of your account and keep sessions on this computer.",
                        icon = KettuIcon.Unlink,
                        iconTint = colors.dangerStrong,
                        titleColor = colors.dangerStrong,
                        showChevron = false,
                        onClick = { confirmForget = true },
                    )
                }
            }
        }
    }

    if (showRenameDialog) {
        AlertDialog(
            onDismissRequest = { showRenameDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename computer"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                HostTextField(
                    value = renameDraft,
                    onValueChange = { renameDraft = it.take(64) },
                    placeholder = hostUi.name,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = renameDraft.trim().isNotEmpty(),
                    onClick = {
                        val next = renameDraft.trim()
                        showRenameDialog = false
                        // Always persist the local alias so custom host names survive reconnects,
                        // re-pairing, and account sign-in even if remote.name is unset on the host.
                        app.setHostDisplayName(host.id, next)
                        scope.launch {
                            if (online) {
                                runCatching {
                                    host.client.updateHostSettings(HostSettingsPatch().hostName(next))
                                }
                            }
                            app.showToast(KettuStrings.t("Renamed"))
                        }
                    },
                ) { Text(KettuStrings.t("Save"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { showRenameDialog = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmForget) {
        AlertDialog(
            onDismissRequest = { confirmForget = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = if (boundOwner == null) KettuStrings.tf("Forget %@?", hostUi.name) else "$revokeLabel · ${hostUi.name}",
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = if (boundOwner != null) {
                        if (KettuStrings.isChinese()) "这台电脑将从账号的所有客户端断开，电脑上的文件和会话会保留。"
                        else "Disconnect this computer from all clients of your account. Its files and sessions stay on the computer."
                    } else KettuStrings.tf(
                        "Its cached sessions leave this device, and you will need to pair again to reconnect. Sessions and settings stay safe on %@.",
                        hostUi.name,
                    ),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = !revoking,
                    onClick = {
                        if (boundOwner == null) {
                            confirmForget = false
                            app.removeHost(host.id)
                            app.showToast(KettuStrings.tf("Removed %@", hostUi.name))
                            onBack()
                        } else {
                            revoking = true
                            scope.launch {
                                try {
                                    app.account.revokeComputer(requireNotNull(host.knownHost.relay?.id), boundOwner)
                                    confirmForget = false
                                    onBack()
                                } catch (e: kotlinx.coroutines.CancellationException) {
                                    throw e
                                } catch (_: Exception) {
                                    app.showToast(if (KettuStrings.isChinese()) "撤销失败，请刷新后重试。" else "Could not revoke access. Refresh and retry.")
                                } finally {
                                    revoking = false
                                }
                            }
                        }
                    },
                ) {
                    Text(if (boundOwner == null) KettuStrings.t("Forget computer (action)") else revokeLabel, color = colors.dangerStrong, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmForget = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun HostConnectionDetailRow(
    label: String,
    value: String,
    mono: Boolean = false,
    muted: Boolean = false,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(
            text = label,
            style = KettuType.rowTitle,
            color = colors.ink,
            maxLines = 1,
            softWrap = false,
        )
        Text(
            text = value,
            style = if (mono) KettuType.code else KettuType.facts,
            color = if (muted) colors.ink3 else colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
            textAlign = androidx.compose.ui.text.style.TextAlign.End,
        )
    }
}

@Composable
private fun DashboardFigureTile(
    count: Int,
    label: String,
    accent: Color,
    modifier: Modifier = Modifier,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .clickable(onClick = onClick)
            .padding(vertical = 10.dp, horizontal = 8.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
    ) {
        Text(
            text = count.toString(),
            style = KettuType.navTitle.copy(fontSize = 19.sp, fontWeight = FontWeight.SemiBold),
            color = accent,
        )
        Spacer(Modifier.height(2.dp))
        Text(
            text = label,
            style = KettuType.tag,
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun BatteryStatusBar(
    battery: HostBattery,
    power: HostPowerLoad? = null,
) {
    val colors = Palette.colors
    val accent = when (battery.level) {
        LoadLevel.CRITICAL -> colors.dangerStrong
        LoadLevel.WARN -> colors.limitWarn
        LoadLevel.OK -> if (battery.charging) colors.ok else colors.ink2
    }
    val pct = battery.percent?.roundToInt()
    val icon = when {
        battery.charging -> KettuIcon.BatteryCharging
        pct != null && pct <= 5 -> KettuIcon.BatteryEmpty
        pct != null && pct <= 20 -> KettuIcon.BatteryLow
        else -> KettuIcon.BatteryFull
    }
    val timeText = formatMinutesLeft(battery.minutesLeft)
    val batteryWattsText = buildHostPowerDisplaySpec(power)?.batteryWattsCompact
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = icon, size = 16.dp, tint = accent)
        Text(
            text = buildString {
                if (pct != null) append("$pct%") else append(KettuStrings.t("Battery"))
                if (battery.charging) append(" · ${KettuStrings.t("Charging")}")
                else if (battery.onBattery) append(" · ${KettuStrings.t("On battery")}")
                if (batteryWattsText != null) append(" · $batteryWattsText")
                if (timeText != null) {
                    append(
                        if (battery.charging) " · ${KettuStrings.tf("%@ to full", timeText)}"
                        else " · ${KettuStrings.tf("%@ left", timeText)}",
                    )
                }
            },
            style = KettuType.facts,
            color = accent,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        if (pct != null) {
            Box(
                modifier = Modifier
                    .width(56.dp)
                    .height(6.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(colors.line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth((pct / 100f).coerceIn(0f, 1f))
                        .height(6.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(accent),
                )
            }
        }
    }
}

private fun formatCompactTokens(tokens: Long): String {
    val sign = if (tokens < 0L) "-" else ""
    val absVal = kotlin.math.abs(tokens.toDouble())
    return when {
        absVal >= 1_000_000_000_000.0 -> String.format(Locale.US, "%s%.2fT", sign, absVal / 1_000_000_000_000.0)
        absVal >= 1_000_000_000.0 -> String.format(Locale.US, "%s%.2fB", sign, absVal / 1_000_000_000.0)
        absVal >= 1_000_000.0 -> String.format(Locale.US, "%s%.1fM", sign, absVal / 1_000_000.0)
        absVal >= 1_000.0 -> String.format(Locale.US, "%s%.1fK", sign, absVal / 1_000.0)
        else -> tokens.toString()
    }
}

// ============================================================================
// 5. HostLoadScreen：实时双折线图 + 详细硬件指标页
// ============================================================================

private enum class LoadTimeWindow(val label: String, val durationMs: Long) {
    FiveMin("5m", 5 * 60_000L),
    FifteenMin("15m", 15 * 60_000L),
    OneHour("1h", 60 * 60_000L),
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
fun HostLoadScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    var window by remember { mutableStateOf(LoadTimeWindow.FiveMin) }

    DisposableEffect(host.id) {
        host.startWatchingLoad()
        onDispose { host.stopWatchingLoad() }
    }

    val live = hostUi.liveLoad
    val load = live?.load ?: hostUi.load

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Load"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = if (load != null) {
                {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.successTint)
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(colors.online),
                        )
                        Text(text = KettuStrings.t("Live"), style = KettuType.tag, color = colors.success)
                    }
                }
            } else null,
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (load == null) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 28.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (hostUi.linkVisual == HostLinkVisual.Online) {
                                DotMatrix(size = 22.dp, color = colors.control)
                                Text(
                                    text = KettuStrings.t("Waiting for live metrics…"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            } else {
                                KettuIconView(icon = KettuIcon.WifiOff, size = 28.dp, tint = colors.faint)
                                Text(
                                    text = KettuStrings.tf("Opens once %@ is online.", hostUi.name),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                }
            } else {
                // 实时双折线图卡片（CPU 蓝线 + Memory 橙/压力色线）
                item {
                    val now = System.currentTimeMillis()
                    val filtered = remember(live?.readings, window) {
                        live?.readingsSince(now - window.durationMs).orEmpty()
                    }
                    val memLineColor = when (load.memory.level) {
                        LoadLevel.CRITICAL -> colors.dangerStrong
                        LoadLevel.WARN -> colors.limitWarn
                        LoadLevel.OK -> colors.fox
                    }

                    val powerSpec = buildHostPowerDisplaySpec(load.power)

                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        FlowRow(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                            itemVerticalAlignment = Alignment.CenterVertically,
                        ) {
                            ChartLegendItem(
                                label = "CPU",
                                value = "${load.cpu.percent.roundToInt()}%",
                                color = colors.control,
                            )
                            ChartLegendItem(
                                label = KettuStrings.t("Memory (RAM)"),
                                value = "${load.memory.percent.roundToInt()}%",
                                color = memLineColor,
                            )
                            if (powerSpec?.primaryKind != null) {
                                PowerHeaderBadge(spec = powerSpec)
                            }
                        }

                        Spacer(Modifier.height(10.dp))

                        KettuSegmentedControl(
                            options = LoadTimeWindow.entries.map { it to KettuStrings.t(it.label) },
                            selected = window,
                            onSelect = { window = it },
                            modifier = Modifier.fillMaxWidth(),
                        )

                        Spacer(Modifier.height(14.dp))

                        LiveLoadDualLineChart(
                            readings = filtered,
                            cpuColor = colors.control,
                            memoryColor = memLineColor,
                            gridColor = colors.line,
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(168.dp),
                        )

                        Spacer(Modifier.height(6.dp))
                        val chartLocale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
                        val fmt = remember(chartLocale) { SimpleDateFormat("HH:mm", chartLocale) }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            val startText = filtered.firstOrNull()?.receivedAtMillis?.let { fmt.format(Date(it)) } ?: "-${KettuStrings.t(window.label)}"
                            Text(text = startText, style = KettuType.tag, color = colors.faint)
                            Text(text = "50%", style = KettuType.tag, color = colors.faint)
                            Text(text = KettuStrings.t("Now (axis)"), style = KettuType.tag, color = colors.faint)
                        }
                    }
                }

                // 详细硬件指标卡：CPU
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Cpu, size = 18.dp, tint = colors.control)
                            Text(text = "CPU", style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.weight(1f))
                            if (load.container) {
                                KettuTag(
                                    text = KettuStrings.t("Container quota"),
                                    color = colors.primaryInk,
                                    background = colors.primaryBg,
                                )
                            }
                            Text(
                                text = "${load.cpu.percent.roundToInt()}%",
                                style = KettuType.navTitle,
                                color = colors.control,
                            )
                        }
                        Spacer(Modifier.height(6.dp))
                        val coresStr = if (load.cpu.cores == load.cpu.cores.roundToInt().toDouble()) {
                            "${load.cpu.cores.roundToInt()}"
                        } else {
                            String.format(Locale.US, "%.1f", load.cpu.cores)
                        }
                        Text(
                            text = if (load.container) {
                                KettuStrings.tf("%@ CPU quota · container limit", coresStr)
                            } else {
                                KettuStrings.tf("%@ logical cores", coresStr)
                            },
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }

                // 详细硬件指标卡：Memory
                item {
                    val (stateText, stateColor, stateBg) = when (load.memory.state) {
                        HostLoad.MemoryState.PLENTY -> Triple(KettuStrings.t("Plenty"), colors.success, colors.successTint)
                        HostLoad.MemoryState.TIGHT -> Triple(KettuStrings.t("Tight"), colors.warning, colors.warningTint)
                        HostLoad.MemoryState.CRITICAL -> Triple(KettuStrings.t("Critical"), colors.dangerStrong, colors.dangerTint)
                        HostLoad.MemoryState.UNKNOWN -> Triple(KettuStrings.t("Normal"), colors.ink3, colors.subtle)
                    }
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Chip, size = 18.dp, tint = stateColor)
                            Text(
                                text = KettuStrings.t("Memory (RAM)"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            KettuTag(text = stateText, color = stateColor, background = stateBg)
                            Text(
                                text = "${load.memory.percent.roundToInt()}%",
                                style = KettuType.navTitle,
                                color = colors.ink,
                            )
                        }
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = "${formatByteSize(load.memory.used)} / ${formatByteSize(load.memory.total)}",
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }

                // 详细硬件指标卡：Disk & Disk I/O
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val diskColor = when (load.disk?.level) {
                            LoadLevel.CRITICAL -> colors.dangerStrong
                            LoadLevel.WARN -> colors.limitWarn
                            else -> colors.ok
                        }
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.HardDrive, size = 18.dp, tint = diskColor)
                            Text(
                                text = load.disk?.name ?: KettuStrings.t("Disk"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = load.disk?.let { KettuStrings.tf("%@ free", formatByteSize(it.free)) } ?: "—",
                                style = KettuType.rowTitle,
                                color = diskColor,
                            )
                        }
                        if (load.disk != null) {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = KettuStrings.tf(
                                    "%@ used of %@",
                                    formatByteSize(load.disk!!.total - load.disk!!.free),
                                    formatByteSize(load.disk!!.total),
                                ),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        if (load.io != null) {
                            Spacer(Modifier.height(10.dp))
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = "${KettuStrings.t("Read")}: ${formatRate(load.io!!.readPerSecond)}",
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                                Text(
                                    text = "${KettuStrings.t("Write")}: ${formatRate(load.io!!.writePerSecond)}",
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                            }
                        }
                    }
                }

                // 详细硬件指标卡：Network
                if (load.network != null) {
                    item {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Network, size = 18.dp, tint = colors.control)
                                Text(
                                    text = KettuStrings.t("Network"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = "↓ ${KettuStrings.t("Download")}: ${formatRate(load.network!!.receivePerSecond)}",
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                                Text(
                                    text = "↑ ${KettuStrings.t("Upload")}: ${formatRate(load.network!!.sendPerSecond)}",
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                            }
                        }
                    }
                }

                // Detailed hardware metric card: Power (omitted completely when power is absent).
                load.power?.let { power ->
                    val powerSpec = buildHostPowerDisplaySpec(power)
                    if (powerSpec != null && (powerSpec.primaryKind != null || load.battery == null)) {
                        item {
                            PowerDetailCard(
                                power = power,
                                hasBatteryCard = load.battery != null,
                            )
                        }
                    }
                }

                // Detailed hardware metric card: Battery (includes battery charge/discharge watts when present).
                load.battery?.let { bat ->
                    val batteryPowerDetail = buildHostPowerDisplaySpec(load.power)?.batteryPowerDetail
                    item {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Battery"), style = KettuType.rowTitle, color = colors.ink)
                            Spacer(Modifier.height(8.dp))
                            BatteryStatusBar(battery = bat, power = load.power)
                            if (batteryPowerDetail != null) {
                                Spacer(Modifier.height(8.dp))
                                BatteryPowerDetailRow(detailText = batteryPowerDetail)
                            }
                        }
                    }
                }

                // 隐私脚注
                item {
                    Text(
                        text = KettuStrings.tf(
                            "Only these totals are read while you look. They travel end-to-end encrypted between %@ and your device; nothing is stored.",
                            hostUi.name,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun ChartLegendItem(label: String, value: String, color: Color) {
    val colors = Palette.colors
    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
        Box(
            modifier = Modifier
                .size(width = 12.dp, height = 3.5.dp)
                .clip(RoundedCornerShape(2.dp))
                .background(color),
        )
        Text(text = label, style = KettuType.facts, color = colors.ink3)
        Text(text = value, style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold), color = colors.ink)
    }
}

/** 自定义 Compose Canvas 实时双折线图（CPU 蓝线 + Memory 橙/告警色线 + 网格线 + 渐变面积）。 */
@Composable
private fun LiveLoadDualLineChart(
    readings: List<LiveLoad.Reading>,
    cpuColor: Color,
    memoryColor: Color,
    gridColor: Color,
    modifier: Modifier = Modifier,
) {
    Canvas(modifier = modifier) {
        val w = size.width
        val h = size.height
        val padTop = 8.dp.toPx()
        val padBottom = 6.dp.toPx()
        val plotH = (h - padTop - padBottom).coerceAtLeast(1f)

        // 绘制 0% / 25% / 50% / 75% / 100% 水平网格线
        val dash = PathEffect.dashPathEffect(floatArrayOf(6f, 6f), 0f)
        for (i in 0..4) {
            val y = padTop + plotH * (i / 4f)
            drawLine(
                color = gridColor,
                start = Offset(0f, y),
                end = Offset(w, y),
                strokeWidth = 1f,
                pathEffect = if (i == 0 || i == 4) null else dash,
            )
        }

        if (readings.isEmpty()) return@Canvas

        fun drawSeries(values: List<Double>, strokeColor: Color, fillAlpha: Float) {
            if (values.size == 1) {
                val y = padTop + plotH * (1f - (values[0] / 100.0).toFloat().coerceIn(0f, 1f))
                drawLine(strokeColor, Offset(0f, y), Offset(w, y), strokeWidth = 2.dp.toPx())
                drawCircle(strokeColor, radius = 4.dp.toPx(), center = Offset(w - 4.dp.toPx(), y))
                return
            }
            val linePath = Path()
            val fillPath = Path()
            val stepX = w / (values.size - 1).coerceAtLeast(1)
            var lastX = 0f
            var lastY = padTop + plotH
            values.forEachIndexed { idx, v ->
                val x = idx * stepX
                val clamped = (v / 100.0).toFloat().coerceIn(0f, 1f)
                val y = padTop + plotH * (1f - clamped)
                if (idx == 0) {
                    linePath.moveTo(x, y)
                    fillPath.moveTo(x, padTop + plotH)
                    fillPath.lineTo(x, y)
                } else {
                    linePath.lineTo(x, y)
                    fillPath.lineTo(x, y)
                }
                lastX = x
                lastY = y
            }
            fillPath.lineTo(lastX, padTop + plotH)
            fillPath.close()

            drawPath(
                path = fillPath,
                brush = Brush.verticalGradient(
                    colors = listOf(strokeColor.copy(alpha = fillAlpha), Color.Transparent),
                    startY = padTop,
                    endY = padTop + plotH,
                ),
            )
            drawPath(
                path = linePath,
                color = strokeColor,
                style = Stroke(width = 2.2.dp.toPx(), cap = StrokeCap.Round, join = StrokeJoin.Round),
            )
            drawCircle(color = strokeColor, radius = 3.8.dp.toPx(), center = Offset(lastX, lastY))
        }

        drawSeries(readings.map { it.memory }, memoryColor, 0.14f)
        drawSeries(readings.map { it.cpu }, cpuColor, 0.16f)
    }
}

// ============================================================================
// 6. HostProjectsScreen：主机项目列表 + 实时路径补全文件夹浏览添加 Sheet
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun HostProjectsScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val online = hostUi.linkVisual == HostLinkVisual.Online

    var query by remember { mutableStateOf("") }
    var showAddSheet by remember { mutableStateOf(false) }
    var editingIconProject by remember { mutableStateOf<Project?>(null) }

    val filtered = remember(hostUi.projects, query) {
        val q = query.trim().lowercase(Locale.ROOT)
        hostUi.projects
            .filter { p -> q.isEmpty() || p.name.lowercase(Locale.ROOT).contains(q) || p.path.lowercase(Locale.ROOT).contains(q) }
            .sortedWith(compareBy<Project> { it.missing }.thenByDescending { it.lastOpenedAt })
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Projects"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Plus,
                    enabled = online,
                    onClick = { showAddSheet = true },
                    contentDescription = KettuStrings.t("Add project"),
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            item {
                HostTextField(
                    value = query,
                    onValueChange = { query = it },
                    placeholder = KettuStrings.t("Filter projects…"),
                )
            }

            if (filtered.isEmpty()) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 20.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Folder, size = 28.dp, tint = colors.faint)
                            Text(
                                text = KettuStrings.t("No projects found"),
                                style = KettuType.rowTitle,
                                color = colors.ink2,
                            )
                            if (online) {
                                KettuButton(
                                    text = KettuStrings.t("Open a project…"),
                                    icon = KettuIcon.FolderAdd,
                                    onClick = { showAddSheet = true },
                                )
                            }
                        }
                    }
                }
            } else {
                val uniqueFiltered = LazyListKeyUtils.deduplicateByKey(filtered) { it.path }
                items(uniqueFiltered, key = { "host_proj_${host.id}_${it.path}" }) { project ->
                    val sessionCount = hostUi.activeUserSessions.count { it.projectPath == project.path && !it.scratch }
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onNavigate(AppRoute.Project(host.id, project.path)) },
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(RoundedCornerShape(10.dp))
                                    .background(if (project.missing) colors.dangerTint else colors.subtle)
                                    .then(
                                        if (online && !project.missing) {
                                            Modifier.clickable { editingIconProject = project }
                                        } else {
                                            Modifier
                                        },
                                    ),
                                contentAlignment = Alignment.Center,
                            ) {
                                if (project.missing) {
                                    KettuIconView(
                                        icon = KettuIcon.Alert,
                                        size = 19.dp,
                                        tint = colors.dangerStrong,
                                    )
                                } else {
                                    ProjectIconMark(
                                        icon = project.icon,
                                        size = 19.dp,
                                        imageSize = 26.dp,
                                        defaultTint = colors.folder,
                                        iconDefaultTint = colors.iconInk,
                                        isRepository = project.isRepository,
                                    )
                                }
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        text = project.name,
                                        style = KettuType.rowTitle,
                                        color = if (project.missing) colors.ink3 else colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (project.missing) {
                                        KettuTag(
                                            text = KettuStrings.t("Missing"),
                                            color = colors.dangerStrong,
                                            background = colors.dangerTint,
                                        )
                                    }
                                }
                                Text(
                                    text = project.path,
                                    style = KettuType.code.copy(fontSize = 11.5.sp),
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val openedText = formatRelativeMs(project.lastOpenedAt)
                                Text(
                                    text = listOfNotNull(
                                        KettuStrings.tf("%lld sessions", sessionCount),
                                        openedText.takeIf { it.isNotBlank() },
                                    ).joinToString(" · "),
                                    style = KettuType.tag,
                                    color = colors.faint,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                        }
                    }
                }
            }
        }
    }

    if (showAddSheet) {
        ModalBottomSheet(
            onDismissRequest = { showAddSheet = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            AddProjectPathBrowserSheet(
                host = host,
                onAdded = { added ->
                    showAddSheet = false
                    app.showToast(KettuStrings.tf("Added %@", added.name))
                    onNavigate(AppRoute.Project(host.id, added.path))
                },
                onClose = { showAddSheet = false },
            )
        }
    }

    editingIconProject?.let { target ->
        val liveProject = hostUi.projects.firstOrNull { it.path == target.path } ?: target
        ProjectIconPickerSheet(
            project = liveProject,
            online = online,
            onDismiss = { editingIconProject = null },
            onSave = { nextIcon -> host.updateProjectIcon(liveProject.path, nextIcon) },
            onSaved = { nextIcon ->
                editingIconProject = null
                app.showToast(
                    if (nextIcon == null) {
                        KettuStrings.t("Project icon reset")
                    } else {
                        KettuStrings.t("Project icon updated")
                    },
                )
            },
        )
    }
}

/** 基于 `host.client.completePath(...)` 的实时文件夹补全浏览器 Sheet。 */
@Composable
private fun AddProjectPathBrowserSheet(
    host: HostModel,
    onAdded: (Project) -> Unit,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var typed by remember { mutableStateOf("~/") }
    var completion by remember { mutableStateOf<PathCompletion?>(null) }
    var loading by remember { mutableStateOf(false) }
    var adding by remember { mutableStateOf(false) }
    var errorText by remember { mutableStateOf<String?>(null) }

    // 随输入实时防抖调用主机路径补全
    LaunchedEffect(typed) {
        delay(180)
        loading = true
        runCatchingActive { host.client.completePath(typed.ifBlank { "~/" }) }
            .onSuccess {
                completion = it
                errorText = null
            }
            .onFailure { errorText = it.message }
        loading = false
    }

    val folders = remember(completion) {
        completion?.entries?.filter { it.kind == "folder" }.orEmpty()
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .navigationBarsPadding()
            .padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Add a project"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = KettuStrings.t("Cancel"),
                style = KettuType.buttonSmall,
                color = colors.ink2,
                modifier = Modifier
                    .clickable(onClick = onClose)
                    .padding(6.dp),
            )
        }

        HostTextField(
            value = typed,
            onValueChange = { typed = it },
            placeholder = "/Users/you/Projects/my-app",
            mono = true,
            enabled = !adding,
        )

        // 当前所在目录与返回上一级快捷条
        val currentFolder = completion?.folder
        if (!currentFolder.isNullOrBlank()) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.FolderOpen, size = 15.dp, tint = colors.folder)
                Text(
                    text = currentFolder,
                    style = KettuType.code.copy(fontSize = 12.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                val parent = currentFolder.trimEnd('/', '\\').substringBeforeLast('/', "")
                if (parent.isNotEmpty() && parent != currentFolder) {
                    Text(
                        text = KettuStrings.t("Up (folder)"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.primaryInk,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .background(colors.primaryBg)
                            .clickable { typed = "$parent/" }
                            .padding(horizontal = 8.dp, vertical = 3.dp),
                    )
                }
            }
        }

        if (!errorText.isNullOrBlank()) {
            HostBanner(text = errorText!!, tone = "danger")
        }

        // 实时文件夹补全列表
        KettuCard(
            modifier = Modifier
                .fillMaxWidth()
                .height(230.dp)
                .sheetProtectedBody(),
            padding = PaddingValues(0.dp),
        ) {
            if (loading && folders.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 20.dp, color = colors.control)
                }
            } else if (folders.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(
                        text = KettuStrings.t("No matching folders"),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            } else {
                LazyColumn(modifier = Modifier.fillMaxSize()) {
                    items(folders, key = { it.name }) { entry ->
                        val base = (completion?.folder ?: typed).trimEnd('/', '\\')
                        val nextPath = if (base.isEmpty()) "/${entry.name}/" else "$base/${entry.name}/"
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { typed = nextPath }
                                .padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Folder, size = 17.dp, tint = colors.folder)
                            Text(
                                text = entry.name,
                                style = KettuType.body,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            if (entry.repo == true) {
                                KettuTag(
                                    text = "Git",
                                    color = colors.success,
                                    background = colors.successTint,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                        }
                        HostCardDivider()
                    }
                }
            }
        }

        KettuButton(
            text = if (adding) KettuStrings.t("Adding…") else KettuStrings.t("Add this folder"),
            icon = KettuIcon.FolderAdd,
            enabled = !adding && typed.trim().isNotEmpty(),
            modifier = Modifier.fillMaxWidth(),
            onClick = {
                adding = true
                errorText = null
                val targetPath = typed.trim().trimEnd('/').ifEmpty { "/" }
                scope.launch {
                    runCatching {
                        val added = host.client.addProject(targetPath)
                        host.refreshAll()
                        added
                    }.onSuccess { onAdded(it) }
                        .onFailure {
                            errorText = it.message ?: KettuStrings.t("Could not add folder")
                            adding = false
                        }
                }
            },
        )
        Spacer(Modifier.height(6.dp))
    }
}

// ============================================================================
// 7. ProjectDetailScreen：项目详情（活跃会话、Files/Changes/Archived 入口 + Worktree 设置卡）
// ============================================================================

@Composable
fun ProjectDetailScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val screenActive = remember { AtomicBoolean(true) }
    DisposableEffect(Unit) {
        onDispose { screenActive.set(false) }
    }
    val online = hostUi.linkVisual == HostLinkVisual.Online

    val project = remember(hostUi.projects, projectPath) {
        hostUi.projects.firstOrNull { it.path == projectPath }
            ?: Project(path = projectPath, name = projectPath.trimEnd('/', '\\').substringAfterLast('/'))
    }
    val projectSessions = remember(hostUi.sessions, projectPath) {
        hostUi.activeUserSessions
            .filter { it.projectPath == projectPath && !it.scratch }
            .sortedByDescending { it.updatedAt }
    }
    val archivedCount = remember(hostUi.sessions, projectPath) {
        hostUi.archivedSessions.count { it.projectPath == projectPath && !it.scratch }
    }
    val anchorSession = projectSessions.firstOrNull()

    // Git 分支状态
    var gitBranch by remember(projectPath) { mutableStateOf<String?>(null) }

    // Worktree 设置编辑状态
    var wtLoaded by remember(projectPath) { mutableStateOf(false) }
    var wtTemplate by remember(projectPath) { mutableStateOf(ProjectWorktreeSettings.DEFAULT_TEMPLATE) }
    var wtCopyLines by remember(projectPath) { mutableStateOf("") }
    var wtSetup by remember(projectPath) { mutableStateOf("") }
    var wtWaitForSetup by remember(projectPath) { mutableStateOf(false) }
    var wtSaving by remember { mutableStateOf(false) }
    var wtError by remember { mutableStateOf<String?>(null) }
    var confirmRemoveProject by remember { mutableStateOf(false) }
    var showIconPicker by remember { mutableStateOf(false) }

    LaunchedEffect(host.id, projectPath, online) {
        if (!online) return@LaunchedEffect
        runCatching { host.client.gitStatus(projectPath) }.onSuccess { st ->
            gitBranch = st.head.branch
        }
        runCatching { host.client.worktreeSettings(projectPath) }.onSuccess { settings ->
            wtTemplate = settings.branchTemplate
            wtCopyLines = settings.copy.joinToString("\n")
            wtSetup = settings.setup.orEmpty()
            wtWaitForSetup = settings.waitForSetup
            wtLoaded = true
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = project.name,
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.NewSession,
                    enabled = online && !project.missing,
                    onClick = {
                        onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = host.id, projectPath = projectPath)))
                    },
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = 12.dp, bottom = 36.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // 项目概览卡 + 快捷入口（New session / Files / Changes / Archived）
            item {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(44.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                                .clickable(enabled = online && !project.missing) {
                                    showIconPicker = true
                                },
                            contentAlignment = Alignment.Center,
                        ) {
                            ProjectIconMark(
                                icon = project.icon,
                                size = 22.dp,
                                imageSize = 30.dp,
                                defaultTint = colors.folder,
                                iconDefaultTint = colors.iconInk,
                                isRepository = project.isRepository,
                            )
                        }
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = project.name, style = KettuType.navTitle, color = colors.ink)
                            Text(
                                text = project.path,
                                style = KettuType.code.copy(fontSize = 11.5.sp),
                                color = colors.ink3,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (!gitBranch.isNullOrBlank()) {
                                Spacer(Modifier.height(3.dp))
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Branch, size = 13.dp, tint = colors.ink3)
                                    Text(text = gitBranch!!, style = KettuType.facts, color = colors.ink2)
                                }
                            }
                        }
                        if (online && !project.missing) {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(colors.subtle)
                                    .clickable { showIconPicker = true }
                                    .padding(horizontal = 9.dp, vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Paint, size = 13.dp, tint = colors.ink2)
                                Text(
                                    text = KettuStrings.t("Customize icon"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink2,
                                )
                            }
                        }
                    }

                    Spacer(Modifier.height(14.dp))
                    KettuButton(
                        text = KettuStrings.t("New session in this project"),
                        icon = KettuIcon.NewSession,
                        enabled = online && !project.missing,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = host.id, projectPath = projectPath)))
                        },
                    )
                    Spacer(Modifier.height(10.dp))
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuButton(
                            text = KettuStrings.t("Files"),
                            icon = KettuIcon.Folder,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = online,
                            modifier = Modifier.weight(1f),
                            onClick = {
                                if (anchorSession != null) {
                                    onNavigate(
                                        AppRoute.SessionPanel(
                                            SessionRef(host.id, anchorSession.id),
                                            SessionPanelKind.Files,
                                        ),
                                    )
                                } else {
                                    onNavigate(
                                        AppRoute.ProjectPanel(
                                            hostId = host.id,
                                            projectPath = projectPath,
                                            kind = SessionPanelKind.Files,
                                        ),
                                    )
                                }
                            },
                        )
                        KettuButton(
                            text = KettuStrings.t("Changes"),
                            icon = KettuIcon.GitCompare,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = online,
                            modifier = Modifier.weight(1f),
                            onClick = {
                                if (anchorSession != null) {
                                    onNavigate(
                                        AppRoute.SessionPanel(
                                            SessionRef(host.id, anchorSession.id),
                                            SessionPanelKind.Changes,
                                        ),
                                    )
                                } else {
                                    onNavigate(
                                        AppRoute.ProjectPanel(
                                            hostId = host.id,
                                            projectPath = projectPath,
                                            kind = SessionPanelKind.Changes,
                                        ),
                                    )
                                }
                            },
                        )
                        KettuButton(
                            text = "${KettuStrings.t("Archived")} ($archivedCount)",
                            icon = KettuIcon.Archive,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            modifier = Modifier.weight(1f),
                            onClick = { onNavigate(AppRoute.ArchivedSessions(host.id, projectPath)) },
                        )
                    }
                }
            }

            // 该项目活跃会话列表
            item {
                KettuSectionHeader(title = KettuStrings.t("Active sessions"), count = projectSessions.size)
            }
            if (projectSessions.isEmpty()) {
                item {
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("No active sessions in this project yet."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                item {
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 16.dp),
                        padding = PaddingValues(0.dp),
                    ) {
                        projectSessions.forEachIndexed { idx, s ->
                            if (idx > 0) HostCardDivider()
                            HostSessionRow(
                                session = s,
                                projectName = project.name,
                                projectIcon = project.icon,
                                onClick = { onNavigate(AppRoute.Session(SessionRef(host.id, s.id))) },
                            )
                        }
                    }
                }
            }

            // 可编辑保存的 Worktree 设置卡片
            item {
                KettuSectionHeader(title = KettuStrings.t("Worktree settings"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                ) {
                    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                text = KettuStrings.t("Branch template"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            HostTextField(
                                value = wtTemplate,
                                onValueChange = { wtTemplate = it },
                                placeholder = ProjectWorktreeSettings.DEFAULT_TEMPLATE,
                                mono = true,
                                enabled = online && !wtSaving,
                            )
                            val previewBranch = remember(wtTemplate) {
                                BranchName.named("fix-login", wtTemplate) ?: ProjectWorktreeSettings.DEFAULT_TEMPLATE
                            }
                            Text(
                                text = "${KettuStrings.t("Preview")}: $previewBranch",
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }

                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                text = KettuStrings.t("Copy files into new worktree (one per line)"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            HostTextField(
                                value = wtCopyLines,
                                onValueChange = { wtCopyLines = it },
                                placeholder = ".env.local\nconfig/secrets.json",
                                mono = true,
                                singleLine = false,
                                minLines = 2,
                                maxLines = 5,
                                enabled = online && !wtSaving,
                            )
                        }

                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Text(
                                text = KettuStrings.t("Setup command"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                            )
                            HostTextField(
                                value = wtSetup,
                                onValueChange = { wtSetup = it },
                                placeholder = "pnpm install",
                                mono = true,
                                singleLine = false,
                                minLines = 1,
                                maxLines = 3,
                                enabled = online && !wtSaving,
                            )
                        }

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = wtWaitForSetup,
                                    enabled = online && !wtSaving,
                                    onCheckedChange = { wtWaitForSetup = it },
                                ),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = KettuStrings.t("Wait for setup before first message"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Hold the first turn until files are copied and setup finishes."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = wtWaitForSetup,
                                onCheckedChange = { wtWaitForSetup = it },
                                enabled = online && !wtSaving,
                                decorative = true,
                            )
                        }

                        if (!wtError.isNullOrBlank()) {
                            HostBanner(text = wtError!!, tone = "danger")
                        }

                        KettuButton(
                            text = if (wtSaving) KettuStrings.t("Saving…") else KettuStrings.t("Save worktree settings"),
                            icon = KettuIcon.Save,
                            enabled = online && !wtSaving,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                wtSaving = true
                                wtError = null
                                val payload = ProjectWorktreeSettings(
                                    branchTemplate = wtTemplate.trim().ifEmpty { ProjectWorktreeSettings.DEFAULT_TEMPLATE },
                                    copy = wtCopyLines.lines().map { it.trim() }.filter { it.isNotEmpty() },
                                    setup = wtSetup.trim().takeIf { it.isNotEmpty() },
                                    waitForSetup = wtWaitForSetup,
                                )
                                scope.launch {
                                    runCatching { host.client.setWorktreeSettings(projectPath, payload) }
                                        .onSuccess {
                                            app.showToast(KettuStrings.t("Worktree settings saved"))
                                        }
                                        .onFailure {
                                            wtError = it.message ?: KettuStrings.t("Could not save settings")
                                        }
                                    wtSaving = false
                                }
                            },
                        )
                        if (!wtLoaded && online) {
                            Text(
                                text = KettuStrings.t("Syncing current settings from computer…"),
                                style = KettuType.tag,
                                color = colors.faint,
                            )
                        }
                    }
                }
            }

            // 移除项目（仅从列表移除，不删除磁盘文件）
            item {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    padding = PaddingValues(0.dp),
                ) {
                    HostNavRow(
                        title = KettuStrings.t("Remove project from Kettu"),
                        subtitle = KettuStrings.t("Files on disk are not deleted."),
                        icon = KettuIcon.Trash,
                        iconTint = colors.dangerStrong,
                        titleColor = colors.dangerStrong,
                        enabled = online,
                        showChevron = false,
                        onClick = { confirmRemoveProject = true },
                    )
                }
            }
        }
    }

    if (confirmRemoveProject) {
        AlertDialog(
            onDismissRequest = { confirmRemoveProject = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Remove %@?", project.name), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    KettuStrings.t("This removes the project from Kettu's list. Your folder and files stay untouched."),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val originPlace = app.currentNavigationPlace()
                        confirmRemoveProject = false
                        app.launchPersistentAction {
                            host.removeProject(projectPath)
                                .onSuccess {
                                    if (shouldApplyDeferredNavigation(originPlace, app.currentNavigationPlace(), screenActive.get())) {
                                        onBack()
                                    }
                                }
                                .onFailure {
                                    app.showToast(it.message ?: KettuStrings.t("Could not remove project"))
                                }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Remove"), color = colors.dangerStrong, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemoveProject = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    if (showIconPicker) {
        ProjectIconPickerSheet(
            project = project,
            online = online,
            onDismiss = { showIconPicker = false },
            onSave = { nextIcon -> host.updateProjectIcon(project.path, nextIcon) },
            onSaved = { nextIcon ->
                showIconPicker = false
                app.showToast(
                    if (nextIcon == null) {
                        KettuStrings.t("Project icon reset")
                    } else {
                        KettuStrings.t("Project icon updated")
                    },
                )
            },
        )
    }
}

// ============================================================================
// 8. HostSessionsScreen 与 ArchivedSessionsScreen：主机全量会话与已归档会话
// ============================================================================

@Composable
fun HostSessionsScreen(
    app: AppModel,
    host: HostModel,
    filter: String = "all",
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    var pinSheetRequest by remember { mutableStateOf<PinSheetRequest?>(null) }

    var currentFilter by remember(filter) {
        mutableStateOf(
            when (filter.lowercase(Locale.ROOT)) {
                "running", "waiting" -> filter.lowercase(Locale.ROOT)
                else -> "all"
            },
        )
    }

    val filtered = remember(hostUi.sessions, currentFilter) {
        val visible = hostUi.visibleSessions
        val list = when (currentFilter) {
            "running" -> visible.filter { it.work == SessionWork.Running }
            "waiting" -> visible.filter { it.permissionCount > 0 }
            else -> visible
        }
        list.sortedWith(
            compareByDescending<SessionSummary> { it.isPinned }
                .thenByDescending { it.pinnedAt ?: 0.0 }
                .thenByDescending { it.updatedAt },
        )
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Sessions"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.NewSession,
                    enabled = hostUi.linkVisual == HostLinkVisual.Online,
                    onClick = { onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = host.id))) },
                )
            },
        )

        KettuSegmentedControl(
            options = listOf(
                "all" to KettuStrings.t("All"),
                "running" to KettuStrings.t("Running"),
                "waiting" to KettuStrings.t("Needs you"),
            ),
            selected = currentFilter,
            onSelect = { currentFilter = it },
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
        )

        if (filtered.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    KettuIconView(icon = KettuIcon.Sessions, size = 32.dp, tint = colors.faint)
                    Text(
                        text = KettuStrings.t("No matching sessions"),
                        style = KettuType.body,
                        color = colors.ink3,
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 6.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val uniqueSessions = LazyListKeyUtils.deduplicateByKey(filtered) { it.id }
                items(uniqueSessions, key = { "host_sess_${host.id}_${it.id}" }) { session ->
                    val matchedProject = if (session.scratch) {
                        null
                    } else {
                        hostUi.projects.firstOrNull { it.path == session.projectPath }
                    }
                    val canPin = session.parentId == null && !session.isBotWork && !session.isBotMain
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        padding = PaddingValues(0.dp),
                    ) {
                        HostSessionRow(
                            session = session,
                            projectName = matchedProject?.name,
                            projectIcon = matchedProject?.icon,
                            onClick = { onNavigate(AppRoute.Session(SessionRef(host.id, session.id))) },
                            onTogglePin = if (canPin) {
                                {
                                    val showComputerPlace = app.state.value.showsComputerPinPlace()
                                    val spec = buildPinMenuSpec(
                                        kind = if (session.scratch) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
                                        isPinned = session.isPinned,
                                        rawScope = session.pinScope,
                                        showComputerPlace = showComputerPlace,
                                        hostSupportsSidebarPins = hostUi.supportsSidebarPins,
                                    )
                                    val placesSpec = when (spec) {
                                        is PinMenuSpec.Places -> spec
                                        is PinMenuSpec.PlainToggle -> PinMenuSpec.Places(
                                            options = listOf(PinPlaceOption(spec.targetPlace, selected = spec.isPinned, enabled = true)),
                                            showUnpin = spec.isPinned,
                                            currentPlace = if (spec.isPinned) spec.targetPlace else null,
                                        )
                                    }
                                    pinSheetRequest = PinSheetRequest(
                                        title = session.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
                                        hostName = hostUi.name,
                                        spec = placesSpec,
                                        onPickPlace = { place ->
                                            PinActionRunner.pinSession(
                                                app = app,
                                                host = host,
                                                sessionId = session.id,
                                                place = place,
                                                showComputerPlace = showComputerPlace,
                                                alwaysShowToast = true,
                                            )
                                        },
                                        onUnpin = {
                                            PinActionRunner.pinSession(
                                                app = app,
                                                host = host,
                                                sessionId = session.id,
                                                place = null,
                                                showComputerPlace = showComputerPlace,
                                                alwaysShowToast = true,
                                            )
                                        },
                                    )
                                }
                            } else {
                                null
                            },
                            onArchive = { host.archiveSession(session.id) },
                        )
                    }
                }
            }
        }
    }

    pinSheetRequest?.let { request ->
        PinPlacesBottomSheet(
            request = request,
            onDismiss = { pinSheetRequest = null },
        )
    }
}

@Composable
private fun HostSessionRow(
    session: SessionSummary,
    projectName: String? = null,
    projectIcon: ProjectIcon? = null,
    onClick: () -> Unit,
    onTogglePin: (() -> Unit)? = null,
    onArchive: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        AgentMark(agentId = session.agentId, size = 24.dp)
        Column(modifier = Modifier.weight(1f)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (session.isPinned) {
                    KettuIconView(icon = KettuIcon.Pin, size = 13.dp, tint = colors.control)
                }
                Text(
                    text = session.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
                    style = KettuType.rowTitle.copy(
                        fontWeight = if (session.isUnread) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
            val resolvedProjectName = if (session.scratch) {
                KettuStrings.t("No project")
            } else {
                projectName?.takeIf { it.isNotBlank() } ?: session.projectPath.substringAfterLast('/')
            }
            val meta = buildList {
                add(resolvedProjectName)
                session.branch?.takeIf { it.isNotBlank() }?.let { add(it) }
                formatRelativeMs(session.updatedAt).takeIf { it.isNotBlank() }?.let { add(it) }
            }.joinToString(" · ")
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (!session.scratch) {
                    ProjectIconMark(
                        icon = projectIcon,
                        size = 12.dp,
                        defaultTint = colors.ink3,
                        iconDefaultTint = colors.ink3,
                    )
                }
                Text(
                    text = meta,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (session.permissionCount > 0) {
            AttentionCountBadge(count = session.permissionCount)
        } else if (session.work == SessionWork.Running) {
            DotMatrix(size = 13.dp, color = colors.fox)
        } else if (session.waitsForTasks) {
            BackgroundTasksMark(session = session, size = 13.dp)
        }
        if (onTogglePin != null) {
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onTogglePin),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Pin,
                    size = 15.dp,
                    tint = if (session.isPinned) colors.usageOrange else colors.ink3,
                )
            }
        }
        if (onArchive != null) {
            Box(
                modifier = Modifier
                    .size(30.dp)
                    .clip(CircleShape)
                    .clickable(onClick = onArchive),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Archive, size = 15.dp, tint = colors.ink3)
            }
        }
    }
}

/** 已归档会话列表页（支持查看、恢复 Unarchive 与二次确认永久删除）。 */
@Composable
fun ArchivedSessionsScreen(
    app: AppModel,
    host: HostModel,
    projectPath: String? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _recomposeGuard = langVersion
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    var deletingTarget by remember { mutableStateOf<SessionSummary?>(null) }

    val archived = remember(hostUi.sessions, projectPath) {
        hostUi.archivedSessions
            .filter { projectPath == null || (!it.scratch && it.projectPath == projectPath) }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Archived sessions"),
            subtitle = projectPath?.substringAfterLast('/') ?: hostUi.name,
            subtitlePlatform = if (projectPath == null) hostUi.platform else null,
            onBack = onBack,
        )

        if (archived.isEmpty()) {
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    KettuIconView(icon = KettuIcon.Archive, size = 32.dp, tint = colors.faint)
                    Text(
                        text = KettuStrings.t("No archived sessions"),
                        style = KettuType.body,
                        color = colors.ink3,
                    )
                }
            }
        } else {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val uniqueArchived = LazyListKeyUtils.deduplicateByKey(archived) { it.id }
                items(uniqueArchived, key = { "host_arch_${host.id}_${it.id}" }) { s ->
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, s.id))) },
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            AgentMark(agentId = s.agentId, size = 24.dp)
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(2.dp),
                            ) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        text = s.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f, fill = false),
                                    )
                                    // D9: Show a compact Bot badge on archived bot_work sessions.
                                    s.bot?.let { botRef ->
                                        BotWorkAttributionChip(
                                            ref = botRef,
                                            sourceBadgeLabel = resolveBotSessionSourceLabel(botRef, hostUi.botRequests),
                                        )
                                    }
                                }
                                val matchedProject = if (s.scratch) {
                                    null
                                } else {
                                    hostUi.projects.firstOrNull { it.path == s.projectPath }
                                }
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    if (!s.scratch) {
                                        ProjectIconMark(
                                            icon = matchedProject?.icon,
                                            size = 12.dp,
                                            defaultTint = colors.ink3,
                                            iconDefaultTint = colors.ink3,
                                            isRepository = matchedProject?.isRepository == true,
                                        )
                                    }
                                    Text(
                                        text = listOfNotNull(
                                            if (s.scratch) {
                                                KettuStrings.t("No project")
                                            } else {
                                                matchedProject?.name?.takeIf { it.isNotBlank() }
                                                    ?: s.projectPath.substringAfterLast('/')
                                            },
                                            formatRelativeMs(s.archivedAt ?: s.updatedAt).takeIf { it.isNotBlank() },
                                        ).joinToString(" · "),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Unarchive"),
                                icon = KettuIcon.Undo,
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    host.unarchiveSession(s.id)
                                    app.showToast(KettuStrings.t("Session restored"))
                                },
                            )
                            KettuButton(
                                text = KettuStrings.t("Delete"),
                                icon = KettuIcon.Trash,
                                style = KettuButtonStyle.Danger,
                                compact = true,
                                modifier = Modifier.weight(1f),
                                onClick = { deletingTarget = s },
                            )
                        }
                    }
                }
            }
        }
    }

    deletingTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { deletingTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Delete session permanently?"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "“%@” and its conversation are deleted on %@.",
                        target.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Untitled session"),
                        hostUi.name,
                    ),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        host.deleteSession(target.id)
                        app.showToast(KettuStrings.t("Session deleted"))
                        deletingTarget = null
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong, fontWeight = FontWeight.SemiBold)
                }
            },
            dismissButton = {
                TextButton(onClick = { deletingTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}
