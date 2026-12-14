package cn.sparkon.tutti.ui.hosts

import android.Manifest
import android.content.Intent
import android.content.pm.PackageManager
import android.net.Uri
import android.os.Build
import android.provider.Settings
import androidx.activity.compose.BackHandler
import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.core.app.NotificationManagerCompat
import androidx.core.content.ContextCompat
import androidx.core.content.FileProvider
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.requests.formatProblemReportFailure
import sh.kettu.kit.client.activateProvider
import sh.kettu.kit.client.addAgent
import sh.kettu.kit.client.agentEnvironment
import sh.kettu.kit.client.answerPairing
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.autoCompact
import sh.kettu.kit.client.buildReport
import sh.kettu.kit.client.cancelAgentTask
import sh.kettu.kit.client.checkAgentUpdates
import sh.kettu.kit.client.checkAgents
import sh.kettu.kit.client.claudeSettings
import sh.kettu.kit.client.clearApiKey
import sh.kettu.kit.client.clearUsageRecord
import sh.kettu.kit.client.closePairing
import sh.kettu.kit.client.connectCloudflare
import sh.kettu.kit.client.deviceActivity
import sh.kettu.kit.client.diagnosticsStatus
import sh.kettu.kit.client.disconnectAllForwards
import sh.kettu.kit.client.draftReport
import sh.kettu.kit.client.forwardsStatus
import sh.kettu.kit.client.gitTools
import sh.kettu.kit.client.hostDetails
import sh.kettu.kit.client.hostSettings
import sh.kettu.kit.client.importMemory
import sh.kettu.kit.client.inboxStatus
import sh.kettu.kit.client.installAgent
import sh.kettu.kit.client.isCloudflareToken
import sh.kettu.kit.client.lightAgents
import sh.kettu.kit.client.listLoopbackPorts
import sh.kettu.kit.client.logOut
import sh.kettu.kit.client.logOutProvider
import sh.kettu.kit.client.measureRelays
import sh.kettu.kit.client.memoryEntries
import sh.kettu.kit.client.memoryImportScan
import sh.kettu.kit.client.memoryOverview
import sh.kettu.kit.client.moveMemoryToGlobal
import sh.kettu.kit.client.newShareCode
import sh.kettu.kit.client.openPairing
import sh.kettu.kit.client.openSharedLink
import sh.kettu.kit.client.refreshAccount
import sh.kettu.kit.client.reinstallHarness
import sh.kettu.kit.client.reimportUsage
import sh.kettu.kit.client.reloadEnvironment
import sh.kettu.kit.client.remoteStatus
import sh.kettu.kit.client.removeAgent
import sh.kettu.kit.client.removeAllSessions
import sh.kettu.kit.client.removeCloudflare
import sh.kettu.kit.client.removeDevice
import sh.kettu.kit.client.removeMemory
import sh.kettu.kit.client.renameAgent
import sh.kettu.kit.client.renameDevice
import sh.kettu.kit.client.resetRemoteAccess
import sh.kettu.kit.remote.isAgentNameTooLong
import sh.kettu.kit.remote.normalizedAgentName
import sh.kettu.kit.client.retryAgent
import sh.kettu.kit.client.retryDirect
import sh.kettu.kit.client.retryRelay
import sh.kettu.kit.client.saveMemory
import sh.kettu.kit.client.setAgentBinary
import sh.kettu.kit.client.setAgentColor
import sh.kettu.kit.client.setApiKey
import sh.kettu.kit.client.setAutoCompact
import sh.kettu.kit.client.setAutoPublish
import sh.kettu.kit.client.setClaudeSetting
import sh.kettu.kit.client.setMemoryEnabled
import sh.kettu.kit.client.setProviderKey
import sh.kettu.kit.client.setShareAccess
import sh.kettu.kit.client.setShellPath
import sh.kettu.kit.client.setWorkflowSettings
import sh.kettu.kit.client.sharingStatus
import sh.kettu.kit.client.skipAgentUpdate
import sh.kettu.kit.client.submitReport
import sh.kettu.kit.client.syncUsage
import sh.kettu.kit.client.uninstallHarness
import sh.kettu.kit.client.unpublish
import sh.kettu.kit.client.unskipAgentUpdate
import sh.kettu.kit.client.updateAgent
import sh.kettu.kit.client.updateHostSettings
import sh.kettu.kit.client.updateProgram
import sh.kettu.kit.client.usageStatus
import sh.kettu.kit.client.useOwnRelay
import sh.kettu.kit.client.workflowSettings
import sh.kettu.kit.model.AgentProvider
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.AutoCompactSettings
import sh.kettu.kit.model.ClaudeSettingChange
import sh.kettu.kit.model.ClaudeSettings
import sh.kettu.kit.model.CloudflareAccountChoice
import sh.kettu.kit.model.CloudflareConnection
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.DeviceActivity
import sh.kettu.kit.model.DeviceReport
import sh.kettu.kit.model.DirectAddress
import sh.kettu.kit.model.DirectStatus
import sh.kettu.kit.model.DiscoveredLoopbackPort
import sh.kettu.kit.model.EnvironmentInfo
import sh.kettu.kit.model.GitTools
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.HostDetails
import sh.kettu.kit.model.HostDiagnosticsStatus
import sh.kettu.kit.model.HostInboxStatus
import sh.kettu.kit.model.HostPairing
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.HostSettingsPatch
import sh.kettu.kit.model.HostUpdateStatus
import sh.kettu.kit.model.HostUpdateTracker
import sh.kettu.kit.model.LightAgent
import sh.kettu.kit.model.MemoryDraft
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryImportScan
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryRefusal
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.OwnRelayCheck
import sh.kettu.kit.model.OwnRelayProblem
import sh.kettu.kit.model.OwnRelayReport
import sh.kettu.kit.model.PairedDevice
import sh.kettu.kit.model.PlanLimit
import sh.kettu.kit.model.PublishedArtifact
import sh.kettu.kit.model.RecordedSpan
import sh.kettu.kit.model.RelayDisableWarning
import sh.kettu.kit.model.RelayLink
import sh.kettu.kit.model.RelayRegionStatus
import sh.kettu.kit.model.RelayReport
import sh.kettu.kit.model.RemoteAccessStatus
import sh.kettu.kit.model.evaluateRelayDisableWarning
import sh.kettu.kit.model.ReportExtra
import sh.kettu.kit.model.ReportOrigin
import sh.kettu.kit.model.ReportRange
import sh.kettu.kit.model.ShareAccess
import sh.kettu.kit.model.SharingStatus
import sh.kettu.kit.model.SharingTarget
import sh.kettu.kit.model.SubmittedReport
import sh.kettu.kit.model.UpdateConfirmationAction
import sh.kettu.kit.model.UsageStatus
import sh.kettu.kit.model.UserForwardsStatus
import sh.kettu.kit.model.WorkflowSettings
import sh.kettu.kit.push.NotificationChoices
import sh.kettu.kit.push.NotificationsState
import sh.kettu.kit.push.NotificationsUpdate
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.KnownHost
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService
import java.io.File
import java.text.DateFormat
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.roundToInt

// ============================================================================
// 1. HostManageScreen：统一分发 HostManagePage 全部 7 个管理子页面
// ============================================================================

@Composable
fun HostManageScreen(
    app: AppModel,
    host: HostModel,
    page: HostManagePage,
    recordedFrom: Double? = null,
    recordedTo: Double? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    when (page) {
        HostManagePage.Agents -> HostAgentsManagePage(app, host, onBack, onNavigate)
        HostManagePage.Harnesses -> HostHarnessesManagePage(app, host, onBack, onNavigate)
        HostManagePage.RemoteAccess -> HostRemoteAccessPage(app, host, onBack)
        HostManagePage.HostFiles -> HostFileBrowserScreen(app, host, onBack)
        HostManagePage.CloudSync -> HostCloudSyncScreen(app, host, onBack)
        HostManagePage.Updates -> HostUpdatesPage(app, host, onBack, onNavigate)
        HostManagePage.Memory -> HostMemoryPage(app, host, onBack)
        HostManagePage.Sharing -> HostSharingPage(app, host, onBack)
        HostManagePage.ComputerUse -> HostComputerUsePage(host, onBack)
        HostManagePage.ReportProblem -> {
            val recordedSpan = if (recordedFrom != null && recordedTo != null) {
                RecordedSpan(from = recordedFrom, to = recordedTo)
            } else {
                null
            }
            HostReportProblemPage(app, host, recordedSpan = recordedSpan, onBack = onBack)
        }
    }
}

// ============================================================================
// 1.1 Agents 管理页（启用状态、账号、版本、更新标记、添加自定义 Agent）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostAgentsManagePage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var agents by remember { mutableStateOf<List<AgentStatus>>(hostUi.agents) }
    var settings by remember { mutableStateOf<HostSettings?>(null) }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }
    var showAddSheet by remember { mutableStateOf(false) }

    suspend fun reload(checkUpdates: Boolean = false) {
        loading = true
        error = null
        runCatching {
            val fetched = if (checkUpdates) host.client.checkAgentUpdates() else host.client.agents()
            val cfg = runCatching { host.client.hostSettings() }.getOrNull()
            agents = fetched
            if (cfg != null) settings = cfg
            host.refreshAll()
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load agents") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    val activeAgents = remember(agents) { agents.filter { it.registered != false && it.disabled != true } }
    val disabledAgents = remember(agents) { agents.filter { it.disabled == true } }
    val harnessChoices = remember(agents) {
        agents.filter { it.isDefault == true || it.id == (it.harnessId ?: it.id) }
            .distinctBy { it.harnessId ?: it.id }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Agents"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    HostTopBarIconButton(
                        icon = KettuIcon.Refresh,
                        enabled = !loading,
                        onClick = { scope.launch { reload(checkUpdates = true) } },
                    )
                    HostTopBarIconButton(
                        icon = KettuIcon.Plus,
                        enabled = hostUi.linkVisual == HostLinkVisual.Online,
                        onClick = { showAddSheet = true },
                    )
                }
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

            if (loading && agents.isEmpty()) {
                item { HostLoadingCard(KettuStrings.t("Loading agents…")) }
            } else {
                // 已启用 Agent 列表
                item {
                    KettuSectionHeader(
                        title = KettuStrings.t("Enabled"),
                        count = activeAgents.size,
                    )
                    Spacer(Modifier.height(4.dp))
                    if (activeAgents.isEmpty()) {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.t("No enabled agents on this computer yet."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    } else {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            activeAgents.forEachIndexed { idx, agent ->
                                if (idx > 0) HostCardDivider(startIndent = 56.dp)
                                AgentSummaryRow(
                                    agent = agent,
                                    onClick = { onNavigate(AppRoute.AgentDetail(host.id, agent.id)) },
                                )
                            }
                        }
                    }
                }

                // 已禁用 Agent 列表
                if (disabledAgents.isNotEmpty()) {
                    item {
                        KettuSectionHeader(
                            title = KettuStrings.t("Disabled"),
                            count = disabledAgents.size,
                        )
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            disabledAgents.forEachIndexed { idx, agent ->
                                if (idx > 0) HostCardDivider(startIndent = 56.dp)
                                AgentSummaryRow(
                                    agent = agent,
                                    muted = true,
                                    onClick = { onNavigate(AppRoute.AgentDetail(host.id, agent.id)) },
                                )
                            }
                        }
                    }
                }

                // 引导进入 Harnesses 安装或更新
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        HostNavRow(
                            title = KettuStrings.t("Manage Harnesses"),
                            subtitle = KettuStrings.t("Install, update or inspect agent runtimes on this computer"),
                            icon = KettuIcon.Package,
                            iconTint = colors.primaryInk,
                            onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Harnesses)) },
                        )
                    }
                }
            }
        }
    }

    if (showAddSheet) {
        AddCustomAgentSheet(
            host = host,
            harnesses = harnessChoices,
            onDismiss = { showAddSheet = false },
            onAdded = { newId ->
                showAddSheet = false
                app.showToast(KettuStrings.t("Agent added"))
                scope.launch { reload() }
                onNavigate(AppRoute.AgentDetail(host.id, newId))
            },
        )
    }
}

@Composable
private fun AgentSummaryRow(
    agent: AgentStatus,
    muted: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val hasUpdate = (agent.update != null || agent.cli?.update != null) && agent.updateSkipped != true
    val statusText = when {
        agent.disabled == true -> KettuStrings.t("Disabled")
        agent.task?.state == "running" -> if (agent.task?.kind == "install") KettuStrings.t("Installing…") else KettuStrings.t("Updating…")
        !agent.listedInstalled -> KettuStrings.t("Not installed")
        agent.signIn == "required" -> KettuStrings.t("Sign in required")
        agent.account != null -> agent.account?.email ?: agent.account?.label ?: KettuStrings.t("Signed in")
        else -> KettuStrings.t("Ready")
    }
    val subtitle = buildList {
        add(statusText)
        agent.version?.takeIf { it.isNotBlank() }?.let { add("v$it") }
        agent.account?.tier?.takeIf { it.isNotBlank() }?.let { add(it) }
    }.joinToString(" · ")

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (muted) 0.65f else 1f)
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            AgentMark(agentId = agent.id, size = 21.dp)
            agentColorValue(agent.color)?.let { dotColor ->
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomEnd)
                        .padding(2.dp)
                        .size(8.dp)
                        .clip(CircleShape)
                        .background(dotColor)
                        .border(1.dp, colors.card, CircleShape),
                )
            }
        }
        Column(modifier = Modifier.weight(1f)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = agent.name,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (agent.isDefault == false) {
                    KettuTag(
                        text = KettuStrings.t("Custom"),
                        color = colors.ink2,
                        background = colors.subtle,
                    )
                }
            }
            Spacer(Modifier.height(2.dp))
            Text(
                text = subtitle,
                style = KettuType.facts,
                color = if (agent.signIn == "required") colors.warning else colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (hasUpdate) {
            KettuTag(
                text = KettuStrings.t("Update"),
                color = colors.primaryInk,
                background = colors.primaryBg,
            )
        } else if (!agent.listedInstalled) {
            KettuTag(
                text = KettuStrings.t("Install"),
                color = colors.warning,
                background = colors.warningTint,
            )
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AddCustomAgentSheet(
    host: HostModel,
    harnesses: List<AgentStatus>,
    onDismiss: () -> Unit,
    onAdded: (String) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var selectedHarness by remember(harnesses) {
        mutableStateOf(harnesses.firstOrNull()?.let { it.harnessId ?: it.id } ?: "claude-code")
    }
    var name by remember { mutableStateOf("") }
    var folder by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = KettuStrings.t("Add agent"),
                style = KettuType.navTitle,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("Run an extra account or isolated profile alongside the default agent."),
                style = KettuType.facts,
                color = colors.ink3,
            )

            Text(text = KettuStrings.t("Harness"), style = KettuType.section, color = colors.ink3)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                harnesses.forEach { item ->
                    val hId = item.harnessId ?: item.id
                    val selected = hId == selectedHarness
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (selected) colors.primaryBg else colors.subtle)
                            .border(
                                0.5.dp,
                                if (selected) colors.control else colors.line,
                                RoundedCornerShape(10.dp),
                            )
                            .clickable { selectedHarness = hId }
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        AgentMark(agentId = hId, size = 16.dp)
                        Text(
                            text = item.harnessName ?: item.name,
                            style = KettuType.buttonSmall,
                            color = if (selected) colors.primaryInk else colors.ink2,
                        )
                    }
                }
            }

            HostTextField(
                value = name,
                onValueChange = { name = it },
                placeholder = KettuStrings.t("Display name (e.g. Work Claude)"),
            )
            HostTextField(
                value = folder,
                onValueChange = { folder = it },
                placeholder = KettuStrings.t("Config folder path (optional — leave blank to create one)"),
                mono = true,
            )

            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    onClick = onDismiss,
                )
                KettuButton(
                    text = if (busy) KettuStrings.t("Adding…") else KettuStrings.t("Add"),
                    enabled = !busy && name.trim().isNotEmpty(),
                    modifier = Modifier.weight(1f),
                    onClick = {
                        busy = true
                        error = null
                        scope.launch {
                            runCatching {
                                host.client.addAgent(
                                    harnessId = selectedHarness,
                                    name = name.trim(),
                                    folder = folder.trim().ifBlank { null },
                                )
                            }.onSuccess { id ->
                                busy = false
                                onAdded(id)
                            }.onFailure {
                                busy = false
                                error = it.message ?: KettuStrings.t("Could not add agent")
                            }
                        }
                    },
                )
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

// ============================================================================
// 1.2 Harnesses 管理页（安装 / 更新 / 卸载 / 实时进度日志 / 环境刷新）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostHarnessesManagePage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var agents by remember { mutableStateOf<List<AgentStatus>>(emptyList()) }
    var env by remember { mutableStateOf<EnvironmentInfo?>(null) }
    var settings by remember { mutableStateOf<HostSettings?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busyIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var error by remember { mutableStateOf<String?>(null) }
    var installMethodTarget by remember { mutableStateOf<AgentStatus?>(null) }
    var uninstallTarget by remember { mutableStateOf<AgentStatus?>(null) }
    var uninstallRemoveProgram by remember { mutableStateOf(false) }
    var activeHarnessDetailId by remember { mutableStateOf<String?>(null) }
    var activeHarnessLogId by remember { mutableStateOf<String?>(null) }

    if (activeHarnessLogId != null) {
        val logId = activeHarnessLogId!!
        BackHandler { activeHarnessLogId = null }
        HarnessLogScreen(
            app = app,
            host = host,
            harnessId = logId,
            onBack = { activeHarnessLogId = null },
        )
        return
    }

    if (activeHarnessDetailId != null) {
        val detailId = activeHarnessDetailId!!
        BackHandler { activeHarnessDetailId = null }
        HarnessDetailScreen(
            app = app,
            host = host,
            harnessId = detailId,
            onBack = { activeHarnessDetailId = null },
            onNavigate = onNavigate,
            onOpenLog = { activeHarnessLogId = detailId },
        )
        return
    }

    suspend fun reload(checkUpdates: Boolean = false) {
        runCatching {
            val list = if (checkUpdates) host.client.checkAgentUpdates() else host.client.agents()
            agents = list.filter { it.isDefault != false }
            env = runCatching { host.client.agentEnvironment() }.getOrNull()
            settings = runCatching { host.client.hostSettings() }.getOrNull()
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load harnesses") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    // 若存在正在安装或更新中的 Harness，每 1.5 秒自动轮询进度日志行
    val hasRunningTask = remember(agents) { agents.any { it.task?.state == "running" } }
    LaunchedEffect(host.id, hasRunningTask) {
        if (!hasRunningTask) return@LaunchedEffect
        while (isActive) {
            delay(1500L)
            runCatching {
                agents = host.client.agents().filter { it.isDefault != false }
            }
        }
    }

    fun runHarnessAction(agentId: String, block: suspend () -> Unit) {
        busyIds = busyIds + agentId
        error = null
        scope.launch {
            runCatching { block() }
                .onSuccess {
                    reload()
                    host.refreshAll()
                }
                .onFailure { error = it.message ?: KettuStrings.t("Action failed") }
            busyIds = busyIds - agentId
        }
    }

    val updatable = remember(agents) {
        agents.filter { (it.update != null || it.cli?.update != null) && it.listedInstalled }
    }
    val installed = remember(agents) {
        agents.filter { it.listedInstalled && it.update == null && it.cli?.update == null }
    }
    val available = remember(agents) {
        agents.filter { !it.listedInstalled }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Harnesses"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = {
                        loading = true
                        scope.launch { reload(checkUpdates = true) }
                    },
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

            // 环境状态卡片
            env?.let { info ->
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Terminal, size = 18.dp, tint = colors.primaryInk)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = KettuStrings.t("Environment"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                val detail = buildList {
                                    add(localizedEnvSource(info.source))
                                    info.shell?.let { add(it) }
                                    info.nodeVersion?.let { add("Node $it") }
                                }.joinToString(" · ")
                                Text(text = detail, style = KettuType.facts, color = colors.ink3)
                            }
                            KettuButton(
                                text = KettuStrings.t("Reload"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = {
                                    loading = true
                                    scope.launch {
                                        runCatching {
                                            agents = host.client.reloadEnvironment().filter { it.isDefault != false }
                                            env = runCatching { host.client.agentEnvironment() }.getOrNull()
                                            app.showToast(KettuStrings.t("Environment reloaded"))
                                        }.onFailure { error = it.message }
                                        loading = false
                                    }
                                },
                            )
                        }
                        if (!info.warning.isNullOrBlank()) {
                            Spacer(Modifier.height(8.dp))
                            HostBanner(text = info.warning!!, tone = "warn")
                        }
                    }
                }
            }

            if (loading && agents.isEmpty()) {
                item { HostLoadingCard(KettuStrings.t("Checking harnesses…")) }
            } else {
                if (updatable.isNotEmpty()) {
                    item { KettuSectionHeader(title = KettuStrings.t("Updates available"), count = updatable.size) }
                    items(updatable, key = { "upd_${it.id}" }) { agent ->
                        HarnessItemCard(
                            agent = agent,
                            autoUpdate = settings?.agents?.get(agent.harnessId ?: agent.id)?.autoUpdate ?: true,
                            busy = agent.id in busyIds,
                            onToggleAutoUpdate = { on ->
                                val hId = agent.harnessId ?: agent.id
                                runHarnessAction(agent.id) {
                                    settings = host.client.updateHostSettings(HostSettingsPatch().autoUpdate(hId, on))
                                }
                            },
                            onInstall = { installMethodTarget = agent },
                            onUpdate = { runHarnessAction(agent.id) { host.client.updateAgent(agent.id) } },
                            onUpdateCli = { runHarnessAction(agent.id) { host.client.updateProgram(agent.id) } },
                            onReinstall = { runHarnessAction(agent.id) { host.client.reinstallHarness(agent.id) } },
                            onCancel = { runHarnessAction(agent.id) { host.client.cancelAgentTask(agent.id) } },
                            onRetry = { runHarnessAction(agent.id) { host.client.retryAgent(agent.id) } },
                            onToggleSkip = {
                                runHarnessAction(agent.id) {
                                    if (agent.updateSkipped == true) host.client.unskipAgentUpdate(agent.id)
                                    else host.client.skipAgentUpdate(agent.id)
                                }
                            },
                            onUninstall = {
                                uninstallRemoveProgram = false
                                uninstallTarget = agent
                            },
                            onOpenDetail = { onNavigate(AppRoute.HarnessDetail(host.id, agent.id)) },
                            onOpenLog = { onNavigate(AppRoute.HarnessLog(host.id, agent.id)) },
                        )
                    }
                }

                if (installed.isNotEmpty()) {
                    item { KettuSectionHeader(title = KettuStrings.t("Installed"), count = installed.size) }
                    items(installed, key = { "inst_${it.id}" }) { agent ->
                        HarnessItemCard(
                            agent = agent,
                            autoUpdate = settings?.agents?.get(agent.harnessId ?: agent.id)?.autoUpdate ?: true,
                            busy = agent.id in busyIds,
                            onToggleAutoUpdate = { on ->
                                val hId = agent.harnessId ?: agent.id
                                runHarnessAction(agent.id) {
                                    settings = host.client.updateHostSettings(HostSettingsPatch().autoUpdate(hId, on))
                                }
                            },
                            onInstall = { installMethodTarget = agent },
                            onUpdate = { runHarnessAction(agent.id) { host.client.updateAgent(agent.id) } },
                            onUpdateCli = { runHarnessAction(agent.id) { host.client.updateProgram(agent.id) } },
                            onReinstall = { runHarnessAction(agent.id) { host.client.reinstallHarness(agent.id) } },
                            onCancel = { runHarnessAction(agent.id) { host.client.cancelAgentTask(agent.id) } },
                            onRetry = { runHarnessAction(agent.id) { host.client.retryAgent(agent.id) } },
                            onToggleSkip = {},
                            onUninstall = {
                                uninstallRemoveProgram = false
                                uninstallTarget = agent
                            },
                            onOpenDetail = { onNavigate(AppRoute.HarnessDetail(host.id, agent.id)) },
                            onOpenLog = { onNavigate(AppRoute.HarnessLog(host.id, agent.id)) },
                        )
                    }
                }

                if (available.isNotEmpty()) {
                    item { KettuSectionHeader(title = KettuStrings.t("Available to install"), count = available.size) }
                    items(available, key = { "avail_${it.id}" }) { agent ->
                        HarnessItemCard(
                            agent = agent,
                            autoUpdate = true,
                            busy = agent.id in busyIds,
                            onToggleAutoUpdate = {},
                            onInstall = {
                                val methods = agent.installMethods.orEmpty().filter { it.available }
                                if (methods.size > 1) {
                                    installMethodTarget = agent
                                } else {
                                    runHarnessAction(agent.id) {
                                        host.client.installAgent(agent.id, methods.firstOrNull()?.id)
                                    }
                                }
                            },
                            onUpdate = {},
                            onUpdateCli = {},
                            onReinstall = {},
                            onCancel = { runHarnessAction(agent.id) { host.client.cancelAgentTask(agent.id) } },
                            onRetry = { runHarnessAction(agent.id) { host.client.retryAgent(agent.id) } },
                            onToggleSkip = {},
                            onUninstall = {},
                            onOpenDetail = {
                                if (agent.task != null || agent.state == "installing") {
                                    onNavigate(AppRoute.HarnessLog(host.id, agent.id))
                                } else {
                                    onNavigate(AppRoute.HarnessDetail(host.id, agent.id))
                                }
                            },
                            onOpenLog = { onNavigate(AppRoute.HarnessLog(host.id, agent.id)) },
                        )
                    }
                }
            }
        }
    }

    // 安装方式选择弹窗
    installMethodTarget?.let { target ->
        ModalBottomSheet(
            onDismissRequest = { installMethodTarget = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.desk,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 18.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = KettuStrings.tf("Install %@", target.name),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    target.installMethods.orEmpty().forEach { method ->
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .alpha(if (method.available) 1f else 0.45f)
                                .clickable(enabled = method.available) {
                                    installMethodTarget = null
                                    runHarnessAction(target.id) {
                                        host.client.installAgent(target.id, method.id)
                                    }
                                },
                        ) {
                            Text(text = method.label, style = KettuType.rowTitle, color = colors.ink)
                            Spacer(Modifier.height(4.dp))
                            Text(text = method.command, style = KettuType.code, color = colors.ink3)
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                }
            }
        }
    }

    // 卸载二次确认弹窗
    uninstallTarget?.let { target ->
        AlertDialog(
            onDismissRequest = { uninstallTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Uninstall %@?", target.name),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = KettuStrings.t("Existing sessions stay on disk, but new sessions with this harness will be unavailable until reinstalled."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    if (!target.uninstallCommand.isNullOrBlank()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = KettuStrings.t("Also remove CLI program"),
                                style = KettuType.facts,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            KettuSwitch(
                                checked = uninstallRemoveProgram,
                                onCheckedChange = { uninstallRemoveProgram = it },
                            )
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val removeCli = uninstallRemoveProgram
                        val targetId = target.id
                        uninstallTarget = null
                        runHarnessAction(targetId) {
                            val res = host.client.uninstallHarness(targetId, removeProgram = removeCli)
                            if (!res.error.isNullOrBlank()) {
                                error = res.error
                            } else {
                                app.showToast(KettuStrings.t("Uninstalled"))
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { uninstallTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@Composable
private fun HarnessItemCard(
    agent: AgentStatus,
    autoUpdate: Boolean,
    busy: Boolean,
    onToggleAutoUpdate: (Boolean) -> Unit,
    onInstall: () -> Unit,
    onUpdate: () -> Unit,
    onUpdateCli: () -> Unit,
    onReinstall: () -> Unit,
    onCancel: () -> Unit,
    onRetry: () -> Unit,
    onToggleSkip: () -> Unit,
    onUninstall: () -> Unit,
    onOpenDetail: () -> Unit,
    onOpenLog: () -> Unit = {},
) {
    val colors = Palette.colors
    val task = agent.task
    val isRunning = task?.state == "running"
    val isFailed = task?.state == "failed"
    val logLines = remember(agent.progress, task?.progress) {
        (task?.progress.orEmpty().ifEmpty { agent.progress.orEmpty() }).takeLast(8)
    }

    KettuCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpenDetail),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(36.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                AgentMark(agentId = agent.id, size = 22.dp)
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(text = agent.harnessName ?: agent.name, style = KettuType.rowTitle, color = colors.ink)
                val info = buildList {
                    agent.version?.let { add("v$it") }
                    agent.cli?.installed?.version?.let { add("CLI $it") }
                    agent.update?.adapterVersion?.let { add("→ $it") }
                }.joinToString(" · ")
                if (info.isNotEmpty()) {
                    Text(text = info, style = KettuType.facts, color = colors.ink3)
                } else if (agent.uninstalled != true && !agent.detail.isNullOrBlank()) {
                    // 已卸载项统一按普通“未安装”展示，避免旧版主机下发“已卸载”文案。
                    Text(text = agent.detail!!, style = KettuType.facts, color = colors.ink3, maxLines = 2)
                }
            }
            if (isRunning) {
                DotMatrix(size = 16.dp, color = colors.control)
            } else if (agent.listedInstalled) {
                KettuTag(
                    text = KettuStrings.t("Installed"),
                    color = colors.success,
                    background = colors.successTint,
                )
            } else {
                KettuTag(
                    text = KettuStrings.t("Not installed"),
                    color = colors.ink3,
                    background = colors.subtle,
                )
            }
        }

        // 实时安装/更新进度日志行终端预览
        if (logLines.isNotEmpty()) {
            Spacer(Modifier.height(10.dp))
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.codeBlock)
                    .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(8.dp))
                    .padding(10.dp),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                if (!task?.command.isNullOrBlank()) {
                    Text(
                        text = "$ ${task?.command}",
                        style = KettuType.code.copy(fontSize = 11.sp),
                        color = colors.primaryInk,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                logLines.forEach { line ->
                    Text(
                        text = line,
                        style = KettuType.code.copy(fontSize = 11.sp),
                        color = colors.ink2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        if (isFailed && !task?.error.isNullOrBlank()) {
            Spacer(Modifier.height(8.dp))
            HostBanner(text = task?.error!!, tone = "danger")
        }

        // 自动更新开关（已安装时显示）
        if (agent.listedInstalled && agent.pkg != null) {
            Spacer(Modifier.height(10.dp))
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = KettuStrings.t("Auto-update harness"),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
                KettuSwitch(
                    checked = autoUpdate,
                    enabled = !busy && !isRunning,
                    onCheckedChange = onToggleAutoUpdate,
                )
            }
        }

        // 操作按钮行
        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            when {
                isRunning -> {
                    KettuButton(
                        text = KettuStrings.t("View log"),
                        icon = KettuIcon.Terminal,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = onOpenLog,
                    )
                    KettuButton(
                        text = KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = !busy,
                        onClick = onCancel,
                    )
                }
                isFailed -> {
                    KettuButton(
                        text = KettuStrings.t("Retry"),
                        icon = KettuIcon.Refresh,
                        compact = true,
                        enabled = !busy,
                        onClick = onRetry,
                    )
                    KettuButton(
                        text = KettuStrings.t("View log"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = onOpenLog,
                    )
                    KettuButton(
                        text = KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = !busy,
                        onClick = onCancel,
                    )
                }
                !agent.listedInstalled -> {
                    KettuButton(
                        text = if (busy) KettuStrings.t("Starting…") else KettuStrings.t("Install"),
                        icon = KettuIcon.Download,
                        compact = true,
                        enabled = !busy,
                        onClick = onInstall,
                    )
                }
                else -> {
                    if (agent.update != null) {
                        KettuButton(
                            text = KettuStrings.tf("Update to %@", agent.update!!.adapterVersion),
                            icon = KettuIcon.Download,
                            compact = true,
                            enabled = !busy,
                            onClick = onUpdate,
                        )
                        KettuButton(
                            text = if (agent.updateSkipped == true) KettuStrings.t("Unskip") else KettuStrings.t("Skip"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = !busy,
                            onClick = onToggleSkip,
                        )
                    } else if (agent.cli?.update != null) {
                        KettuButton(
                            text = KettuStrings.tf("Update CLI (%@)", agent.cli!!.update!!.version),
                            icon = KettuIcon.Download,
                            compact = true,
                            enabled = !busy,
                            onClick = onUpdateCli,
                        )
                    } else {
                        KettuButton(
                            text = KettuStrings.t("Reinstall"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = !busy,
                            onClick = onReinstall,
                        )
                    }
                    Spacer(Modifier.weight(1f))
                    KettuButton(
                        text = KettuStrings.t("Uninstall"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = !busy,
                        onClick = onUninstall,
                    )
                }
            }
        }
    }
}

/**
 * Detail page for a single harness on a connected computer: program path, version & updates,
 * auto-update toggle, agents running on this harness, install/update log link, reinstall, and uninstall.
 */
@Composable
fun HarnessDetailScreen(
    app: AppModel,
    host: HostModel,
    harnessId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenLog: (() -> Unit)? = null,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var allAgents by remember(host.id) { mutableStateOf(hostUi.agents) }
    var settings by remember(host.id) { mutableStateOf<HostSettings?>(null) }
    var loading by remember(host.id) { mutableStateOf(true) }
    var busy by remember(host.id) { mutableStateOf(false) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var confirmUninstall by remember { mutableStateOf(false) }
    var uninstallRemoveCli by remember { mutableStateOf(false) }
    var showLogInline by remember { mutableStateOf(false) }

    if (showLogInline) {
        BackHandler { showLogInline = false }
        HarnessLogScreen(app = app, host = host, harnessId = harnessId, onBack = { showLogInline = false })
        return
    }

    suspend fun reload() {
        runCatching {
            allAgents = host.client.agents()
            settings = runCatching { host.client.hostSettings() }.getOrNull()
        }.onFailure { error = it.message }
        loading = false
    }

    LaunchedEffect(host.id, harnessId) { reload() }

    val harness = remember(allAgents, harnessId) {
        allAgents.firstOrNull { it.id == harnessId }
            ?: allAgents.firstOrNull { (it.harnessId ?: it.id) == harnessId && it.isDefault != false }
    }
    val harnessKey = harness?.harnessId ?: harness?.id ?: harnessId
    val harnessAgents = remember(allAgents, harnessKey) {
        allAgents.filter { (it.harnessId ?: it.id) == harnessKey && it.registered != false }
    }
    val hasTask = harness?.task != null || harness?.state == "installing"
    val autoUpdate = settings?.agents?.get(harnessKey)?.autoUpdate ?: true

    fun runAction(block: suspend () -> Unit) {
        busy = true
        error = null
        scope.launch {
            runCatching { block() }
                .onSuccess {
                    reload()
                    host.refreshAll()
                }
                .onFailure { error = it.message ?: KettuStrings.t("Action failed") }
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
            title = harness?.harnessName ?: harness?.name ?: harnessId,
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading && !busy,
                    onClick = { scope.launch { reload() } },
                )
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

            if (loading && harness == null) {
                item { HostLoadingCard(KettuStrings.t("Loading harness…")) }
            } else if (harness == null) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = KettuStrings.t("Harness not found on this computer."),
                            style = KettuType.body,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                // Header card
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(44.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.subtle),
                                contentAlignment = Alignment.Center,
                            ) {
                                AgentMark(agentId = harness.id, size = 26.dp)
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = harness.harnessName ?: harness.name,
                                    style = KettuType.navTitle,
                                    color = colors.ink,
                                )
                                val meta = buildList {
                                    harness.version?.let { add("v$it") }
                                    harness.cli?.installed?.version?.let { add("CLI $it") }
                                    if (harness.listedInstalled) add(KettuStrings.t("Installed"))
                                    else add(KettuStrings.t("Not installed"))
                                }.joinToString(" · ")
                                Text(text = meta, style = KettuType.facts, color = colors.ink3)
                            }
                            if (harness.task?.state == "running" || harness.state == "installing") {
                                DotMatrix(size = 16.dp, color = colors.control)
                            }
                        }

                        if (hasTask) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = if (harness.task?.state == "failed") {
                                        KettuStrings.t("Last install or update failed")
                                    } else {
                                        KettuStrings.t("Install or update in progress")
                                    },
                                    style = KettuType.facts,
                                    color = if (harness.task?.state == "failed") colors.dangerStrong else colors.primaryInk,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuButton(
                                    text = KettuStrings.t("View log"),
                                    icon = KettuIcon.Terminal,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        if (onOpenLog != null) onOpenLog() else showLogInline = true
                                    },
                                )
                            }
                        }
                    }
                }

                // Program & Updates section
                item {
                    KettuSectionHeader(title = KettuStrings.t("Program"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val path = harness.binaryOverride ?: harness.cli?.installed?.path ?: harness.binaryCommand ?: harness.program?.command
                        if (!path.isNullOrBlank()) {
                            Text(text = KettuStrings.t("Executable path"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.height(4.dp))
                            SelectionContainer {
                                Text(text = path, style = KettuType.code, color = colors.ink)
                            }
                        }
                        if (harness.listedInstalled && harness.pkg != null) {
                            if (!path.isNullOrBlank()) {
                                Spacer(Modifier.height(10.dp))
                                HostCardDivider(startIndent = 0.dp)
                                Spacer(Modifier.height(10.dp))
                            }
                            HostSwitchRow(
                                title = KettuStrings.t("Auto-update harness"),
                                subtitle = KettuStrings.t("Keep Kettu's managed adapter up to date automatically"),
                                checked = autoUpdate,
                                enabled = !busy && harness.task?.state != "running",
                                onCheckedChange = { on ->
                                    runAction {
                                        settings = host.client.updateHostSettings(HostSettingsPatch().autoUpdate(harnessKey, on))
                                    }
                                },
                            )
                        }
                        Spacer(Modifier.height(12.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            if (!harness.listedInstalled) {
                                KettuButton(
                                    text = KettuStrings.t("Install"),
                                    icon = KettuIcon.Download,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        val method = harness.installMethods.orEmpty().firstOrNull { it.available }?.id
                                        runAction { host.client.installAgent(harness.id, method) }
                                    },
                                )
                            } else {
                                if (harness.update != null) {
                                    KettuButton(
                                        text = KettuStrings.tf("Update to %@", harness.update!!.adapterVersion),
                                        icon = KettuIcon.Download,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = { runAction { host.client.updateAgent(harness.id) } },
                                    )
                                } else if (harness.cli?.update != null) {
                                    KettuButton(
                                        text = KettuStrings.tf("Update CLI (%@)", harness.cli!!.update!!.version),
                                        icon = KettuIcon.Download,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = { runAction { host.client.updateProgram(harness.id) } },
                                    )
                                }
                                KettuButton(
                                    text = KettuStrings.t("Reinstall"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = { runAction { host.client.reinstallHarness(harness.id) } },
                                )
                            }
                        }
                    }
                }

                // Agents running on this harness
                if (harnessAgents.isNotEmpty()) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Agents"), count = harnessAgents.size)
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            harnessAgents.forEachIndexed { idx, ag ->
                                if (idx > 0) HostCardDivider()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onNavigate(AppRoute.AgentDetail(host.id, ag.id)) }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    AgentMark(agentId = ag.id, size = 20.dp)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = ag.name, style = KettuType.rowTitle, color = colors.ink)
                                        Text(
                                            text = ag.account?.label ?: localizedAgentState(ag.state),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                }
                            }
                        }
                    }
                }

                // Danger zone
                if (harness.listedInstalled) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Danger zone"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                            KettuButton(
                                text = KettuStrings.t("Uninstall"),
                                icon = KettuIcon.Trash,
                                style = KettuButtonStyle.Danger,
                                modifier = Modifier.fillMaxWidth(),
                                enabled = !busy,
                                onClick = {
                                    uninstallRemoveCli = false
                                    confirmUninstall = true
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    if (confirmUninstall && harness != null) {
        AlertDialog(
            onDismissRequest = { confirmUninstall = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Uninstall %@?", harness.harnessName ?: harness.name), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = KettuStrings.t("Existing sessions stay on disk, but new sessions with this harness will be unavailable until reinstalled."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    if (!harness.uninstallCommand.isNullOrBlank()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Also remove CLI program"),
                            checked = uninstallRemoveCli,
                            onCheckedChange = { uninstallRemoveCli = it },
                        )
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val removeCli = uninstallRemoveCli
                        confirmUninstall = false
                        runAction {
                            val res = host.client.uninstallHarness(harness.id, removeProgram = removeCli)
                            if (!res.error.isNullOrBlank()) {
                                error = res.error
                            } else {
                                app.showToast(KettuStrings.t("Uninstalled"))
                                onBack()
                            }
                        }
                    },
                ) { Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmUninstall = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

private val HarnessErrorLineRegex = Regex("\\b(error|failed|fatal)\\b|ERR!", RegexOption.IGNORE_CASE)

/**
 * Live install/update log screen for a harness (1:1 parity with iOS `HarnessLogPage.swift`).
 * Displays streaming log lines with red error highlighting, Copy log, Retry, and Cancel.
 */
@Composable
fun HarnessLogScreen(
    app: AppModel,
    host: HostModel,
    harnessId: String,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current

    var harness by remember(host.id, harnessId) {
        mutableStateOf(hostUi.agents.firstOrNull { it.id == harnessId })
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var copied by remember { mutableStateOf(false) }
    var lastKind by remember { mutableStateOf(harness?.task?.kind) }

    LaunchedEffect(host.id, harnessId) {
        while (isActive) {
            runCatching {
                val found = host.client.agents().firstOrNull { it.id == harnessId }
                if (found != null) {
                    harness = found
                    found.task?.kind?.let { lastKind = it }
                }
            }
            val stillRunning = harness?.task?.state == "running" || harness?.state == "installing"
            if (!stillRunning) break
            delay(1500L)
        }
    }

    val task = harness?.task
    val isRunning = task?.state == "running" || harness?.state == "installing"
    val isFailed = task?.state == "failed" || (task == null && harness?.state == "failed")
    val isUpdate = (task?.kind ?: lastKind) == "update"
    val displayName = harness?.harnessName ?: harness?.name ?: harnessId
    val command = task?.command
    val lines = task?.progress.orEmpty().ifEmpty { harness?.progress.orEmpty() }
    val taskError = task?.error ?: if (isFailed) harness?.detail else null

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = if (isUpdate) KettuStrings.tf("%@ update", displayName) else KettuStrings.tf("Install %@", displayName),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            // Status summary header
            item {
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        when {
                            isRunning -> DotMatrix(size = 20.dp, color = colors.control)
                            isFailed -> KettuIconView(icon = KettuIcon.XCircle, size = 24.dp, tint = colors.dangerStrong)
                            else -> KettuIconView(icon = KettuIcon.CheckCircle, size = 24.dp, tint = colors.ok)
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = when {
                                    isRunning && isUpdate -> KettuStrings.tf("Updating %@", displayName)
                                    isRunning -> KettuStrings.tf("Installing %@", displayName)
                                    isFailed && isUpdate -> KettuStrings.t("Update failed")
                                    isFailed -> KettuStrings.t("Install failed")
                                    isUpdate -> KettuStrings.tf("%@ is updated", displayName)
                                    else -> KettuStrings.tf("%@ is installed", displayName)
                                },
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            val sub = when {
                                isRunning && isUpdate -> KettuStrings.t("Running sessions keep going.")
                                isRunning -> lines.lastOrNull() ?: command ?: KettuStrings.t("Installing…")
                                isFailed -> taskError ?: KettuStrings.t("The command exited with an error.")
                                isUpdate -> KettuStrings.tf("%@ uses the new version from its next start.", displayName)
                                else -> KettuStrings.t("Ready to start sessions.")
                            }
                            Text(text = sub, style = KettuType.facts, color = colors.ink3)
                        }
                    }
                }
            }

            // Monospace log output card
            item {
                KettuSectionHeader(title = KettuStrings.t("Log"))
                Spacer(Modifier.height(4.dp))
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    backgroundColor = colors.codeBlock,
                ) {
                    SelectionContainer {
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            if (!command.isNullOrBlank()) {
                                Text(
                                    text = "$ $command",
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.ink,
                                )
                            }
                            if (lines.isEmpty() && !isRunning) {
                                Text(
                                    text = KettuStrings.t("It stopped before printing anything."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            } else {
                                lines.forEach { line ->
                                    val isErrLine = HarnessErrorLineRegex.containsMatchIn(line)
                                    Text(
                                        text = line,
                                        style = KettuType.code.copy(fontSize = 12.sp),
                                        color = if (isErrLine) colors.dangerStrong else colors.ink2,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Actions
            item {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (isRunning) {
                        KettuButton(
                            text = if (isUpdate) KettuStrings.t("Cancel update") else KettuStrings.t("Cancel install"),
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy,
                            onClick = {
                                busy = true
                                scope.launch {
                                    runCatching {
                                        host.client.cancelAgentTask(harnessId)
                                        onBack()
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                    } else {
                        if (isFailed) {
                            KettuButton(
                                text = KettuStrings.t("Retry"),
                                icon = KettuIcon.Refresh,
                                enabled = !busy,
                                onClick = {
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            if (isUpdate && task?.method != null) {
                                                host.client.updateProgram(harnessId)
                                            } else if (isUpdate) {
                                                host.client.updateAgent(harnessId)
                                            } else {
                                                host.client.retryAgent(harnessId)
                                            }
                                            harness = host.client.agents().firstOrNull { it.id == harnessId }
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                        KettuButton(
                            text = if (copied) KettuStrings.t("Log copied") else KettuStrings.t("Copy log"),
                            icon = if (copied) KettuIcon.Check else KettuIcon.Copy,
                            style = KettuButtonStyle.Subtle,
                            onClick = {
                                val fullLog = buildList {
                                    command?.let { add("$ $it") }
                                    addAll(lines)
                                    taskError?.let { add(it) }
                                }.joinToString("\n")
                                clipboard.setText(AnnotatedString(fullLog))
                                copied = true
                                app.showToast(KettuStrings.t("Log copied"))
                            },
                        )
                    }
                }
            }
        }
    }
}

private data class RemoteSafetyConfirm(
    val title: String,
    val message: String,
    val confirmLabel: String,
    val onConfirm: () -> Unit,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostRemoteAccessPage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    val thisDeviceId = remember(app) {
        runCatching { KnownHost.deviceId(app.deviceKeyStore.key().publicKey) }.getOrNull()
    }
    val accountStatus by app.account.status.collectAsState()
    val activeReach = hostUi.reach ?: host.remote?.reachState?.collectAsState()?.value
    val isUsingDirect = activeReach is HostReach.Direct
    val isUsingOfficialRelay = (activeReach as? HostReach.Relay)?.own == false
    val isUsingOwnRelay = (activeReach as? HostReach.Relay)?.own == true

    var status by remember { mutableStateOf<RemoteAccessStatus?>(null) }
    var settings by remember { mutableStateOf<HostSettings?>(null) }
    var details by remember { mutableStateOf<HostDetails?>(null) }
    var forwards by remember { mutableStateOf<UserForwardsStatus?>(null) }
    var discoveredPorts by remember { mutableStateOf<List<DiscoveredLoopbackPort>>(emptyList()) }
    var inbox by remember { mutableStateOf<HostInboxStatus?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var measuringRelays by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    // Editable host display name (`remote.name`).
    var hostNameDraft by remember { mutableStateOf("") }

    // Selected device detail sheet, safety confirmation, port/address/own-relay/pairing dialogs.
    var selectedDevice by remember { mutableStateOf<PairedDevice?>(null) }
    var pendingConfirm by remember { mutableStateOf<RemoteSafetyConfirm?>(null) }
    var showEditPortDialog by remember { mutableStateOf(false) }
    var portDraft by remember { mutableStateOf("") }
    var showAddAddressDialog by remember { mutableStateOf(false) }
    var addressHostDraft by remember { mutableStateOf("") }
    var addressPortDraft by remember { mutableStateOf("") }
    var showOwnRelaySheet by remember { mutableStateOf(false) }
    var showAddDeviceSheet by remember { mutableStateOf(false) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            val st = host.client.remoteStatus()
            val cfg = host.client.hostSettings()
            val det = runCatching { host.client.hostDetails() }.getOrNull()
            status = st
            settings = cfg
            details = det
            hostNameDraft = cfg.remote.name ?: st.hostName
            if (det?.remoteDataControl == true) {
                forwards = runCatching { host.client.forwardsStatus() }.getOrNull()
                inbox = runCatching { host.client.inboxStatus() }.getOrNull()
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load remote access status") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    // Subscribe to live remote status and settings updates pushed by the host.
    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            when (val ev = HostAdminEvent.fromJson(obj)) {
                is HostAdminEvent.RemoteChanged -> status = ev.status
                is HostAdminEvent.SettingsChanged -> settings = ev.settings
                is HostAdminEvent.ForwardsChanged -> forwards = ev.status
                is HostAdminEvent.InboxChanged -> inbox = ev.status
                else -> Unit
            }
        }
    }

    fun updateSettings(patch: HostSettingsPatch) {
        busy = true
        error = null
        scope.launch {
            runCatching {
                settings = host.client.updateHostSettings(patch)
                status = runCatching { host.client.remoteStatus() }.getOrNull() ?: status
            }.onFailure { error = it.message ?: KettuStrings.t("Could not save setting") }
            busy = false
        }
    }

    fun retryHostRelay() {
        busy = true
        error = null
        scope.launch {
            runCatching { host.client.retryRelay() }
                .onSuccess { app.showToast(KettuStrings.t("Retrying relay…")) }
                .onFailure { error = it.message }
            busy = false
        }
    }

    fun triggerMeasureRelays() {
        if (measuringRelays) return
        measuringRelays = true
        error = null
        scope.launch {
            runCatching {
                host.client.measureRelays()
                status = runCatching { host.client.remoteStatus() }.getOrNull() ?: status
            }.onFailure { error = it.message ?: KettuStrings.t("Could not test relay speeds") }
            measuringRelays = false
        }
    }

    val isDaemon = details?.remoteSwitch == false
    val isOwner = remember(status?.account, accountStatus) {
        val hostAccount = status?.account
        val myAccount = accountStatus.accountOrNull?.profile?.id
        hostAccount == null || myAccount == null || hostAccount == myAccount
    }
    val displayHostName = status?.hostName?.takeIf { it.isNotBlank() } ?: hostUi.name

    fun askTurnOffRemoteAccess(st: RemoteAccessStatus?) {
        val otherCount = ((st?.devices?.size ?: 1) - 1).coerceAtLeast(0)
        pendingConfirm = RemoteSafetyConfirm(
            title = KettuStrings.t("Turn off remote access?"),
            message = KettuStrings.tf(
                "This phone and %lld other device(s) will disconnect from %@ right away. To reconnect later, turn Remote access back on at %@.",
                otherCount,
                displayHostName,
                displayHostName,
            ),
            confirmLabel = KettuStrings.t("Turn off"),
            onConfirm = { updateSettings(HostSettingsPatch().remoteAccess(false)) },
        )
    }

    fun askTurnOffOfficialRelay(ownWillRemainOn: Boolean, legacyOff: Boolean = false) {
        pendingConfirm = RemoteSafetyConfirm(
            title = if (legacyOff) KettuStrings.t("Switch to no relay?") else KettuStrings.t("Turn off official Kettu relay?"),
            message = if (ownWillRemainOn) {
                KettuStrings.t("This phone is connected through the official Kettu relay right now. Turning it off will disconnect this phone immediately while it switches over to your own relay or local network.")
            } else {
                KettuStrings.tf(
                    "This phone is connected through the official Kettu relay right now and will disconnect immediately. To reconnect, join the same local network or VPN as %@, or turn the relay back on at %@.",
                    displayHostName,
                    displayHostName,
                )
            },
            confirmLabel = if (legacyOff) KettuStrings.t("Switch to no relay") else KettuStrings.t("Turn off"),
            onConfirm = {
                if (legacyOff) updateSettings(HostSettingsPatch().relay(HostSettings.RelayChoice.OFF))
                else updateSettings(HostSettingsPatch().relay(false))
            },
        )
    }

    fun askTurnOffOwnRelay(officialWillRemainOn: Boolean, legacyChoice: HostSettings.RelayChoice? = null) {
        pendingConfirm = RemoteSafetyConfirm(
            title = KettuStrings.t("Turn off your own relay?"),
            message = if (officialWillRemainOn) {
                KettuStrings.t("This phone is connected through your own relay right now. Turning it off will disconnect this phone immediately while it switches to the official Kettu relay or local network.")
            } else {
                KettuStrings.tf(
                    "This phone is connected through your own relay right now and will disconnect immediately. To reconnect, join the same local network or VPN as %@, or turn a relay back on at %@.",
                    displayHostName,
                    displayHostName,
                )
            },
            confirmLabel = KettuStrings.t("Turn off"),
            onConfirm = {
                if (legacyChoice != null) updateSettings(HostSettingsPatch().relay(legacyChoice))
                else updateSettings(HostSettingsPatch().ownRelayEnabled(false))
            },
        )
    }

    fun askTurnOffDirect() {
        pendingConfirm = RemoteSafetyConfirm(
            title = KettuStrings.t("Turn off direct connections?"),
            message = KettuStrings.t("This phone is connected over the local network right now. Turning off direct connections will drop this connection immediately and reconnect through a relay if one is reachable."),
            confirmLabel = KettuStrings.t("Turn off"),
            onConfirm = { updateSettings(HostSettingsPatch().directEnabled(false)) },
        )
    }

    fun askResetRemoteAccess(st: RemoteAccessStatus?) {
        val count = st?.devices?.size ?: 0
        val hint = if (isDaemon || st?.service == true) {
            KettuStrings.tf("Run kettu pair on %@ or connect over SSH to pair again.", displayHostName)
        } else {
            KettuStrings.tf("Open Settings › Remote access on %@ to pair devices again.", displayHostName)
        }
        pendingConfirm = RemoteSafetyConfirm(
            title = KettuStrings.t("Reset remote access?"),
            message = KettuStrings.tf(
                "All %lld paired device(s) — including this phone — will be cut off immediately and %@ will generate a new identity key. %@",
                count,
                displayHostName,
                hint,
            ),
            confirmLabel = KettuStrings.t("Reset"),
            onConfirm = {
                busy = true
                error = null
                scope.launch {
                    runCatching { host.client.resetRemoteAccess() }
                        .onSuccess { app.showToast(KettuStrings.t("Remote access reset")) }
                        .onFailure { error = it.message ?: KettuStrings.t("Could not reset remote access") }
                    busy = false
                }
            },
        )
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Remote Access"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = { scope.launch { reload() } },
                )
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

            if (loading && status == null) {
                item { HostLoadingCard(KettuStrings.t("Loading remote access…")) }
            } else {
                val st = status
                val cfg = settings
                val isDualRelay = details?.dualRelay == true || cfg?.remote?.ownRelayEnabled != null
                val officialOn = cfg?.remote?.kettuRelayEnabled ?: (st?.relay is RelayReport.On)
                val ownOn = cfg?.remote?.isOwnRelayEnabled ?: (st?.ownRelay != null)
                val currentChoice = cfg?.remote?.choice ?: if (st?.ownRelay != null) {
                    HostSettings.RelayChoice.OWN
                } else {
                    HostSettings.RelayChoice.KETTU
                }
                val supportsOwnRelay = details?.ownRelay == true ||
                    cfg?.remote?.relayChoice != null ||
                    st?.ownRelay != null
                val ownLink = st?.ownRelay?.connection ?: (st?.relay as? RelayReport.On)?.relays?.firstOrNull()?.connection
                val savedKeyEnd = st?.ownRelay?.keyEnd ?: st?.ownRelayKeyEnd

                // Computer identity, writable display name, and read-only protected switches.
                item {
                    KettuSectionHeader(title = KettuStrings.t("Computer identity"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = displayHostName, style = KettuType.rowTitle, color = colors.ink)
                                val summaryLine = buildList {
                                    st?.systemName?.takeIf { it.isNotBlank() }?.let { add(it) }
                                    st?.online?.size?.takeIf { it > 0 }?.let { count ->
                                        add(KettuStrings.tf("%lld online", count))
                                    }
                                    st?.ownRelay?.let { add(KettuStrings.tf("Own relay · %@", OwnRelay.name(it.url))) }
                                }.joinToString(" · ")
                                if (summaryLine.isNotEmpty()) {
                                    Text(
                                        text = summaryLine,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            KettuTag(
                                text = localizedRemoteState(st?.state ?: "on"),
                                color = if (st?.state == "on") colors.success else colors.warning,
                                background = if (st?.state == "on") colors.successTint else colors.warningTint,
                            )
                        }
                        if (cfg != null && !isDaemon) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            if (isOwner) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Remote access"),
                                    subtitle = KettuStrings.t("Let paired devices connect to this computer"),
                                    checked = cfg.remote.enabled,
                                    enabled = !busy,
                                    onCheckedChange = { next ->
                                        if (!next) askTurnOffRemoteAccess(st)
                                        else updateSettings(HostSettingsPatch().remoteAccess(true))
                                    },
                                )
                            } else {
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Remote access"),
                                    subtitle = KettuStrings.t("Let paired devices connect to this computer"),
                                    on = cfg.remote.enabled,
                                )
                            }
                        } else if (isDaemon) {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = KettuStrings.t("Running as a daemon; remote access stays on."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            HostTextField(
                                value = hostNameDraft,
                                onValueChange = { hostNameDraft = it },
                                placeholder = KettuStrings.t("Display name for this computer"),
                                enabled = isOwner && !busy,
                                modifier = Modifier.weight(1f),
                            )
                            if (isOwner) {
                                KettuButton(
                                    text = KettuStrings.t("Save"),
                                    compact = true,
                                    enabled = !busy && hostNameDraft.trim().isNotEmpty(),
                                    onClick = { updateSettings(HostSettingsPatch().hostName(hostNameDraft.trim())) },
                                )
                            }
                        }
                        if (cfg != null) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            val discoverableDisplay = resolveHostDiscoverableStatus(
                                isDualRelay = isDualRelay,
                                supportsOwnRelay = supportsOwnRelay,
                                officialOn = officialOn,
                                ownOn = ownOn,
                                currentChoice = currentChoice,
                            )
                            if (isOwner) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Allow remote terminal"),
                                    subtitle = KettuStrings.t("Let paired phones open a shell on this computer"),
                                    checked = cfg.remote.terminal,
                                    enabled = !busy,
                                    onCheckedChange = { on -> updateSettings(HostSettingsPatch().terminal(on)) },
                                )
                                Spacer(Modifier.height(10.dp))
                                HostSwitchRow(
                                    title = discoverableDisplay.title,
                                    subtitle = discoverableDisplay.subtitle,
                                    checked = discoverableDisplay.canDiscover && (cfg.remote.discoverable ?: true),
                                    enabled = !busy && discoverableDisplay.canDiscover,
                                    onCheckedChange = { on -> updateSettings(HostSettingsPatch().discoverable(on)) },
                                )
                                cfg.remote.preventSleep?.let { sleepMode ->
                                    Spacer(Modifier.height(10.dp))
                                    HostCardDivider(startIndent = 0.dp)
                                    Spacer(Modifier.height(10.dp))
                                    Text(
                                        text = KettuStrings.t("Prevent idle sleep"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.tf("Keep %@ awake while remote access is on.", displayHostName),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                    Spacer(Modifier.height(6.dp))
                                    KettuSegmentedControl(
                                        options = listOf(
                                            "off" to KettuStrings.t("Off"),
                                            "ac" to KettuStrings.t("On power"),
                                            "always" to KettuStrings.t("Always"),
                                        ),
                                        selected = sleepMode,
                                        onSelect = { mode -> updateSettings(HostSettingsPatch().preventSleep(mode)) },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                            } else {
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Allow remote terminal"),
                                    subtitle = KettuStrings.t("Let paired phones open a shell on this computer"),
                                    on = cfg.remote.terminal,
                                )
                                Spacer(Modifier.height(10.dp))
                                HostReadOnlyStatusRow(
                                    title = discoverableDisplay.title,
                                    subtitle = discoverableDisplay.subtitle,
                                    on = discoverableDisplay.canDiscover && (cfg.remote.discoverable ?: true),
                                )
                                cfg.remote.preventSleep?.let { sleepMode ->
                                    Spacer(Modifier.height(10.dp))
                                    HostReadOnlyValueRow(
                                        title = KettuStrings.t("Prevent idle sleep"),
                                        value = when (sleepMode) {
                                            "ac" -> KettuStrings.t("On power")
                                            "always" -> KettuStrings.t("Always")
                                            else -> KettuStrings.t("Off")
                                        },
                                    )
                                }
                            }
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    if (!isOwner) {
                        HostBanner(
                            text = KettuStrings.tf(
                                "Only the owner of %@ can change remote access settings.",
                                displayHostName,
                            ),
                            icon = KettuIcon.Lock,
                            tone = "neutral",
                        )
                    } else {
                        Text(
                            text = KettuStrings.tf(
                                "Changes apply on %@ right away and appear on all your devices.",
                                displayHostName,
                            ),
                            style = KettuType.facts,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                }

                // Relays section: read-only indicators for official and own relays, D3 offline-device warning, and automatic regions.
                if (isDualRelay && cfg != null) {
                    val offlineRelayWarning = if (st != null) {
                        evaluateRelayDisableWarning(
                            target = RelayDisableWarning.Target.OFFICIAL,
                            officialEnabled = officialOn,
                            ownEnabled = ownOn,
                            status = st,
                            excludingDeviceId = thisDeviceId,
                        )
                    } else {
                        null
                    }
                    item {
                        val keptOwn = cfg.remote.ownRelay
                        KettuSectionHeader(title = KettuStrings.t("Relays"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            Box(modifier = Modifier.padding(14.dp)) {
                                val officialSub = if (officialOn && st?.relay is RelayReport.SignedOut) {
                                    KettuStrings.tf("%@ is signed out of Kettu", displayHostName)
                                } else {
                                    KettuStrings.t("Run by Kettu, with your Kettu account.")
                                }
                                if (isOwner) {
                                    HostSwitchRow(
                                        title = KettuStrings.t("Use official Kettu relay"),
                                        subtitle = officialSub,
                                        checked = officialOn,
                                        enabled = !busy,
                                        onCheckedChange = { next ->
                                            if (!next && isUsingOfficialRelay) {
                                                askTurnOffOfficialRelay(ownWillRemainOn = ownOn)
                                            } else {
                                                updateSettings(HostSettingsPatch().relay(next))
                                            }
                                        },
                                    )
                                } else {
                                    HostReadOnlyStatusRow(
                                        title = KettuStrings.t("Use official Kettu relay"),
                                        subtitle = officialSub,
                                        on = officialOn,
                                    )
                                }
                            }
                            HostCardDivider(startIndent = 0.dp)
                            Box(modifier = Modifier.padding(14.dp)) {
                                val ownSub = keptOwn?.let { OwnRelay.name(it.url) }
                                    ?: KettuStrings.t("One you run on your own server. No account needed.")
                                if (isOwner) {
                                    HostSwitchRow(
                                        title = KettuStrings.t("Use your own relay"),
                                        subtitle = ownSub,
                                        checked = ownOn,
                                        enabled = !busy,
                                        onCheckedChange = { next ->
                                            if (next && keptOwn == null) {
                                                showOwnRelaySheet = true
                                            } else if (!next && isUsingOwnRelay) {
                                                askTurnOffOwnRelay(officialWillRemainOn = officialOn)
                                            } else {
                                                updateSettings(HostSettingsPatch().ownRelayEnabled(next))
                                            }
                                        },
                                    )
                                } else {
                                    HostReadOnlyStatusRow(
                                        title = KettuStrings.t("Use your own relay"),
                                        subtitle = ownSub,
                                        on = ownOn,
                                    )
                                }
                            }
                            if (isOwner) {
                                HostCardDivider(startIndent = 0.dp)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = !busy) { showOwnRelaySheet = true }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text(
                                        text = if (keptOwn == null) {
                                            KettuStrings.t("Set up your own relay…")
                                        } else {
                                            KettuStrings.t("Configure your own relay…")
                                        },
                                        style = KettuType.rowTitle,
                                        color = colors.primaryInk,
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                }
                            }
                        }
                        if (officialOn && ownOn) {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = KettuStrings.t("Both relays run at once; devices use whichever connects fastest."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 4.dp),
                            )
                            if (offlineRelayWarning != null) {
                                Spacer(Modifier.height(10.dp))
                                val deviceNames = offlineRelayWarning.offlineDevices.take(3).joinToString(", ") { it.name }
                                val remainingCount = (offlineRelayWarning.offlineDevices.size - 3).coerceAtLeast(0)
                                val displayList = if (remainingCount > 0) {
                                    "$deviceNames +$remainingCount"
                                } else {
                                    deviceNames
                                }
                                HostBanner(
                                    title = KettuStrings.t("Offline paired devices"),
                                    text = KettuStrings.tf(
                                        "%lld paired devices are currently offline (%@). Turning off either relay on %@ before they reconnect may prevent them from reaching this computer remotely.",
                                        offlineRelayWarning.offlineDevices.size,
                                        displayList,
                                        displayHostName,
                                    ),
                                    icon = KettuIcon.Alert,
                                    tone = "warn",
                                )
                            }
                        } else if (!officialOn && !ownOn) {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = KettuStrings.t("Local network, a VPN or SSH only."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 4.dp),
                            )
                        }
                    }

                    if (officialOn && (st?.relay is RelayReport.On || st?.relay is RelayReport.SignedOut)) {
                        item {
                            val canMeasure = st.relay is RelayReport.On && details?.relayMeasure != false
                            KettuSectionHeader(
                                title = KettuStrings.t("Automatic regions"),
                                trailing = if (canMeasure) {
                                    {
                                        Row(
                                            modifier = Modifier
                                                .clip(RoundedCornerShape(8.dp))
                                                .clickable(enabled = !measuringRelays && !busy) { triggerMeasureRelays() }
                                                .padding(horizontal = 6.dp, vertical = 2.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                                        ) {
                                            if (measuringRelays) {
                                                DotMatrix(size = 13.dp, color = colors.control)
                                            } else {
                                                KettuIconView(icon = KettuIcon.Refresh, size = 14.dp, tint = colors.control)
                                            }
                                            Text(
                                                text = if (measuringRelays) KettuStrings.t("Testing…") else KettuStrings.t("Test"),
                                                style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                                                color = colors.control,
                                            )
                                        }
                                    }
                                } else {
                                    null
                                },
                            )
                            Spacer(Modifier.height(4.dp))
                            AutomaticRelayRegionsCard(
                                relay = st.relay,
                                busy = busy,
                                regionSnapshot = regionSnapshot,
                                relayMain = app.regions.main,
                                onRetry = ::retryHostRelay,
                            )
                            if (st.relay is RelayReport.On) {
                                Spacer(Modifier.height(6.dp))
                                Text(
                                    text = KettuStrings.tf(
                                        "Automatically connects to the main relay, the fastest regions for %@, and regions preferred by your paired devices.",
                                        displayHostName,
                                    ),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 4.dp),
                                )
                            }
                        }
                    }

                    if (ownOn) {
                        val keptOwn = cfg.remote.ownRelay
                        val activeOwn = st?.ownRelay ?: keptOwn?.let {
                            OwnRelayReport(url = it.url, pinned = !it.pin.isNullOrBlank(), keyEnd = savedKeyEnd)
                        }
                        if (activeOwn != null) {
                            item {
                                KettuSectionHeader(title = KettuStrings.t("Your own relay"))
                                Spacer(Modifier.height(4.dp))
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    OwnRelayStatusRow(
                                        report = activeOwn,
                                        link = ownLink,
                                        busy = busy,
                                        onRetry = ::retryHostRelay,
                                    )
                                    HostCardDivider()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 14.dp, vertical = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text(
                                                text = KettuStrings.t("Access key"),
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                            )
                                            Text(
                                                text = if (!savedKeyEnd.isNullOrBlank()) {
                                                    "krk_••••$savedKeyEnd"
                                                } else {
                                                    KettuStrings.tf("Saved on %@", displayHostName)
                                                },
                                                style = if (!savedKeyEnd.isNullOrBlank()) KettuType.code else KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                } else {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Relay"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            if (supportsOwnRelay) {
                                Box(modifier = Modifier.padding(14.dp)) {
                                    if (isOwner) {
                                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                            Text(text = KettuStrings.t("Relay mode"), style = KettuType.rowTitle, color = colors.ink)
                                            KettuSegmentedControl(
                                                options = listOf(
                                                    HostSettings.RelayChoice.KETTU to KettuStrings.t("Kettu relay"),
                                                    HostSettings.RelayChoice.OWN to KettuStrings.t("Your own relay"),
                                                    HostSettings.RelayChoice.OFF to KettuStrings.t("No relay"),
                                                ),
                                                selected = currentChoice,
                                                onSelect = { next ->
                                                    if (next == currentChoice) return@KettuSegmentedControl
                                                    when {
                                                        next == HostSettings.RelayChoice.OWN && cfg?.remote?.ownRelay == null -> {
                                                            showOwnRelaySheet = true
                                                        }
                                                        next == HostSettings.RelayChoice.OFF && isUsingOfficialRelay -> {
                                                            askTurnOffOfficialRelay(ownWillRemainOn = false, legacyOff = true)
                                                        }
                                                        currentChoice == HostSettings.RelayChoice.OWN && isUsingOwnRelay -> {
                                                            askTurnOffOwnRelay(
                                                                officialWillRemainOn = next == HostSettings.RelayChoice.KETTU,
                                                                legacyChoice = next,
                                                            )
                                                        }
                                                        else -> updateSettings(HostSettingsPatch().relay(next))
                                                    }
                                                },
                                                modifier = Modifier.fillMaxWidth(),
                                            )
                                        }
                                    } else {
                                        val (modeLabel, modeSubtitle) = when (currentChoice) {
                                            HostSettings.RelayChoice.KETTU -> KettuStrings.t("Kettu relay") to
                                                KettuStrings.t("Run by Kettu, with your Kettu account.")
                                            HostSettings.RelayChoice.OWN -> KettuStrings.t("Your own relay") to
                                                KettuStrings.t("A kettu-relay you run yourself. No Kettu account needed.")
                                            HostSettings.RelayChoice.OFF -> KettuStrings.t("No relay") to
                                                KettuStrings.t("Direct connections over your own network, VPN, or SSH only.")
                                        }
                                        HostReadOnlyValueRow(
                                            title = KettuStrings.t("Relay mode"),
                                            subtitle = modeSubtitle,
                                            value = modeLabel,
                                        )
                                    }
                                }
                            } else if (cfg != null) {
                                Box(modifier = Modifier.padding(14.dp)) {
                                    if (isOwner) {
                                        HostSwitchRow(
                                            title = KettuStrings.t("Use the Kettu relay"),
                                            subtitle = KettuStrings.t("Run by Kettu, with your Kettu account."),
                                            checked = cfg.remote.relay,
                                            enabled = !busy,
                                            onCheckedChange = { next ->
                                                if (!next && isUsingOfficialRelay) {
                                                    askTurnOffOfficialRelay(ownWillRemainOn = false)
                                                } else {
                                                    updateSettings(HostSettingsPatch().relay(next))
                                                }
                                            },
                                        )
                                    } else {
                                        HostReadOnlyStatusRow(
                                            title = KettuStrings.t("Use the Kettu relay"),
                                            subtitle = KettuStrings.t("Run by Kettu, with your Kettu account."),
                                            on = cfg.remote.relay,
                                        )
                                    }
                                }
                            }

                            if (currentChoice == HostSettings.RelayChoice.OWN) {
                                val activeOwn = st?.ownRelay ?: cfg?.remote?.ownRelay?.let {
                                    OwnRelayReport(url = it.url, pinned = !it.pin.isNullOrBlank(), keyEnd = savedKeyEnd)
                                }
                                if (activeOwn != null) {
                                    HostCardDivider(startIndent = 0.dp)
                                    OwnRelayStatusRow(
                                        report = activeOwn,
                                        link = ownLink,
                                        busy = busy,
                                        onRetry = ::retryHostRelay,
                                    )
                                    HostCardDivider()
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 14.dp, vertical = 12.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                            Text(
                                                text = KettuStrings.t("Access key"),
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                            )
                                            Text(
                                                text = if (!savedKeyEnd.isNullOrBlank()) {
                                                    "krk_••••$savedKeyEnd"
                                                } else {
                                                    KettuStrings.tf("Saved on %@", displayHostName)
                                                },
                                                style = if (!savedKeyEnd.isNullOrBlank()) KettuType.code else KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                    }
                                }
                            } else if (currentChoice == HostSettings.RelayChoice.KETTU) {
                                HostCardDivider(startIndent = 0.dp)
                                AutomaticRelayRegionsContent(
                                    relay = st?.relay,
                                    busy = busy,
                                    regionSnapshot = regionSnapshot,
                                    relayMain = app.regions.main,
                                    onRetry = ::retryHostRelay,
                                    canMeasure = details?.relayMeasure != false,
                                    measuring = measuringRelays,
                                    onMeasure = ::triggerMeasureRelays,
                                    modifier = Modifier.padding(14.dp),
                                )
                            }
                        }
                    }
                }

                // Direct LAN connections: owner-editable toggles/port/addresses with disconnect confirmation.
                item {
                    KettuSectionHeader(title = KettuStrings.t("Direct connections"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        if (cfg != null) {
                            val directCanTurnOff = if (isDualRelay) {
                                cfg.remote.kettuRelayEnabled || cfg.remote.isOwnRelayEnabled
                            } else {
                                st?.relay is RelayReport.On
                            }
                            val directHeldOn = !directCanTurnOff && cfg.remote.direct.enabled
                            val directSub = if (directHeldOn) {
                                KettuStrings.t("Stays on while no relay is active so devices can still reach this computer.")
                            } else {
                                KettuStrings.t("Fastest connection when phone and computer share a network")
                            }
                            if (isOwner && directCanTurnOff) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Allow direct LAN connections"),
                                    subtitle = directSub,
                                    checked = cfg.remote.direct.enabled,
                                    enabled = !busy,
                                    onCheckedChange = { next ->
                                        if (!next && isUsingDirect) {
                                            askTurnOffDirect()
                                        } else {
                                            updateSettings(HostSettingsPatch().directEnabled(next))
                                        }
                                    },
                                )
                            } else {
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Allow direct LAN connections"),
                                    subtitle = directSub,
                                    on = cfg.remote.direct.enabled,
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            if (isOwner) {
                                HostSwitchRow(
                                    title = KettuStrings.t("LAN HTTP web client"),
                                    subtitle = KettuStrings.t("Serve the web client over cleartext HTTP on the direct port. Only enable on a trusted private network or VPN."),
                                    checked = cfg.remote.direct.web,
                                    enabled = !busy && (!directCanTurnOff || cfg.remote.direct.enabled),
                                    onCheckedChange = { next -> updateSettings(HostSettingsPatch().directWeb(next)) },
                                )
                            } else {
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("LAN HTTP web client"),
                                    subtitle = KettuStrings.t("Serve the web client over cleartext HTTP on the direct port. Only enable on a trusted private network or VPN."),
                                    on = cfg.remote.direct.web,
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .then(
                                        if (isOwner) {
                                            Modifier.clickable(enabled = !busy) {
                                                portDraft = cfg.remote.direct.port?.toString().orEmpty()
                                                showEditPortDialog = true
                                            }
                                        } else {
                                            Modifier
                                        },
                                    ),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Port"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = cfg.remote.direct.port?.toString() ?: KettuStrings.t("Automatic"),
                                    style = if (cfg.remote.direct.port != null) KettuType.code else KettuType.facts,
                                    color = colors.ink2,
                                )
                                if (isOwner) {
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                }
                            }
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                        }
                        when (val direct = st?.direct) {
                            is DirectStatus.Listening -> {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Text(
                                        text = KettuStrings.tf("Listening on port %lld", direct.port),
                                        style = KettuType.facts,
                                        color = colors.success,
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Retry direct"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = {
                                            busy = true
                                            scope.launch {
                                                runCatching { host.client.retryDirect() }
                                                    .onFailure { error = it.message }
                                                reload()
                                                busy = false
                                            }
                                        },
                                    )
                                }
                                if (direct.addresses.isNotEmpty()) {
                                    Spacer(Modifier.height(8.dp))
                                    direct.addresses.forEach { addr ->
                                        Text(
                                            text = "${addr.host}:${addr.port}",
                                            style = KettuType.code,
                                            color = colors.ink2,
                                            modifier = Modifier.padding(vertical = 2.dp),
                                        )
                                    }
                                }
                            }
                            is DirectStatus.Failed -> {
                                HostBanner(
                                    text = KettuStrings.tf(
                                        "Direct listener failed on port %lld (%@)",
                                        direct.port,
                                        localizedDirectFailReason(direct.reason),
                                    ),
                                    tone = "danger",
                                    actionLabel = KettuStrings.t("Retry"),
                                    onAction = {
                                        busy = true
                                        scope.launch {
                                            runCatching { host.client.retryDirect() }
                                                .onFailure { error = it.message }
                                            reload()
                                            busy = false
                                        }
                                    },
                                )
                            }
                            else -> {
                                Text(
                                    text = KettuStrings.t("Direct listener is currently off."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }

                        // Editable list of custom direct addresses configured on the host.
                        if (cfg != null) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = KettuStrings.t("Extra direct addresses (VPN / Tailscale)"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink2,
                                    modifier = Modifier.weight(1f),
                                )
                                if (isOwner) {
                                    KettuButton(
                                        text = KettuStrings.t("Add"),
                                        icon = KettuIcon.Plus,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = {
                                            addressHostDraft = ""
                                            addressPortDraft = (cfg.remote.direct.port ?: (st?.direct as? DirectStatus.Listening)?.port ?: 8877).toString()
                                            showAddAddressDialog = true
                                        },
                                    )
                                }
                            }
                            if (cfg.remote.direct.addresses.isEmpty()) {
                                Spacer(Modifier.height(4.dp))
                                Text(
                                    text = KettuStrings.t("None configured."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            } else {
                                Spacer(Modifier.height(6.dp))
                                cfg.remote.direct.addresses.forEach { extra ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 3.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            text = "${extra.host}:${extra.port}",
                                            style = KettuType.code,
                                            color = colors.ink,
                                            modifier = Modifier.weight(1f),
                                        )
                                        if (isOwner) {
                                            KettuButton(
                                                text = KettuStrings.t("Remove"),
                                                style = KettuButtonStyle.Ghost,
                                                compact = true,
                                                enabled = !busy,
                                                onClick = {
                                                    val next = cfg.remote.direct.addresses.filterNot { it.key == extra.key }
                                                    updateSettings(HostSettingsPatch().directAddresses(next))
                                                },
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // Paired devices list with host-only pairing and management guidance.
                item {
                    val devices = st?.devices.orEmpty()
                    val onlineSet = st?.online.orEmpty().toSet()
                    KettuSectionHeader(
                        title = KettuStrings.t("Paired devices"),
                        count = devices.size,
                    )
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        if (devices.isEmpty()) {
                            Text(
                                text = KettuStrings.t("No paired devices reported."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(14.dp),
                            )
                        } else {
                            devices.forEachIndexed { idx, device ->
                                if (idx > 0) HostCardDivider()
                                val isOnline = device.id in onlineSet
                                val isCurrent = thisDeviceId != null && device.id == thisDeviceId
                                val devIcon = pairedDeviceIcon(device.kind)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { selectedDevice = device }
                                        .padding(horizontal = 14.dp, vertical = 12.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                                ) {
                                    Box(
                                        modifier = Modifier
                                            .size(32.dp)
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(colors.subtle),
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        KettuIconView(icon = devIcon, size = 18.dp, tint = colors.ink2)
                                    }
                                    Column(modifier = Modifier.weight(1f)) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            Text(
                                                text = device.name,
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f, fill = false),
                                            )
                                            if (isCurrent) {
                                                KettuTag(
                                                    text = KettuStrings.t("This device"),
                                                    color = colors.primaryInk,
                                                    background = colors.primaryBg,
                                                )
                                            } else if (st?.isOtherAccount(device) == true) {
                                                KettuTag(
                                                    text = KettuStrings.t("Another Kettu account"),
                                                    color = colors.warning,
                                                    background = colors.warningTint,
                                                )
                                            }
                                        }
                                        val sub = buildList {
                                            val modelText = device.model.trim()
                                            if (modelText.isNotEmpty()) {
                                                add(modelText)
                                            } else {
                                                add(pairedDeviceKindLabel(device.kind))
                                            }
                                            if (isOnline) {
                                                if (isCurrent) {
                                                    val via = hostUi.displayReachLabel(regionSnapshot, app.regions.main)
                                                    add(
                                                        if (via.isNotBlank()) "${KettuStrings.t("Online")} · $via"
                                                        else KettuStrings.t("Online"),
                                                    )
                                                } else {
                                                    add(KettuStrings.t("Online"))
                                                }
                                            } else {
                                                device.lastConnectedAt?.let { add(formatRelativeMs(it)) }
                                            }
                                        }.joinToString(" · ")
                                        Text(text = sub, style = KettuType.facts, color = colors.ink3)
                                    }
                                    ConnectionStatusDot(
                                        state = if (isOnline) HostLinkVisual.Online else HostLinkVisual.Offline,
                                        size = 7.dp,
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                }
                            }
                        }
                        if (isOwner) {
                            HostCardDivider(startIndent = 0.dp)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !busy) { showAddDeviceSheet = true }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Plus, size = 18.dp, tint = colors.primaryInk)
                                Text(
                                    text = KettuStrings.t("Add a device…"),
                                    style = KettuType.rowTitle,
                                    color = colors.primaryInk,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                            }
                        }
                    }

                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = KettuStrings.t("A device that doesn't connect for 90 days is removed automatically."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }

                if (details?.remoteDataControl == true && cfg != null) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Port tunnels"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            val tunnelsAllowed = forwards?.allowed ?: (cfg.remote.allowUserForwards ?: true)
                            val lanAllowed = forwards?.allowLan ?: (cfg.remote.allowLanForwards ?: false)
                            val confirmInbox = inbox?.requireConfirm ?: (cfg.remote.inbox?.requireConfirm ?: false)
                            if (isOwner) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Allow loopback port forwarding"),
                                    subtitle = KettuStrings.tf("Paired devices can tunnel localhost ports on %@.", displayHostName),
                                    checked = tunnelsAllowed,
                                    enabled = !busy,
                                    onCheckedChange = { on -> updateSettings(HostSettingsPatch().allowUserForwards(on)) },
                                )
                                Spacer(Modifier.height(8.dp))
                                HostSwitchRow(
                                    title = KettuStrings.t("Allow LAN port forwarding"),
                                    subtitle = KettuStrings.tf("Also allow forwarding private LAN targets reachable from %@.", displayHostName),
                                    checked = lanAllowed,
                                    enabled = !busy && tunnelsAllowed,
                                    onCheckedChange = { on -> updateSettings(HostSettingsPatch().allowLanForwards(on)) },
                                )
                                Spacer(Modifier.height(8.dp))
                                HostSwitchRow(
                                    title = KettuStrings.t("Confirm incoming files"),
                                    subtitle = KettuStrings.tf("Ask before saving files pushed to %@'s inbox.", displayHostName),
                                    checked = confirmInbox,
                                    enabled = !busy,
                                    onCheckedChange = { on -> updateSettings(HostSettingsPatch().inboxRequireConfirm(on)) },
                                )
                            } else {
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Allow loopback port forwarding"),
                                    on = tunnelsAllowed,
                                )
                                Spacer(Modifier.height(8.dp))
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Allow LAN port forwarding"),
                                    on = lanAllowed,
                                )
                                Spacer(Modifier.height(8.dp))
                                HostReadOnlyStatusRow(
                                    title = KettuStrings.t("Confirm incoming files"),
                                    on = confirmInbox,
                                )
                            }
                            Spacer(Modifier.height(10.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuButton(
                                    text = KettuStrings.t("Scan listening ports"),
                                    icon = KettuIcon.Network,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy && tunnelsAllowed,
                                    onClick = {
                                        scope.launch {
                                            busy = true
                                            runCatching { discoveredPorts = host.client.listLoopbackPorts() }
                                                .onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                                val activeCount = forwards?.activeTunnels?.size ?: 0
                                if (isOwner && activeCount > 0) {
                                    KettuButton(
                                        text = KettuStrings.tf("Disconnect all tunnels (%lld)", activeCount),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = {
                                            scope.launch {
                                                busy = true
                                                runCatching {
                                                    host.client.disconnectAllForwards()
                                                    forwards = host.client.forwardsStatus()
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    )
                                }
                            }
                            if (discoveredPorts.isNotEmpty()) {
                                Spacer(Modifier.height(8.dp))
                                discoveredPorts.forEach { p ->
                                    val label = p.process ?: p.label ?: p.address
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 2.dp),
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                        verticalAlignment = Alignment.CenterVertically,
                                    ) {
                                        Text(
                                            text = "${p.address}:${p.port}",
                                            style = KettuType.code,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = label,
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                }
                            }
                            inbox?.dir?.takeIf { it.isNotBlank() }?.let { dir ->
                                Spacer(Modifier.height(8.dp))
                                HostCardDivider(startIndent = 0.dp)
                                Spacer(Modifier.height(8.dp))
                                Text(
                                    text = "${KettuStrings.t("Inbox folder")}: $dir",
                                    style = KettuType.code,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                }

                // Reset Remote Access danger card (owner only, guarded by safety confirmation).
                if (isOwner && details?.remoteReset != false) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Danger zone"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                            Text(
                                text = KettuStrings.tf(
                                    "Disconnects every paired device, including this phone, and gives %@ a new identity key.",
                                    displayHostName,
                                ),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            Spacer(Modifier.height(10.dp))
                            KettuButton(
                                text = KettuStrings.t("Reset remote access…"),
                                icon = KettuIcon.Trash,
                                style = KettuButtonStyle.Danger,
                                modifier = Modifier.fillMaxWidth(),
                                enabled = !busy,
                                onClick = { askResetRemoteAccess(st) },
                            )
                        }
                    }
                }
            }
        }
    }

    // Mandatory disconnect safety confirmation dialog (D2).
    pendingConfirm?.let { confirm ->
        AlertDialog(
            onDismissRequest = { pendingConfirm = null },
            containerColor = colors.card,
            title = { Text(confirm.title, style = KettuType.navTitle, color = colors.ink) },
            text = { Text(confirm.message, style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        pendingConfirm = null
                        confirm.onConfirm()
                    },
                ) { Text(confirm.confirmLabel, color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { pendingConfirm = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Edit direct port dialog.
    if (showEditPortDialog) {
        AlertDialog(
            onDismissRequest = { showEditPortDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Direct port"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = KettuStrings.tf(
                            "Choose a TCP port from 1024 to 65535 for direct connections on %@.",
                            displayHostName,
                        ),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    HostTextField(
                        value = portDraft,
                        onValueChange = { portDraft = it.filter(Char::isDigit).take(5) },
                        placeholder = "1024 – 65535",
                        mono = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val port = portDraft.trim().toIntOrNull()
                        if (port == null || port !in 1024..65535) {
                            error = KettuStrings.t("Enter a port between 1024 and 65535.")
                        } else {
                            showEditPortDialog = false
                            updateSettings(HostSettingsPatch().directPort(port))
                        }
                    },
                ) { Text(KettuStrings.t("Save"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { showEditPortDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Add extra direct address dialog.
    if (showAddAddressDialog) {
        AlertDialog(
            onDismissRequest = { showAddAddressDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Add direct address"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    HostTextField(
                        value = addressHostDraft,
                        onValueChange = { addressHostDraft = it },
                        placeholder = KettuStrings.t("Hostname or IP (e.g. 100.64.0.10)"),
                        mono = true,
                    )
                    HostTextField(
                        value = addressPortDraft,
                        onValueChange = { addressPortDraft = it.filter(Char::isDigit).take(5) },
                        placeholder = KettuStrings.t("Port (1 – 65535)"),
                        mono = true,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val h = addressHostDraft.trim()
                        val p = addressPortDraft.trim().toIntOrNull()
                        if (h.isEmpty() || p == null || p !in 1..65535) {
                            error = KettuStrings.t("Enter a valid hostname and port.")
                        } else {
                            showAddAddressDialog = false
                            val current = settings?.remote?.direct?.addresses.orEmpty()
                            val nextAddr = DirectAddress(h, p)
                            if (current.none { it.key == nextAddr.key }) {
                                updateSettings(HostSettingsPatch().directAddresses(current + nextAddr))
                            }
                        }
                    },
                ) { Text(KettuStrings.t("Add"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { showAddAddressDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // Own relay configuration sheet.
    if (showOwnRelaySheet) {
        OwnRelayConfigSheet(
            host = host,
            hostName = displayHostName,
            initialUrl = settings?.remote?.ownRelay?.url.orEmpty(),
            initialPin = settings?.remote?.ownRelay?.pin.orEmpty(),
            onDismiss = { showOwnRelaySheet = false },
            onSaved = {
                showOwnRelaySheet = false
                app.showToast(KettuStrings.t("Own relay updated"))
                scope.launch { reload() }
            },
        )
    }

    // Owner host-side Add a device pairing sheet.
    if (showAddDeviceSheet) {
        HostAddDeviceSheet(
            app = app,
            host = host,
            hostName = displayHostName,
            isDaemon = isDaemon,
            onDismiss = { showAddDeviceSheet = false },
            onDeviceAdded = {
                showAddDeviceSheet = false
                scope.launch { reload() }
            },
        )
    }

    // Paired device detail sheet (rename, 30-day activity, owner & self-removal).
    selectedDevice?.let { device ->
        PairedDeviceSheet(
            host = host,
            hostName = displayHostName,
            isDaemon = isDaemon,
            isOwner = isOwner,
            device = device,
            isThisDevice = thisDeviceId != null && device.id == thisDeviceId,
            onDismiss = { selectedDevice = null },
            onMutated = {
                selectedDevice = null
                scope.launch { reload() }
            },
        )
    }
}

/** Bottom sheet for owners to configure and verify their own relay on this computer (`remote.useOwnRelay`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun OwnRelayConfigSheet(
    host: HostModel,
    hostName: String,
    initialUrl: String,
    initialPin: String,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var url by remember { mutableStateOf(initialUrl) }
    var accessKey by remember { mutableStateOf("") }
    var pin by remember { mutableStateOf(initialPin) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.t("Your own relay"), style = KettuType.navTitle, color = colors.ink)
            Text(
                text = KettuStrings.tf("Connect %@ to a kettu-relay server you run yourself.", hostName),
                style = KettuType.facts,
                color = colors.ink3,
            )
            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            }
            HostTextField(
                value = url,
                onValueChange = { url = it },
                placeholder = "https://relay.example.com",
                mono = true,
            )
            HostTextField(
                value = accessKey,
                onValueChange = { accessKey = it },
                placeholder = KettuStrings.t("Access key (blank keeps saved key)"),
                mono = true,
                secret = true,
            )
            HostTextField(
                value = pin,
                onValueChange = { pin = it },
                placeholder = KettuStrings.t("TLS certificate pin (optional)"),
                mono = true,
            )
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Ghost,
                    enabled = !saving,
                    onClick = onDismiss,
                )
                Spacer(Modifier.width(8.dp))
                KettuButton(
                    text = if (saving) KettuStrings.t("Checking…") else KettuStrings.t("Save"),
                    enabled = !saving && url.trim().isNotEmpty(),
                    onClick = {
                        saving = true
                        error = null
                        scope.launch {
                            runCatching {
                                host.client.useOwnRelay(
                                    url = url.trim(),
                                    key = accessKey.trim().ifBlank { null },
                                    pin = pin.trim().ifBlank { null },
                                )
                            }.onSuccess { result ->
                                when (result) {
                                    is OwnRelayCheck.Ok -> onSaved()
                                    is OwnRelayCheck.Failed -> {
                                        error = when (result.problem) {
                                            OwnRelayProblem.ADDRESS, OwnRelayProblem.KETTU, OwnRelayProblem.HTTP ->
                                                KettuStrings.t("Enter a valid relay URL.")
                                            OwnRelayProblem.KEY, OwnRelayProblem.NO_ACCESS_KEY ->
                                                KettuStrings.t("Enter the relay access key.")
                                            OwnRelayProblem.UNREACHABLE ->
                                                KettuStrings.t("Could not reach the relay server.")
                                            OwnRelayProblem.KEY_REFUSED ->
                                                KettuStrings.t("The relay refused the access key.")
                                            OwnRelayProblem.CERTIFICATE ->
                                                KettuStrings.t("The server certificate does not match the pin.")
                                            OwnRelayProblem.NOT_KETTU, OwnRelayProblem.PROTOCOL ->
                                                KettuStrings.t("That address is not a Kettu relay.")
                                            OwnRelayProblem.OTHER ->
                                                KettuStrings.t("Could not verify your relay.")
                                        }
                                    }
                                }
                            }.onFailure {
                                error = it.message ?: KettuStrings.t("Could not configure your own relay.")
                            }
                            saving = false
                        }
                    },
                )
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/** Bottom sheet for owners to generate a pairing link and approve a connecting device (`remote.pair`). */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostAddDeviceSheet(
    app: AppModel,
    host: HostModel,
    hostName: String,
    isDaemon: Boolean,
    onDismiss: () -> Unit,
    onDeviceAdded: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    var codeId by remember { mutableStateOf<Int?>(null) }
    var pairingState by remember { mutableStateOf<HostPairing?>(null) }
    var deviceNameDraft by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(host.id) {
        loading = true
        error = null
        runCatching {
            val id = host.client.openPairing()
            if (id == null) {
                error = KettuStrings.t("Remote access must be on before pairing a new device.")
            } else {
                codeId = id
            }
        }.onFailure { err ->
            error = if (err.message?.contains("forbidden", ignoreCase = true) == true) {
                if (isDaemon) {
                    KettuStrings.tf("Run kettu pair on %@ to pair another device.", hostName)
                } else {
                    KettuStrings.tf("Open Settings › Remote access on %@ to pair another device.", hostName)
                }
            } else {
                err.message ?: KettuStrings.t("Could not start pairing")
            }
        }
        loading = false
    }

    LaunchedEffect(host.id, codeId) {
        val activeId = codeId ?: return@LaunchedEffect
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val ev = HostAdminEvent.fromJson(obj) as? HostAdminEvent.Pairing ?: return@collect
            if (ev.codeId != activeId) return@collect
            pairingState = ev.pairing
            when (val st = ev.pairing) {
                is HostPairing.Confirm -> {
                    if (deviceNameDraft.isBlank()) deviceNameDraft = st.device.name
                }
                is HostPairing.Added -> {
                    app.showToast(KettuStrings.tf("%@ added", st.device.name))
                    onDeviceAdded()
                }
                else -> Unit
            }
        }
    }

    DisposableEffect(codeId) {
        val idToClose = codeId
        onDispose {
            if (idToClose != null) {
                scope.launch { runCatching { host.client.closePairing(idToClose) } }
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
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.t("Add a device"), style = KettuType.navTitle, color = colors.ink)
            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            } else if (loading) {
                HostLoadingCard(KettuStrings.t("Opening pairing code…"))
            } else {
                when (val st = pairingState) {
                    is HostPairing.Waiting -> {
                        Text(
                            text = KettuStrings.tf("Copy this one-time link to pair another device with %@.", hostName),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                        KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                            SelectionContainer {
                                Text(text = st.link, style = KettuType.code, color = colors.ink)
                            }
                        }
                        KettuButton(
                            text = KettuStrings.t("Copy pairing link"),
                            icon = KettuIcon.Copy,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                clipboard.setText(AnnotatedString(st.link))
                                app.showToast(KettuStrings.t("Copied"))
                            },
                        )
                    }
                    is HostPairing.Confirm -> {
                        Text(
                            text = KettuStrings.tf("%@ wants to connect to %@.", st.device.name, hostName),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        st.code?.let { code ->
                            KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.primaryBg) {
                                Text(
                                    text = KettuStrings.t("Verification code"),
                                    style = KettuType.facts,
                                    color = colors.primaryInk,
                                )
                                Text(
                                    text = "${code.take(3)} ${code.drop(3)}",
                                    style = KettuType.code.copy(fontSize = 24.sp, fontWeight = FontWeight.Bold),
                                    color = colors.primaryInk,
                                )
                            }
                        }
                        HostTextField(
                            value = deviceNameDraft,
                            onValueChange = { deviceNameDraft = it },
                            placeholder = KettuStrings.t("Device name"),
                        )
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Decline"),
                                style = KettuButtonStyle.Subtle,
                                modifier = Modifier.weight(1f),
                                enabled = !busy,
                                onClick = {
                                    val id = codeId ?: return@KettuButton
                                    busy = true
                                    scope.launch {
                                        runCatching { host.client.answerPairing(id, add = false, name = deviceNameDraft.trim().ifBlank { st.device.name }) }
                                            .onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                            KettuButton(
                                text = KettuStrings.t("Approve"),
                                modifier = Modifier.weight(1f),
                                enabled = !busy,
                                onClick = {
                                    val id = codeId ?: return@KettuButton
                                    busy = true
                                    scope.launch {
                                        runCatching { host.client.answerPairing(id, add = true, name = deviceNameDraft.trim().ifBlank { st.device.name }) }
                                            .onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    is HostPairing.Void -> {
                        HostBanner(
                            text = KettuStrings.tf("Pairing ended (%@).", st.reason),
                            tone = "neutral",
                        )
                    }
                    else -> {
                        HostLoadingCard(KettuStrings.t("Waiting for pairing link…"))
                    }
                }
            }
            Spacer(Modifier.height(8.dp))
        }
    }
}

/** Read-only card wrapper for automatic official relay regions managed by the host (D2). */
@Composable
private fun AutomaticRelayRegionsCard(
    relay: RelayReport?,
    busy: Boolean,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String,
    onRetry: () -> Unit,
) {
    KettuCard(modifier = Modifier.fillMaxWidth()) {
        AutomaticRelayRegionsContent(
            relay = relay,
            busy = busy,
            regionSnapshot = regionSnapshot,
            relayMain = relayMain,
            onRetry = onRetry,
        )
    }
}

/**
 * Renders read-only automatic official relay regions with localized names, live connection dots,
 * host-reported RTT latency pills, optional probe trigger (`remote.measureRelays`), and retry
 * action when disconnected. Never exposes raw official hostnames, bare IPs, or raw region IDs.
 */
@Composable
private fun AutomaticRelayRegionsContent(
    relay: RelayReport?,
    busy: Boolean,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String,
    onRetry: () -> Unit,
    canMeasure: Boolean = false,
    measuring: Boolean = false,
    onMeasure: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        when (relay) {
            is RelayReport.On -> {
                val showHeaderRow = relay.summary != "connected" || (canMeasure && onMeasure != null)
                if (showHeaderRow) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = if (relay.summary == "connected") {
                                KettuStrings.t("Automatic regions")
                            } else {
                                KettuStrings.tf("Relay state: %@", localizedRelayState(relay.summary))
                            },
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = if (relay.summary == "connected") colors.ink2 else colors.warning,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (canMeasure && onMeasure != null) {
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(enabled = !measuring && !busy, onClick = onMeasure)
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                                ) {
                                    if (measuring) {
                                        DotMatrix(size = 13.dp, color = colors.control)
                                    } else {
                                        KettuIconView(icon = KettuIcon.Refresh, size = 14.dp, tint = colors.control)
                                    }
                                    Text(
                                        text = if (measuring) KettuStrings.t("Testing…") else KettuStrings.t("Test"),
                                        style = KettuType.buttonSmall.copy(fontSize = 13.sp),
                                        color = colors.control,
                                    )
                                }
                            }
                            if (relay.summary != "connected") {
                                KettuButton(
                                    text = KettuStrings.t("Retry relay"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = onRetry,
                                )
                            }
                        }
                    }
                }

                val activeNodes = relay.relays.ifEmpty { relay.available }
                if (activeNodes.isEmpty()) {
                    Text(
                        text = KettuStrings.t("Selecting fastest official regions automatically…"),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                } else {
                    activeNodes.forEachIndexed { idx, region ->
                        if (idx > 0 || showHeaderRow) {
                            HostCardDivider(startIndent = 0.dp)
                        }
                        val regionLabel = RelayDisplay.resolveRemoteAccessRegionName(
                            region = region,
                            snapshot = regionSnapshot,
                            main = relayMain,
                        )
                        val isConnected = region.connection.state == "connected"
                        val isConnecting = region.connection.state == "connecting" || region.connection.state == "reconnecting"
                        val dotColor = when {
                            isConnected -> colors.success
                            isConnecting -> colors.warning
                            else -> colors.ink3
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(vertical = 4.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(8.dp)
                                    .clip(CircleShape)
                                    .background(dotColor),
                            )
                            Text(
                                text = regionLabel,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val rtt = region.rtt
                            if (isConnected && rtt != null) {
                                KettuTag(
                                    text = "$rtt ms",
                                    color = if (rtt < 80) colors.success else colors.ink2,
                                    background = if (rtt < 80) colors.successTint else colors.subtle,
                                )
                            } else {
                                KettuTag(
                                    text = localizedRelayState(region.connection.state),
                                    color = if (isConnected) colors.success else colors.warning,
                                    background = if (isConnected) colors.successTint else colors.warningTint,
                                )
                            }
                        }
                    }
                }
            }
            RelayReport.SignedOut -> {
                HostBanner(
                    text = KettuStrings.t("Sign in to a Kettu account on this computer to use Kettu Relay."),
                    tone = "warn",
                )
            }
            RelayReport.Off, null -> {
                Text(
                    text = KettuStrings.t("Relay is off. Connections only work over your local network."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun PairedDeviceSheet(
    host: HostModel,
    hostName: String,
    isDaemon: Boolean,
    isOwner: Boolean = false,
    device: PairedDevice,
    isThisDevice: Boolean,
    onDismiss: () -> Unit,
    onMutated: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var nameDraft by remember(device.id) { mutableStateOf(device.name) }
    var activities by remember(device.id) { mutableStateOf<List<DeviceActivity>>(emptyList()) }
    var loadingActivity by remember(device.id) { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmRemove by remember { mutableStateOf(false) }

    LaunchedEffect(device.id) {
        loadingActivity = true
        activities = runCatching { host.client.deviceActivity(device.id) }.getOrDefault(emptyList())
        loadingActivity = false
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
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = device.name, style = KettuType.navTitle, color = colors.ink)
            Text(
                text = buildList {
                    val platformLabel = formatDevicePlatformLabel(device.platform, device.kind)
                        .ifBlank { pairedDeviceKindLabel(device.kind) }
                    if (platformLabel.isNotBlank()) add(platformLabel)
                    device.model.takeIf { it.isNotBlank() }?.let { add(it) }
                    if (device.addedAt > 0) add(KettuStrings.tf("Added %@", formatRelativeMs(device.addedAt)))
                }.joinToString(" · "),
                style = KettuType.facts,
                color = colors.ink3,
            )

            // Rename device (allowed remotely for paired devices).
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                HostTextField(
                    value = nameDraft,
                    onValueChange = { nameDraft = it },
                    placeholder = KettuStrings.t("Device name"),
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Rename"),
                    compact = true,
                    enabled = !busy && nameDraft.trim().isNotEmpty() && nameDraft.trim() != device.name,
                    onClick = {
                        busy = true
                        error = null
                        scope.launch {
                            runCatching { host.client.renameDevice(device.id, nameDraft.trim()) }
                                .onSuccess { onMutated() }
                                .onFailure { error = it.message }
                            busy = false
                        }
                    },
                )
            }

            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            }

            // 30-day device activity log.
            Text(
                text = KettuStrings.t("Activity (last 30 days)"),
                style = KettuType.section,
                color = colors.ink3,
            )
            KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                if (loadingActivity) {
                    Text(text = KettuStrings.t("Loading activity…"), style = KettuType.facts, color = colors.ink3)
                } else if (activities.isEmpty()) {
                    Text(text = KettuStrings.t("No recorded activity in the last 30 days."), style = KettuType.facts, color = colors.ink3)
                } else {
                    activities.take(20).forEachIndexed { idx, act ->
                        if (idx > 0) {
                            Spacer(Modifier.height(6.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(6.dp))
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            Text(
                                text = act.title?.takeIf { it.isNotBlank() } ?: localizedDeviceActivityKind(act.kind),
                                style = KettuType.facts,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = formatRelativeMs(act.at),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }

            // Owner may remove any paired device; non-owner may only remove itself.
            if (isThisDevice || isOwner) {
                KettuButton(
                    text = if (isThisDevice) KettuStrings.t("Remove this device") else KettuStrings.t("Remove device"),
                    icon = KettuIcon.Trash,
                    style = KettuButtonStyle.Danger,
                    modifier = Modifier.fillMaxWidth(),
                    enabled = !busy,
                    onClick = { confirmRemove = true },
                )
            } else {
                HostBanner(
                    text = if (isDaemon) {
                        KettuStrings.tf("Manage or remove other devices on %@ using the kettu CLI.", hostName)
                    } else {
                        KettuStrings.tf("Other devices can only be removed on %@.", hostName)
                    },
                    icon = KettuIcon.Lock,
                    tone = "neutral",
                )
            }
            Spacer(Modifier.height(10.dp))
        }
    }

    if (confirmRemove && (isThisDevice || isOwner)) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Remove %@?", device.name), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = if (isThisDevice) {
                        KettuStrings.t("This device will immediately lose remote access to this computer.")
                    } else {
                        KettuStrings.tf("%@ will lose remote access to %@ right away.", device.name, hostName)
                    },
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemove = false
                        busy = true
                        scope.launch {
                            runCatching { host.client.removeDevice(device.id) }
                                .onSuccess { onMutated() }
                                .onFailure { error = it.message }
                            busy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Remove"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

/** Resolves the device icon for a paired device kind, including HarmonyOS mobile clients. */
internal fun pairedDeviceIcon(kind: String): KettuIcon = when (kind.lowercase(Locale.ROOT)) {
    "ios", "android", "harmonyos" -> KettuIcon.Phone
    "web" -> KettuIcon.Web
    else -> KettuIcon.Computer
}

/** Resolves the display label for a paired device kind, including HarmonyOS. */
internal fun pairedDeviceKindLabel(kind: String): String = when (kind.lowercase(Locale.ROOT)) {
    "ios" -> "iOS"
    "android" -> "Android"
    "harmonyos" -> "HarmonyOS"
    "web" -> "Web"
    else -> KettuStrings.t("Desktop")
}

/** Read-only status row for an active owner-hosted relay, keeping Retry for failed links. */
@Composable
private fun OwnRelayStatusRow(
    report: OwnRelayReport,
    link: RelayLink?,
    busy: Boolean,
    onRetry: () -> Unit,
) {
    val colors = Palette.colors
    val relayName = OwnRelay.name(report.url)
    val state = link?.state
    val dotColor = when (state) {
        "connected" -> colors.ok
        "connecting", null -> colors.warning
        else -> colors.dangerStrong
    }
    val statusLine = when (state) {
        "connected" -> buildList {
            add(KettuStrings.t("Connected"))
            report.rtt?.let { add("$it ms") }
            report.version?.takeIf { it.isNotBlank() }?.let {
                add(KettuStrings.tf("relay %@", it))
            }
        }.joinToString(" · ")
        "connecting", null -> KettuStrings.t("Connecting…")
        "conflict" -> KettuStrings.t("Another copy of Kettu signs in as this computer.")
        else -> when (link.error) {
            "unauthorized", "forbidden" -> KettuStrings.t("The relay refused the access key")
            else -> KettuStrings.tf("Can't reach %@", relayName)
        }
    }
    val showRetry = state != null && state != "connected" && state != "connecting"

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = relayName,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (report.pinned) {
                    KettuTag(
                        text = KettuStrings.t("Certificate pinned"),
                        color = colors.ink2,
                        background = colors.subtle,
                    )
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                SelectionContainer {
                    Text(
                        text = statusLine,
                        style = KettuType.facts,
                        color = if (dotColor == colors.ok) colors.ink3 else dotColor,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
        if (showRetry) {
            KettuButton(
                text = KettuStrings.t("Retry"),
                style = KettuButtonStyle.Subtle,
                compact = true,
                enabled = !busy,
                onClick = onRetry,
            )
        }
    }
}

// ============================================================================
// 1.4 Updates 管理页（远程更新全生命周期：受理、下载、时机确认、等待空闲、主机系统确认、重启重连与结果提示）
// ============================================================================

@Composable
private fun HostUpdatesPage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    val online = hostUi.linkVisual == HostLinkVisual.Online
    val update = hostUi.updateStatus
    val tracker = hostUi.updateTracker
    val pendingAction = hostUi.pendingUpdateAction
    val completedUpdate = hostUi.completedUpdate
    val isRestarting = hostUi.isRestartingForUpdate
    val details = hostUi.hostDetails
    val currentDeviceId = host.ownDeviceId

    var settings by remember(host.id) { mutableStateOf<HostSettings?>(null) }
    var loading by remember(host.id) { mutableStateOf(update == null && !isRestarting) }
    var checking by remember(host.id) { mutableStateOf(false) }
    var busy by remember(host.id) { mutableStateOf(false) }
    var error by remember(host.id) { mutableStateOf<String?>(null) }
    var confirmRestart by remember(host.id) { mutableStateOf(false) }
    var confirmUrl by remember(host.id) { mutableStateOf<String?>(null) }
    var restartClockMs by remember(host.id) { mutableLongStateOf(System.currentTimeMillis()) }

    val actionBusy = busy || pendingAction != null

    suspend fun reload() {
        if (!online) {
            loading = false
            return
        }
        loading = update == null && !isRestarting
        error = null
        val refreshResult = host.refreshUpdateStatus()
        refreshResult.onFailure {
            if (!isRestarting) error = it.message ?: KettuStrings.t("Could not load update status")
        }
        settings = runCatching { host.client.hostSettings() }.getOrNull() ?: settings
        loading = false
    }

    LaunchedEffect(host.id, online) {
        if (online) reload()
    }

    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            val ev = HostAdminEvent.fromJson(obj)
            if (ev is HostAdminEvent.SettingsChanged) settings = ev.settings
        }
    }

    // 重启等待期间每 5 秒推进本地时钟以检测重启超时
    LaunchedEffect(host.id, tracker.restartSession?.startedAtMs) {
        if (tracker.restartSession == null) return@LaunchedEffect
        while (isActive) {
            restartClockMs = System.currentTimeMillis()
            delay(5_000L)
        }
    }

    fun runAction(block: suspend () -> Result<*>) {
        if (actionBusy) return
        busy = true
        error = null
        scope.launch {
            block().onFailure { error = it.message ?: KettuStrings.t("Action failed") }
            busy = false
        }
    }

    fun triggerCheck() {
        if (checking || actionBusy || !online || isRestarting) return
        checking = true
        error = null
        scope.launch {
            if (app.account.workspace != null) app.account.check() else host.checkForUpdate().onFailure { error = it.message ?: KettuStrings.t("Update check failed") }
            checking = false
        }
    }

    fun triggerRestart() {
        if (hostUi.supportsRemoteUpdateFlow) {
            runAction { host.restartToUpdate() }
        } else {
            val runningCount = hostUi.visibleSessions.count { it.status.isRunning }
            if (runningCount > 0) {
                confirmRestart = true
            } else {
                runAction { host.restartToUpdate() }
            }
        }
    }

    val runningSessionsCount = remember(hostUi.sessions) {
        hostUi.visibleSessions.count { it.status.isRunning }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Updates"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = online && !isRestarting && !checking && !actionBusy && (app.account.workspace != null || details?.updates != false),
                    onClick = { triggerCheck() },
                    contentDescription = KettuStrings.t("Check for updates"),
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "error_banner") {
                    HostBanner(
                        text = error!!,
                        tone = "danger",
                        onDismiss = { error = null },
                    )
                }
            }

            if (app.account.workspace != null) {
                item(key = "daemon_updates_card") {
                    val reports by requireNotNull(app.account.workspace).updates.collectAsState()
                    val info = host.knownHost.relay?.id?.let { reports[it] }
                    val zh = KettuStrings.isChinese()
                    val wait = when (info?.waiting) {
                        "terminal" -> if (zh) "等待终端命令结束" else "Waiting for a terminal command"
                        "approval" -> if (zh) "等待审批" else "Waiting for approval"
                        "tool" -> if (zh) "等待工具执行结束" else "Waiting for a tool"
                        "background", "queue" -> if (zh) "等待后台任务结束" else "Waiting for background jobs"
                        "session" -> if (zh) "等待会话可恢复" else "Waiting for a resumable session"
                        "saving" -> if (zh) "正在保存会话" else "Saving sessions"
                        "connection" -> if (zh) "等待重连" else "Waiting for reconnection"
                        else -> null
                    }
                    val summary = wait ?: when (info?.state) {
                        "current" -> if (zh) "已是最新" else "Up to date"
                        "pending" -> if (zh) "正在更新，等待重新连接…" else "Updating, waiting for reconnection…"
                        "failed" -> if (zh) "更新失败，请重试" else "Update failed. Try again."
                        "deferred" -> if (zh) "电脑忙碌，空闲后重试" else "Will retry when idle"
                        "available" -> if (info.migration) {
                            if (zh) "旧域名 · 可迁移" else "Old domain · Migration available"
                        } else if (zh) "发现新版" else "Update available"
                        else -> if (zh) "暂时无法获取更新状态" else "Update status unavailable"
                    }
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text("Tutti · $summary", style = KettuType.rowTitle, color = colors.ink)
                        if (info != null && info.state != "current" && info.state != "pending") {
                            if (info.revision != null) {
                                Text("${info.revision} → ${info.target}", style = KettuType.facts, color = colors.ink3)
                            } else {
                                Text(if (zh) "通过已授权的终端启动签名更新，保留电脑绑定。" else "Starts a signed update through the authorized terminal and keeps this computer paired.", style = KettuType.facts, color = colors.ink3)
                            }
                            TextButton(enabled = online && !busy, onClick = {
                                busy = true
                                error = null
                                scope.launch {
                                    runCatching {
                                        if (info.revision == null) {
                                            app.account.bootstrapComputer(info.machineId) { origin, key ->
                                                startWorkspaceUpgrade(host, origin, key)
                                            }
                                        } else app.account.updateComputer(info.machineId)
                                    }.onFailure {
                                        error = if (zh) "无法启动更新，请检查连接和终端权限。" else "Could not start the update. Check the connection and terminal access."
                                    }
                                    busy = false
                                }
                            }) { Text(if (zh) "立即更新" else "Update now") }
                        }
                    }
                }
            } else if (isRestarting) {
                item(key = "restarting_card") {
                    val session = tracker.restartSession
                    val target = session?.targetVersion ?: update?.targetVersion
                    val timedOut = tracker.isRestartTimedOut(nowMs = restartClockMs)
                    val disconnected = !online || session?.sawDisconnect == true

                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostUpdateCardHeader(
                            title = if (!target.isNullOrBlank()) {
                                KettuStrings.tf("Updating to Kettu %@…", target)
                            } else {
                                KettuStrings.t("Restarting Kettu…")
                            },
                            subtitle = if (disconnected) {
                                KettuStrings.tf("%@ is restarting to install the update. Reconnecting automatically…", hostUi.name)
                            } else {
                                KettuStrings.tf("Stopping services and starting the installer on %@…", hostUi.name)
                            },
                            loading = !timedOut,
                        )
                        if (timedOut) {
                            Spacer(Modifier.height(12.dp))
                            HostBanner(
                                text = KettuStrings.tf(
                                    "Restarting is taking longer than usual. Check %@ in case a system prompt or installer window is waiting.",
                                    hostUi.name,
                                ),
                                icon = KettuIcon.Alert,
                                tone = "warn",
                                actionLabel = if (host.remote != null) KettuStrings.t("Reconnect") else null,
                                onAction = if (host.remote != null) {
                                    { host.remote.retry() }
                                } else {
                                    null
                                },
                            )
                        }
                    }
                    Spacer(Modifier.height(6.dp))
                    Text(
                        text = KettuStrings.tf(
                            "The connection drops briefly while %@ installs the update. This device reconnects automatically.",
                            hostUi.name,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                }
            } else if (loading && update == null) {
                item(key = "loading_card") { HostLoadingCard(KettuStrings.t("Checking update status…")) }
            } else if (update != null) {
                item(key = "kettu_update_card") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        if (completedUpdate != null) {
                            HostBanner(
                                title = KettuStrings.tf("Updated to Kettu %@", completedUpdate.toVersion),
                                text = KettuStrings.tf("Upgraded from %@ on %@.", completedUpdate.fromVersion, hostUi.name),
                                icon = KettuIcon.CheckCircle,
                                tone = "ok",
                                onDismiss = { host.dismissCompletedUpdate() },
                            )
                            Spacer(Modifier.height(12.dp))
                        }

                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(40.dp)
                                    .clip(RoundedCornerShape(11.dp))
                                    .background(colors.primaryBg),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Rocket, size = 21.dp, tint = colors.primaryInk)
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = "Tutti ${update.current.ifBlank { hostUi.effectiveVersion.orEmpty() }}",
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = hostUi.name,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }

                        Spacer(Modifier.height(12.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(12.dp))

                        HostUpdateLifecycleContent(
                            hostName = hostUi.name,
                            status = update,
                            online = online,
                            actionBusy = actionBusy,
                            checking = checking,
                            pendingAction = pendingAction,
                            currentDeviceId = currentDeviceId,
                            runningSessionsCount = runningSessionsCount,
                            onCheck = { triggerCheck() },
                            onDownload = { runAction { host.downloadUpdate() } },
                            onRestart = { triggerRestart() },
                            onRestartNow = { runAction { host.restartToUpdate() } },
                            onConfirm = { reqId, action -> runAction { host.confirmUpdate(reqId, action) } },
                            onCancel = { runAction { host.cancelUpdate() } },
                            onDismiss = { runAction { host.dismissUpdate() } },
                            onOpenUrl = { url -> confirmUrl = url },
                        )
                    }

                    val footerText = hostUpdateFooterText(hostUi.name, update)
                    if (!footerText.isNullOrBlank()) {
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = footerText,
                            style = KettuType.facts,
                            color = colors.ink3,
                            modifier = Modifier.padding(horizontal = 4.dp),
                        )
                    }
                }
            } else {
                item(key = "empty_update_card") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = KettuStrings.t("Could not load update status"),
                            style = KettuType.body,
                            color = colors.ink2,
                        )
                        Spacer(Modifier.height(10.dp))
                        KettuButton(
                            text = KettuStrings.t("Try again"),
                            icon = KettuIcon.Refresh,
                            style = KettuButtonStyle.Subtle,
                            enabled = online && !checking && !actionBusy,
                            onClick = { scope.launch { reload() } },
                        )
                    }
                }
            }

            // 手动检查更新快捷行
            if (app.account.workspace == null && details?.updates != false) {
                item(key = "check_updates_row") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = if (checking) KettuStrings.t("Checking for updates…") else KettuStrings.t("Check for updates"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                val checkedAt = (update?.state as? HostUpdateStatus.State.Idle)?.checkedAt
                                val checkedLabel = checkedAt?.let { formatRelativeMs(it) }
                                if (!checkedLabel.isNullOrBlank()) {
                                    Text(
                                        text = KettuStrings.tf("Checked %@", checkedLabel),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                            KettuButton(
                                text = KettuStrings.t("Check"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                loading = checking,
                                enabled = online && !isRestarting && !actionBusy && !checking,
                                onClick = { triggerCheck() },
                            )
                        }
                    }
                }
            }

            // 自动更新策略选择
            if (details?.updates != false) {
                settings?.let { cfg ->
                    item(key = "auto_update_policy") {
                        KettuSectionHeader(title = KettuStrings.t("Automatic updates"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            KettuSegmentedControl(
                                options = listOf(
                                    "download" to KettuStrings.t("Download"),
                                    "restart" to KettuStrings.t("Auto"),
                                    "notify" to KettuStrings.t("Notify"),
                                    "off" to KettuStrings.t("Off"),
                                ),
                                selected = cfg.updates.automatic,
                                onSelect = { mode ->
                                    if (!online || isRestarting) return@KettuSegmentedControl
                                    scope.launch {
                                        runCatching {
                                            settings = host.client.updateHostSettings(HostSettingsPatch().automaticUpdates(mode))
                                        }.onFailure { error = it.message }
                                    }
                                },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .alpha(if (online && !isRestarting) 1f else 0.45f),
                            )
                            Spacer(Modifier.height(8.dp))
                            val desc = when (cfg.updates.automatic) {
                                "restart" -> KettuStrings.t("Download and restart automatically when no sessions are running.")
                                "notify" -> KettuStrings.t("Only notify when a new Kettu version is released.")
                                "off" -> KettuStrings.t("Never check automatically.")
                                else -> KettuStrings.t("Download updates in the background and wait for you to restart.")
                            }
                            Text(text = desc, style = KettuType.facts, color = colors.ink3)
                        }
                    }
                }
            }

            // 快捷查看 Harness 更新
            item(key = "harness_updates_row") {
                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                    HostNavRow(
                        title = KettuStrings.t("Harness updates"),
                        subtitle = KettuStrings.t("Check updates for Claude Code, Codex and other installed agents"),
                        icon = KettuIcon.Package,
                        iconTint = colors.primaryInk,
                        enabled = online && !isRestarting,
                        onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Harnesses)) },
                    )
                }
            }
        }
    }

    // 兼容旧版主机（< v0.1.32）存在运行中会话时的本地二次确认弹窗
    if (confirmRestart) {
        AlertDialog(
            onDismissRequest = { confirmRestart = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Restart Kettu on this computer?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("The connection will pause for a few seconds while the computer installs the update and restarts."),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRestart = false
                        runAction { host.restartToUpdate() }
                    },
                ) {
                    Text(KettuStrings.t("Restart"), color = colors.control)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmRestart = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    confirmUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                confirmUrl = null
                openExternalUrl(context, url)
            },
            onDismiss = { confirmUrl = null },
        )
    }
}

/** 更新状态卡片顶部标题行（含可选加载圈）。 */
@Composable
private fun HostUpdateCardHeader(
    title: String,
    subtitle: String,
    loading: Boolean = false,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(text = title, style = KettuType.rowTitle, color = colors.ink)
            if (subtitle.isNotBlank()) {
                Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
            }
        }
        if (loading) {
            DotMatrix(size = 16.dp, color = colors.control)
        }
    }
}

/** 渲染主机端统一更新生命周期阶段（涵盖受理、时机确认、等待空闲、主机系统确认、取消/失败及全部基础状态）。 */
@Composable
private fun HostUpdateLifecycleContent(
    hostName: String,
    status: HostUpdateStatus,
    online: Boolean,
    actionBusy: Boolean,
    checking: Boolean,
    pendingAction: HostUpdateTracker.PendingAction?,
    currentDeviceId: String?,
    runningSessionsCount: Int,
    onCheck: () -> Unit,
    onDownload: () -> Unit,
    onRestart: () -> Unit,
    onRestartNow: () -> Unit,
    onConfirm: (requestId: String, action: UpdateConfirmationAction) -> Unit,
    onCancel: () -> Unit,
    onDismiss: () -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    when (status.effectivePhase) {
        HostUpdateStatus.Phase.Accepted -> {
            val target = status.targetVersion
            HostUpdateCardHeader(
                title = if (!target.isNullOrBlank()) {
                    KettuStrings.tf("Preparing Kettu %@…", target)
                } else {
                    KettuStrings.t("Preparing update…")
                },
                subtitle = KettuStrings.tf("%@ accepted the request and is getting ready.", hostName),
                loading = true,
            )
        }
        HostUpdateStatus.Phase.AwaitingConfirmation -> {
            val confirmation = status.confirmation
            if (confirmation != null) {
                HostUpdateConfirmationSection(
                    hostName = hostName,
                    status = status,
                    confirmation = confirmation,
                    online = online,
                    actionBusy = actionBusy,
                    pendingAction = pendingAction,
                    currentDeviceId = currentDeviceId,
                    onConfirm = onConfirm,
                )
            } else {
                HostUpdateCardHeader(
                    title = KettuStrings.t("Preparing update…"),
                    subtitle = KettuStrings.tf("%@ accepted the request and is getting ready.", hostName),
                    loading = true,
                )
            }
        }
        HostUpdateStatus.Phase.WaitingForIdle -> {
            HostUpdateWaitingForIdleSection(
                status = status,
                online = online,
                actionBusy = actionBusy,
                pendingAction = pendingAction,
                currentDeviceId = currentDeviceId,
                onRestartNow = onRestartNow,
                onCancel = onCancel,
            )
        }
        HostUpdateStatus.Phase.AwaitingHostConfirmation -> {
            HostUpdateHostConfirmationSection(
                hostName = hostName,
                status = status,
            )
        }
        HostUpdateStatus.Phase.Cancelled, HostUpdateStatus.Phase.Failed -> {
            status.outcome?.let { outcome ->
                HostUpdateOutcomeBanner(hostName = hostName, outcome = outcome, status = status)
                Spacer(Modifier.height(12.dp))
            }
            HostUpdateBaseStateSection(
                hostName = hostName,
                status = status,
                online = online,
                actionBusy = actionBusy,
                checking = checking,
                pendingAction = pendingAction,
                runningSessionsCount = runningSessionsCount,
                onCheck = onCheck,
                onDownload = onDownload,
                onRestart = onRestart,
                onCancel = onCancel,
                onDismiss = onDismiss,
                onOpenUrl = onOpenUrl,
            )
        }
        else -> {
            HostUpdateBaseStateSection(
                hostName = hostName,
                status = status,
                online = online,
                actionBusy = actionBusy,
                checking = checking,
                pendingAction = pendingAction,
                runningSessionsCount = runningSessionsCount,
                onCheck = onCheck,
                onDownload = onDownload,
                onRestart = onRestart,
                onCancel = onCancel,
                onDismiss = onDismiss,
                onOpenUrl = onOpenUrl,
            )
        }
    }
}

/** `awaiting_confirmation`：等待用户决策更新时机（立即重启 / 等待空闲后重启 / 取消，或只读等待其他发起方）。 */
@Composable
private fun HostUpdateConfirmationSection(
    hostName: String,
    status: HostUpdateStatus,
    confirmation: HostUpdateStatus.ConfirmationRequest,
    online: Boolean,
    actionBusy: Boolean,
    pendingAction: HostUpdateTracker.PendingAction?,
    currentDeviceId: String?,
    onConfirm: (requestId: String, action: UpdateConfirmationAction) -> Unit,
) {
    val version = confirmation.version ?: status.targetVersion
    val canAnswer = confirmation.canAnswer(currentDeviceId)
    val busySummary = confirmation.busy
    val hasUnsaved = busySummary.unsavedFiles > 0

    HostUpdateCardHeader(
        title = if (!version.isNullOrBlank()) {
            KettuStrings.tf("Update to Kettu %@?", version)
        } else {
            KettuStrings.tf("Restart %@ to update?", hostName)
        },
        subtitle = formatUpdateBusySummary(hostName, busySummary),
    )
    Spacer(Modifier.height(10.dp))

    val explanation = when {
        hasUnsaved -> KettuStrings.tf(
            "Unsaved changes on %@ will be lost if you restart now. Save them on the computer first, or cancel.",
            hostName,
        )
        confirmation.allowsWhenIdle && busySummary.sessions > busySummary.waitableSessions ->
            KettuStrings.t("Wait until idle restarts automatically once active turns and terminals finish. Background tasks still stop when Kettu restarts.")
        confirmation.allowsWhenIdle ->
            KettuStrings.t("Wait until idle restarts automatically once running work finishes. Restarting now interrupts running tasks and resumes sessions afterwards.")
        else -> KettuStrings.tf(
            "Restarting now interrupts running work on %@. Background tasks cannot be waited on automatically.",
            hostName,
        )
    }
    HostBanner(
        text = explanation,
        icon = KettuIcon.Alert,
        tone = if (hasUnsaved) "danger" else "warn",
    )
    Spacer(Modifier.height(12.dp))

    if (canAnswer) {
        if (confirmation.allowsWhenIdle) {
            val isWaitingChoice = pendingAction == HostUpdateTracker.PendingAction.Confirming(UpdateConfirmationAction.WHEN_IDLE)
            KettuButton(
                text = if (isWaitingChoice) KettuStrings.t("Scheduling restart…") else KettuStrings.t("Wait until idle"),
                style = KettuButtonStyle.Primary,
                loading = isWaitingChoice,
                enabled = online && !actionBusy,
                onClick = { onConfirm(confirmation.requestId, UpdateConfirmationAction.WHEN_IDLE) },
                modifier = Modifier.fillMaxWidth(),
            )
            if (confirmation.allowsNow || confirmation.allowsCancel) {
                Spacer(Modifier.height(8.dp))
            }
        }
        if (confirmation.allowsNow || confirmation.allowsCancel) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (confirmation.allowsNow) {
                    val isNowChoice = pendingAction == HostUpdateTracker.PendingAction.Confirming(UpdateConfirmationAction.NOW)
                    val nowStyle = when {
                        hasUnsaved -> KettuButtonStyle.Danger
                        !confirmation.allowsWhenIdle -> KettuButtonStyle.Primary
                        else -> KettuButtonStyle.Subtle
                    }
                    val nowLabel = when {
                        isNowChoice -> KettuStrings.t("Restarting…")
                        hasUnsaved -> KettuStrings.t("Restart without saving")
                        else -> KettuStrings.t("Restart now")
                    }
                    KettuButton(
                        text = nowLabel,
                        style = nowStyle,
                        loading = isNowChoice,
                        enabled = online && !actionBusy,
                        onClick = { onConfirm(confirmation.requestId, UpdateConfirmationAction.NOW) },
                        modifier = Modifier.weight(1f),
                    )
                }
                if (confirmation.allowsCancel) {
                    val isCancelChoice = pendingAction == HostUpdateTracker.PendingAction.Confirming(UpdateConfirmationAction.CANCEL)
                    KettuButton(
                        text = if (isCancelChoice) KettuStrings.t("Cancelling…") else KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Subtle,
                        loading = isCancelChoice,
                        enabled = online && !actionBusy,
                        onClick = { onConfirm(confirmation.requestId, UpdateConfirmationAction.CANCEL) },
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
    } else {
        val initiator = confirmation.initiator
        val waitText = when {
            initiator.kind == HostUpdateStatus.Initiator.Kind.Local ->
                KettuStrings.tf("Waiting for someone on %@ to choose when to restart.", hostName)
            !initiator.deviceName.isNullOrBlank() ->
                KettuStrings.tf("Waiting for confirmation on %@ or %@.", initiator.deviceName, hostName)
            else ->
                KettuStrings.t("Waiting for confirmation on the device that started this update.")
        }
        HostBanner(
            text = waitText,
            icon = KettuIcon.Info,
            tone = "neutral",
        )
    }
}

/** `waiting_for_idle`：等待运行中的会话与终端完成后自动重启，支持立即重启或按权限取消。 */
@Composable
private fun HostUpdateWaitingForIdleSection(
    status: HostUpdateStatus,
    online: Boolean,
    actionBusy: Boolean,
    pendingAction: HostUpdateTracker.PendingAction?,
    currentDeviceId: String?,
    onRestartNow: () -> Unit,
    onCancel: () -> Unit,
) {
    val version = status.targetVersion
    val wait = status.restartWhenIdle
    val canCancel = status.canCancel(currentDeviceId)
    val isRestarting = pendingAction == HostUpdateTracker.PendingAction.Restarting
    val isCancelling = pendingAction == HostUpdateTracker.PendingAction.Cancelling

    HostUpdateCardHeader(
        title = if (!version.isNullOrBlank()) {
            KettuStrings.tf("Waiting to update to Kettu %@", version)
        } else {
            KettuStrings.t("Waiting to restart")
        },
        subtitle = formatWaitingForIdleDetail(wait),
        loading = true,
    )
    Spacer(Modifier.height(12.dp))
    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
        KettuButton(
            text = if (isRestarting) KettuStrings.t("Restarting…") else KettuStrings.t("Restart now"),
            style = KettuButtonStyle.Subtle,
            loading = isRestarting,
            enabled = online && !actionBusy,
            onClick = onRestartNow,
        )
        if (canCancel) {
            KettuButton(
                text = if (isCancelling) KettuStrings.t("Cancelling…") else KettuStrings.t("Cancel"),
                style = KettuButtonStyle.Danger,
                loading = isCancelling,
                enabled = online && !actionBusy,
                onClick = onCancel,
            )
        }
    }
}

/** `awaiting_host_confirmation`：等待电脑端系统权限/安全弹窗批准（Windows UAC/SmartScreen 或 macOS 授权）。 */
@Composable
private fun HostUpdateHostConfirmationSection(
    hostName: String,
    status: HostUpdateStatus,
) {
    val colors = Palette.colors
    val hostConfirm = status.hostConfirmation
    val version = hostConfirm?.version ?: status.targetVersion
    val isWindows = hostConfirm?.kind == HostUpdateStatus.HostConfirmation.Kind.WindowsSystem ||
        hostConfirm?.platform == "win32"
    val isMacOS = hostConfirm?.kind == HostUpdateStatus.HostConfirmation.Kind.MacosAuthorization ||
        hostConfirm?.platform == "darwin"

    HostUpdateCardHeader(
        title = KettuStrings.tf("Confirm on %@", hostName),
        subtitle = if (!version.isNullOrBlank()) {
            KettuStrings.tf("Kettu %@ needs system confirmation on the computer", version)
        } else {
            KettuStrings.t("Installer needs system confirmation on the computer")
        },
    )
    Spacer(Modifier.height(10.dp))

    val promptText = when {
        isWindows -> KettuStrings.tf(
            "Windows is waiting for a security or administrator prompt (UAC / SmartScreen). Approve it on %@ to install the update and restart.",
            hostName,
        )
        isMacOS -> KettuStrings.tf(
            "macOS is asking for administrator authorization to move Tutti into Applications. Approve it on %@ to continue.",
            hostName,
        )
        else -> KettuStrings.tf(
            "The installer is waiting for a system confirmation prompt on %@. Approve it on the computer to continue.",
            hostName,
        )
    }
    HostBanner(
        text = promptText,
        icon = KettuIcon.Shield,
        tone = "fox",
    )
    Spacer(Modifier.height(10.dp))
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        DotMatrix(size = 14.dp, color = colors.att)
        Text(
            text = KettuStrings.tf("Waiting for approval on %@…", hostName),
            style = KettuType.facts,
            color = colors.ink3,
        )
    }
}

/** 取消或失败结果横幅，展示明确原因并交由下方基础状态卡片提供重试入口。 */
@Composable
private fun HostUpdateOutcomeBanner(
    hostName: String,
    outcome: HostUpdateStatus.Outcome,
    status: HostUpdateStatus,
) {
    val isFailure = outcome.kind == HostUpdateStatus.Outcome.Kind.Failed
    val headline = formatUpdateOutcomeHeadline(hostName, outcome)
    val detail = if (status.state is HostUpdateStatus.State.Error) {
        null
    } else {
        outcome.message?.takeIf { it.isNotBlank() }
    }
    HostBanner(
        title = if (detail != null) headline else null,
        text = detail ?: headline,
        icon = if (isFailure) KettuIcon.AlertCircle else KettuIcon.Info,
        tone = if (isFailure) "danger" else "neutral",
    )
}

/** 基础更新状态展示（可用、就绪、下载中、移动中、检查中、最新、错误及不可用）。 */
@Composable
private fun HostUpdateBaseStateSection(
    hostName: String,
    status: HostUpdateStatus,
    online: Boolean,
    actionBusy: Boolean,
    checking: Boolean,
    pendingAction: HostUpdateTracker.PendingAction?,
    runningSessionsCount: Int,
    onCheck: () -> Unit,
    onDownload: () -> Unit,
    onRestart: () -> Unit,
    onCancel: () -> Unit,
    onDismiss: () -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val colors = Palette.colors
    when (val st = status.state) {
        is HostUpdateStatus.State.Checking -> {
            HostUpdateCardHeader(
                title = KettuStrings.t("Checking for updates…"),
                subtitle = KettuStrings.tf("On %@ · now %@", hostName, status.current),
                loading = true,
            )
        }
        is HostUpdateStatus.State.Available -> {
            val isStarting = pendingAction == HostUpdateTracker.PendingAction.Downloading
            val subtitle = if (st.mode == "install") {
                if (status.readOnly) {
                    KettuStrings.tf("%@ has %@. Moves to Applications, then updates.", hostName, status.current)
                } else {
                    KettuStrings.tf("%@ has %@. Downloads, then restarts.", hostName, status.current)
                }
            } else {
                KettuStrings.tf("Download it on %@ from the release page.", hostName)
            }
            Text(
                text = KettuStrings.tf("Kettu %@ is out", st.version),
                style = KettuType.rowTitle,
                color = colors.primaryInk,
            )
            Spacer(Modifier.height(2.dp))
            Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                if (st.mode == "install") {
                    KettuButton(
                        text = if (isStarting) KettuStrings.t("Starting…") else KettuStrings.t("Update"),
                        icon = KettuIcon.Download,
                        loading = isStarting,
                        enabled = online && !actionBusy,
                        onClick = onDownload,
                    )
                } else {
                    val url = st.downloadUrl?.takeIf { it.isNotBlank() }
                        ?: "https://github.com/Atingaii/Tutti/releases/tag/v${st.version}"
                    KettuButton(
                        text = KettuStrings.t("Open download page"),
                        icon = KettuIcon.External,
                        onClick = { onOpenUrl(url) },
                    )
                }
                if (status.dismissed != st.version) {
                    KettuButton(
                        text = KettuStrings.t("Not now"),
                        style = KettuButtonStyle.Subtle,
                        enabled = online && !actionBusy,
                        onClick = onDismiss,
                    )
                }
            }
        }
        is HostUpdateStatus.State.Downloading -> {
            val pct = (status.downloadPercent ?: st.percent.coerceIn(0.0, 100.0))
            val shownPct = pct.roundToInt()
            val isCancelling = pendingAction == HostUpdateTracker.PendingAction.Cancelling
            Text(
                text = KettuStrings.tf("Downloading Kettu %@", st.version),
                style = KettuType.rowTitle,
                color = colors.ink,
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = if (status.manual) {
                    KettuStrings.tf("%lld%% · then %@ restarts it", shownPct, hostName)
                } else {
                    "$shownPct%"
                },
                style = KettuType.facts,
                color = colors.ink3,
            )
            Spacer(Modifier.height(8.dp))
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(6.dp)
                    .clip(RoundedCornerShape(999.dp))
                    .background(colors.line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth((pct / 100.0).toFloat().coerceIn(0f, 1f))
                        .height(6.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.control),
                )
            }
            Spacer(Modifier.height(10.dp))
            KettuButton(
                text = if (isCancelling) KettuStrings.t("Cancelling…") else KettuStrings.t("Cancel update"),
                style = KettuButtonStyle.Danger,
                compact = true,
                loading = isCancelling,
                enabled = online && !actionBusy,
                onClick = onCancel,
            )
        }
        is HostUpdateStatus.State.Moving -> {
            HostUpdateCardHeader(
                title = KettuStrings.tf("Getting Kettu %@…", st.version),
                subtitle = KettuStrings.tf("On %@ · now %@", hostName, status.current),
                loading = true,
            )
        }
        is HostUpdateStatus.State.Ready -> {
            val isStartingRestart = pendingAction == HostUpdateTracker.PendingAction.Restarting
            Text(
                text = KettuStrings.tf("Kettu %@ is ready", st.version),
                style = KettuType.rowTitle,
                color = colors.success,
            )
            Spacer(Modifier.height(2.dp))
            Text(
                text = KettuStrings.t("Your sessions come back"),
                style = KettuType.facts,
                color = colors.ink3,
            )
            val noteLang = if (KettuStrings.isChinese()) "zh-CN" else "en"
            val bullets = st.notes[noteLang]
                ?: st.notes["en"]
                ?: st.notes.values.firstOrNull { it.isNotEmpty() }
            if (!bullets.isNullOrEmpty()) {
                Spacer(Modifier.height(8.dp))
                Column(verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    bullets.forEach { bullet ->
                        Text(
                            text = "• $bullet",
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    }
                }
            }
            if (runningSessionsCount > 0) {
                Spacer(Modifier.height(10.dp))
                HostBanner(
                    title = if (runningSessionsCount == 1) {
                        KettuStrings.t("1 turn is running")
                    } else {
                        KettuStrings.tf("%lld turns are running", runningSessionsCount)
                    },
                    text = KettuStrings.t("It resumes after the restart; the session keeps its place."),
                    icon = KettuIcon.Alert,
                    tone = "warn",
                )
            }
            Spacer(Modifier.height(12.dp))
            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                KettuButton(
                    text = if (isStartingRestart) KettuStrings.t("Restarting…") else KettuStrings.t("Restart"),
                    icon = KettuIcon.Refresh,
                    loading = isStartingRestart,
                    enabled = online && !actionBusy,
                    onClick = onRestart,
                )
                if (status.dismissed != st.version) {
                    KettuButton(
                        text = KettuStrings.t("Not now"),
                        style = KettuButtonStyle.Subtle,
                        enabled = online && !actionBusy,
                        onClick = onDismiss,
                    )
                }
            }
        }
        is HostUpdateStatus.State.Off -> {
            Text(
                text = KettuStrings.tf(
                    "Automatic updates are unavailable (%@).",
                    localizedUpdateOffReason(st.reason),
                ),
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
        is HostUpdateStatus.State.Error -> {
            val errorTitle = when {
                status.moveFailed -> KettuStrings.t("Couldn't move Kettu to Applications")
                status.githubUnreachable -> KettuStrings.t("Couldn't reach GitHub")
                else -> KettuStrings.t("Couldn't update Kettu")
            }
            HostBanner(
                title = errorTitle,
                text = st.message.ifBlank { KettuStrings.t("Update check failed") },
                icon = KettuIcon.Alert,
                tone = "danger",
            )
            Spacer(Modifier.height(10.dp))
            KettuButton(
                text = KettuStrings.t("Try again"),
                style = KettuButtonStyle.Subtle,
                compact = true,
                loading = checking,
                enabled = online && !checking && !actionBusy,
                onClick = onCheck,
            )
        }
        is HostUpdateStatus.State.Idle -> {
            val subtitle = when {
                !status.updatedFrom.isNullOrBlank() -> KettuStrings.tf("Updated from %@", status.updatedFrom)
                st.checkedAt != null -> formatRelativeMs(st.checkedAt)?.let { KettuStrings.tf("Checked %@", it) }
                    ?: KettuStrings.t("Up to date")
                else -> KettuStrings.t("Not checked yet")
            }
            Text(
                text = KettuStrings.tf("Kettu %@ is up to date", status.current),
                style = KettuType.rowTitle,
                color = colors.ink,
            )
            Spacer(Modifier.height(2.dp))
            Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
        }
    }
}

/** 组合格式化阻碍立即重启的运行中会话、终端与未保存文件计数。 */
internal fun formatUpdateBusySummary(
    hostName: String,
    busy: HostUpdateStatus.BusySummary,
): String {
    val parts = buildList {
        if (busy.sessions > 0) {
            add(KettuStrings.tf("^[%lld running session](inflect: true)", busy.sessions))
        }
        if (busy.terminals > 0) {
            add(KettuStrings.tf("^[%lld running terminal](inflect: true)", busy.terminals))
        }
        if (busy.unsavedFiles > 0) {
            add(KettuStrings.tf("^[%lld unsaved file](inflect: true)", busy.unsavedFiles))
        }
    }
    return if (parts.isEmpty()) {
        KettuStrings.tf("Work is still running on %@", hostName)
    } else {
        parts.joinToString(" · ")
    }
}

/** 格式化等待任务空闲后自动重启时的剩余工作详情。 */
internal fun formatWaitingForIdleDetail(wait: HostUpdateStatus.RestartWhenIdle?): String {
    if (wait == null) return KettuStrings.t("Restarts automatically once running work finishes.")
    return when {
        wait.sessions > 0 && wait.terminals > 0 -> KettuStrings.tf(
            "Restarts after ^[%lld session](inflect: true) and ^[%lld terminal](inflect: true) finish.",
            wait.sessions,
            wait.terminals,
        )
        wait.sessions > 0 -> KettuStrings.tf(
            "Restarts automatically after ^[%lld session](inflect: true) finish.",
            wait.sessions,
        )
        wait.terminals > 0 -> KettuStrings.tf(
            "Restarts automatically after ^[%lld terminal](inflect: true) finish.",
            wait.terminals,
        )
        else -> KettuStrings.t("Running work finished. Restarting soon…")
    }
}

/** 将更新取消或失败结果码映射为清晰的双语标题。 */
internal fun formatUpdateOutcomeHeadline(
    hostName: String,
    outcome: HostUpdateStatus.Outcome,
): String = when (outcome.code) {
    HostUpdateStatus.Outcome.Code.UserCancelled ->
        if (outcome.by == HostUpdateStatus.Outcome.Source.Local) {
            KettuStrings.tf("Update was cancelled on %@.", hostName)
        } else {
            KettuStrings.t("Update was cancelled.")
        }
    HostUpdateStatus.Outcome.Code.InitiatorDisconnected ->
        KettuStrings.t("Update was cancelled because the requesting device disconnected.")
    HostUpdateStatus.Outcome.Code.PermissionRevoked ->
        KettuStrings.t("Update was cancelled because this device no longer has update permission.")
    HostUpdateStatus.Outcome.Code.HostConfirmationCancelled ->
        KettuStrings.tf("System confirmation on %@ was cancelled.", hostName)
    HostUpdateStatus.Outcome.Code.HostConfirmationFailed ->
        KettuStrings.tf("System confirmation on %@ failed.", hostName)
    HostUpdateStatus.Outcome.Code.DownloadFailed ->
        KettuStrings.t("Couldn't download the update.")
    HostUpdateStatus.Outcome.Code.CheckFailed ->
        KettuStrings.t("Couldn't check for updates.")
    HostUpdateStatus.Outcome.Code.MoveFailed ->
        KettuStrings.t("Couldn't move Kettu to Applications.")
    HostUpdateStatus.Outcome.Code.InstallFailed ->
        KettuStrings.t("Couldn't install the update.")
    HostUpdateStatus.Outcome.Code.RestartFailed ->
        KettuStrings.t("Couldn't restart to install the update.")
    HostUpdateStatus.Outcome.Code.Unsupported ->
        KettuStrings.tf("Remote updates aren't supported on %@.", hostName)
    is HostUpdateStatus.Outcome.Code.Unknown ->
        if (outcome.kind == HostUpdateStatus.Outcome.Kind.Failed) {
            KettuStrings.t("Update failed.")
        } else {
            KettuStrings.t("Update was cancelled.")
        }
}

/** 根据当前更新生命周期阶段生成底部补充说明。 */
private fun hostUpdateFooterText(
    hostName: String,
    status: HostUpdateStatus,
): String? = when (status.effectivePhase) {
    HostUpdateStatus.Phase.AwaitingConfirmation ->
        KettuStrings.tf("You can also respond on %@; both devices stay in sync.", hostName)
    HostUpdateStatus.Phase.WaitingForIdle ->
        KettuStrings.tf("Cancelling keeps the downloaded update ready on %@ for later.", hostName)
    HostUpdateStatus.Phase.AwaitingHostConfirmation ->
        KettuStrings.tf("If you cancel the prompt on %@, Kettu stays on %@ and you can try again.", hostName, status.current)
    HostUpdateStatus.Phase.Restarting ->
        KettuStrings.tf("The connection drops briefly while %@ installs the update. This device reconnects automatically.", hostName)
    else -> when (val st = status.state) {
        is HostUpdateStatus.State.Available ->
            if (st.mode == "install" && status.dismissed != st.version) {
                KettuStrings.tf("Not now hides the mark on %@ until a newer version is out. Sessions come back after the restart.", hostName)
            } else {
                null
            }
        is HostUpdateStatus.State.Ready ->
            KettuStrings.tf("%@ runs %@. Kettu restarts only when you tap Restart.", hostName, status.current)
        is HostUpdateStatus.State.Downloading ->
            KettuStrings.tf("Cancel stops the download on %@; the current version stays.", hostName)
        else -> null
    }
}

// ============================================================================
// 1.5 Memory 管理页（全局/项目记忆总览、增删改查、移至全局与 Scan & Import）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostMemoryPage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var overview by remember { mutableStateOf<MemoryOverview?>(null) }
    var currentScope by remember { mutableStateOf<MemoryScope>(MemoryScope.Global) }
    var entries by remember { mutableStateOf<List<MemoryEntry>>(emptyList()) }
    var search by remember { mutableStateOf("") }
    var loading by remember { mutableStateOf(true) }
    var error by remember { mutableStateOf<String?>(null) }

    // 编辑/阅读/新建弹窗状态
    var editorOpen by remember { mutableStateOf(false) }
    var editingEntry by remember { mutableStateOf<MemoryEntry?>(null) }

    // 扫描导入弹窗状态
    var showImportSheet by remember { mutableStateOf(false) }

    suspend fun reloadScope(target: MemoryScope = currentScope) {
        loading = true
        error = null
        runCatching {
            val ov = host.client.memoryOverview()
            overview = ov
            entries = when (target) {
                MemoryScope.Global -> ov.global
                is MemoryScope.Project -> host.client.memoryEntries(target)
                is MemoryScope.Bot -> host.client.memoryEntries(target)
            }
        }.onFailure { error = memoryErrorText(it) }
        loading = false
    }

    LaunchedEffect(host.id, currentScope) { reloadScope(currentScope) }

    val filtered = remember(entries, search) {
        val q = search.trim()
        if (q.isEmpty()) entries
        else entries.filter {
            it.title.contains(q, ignoreCase = true) ||
                it.description.contains(q, ignoreCase = true) ||
                it.body.contains(q, ignoreCase = true)
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Memory"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    HostTopBarIconButton(
                        icon = KettuIcon.Download,
                        contentDescription = KettuStrings.t("Scan & Import"),
                        onClick = { showImportSheet = true },
                    )
                    HostTopBarIconButton(
                        icon = KettuIcon.Plus,
                        enabled = overview?.enabled != false,
                        onClick = {
                            editingEntry = null
                            editorOpen = true
                        },
                    )
                }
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

            // 总开关与 Scan & Import 横幅
            overview?.let { ov ->
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Enable host memory"),
                            subtitle = KettuStrings.t("Share remembered preferences and project facts across agents"),
                            checked = ov.enabled,
                            onCheckedChange = { on ->
                                scope.launch {
                                    runCatching {
                                        host.client.setMemoryEnabled(on)
                                        reloadScope()
                                    }.onFailure { error = memoryErrorText(it) }
                                }
                            },
                        )
                        if (ov.importable > 0) {
                            Spacer(Modifier.height(10.dp))
                            HostBanner(
                                text = KettuStrings.tf("%lld memories found in other tools", ov.importable),
                                icon = KettuIcon.Sparkles,
                                tone = "info",
                                actionLabel = KettuStrings.t("Scan & Import"),
                                onAction = { showImportSheet = true },
                            )
                        }
                    }
                }

                // 作用域胶囊切换（Global + 各项目）
                item {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        MemoryScopeChip(
                            label = "${KettuStrings.t("Global")} (${ov.global.size})",
                            selected = currentScope is MemoryScope.Global,
                            onClick = { currentScope = MemoryScope.Global },
                        )
                        ov.projects.forEach { proj ->
                            MemoryScopeChip(
                                label = "${proj.displayName} (${proj.count})",
                                selected = (currentScope as? MemoryScope.Project)?.path == proj.path,
                                onClick = { currentScope = MemoryScope.Project(proj.path) },
                            )
                        }
                    }
                }
            }

            // 搜索框
            item {
                HostTextField(
                    value = search,
                    onValueChange = { search = it },
                    placeholder = KettuStrings.t("Search memories…"),
                )
            }

            if (loading && entries.isEmpty()) {
                item { HostLoadingCard(KettuStrings.t("Loading memories…")) }
            } else if (filtered.isEmpty()) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(
                            text = if (search.isBlank()) KettuStrings.t("No memories in this scope yet.")
                            else KettuStrings.t("No matching memories."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                items(filtered, key = { it.id }) { entry ->
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                editingEntry = entry
                                editorOpen = true
                            },
                    ) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = entry.title,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = formatRelativeMs(entry.updatedAt.takeIf { it > 0 } ?: entry.createdAt),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                        if (entry.description.isNotBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Text(
                                text = entry.description,
                                style = KettuType.facts,
                                color = colors.ink2,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        val srcAgent = entry.source.agentId
                        if (!srcAgent.isNullOrBlank()) {
                            Spacer(Modifier.height(6.dp))
                            KettuTag(
                                text = srcAgent,
                                color = colors.ink2,
                                background = colors.subtle,
                            )
                        }
                    }
                }
            }
        }
    }

    if (editorOpen) {
        MemoryEditorSheet(
            host = host,
            scope = currentScope,
            existing = editingEntry,
            onDismiss = { editorOpen = false },
            onSaved = {
                editorOpen = false
                app.showToast(KettuStrings.t("Memory saved"))
                scope.launch { reloadScope() }
            },
            onDeleted = {
                editorOpen = false
                app.showToast(KettuStrings.t("Memory deleted"))
                scope.launch { reloadScope() }
            },
            onMovedToGlobal = {
                editorOpen = false
                app.showToast(KettuStrings.t("Moved to Global memory"))
                currentScope = MemoryScope.Global
                scope.launch { reloadScope(MemoryScope.Global) }
            },
        )
    }

    if (showImportSheet) {
        MemoryImportSheet(
            host = host,
            onDismiss = { showImportSheet = false },
            onImported = { count ->
                showImportSheet = false
                app.showToast(KettuStrings.tf("Imported %lld memories", count))
                scope.launch { reloadScope() }
            },
        )
    }
}

@Composable
private fun MemoryScopeChip(label: String, selected: Boolean, onClick: () -> Unit) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(if (selected) colors.primaryBg else colors.card)
            .border(0.5.dp, if (selected) colors.control else colors.line, RoundedCornerShape(999.dp))
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp),
    ) {
        Text(
            text = label,
            style = KettuType.buttonSmall,
            color = if (selected) colors.primaryInk else colors.ink2,
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MemoryEditorSheet(
    host: HostModel,
    scope: MemoryScope,
    existing: MemoryEntry?,
    initialEditMode: Boolean = false,
    onDismiss: () -> Unit,
    onSaved: () -> Unit,
    onDeleted: () -> Unit,
    onMovedToGlobal: () -> Unit,
) {
    val colors = Palette.colors
    val coroutines = rememberCoroutineScope()
    var title by remember(existing?.id) { mutableStateOf(existing?.title.orEmpty()) }
    var description by remember(existing?.id) { mutableStateOf(existing?.description.orEmpty()) }
    var body by remember(existing?.id) { mutableStateOf(existing?.body.orEmpty()) }
    var previewMode by remember(existing?.id, initialEditMode) { mutableStateOf(existing != null && !initialEditMode) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmDelete by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = if (existing == null) KettuStrings.t("New memory") else KettuStrings.t("Memory"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                if (existing != null) {
                    KettuSegmentedControl(
                        options = listOf(true to KettuStrings.t("Read (preview)"), false to KettuStrings.t("Edit")),
                        selected = previewMode,
                        onSelect = { previewMode = it },
                        modifier = Modifier.width(150.dp),
                    )
                }
            }

            if (previewMode && existing != null) {
                Text(text = existing.title, style = KettuType.rowTitle, color = colors.ink)
                if (existing.description.isNotBlank()) {
                    Text(text = existing.description, style = KettuType.facts, color = colors.ink3)
                }
                HostCardDivider(startIndent = 0.dp)
                KettuMarkdown(markdown = existing.body.ifBlank { "_Empty_" }, modifier = Modifier.fillMaxWidth())
            } else {
                HostTextField(
                    value = title,
                    onValueChange = { if (it.length <= MemoryDraft.TITLE_CHARS) title = it },
                    placeholder = KettuStrings.t("Title (max 80 chars)"),
                )
                HostTextField(
                    value = description,
                    onValueChange = { if (it.length <= MemoryDraft.DESCRIPTION_CHARS) description = it },
                    placeholder = KettuStrings.t("One-line index description"),
                )
                HostTextField(
                    value = body,
                    onValueChange = { if (it.length <= MemoryDraft.BODY_CHARS) body = it },
                    placeholder = KettuStrings.t("Markdown details…"),
                    singleLine = false,
                    minLines = 5,
                    maxLines = 12,
                )
            }

            if (!error.isNullOrBlank()) {
                HostBanner(text = error!!, tone = "danger")
            }

            if (!previewMode) {
                KettuButton(
                    text = if (busy) KettuStrings.t("Saving…") else KettuStrings.t("Save memory"),
                    enabled = !busy && title.trim().isNotEmpty() && body.trim().isNotEmpty(),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        busy = true
                        error = null
                        coroutines.launch {
                            runCatching {
                                host.client.saveMemory(
                                    scope = scope,
                                    id = existing?.id,
                                    draft = MemoryDraft(
                                        title = title.trim(),
                                        description = description.trim(),
                                        body = body.trim(),
                                    ),
                                )
                            }.onSuccess { onSaved() }
                                .onFailure { error = memoryErrorText(it) }
                            busy = false
                        }
                    },
                )
            }

            if (existing != null) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (scope is MemoryScope.Project) {
                        KettuButton(
                            text = KettuStrings.t("Move to Global"),
                            style = KettuButtonStyle.Subtle,
                            modifier = Modifier.weight(1f),
                            enabled = !busy,
                            onClick = {
                                busy = true
                                coroutines.launch {
                                    runCatching { host.client.moveMemoryToGlobal(scope.path, existing.id) }
                                        .onSuccess { onMovedToGlobal() }
                                        .onFailure { error = memoryErrorText(it) }
                                    busy = false
                                }
                            },
                        )
                    }
                    KettuButton(
                        text = KettuStrings.t("Delete"),
                        icon = KettuIcon.Trash,
                        style = KettuButtonStyle.Danger,
                        modifier = Modifier.weight(1f),
                        enabled = !busy,
                        onClick = { confirmDelete = true },
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }

    if (confirmDelete && existing != null) {
        AlertDialog(
            onDismissRequest = { confirmDelete = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete this memory?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(existing.title, style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmDelete = false
                        busy = true
                        coroutines.launch {
                            runCatching { host.client.removeMemory(scope, existing.id) }
                                .onSuccess { onDeleted() }
                                .onFailure { error = memoryErrorText(it) }
                            busy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmDelete = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun MemoryImportSheet(
    host: HostModel,
    onDismiss: () -> Unit,
    onImported: (Int) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var scan by remember { mutableStateOf<MemoryImportScan?>(null) }
    var loading by remember { mutableStateOf(true) }
    var importing by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    val selectedSources = remember { mutableStateListOf<String>() }
    val globalKeys = remember { mutableStateListOf<String>() }

    LaunchedEffect(host.id) {
        loading = true
        runCatching {
            val res = host.client.memoryImportScan()
            scan = res
            selectedSources.clear()
            selectedSources.addAll(res.sources.map { it.id })
            globalKeys.clear()
            globalKeys.addAll(res.sources.flatMap { it.entries }.filter { it.aboutUser }.map { it.key })
        }.onFailure { error = memoryErrorText(it) }
        loading = false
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
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(text = KettuStrings.t("Scan & Import memories"), style = KettuType.navTitle, color = colors.ink)
            if (!error.isNullOrBlank()) HostBanner(text = error!!, tone = "danger")

            if (loading) {
                HostLoadingCard(KettuStrings.t("Scanning other agent tools…"))
            } else {
                val sources = scan?.sources.orEmpty()
                if (sources.isEmpty()) {
                    Text(
                        text = KettuStrings.t("No external memories found to import."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                } else {
                    sources.forEach { src ->
                        val picked = src.id in selectedSources
                        KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = "${src.displayAgentName} · ${src.displayProjectName}",
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.tf("%lld memories", src.entries.size),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                                KettuSwitch(
                                    checked = picked,
                                    onCheckedChange = { on ->
                                        if (on && src.id !in selectedSources) selectedSources.add(src.id)
                                        else if (!on) selectedSources.remove(src.id)
                                    },
                                )
                            }
                        }
                    }

                    KettuButton(
                        text = if (importing) KettuStrings.t("Importing…") else KettuStrings.t("Import selected"),
                        enabled = !importing && selectedSources.isNotEmpty(),
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            importing = true
                            error = null
                            scope.launch {
                                runCatching {
                                    val chosen = sources.filter { it.id in selectedSources }
                                    host.client.importMemory(chosen, globalKeys.toList())
                                }.onSuccess { res ->
                                    onImported(res.imported)
                                }.onFailure { error = memoryErrorText(it) }
                                importing = false
                            }
                        },
                    )
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

private fun memoryErrorText(error: Throwable): String = when (MemoryRefusal.fromError(error)) {
    MemoryRefusal.SECRET -> KettuStrings.t("Secrets or tokens cannot be saved in memory.")
    MemoryRefusal.FULL -> KettuStrings.t("Memory is full. Remove older entries first.")
    MemoryRefusal.CHANGED -> KettuStrings.t("This memory changed elsewhere. Reload and try again.")
    MemoryRefusal.OFF -> KettuStrings.t("Host memory is turned off.")
    MemoryRefusal.NOT_FOUND, MemoryRefusal.GONE -> KettuStrings.t("This memory no longer exists.")
    MemoryRefusal.CONFLICT -> KettuStrings.t("A memory with this title already exists.")
    MemoryRefusal.INVALID -> KettuStrings.t("Please check the title and body.")
    null -> error.message ?: KettuStrings.t("Memory operation failed")
}

// ============================================================================
// 1.6 Sharing 管理页（已分享 Artifact 链接管理、权限/访问码、Cloudflare 绑定）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostSharingPage(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val context = LocalContext.current

    var status by remember { mutableStateOf<SharingStatus?>(null) }
    var artifactMap by remember { mutableStateOf<Map<String, ArtifactSummary>>(emptyMap()) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    var cfToken by remember { mutableStateOf("") }
    var cfChoices by remember { mutableStateOf<List<CloudflareAccountChoice>>(emptyList()) }
    var confirmUnpublish by remember { mutableStateOf<PublishedArtifact?>(null) }
    var confirmRemoveCf by remember { mutableStateOf(false) }
    var confirmUrl by remember { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            host.refreshCloudEnabled()
            status = host.client.sharingStatus()
            artifactMap = runCatching { host.client.artifacts().associateBy { it.id } }.getOrDefault(emptyMap())
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load sharing status") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            when (val ev = HostAdminEvent.fromJson(obj)) {
                is HostAdminEvent.SharingChanged -> status = ev.status
                is HostAdminEvent.SettingsChanged -> host.applyCloudEnabled(ev.settings.cloudEnabled)
                else -> Unit
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Sharing"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = { scope.launch { reload() } },
                )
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

            if (loading && status == null) {
                item { HostLoadingCard(KettuStrings.t("Loading sharing status…")) }
            } else {
                val st = status
                val cloudEnabled = hostUi.cloudEnabled && (app.account.workspace == null || st?.kettu?.account != null)
                // Kettu Cloud sharing section (hidden when host cloud.enabled is false)
                if (cloudEnabled) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Kettu Cloud sharing"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            val acct = st?.kettu?.account
                            if (acct == null) {
                                Text(
                                    text = KettuStrings.t("Sign in to your Kettu account on this computer to publish shareable artifact links."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            } else {
                                Text(text = acct.email, style = KettuType.rowTitle, color = colors.ink)
                                st.kettu.storage?.let { storage ->
                                    Spacer(Modifier.height(6.dp))
                                    val ratio = if (storage.limit > 0) (storage.used / storage.limit).toFloat().coerceIn(0f, 1f) else 0f
                                    Text(
                                        text = "${formatByteSize(storage.used)} / ${formatByteSize(storage.limit)}",
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                    Spacer(Modifier.height(4.dp))
                                    Box(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .height(6.dp)
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(colors.line),
                                    ) {
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth(ratio)
                                                .height(6.dp)
                                                .clip(RoundedCornerShape(999.dp))
                                                .background(if (ratio > 0.9f) colors.dangerStrong else colors.control),
                                        )
                                    }
                                }
                                st.auto?.let { auto ->
                                    Spacer(Modifier.height(10.dp))
                                    HostCardDivider(startIndent = 0.dp)
                                    Spacer(Modifier.height(10.dp))
                                    HostSwitchRow(
                                        title = KettuStrings.t("Auto-publish new versions"),
                                        subtitle = KettuStrings.t("Automatically update shared links when artifacts change"),
                                        checked = auto.enabled,
                                        enabled = !busy,
                                        onCheckedChange = { on ->
                                            busy = true
                                            scope.launch {
                                                runCatching { status = host.client.setAutoPublish(on) }
                                                    .onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // 已分享的 Artifact 列表
                item {
                    val published = st?.published.orEmpty()
                    KettuSectionHeader(title = KettuStrings.t("Shared links"), count = published.size)
                    Spacer(Modifier.height(4.dp))
                    if (published.isEmpty()) {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.t("No shared artifacts yet."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            published.forEach { item ->
                                val title = artifactMap[item.id]?.title ?: item.id
                                val isKettuLockedByCloud = item.target == SharingTarget.KETTU && !cloudEnabled
                                val itemChangeable = !item.otherAccount && !isKettuLockedByCloud &&
                                    if (item.target == SharingTarget.KETTU) st?.kettu?.account != null else st?.cloudflare != null
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                text = title,
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                            Text(
                                                text = "${item.shortUrl} · v${item.version}",
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                        KettuTag(
                                            text = localizedShareAccess(item.access),
                                            color = colors.primaryInk,
                                            background = colors.primaryBg,
                                        )
                                    }

                                    if (isKettuLockedByCloud) {
                                        Spacer(Modifier.height(6.dp))
                                        Text(
                                            text = KettuStrings.tf(
                                                "Tutti cloud is off on %@, so pages on Tutti cannot be changed here.",
                                                hostUi.name,
                                            ),
                                            style = KettuType.tag,
                                            color = colors.ink3,
                                        )
                                    }

                                    if (itemChangeable && item.target == SharingTarget.KETTU) {
                                        Spacer(Modifier.height(10.dp))
                                        KettuSegmentedControl(
                                            options = listOf(
                                                ShareAccess.PUBLIC to KettuStrings.t("Public"),
                                                ShareAccess.CODE to KettuStrings.t("Code"),
                                                ShareAccess.PRIVATE to KettuStrings.t("Private"),
                                            ),
                                            selected = item.access,
                                            onSelect = { access ->
                                                scope.launch {
                                                    runCatching { status = host.client.setShareAccess(item.id, access) }
                                                        .onFailure { error = it.message }
                                                }
                                            },
                                            modifier = Modifier.fillMaxWidth(),
                                        )
                                    }

                                    if (item.access == ShareAccess.CODE && !item.code.isNullOrBlank()) {
                                        Spacer(Modifier.height(8.dp))
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(8.dp))
                                                .background(colors.subtle)
                                                .padding(horizontal = 10.dp, vertical = 6.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(
                                                text = KettuStrings.tf("Passcode: %@", item.code!!),
                                                style = KettuType.code,
                                                color = colors.ink,
                                            )
                                            if (itemChangeable) {
                                                KettuButton(
                                                    text = KettuStrings.t("New code"),
                                                    style = KettuButtonStyle.Ghost,
                                                    compact = true,
                                                    onClick = {
                                                        scope.launch {
                                                            runCatching { status = host.client.newShareCode(item.id) }
                                                                .onFailure { error = it.message }
                                                        }
                                                    },
                                                )
                                            }
                                        }
                                    }

                                    Spacer(Modifier.height(10.dp))
                                    Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                        KettuButton(
                                            text = KettuStrings.t("Copy"),
                                            icon = KettuIcon.Copy,
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            onClick = {
                                                clipboard.setText(AnnotatedString(item.url))
                                                app.showToast(KettuStrings.t("Link copied"))
                                            },
                                        )
                                        KettuButton(
                                            text = KettuStrings.t("Open"),
                                            icon = KettuIcon.External,
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            onClick = {
                                                scope.launch {
                                                    val url = if (item.target == SharingTarget.KETTU && itemChangeable) {
                                                        runCatching { host.client.openSharedLink(item.id) }.getOrDefault(item.url)
                                                    } else {
                                                        item.url
                                                    }
                                                    confirmUrl = url
                                                }
                                            },
                                        )
                                        Spacer(Modifier.weight(1f))
                                        KettuButton(
                                            text = KettuStrings.t("Unpublish"),
                                            style = KettuButtonStyle.Danger,
                                            compact = true,
                                            enabled = itemChangeable && host.isOnline,
                                            onClick = { confirmUnpublish = item },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // Cloudflare 自行托管发布配置
                item {
                    KettuSectionHeader(title = KettuStrings.t("Cloudflare Workers"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val cf = st?.cloudflare
                        if (cf != null) {
                            Text(text = "${cf.subdomain}.workers.dev", style = KettuType.rowTitle, color = colors.ink)
                            Text(
                                text = KettuStrings.tf("Account ID: %@", cf.accountId),
                                style = KettuType.code,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(10.dp))
                            KettuButton(
                                text = KettuStrings.t("Disconnect Cloudflare"),
                                style = KettuButtonStyle.Danger,
                                compact = true,
                                onClick = { confirmRemoveCf = true },
                            )
                        } else {
                            Text(
                                text = KettuStrings.t("Optionally connect your own Cloudflare API token to publish artifacts to your workers.dev domain."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(8.dp))
                            HostTextField(
                                value = cfToken,
                                onValueChange = { cfToken = it },
                                placeholder = KettuStrings.t("Cloudflare API token"),
                                mono = true,
                                secret = true,
                            )
                            Spacer(Modifier.height(8.dp))
                            KettuButton(
                                text = KettuStrings.t("Connect Cloudflare"),
                                enabled = !busy && isCloudflareToken(cfToken.trim()),
                                onClick = {
                                    busy = true
                                    error = null
                                    scope.launch {
                                        runCatching { host.client.connectCloudflare(cfToken.trim()) }
                                            .onSuccess { res ->
                                                when (res) {
                                                    is CloudflareConnection.Connected -> {
                                                        status = res.status
                                                        cfToken = ""
                                                        app.showToast(KettuStrings.t("Cloudflare connected"))
                                                    }
                                                    is CloudflareConnection.Choose -> cfChoices = res.accounts
                                                }
                                            }
                                            .onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                }
            }
        }
    }

    if (cfChoices.isNotEmpty()) {
        ModalBottomSheet(
            onDismissRequest = { cfChoices = emptyList() },
            containerColor = colors.desk,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(18.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(text = KettuStrings.t("Choose Cloudflare account"), style = KettuType.navTitle, color = colors.ink)
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    cfChoices.forEach { acc ->
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    cfChoices = emptyList()
                                    busy = true
                                    scope.launch {
                                        runCatching { host.client.connectCloudflare(cfToken.trim(), acc.id) }
                                            .onSuccess { res ->
                                                if (res is CloudflareConnection.Connected) {
                                                    status = res.status
                                                    cfToken = ""
                                                    app.showToast(KettuStrings.t("Cloudflare connected"))
                                                }
                                            }
                                            .onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                        ) {
                            Text(text = acc.name, style = KettuType.rowTitle, color = colors.ink)
                            acc.subdomain?.let { Text(text = "$it.workers.dev", style = KettuType.facts, color = colors.ink3) }
                        }
                    }
                }
            }
        }
    }

    confirmUnpublish?.let { item ->
        AlertDialog(
            onDismissRequest = { confirmUnpublish = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Unpublish link?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(item.shortUrl, style = KettuType.code, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmUnpublish = null
                        scope.launch {
                            runCatching { status = host.client.unpublish(item.id) }
                                .onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Unpublish"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmUnpublish = null }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmRemoveCf) {
        AlertDialog(
            onDismissRequest = { confirmRemoveCf = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Disconnect Cloudflare?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("Your Cloudflare API token will be removed from this computer."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemoveCf = false
                        scope.launch {
                            runCatching { status = host.client.removeCloudflare() }
                                .onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Disconnect"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemoveCf = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    confirmUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                confirmUrl = null
                openExternalUrl(context, url)
            },
            onDismiss = { confirmUrl = null },
        )
    }
}

// ============================================================================
// 1.7 Report Problem 管理页（诊断日志打包、文件清单预览、本地分享与提交）
// ============================================================================

@Composable
private fun HostReportProblemPage(
    app: AppModel,
    host: HostModel,
    recordedSpan: RecordedSpan? = null,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val appState by app.state.collectAsState()
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current

    val saveOnly = appState.localMode || !hostUi.cloudEnabled

    LaunchedEffect(host.id, host.isOnline) {
        if (host.isOnline) host.refreshCloudEnabled()
    }

    var description by remember { mutableStateOf("") }
    var range by remember(recordedSpan) {
        mutableStateOf<ReportRange>(
            recordedSpan?.let { ReportRange.Span(it.from, it.to) } ?: ReportRange.TODAY,
        )
    }
    var includeTitles by remember { mutableStateOf(false) }
    var includeMessages by remember { mutableStateOf(false) }
    var includeVerbose by remember(recordedSpan) { mutableStateOf(recordedSpan != null) }
    var includeDumps by remember { mutableStateOf(false) }

    var drafting by remember { mutableStateOf(false) }
    var building by remember { mutableStateOf(false) }
    var submitting by remember { mutableStateOf(false) }
    var built by remember { mutableStateOf<DeviceReport?>(null) }
    var submitted by remember { mutableStateOf<SubmittedReport?>(null) }
    var savedLocally by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var confirmUrl by remember { mutableStateOf<String?>(null) }

    val saveZipLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        val pkg = built ?: return@rememberLauncherForActivityResult
        if (uri == null) return@rememberLauncherForActivityResult
        runCatching {
            context.contentResolver.openOutputStream(uri)?.use { out ->
                out.write(pkg.zip)
            } ?: error(KettuStrings.t("Could not open destination file"))
            savedLocally = true
            app.showToast(KettuStrings.t("Saved locally"))
        }.onFailure { error = it.message }
    }

    fun shareZipLocally(report: DeviceReport) {
        runCatching {
            val outDir = File(context.cacheDir, "reports").apply { mkdirs() }
            val outFile = File(outDir, "kettu-report-${System.currentTimeMillis()}.zip")
            outFile.writeBytes(report.zip)
            val uri = FileProvider.getUriForFile(context, "cn.sparkon.tutti.fileprovider", outFile)
            val intent = Intent(Intent.ACTION_SEND).apply {
                type = "application/zip"
                putExtra(Intent.EXTRA_STREAM, uri)
                addFlags(Intent.FLAG_GRANT_READ_URI_PERMISSION)
            }
            context.startActivity(Intent.createChooser(intent, KettuStrings.t("Share diagnostic report")))
        }.onFailure { error = it.message }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Report a problem"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            // 提交成功回执卡
            submitted?.let { done ->
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.successEdge) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.CheckCircle, size = 24.dp, tint = colors.success)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = KettuStrings.t("Report submitted"), style = KettuType.rowTitle, color = colors.ink)
                                Text(text = done.id, style = KettuType.code.copy(fontWeight = FontWeight.SemiBold), color = colors.primaryInk)
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Copy ID"),
                                icon = KettuIcon.Copy,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = {
                                    clipboard.setText(AnnotatedString(done.id))
                                    app.showToast(KettuStrings.t("Report ID copied"))
                                },
                            )
                            KettuButton(
                                text = KettuStrings.t("Open GitHub Issue"),
                                icon = KettuIcon.Github,
                                compact = true,
                                onClick = {
                                    val encoded = Uri.encode("Report ID: ${done.id}\nVersion: ${done.version}\nSystem: ${done.system}\n\n$description")
                                    confirmUrl = "https://github.com/Atingaii/Tutti/issues/new?body=$encoded"
                                },
                            )
                        }
                    }
                }
            }

            // 问题描述 + AI 起草
            item {
                KettuSectionHeader(title = KettuStrings.t("What happened?"))
                Spacer(Modifier.height(4.dp))
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    HostTextField(
                        value = description,
                        onValueChange = {
                            description = it
                            built = null
                        },
                        placeholder = KettuStrings.t("Describe what went wrong and what you expected…"),
                        singleLine = false,
                        minLines = 4,
                        maxLines = 8,
                    )
                    Spacer(Modifier.height(10.dp))
                    KettuButton(
                        text = if (drafting) KettuStrings.t("Drafting…") else KettuStrings.t("Draft with agent"),
                        icon = KettuIcon.Sparkles,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = !drafting,
                        onClick = {
                            drafting = true
                            error = null
                            scope.launch {
                                runCatching {
                                    val lang = if (KettuStrings.isChinese()) "zh-CN" else "en"
                                    host.client.draftReport(ReportOrigin.HOST, null, null, null, lang)
                                }.onSuccess { res ->
                                    if (!res.draft.isNullOrBlank()) description = res.draft!!
                                }.onFailure { error = it.message }
                                drafting = false
                            }
                        },
                    )
                }
            }

            // 日志时间范围与附加项
            item {
                KettuSectionHeader(title = KettuStrings.t("Logs to include"))
                Spacer(Modifier.height(4.dp))
                KettuCard(modifier = Modifier.fillMaxWidth()) {
                    val rangeOptions: List<Pair<ReportRange, String>> = buildList {
                        if (recordedSpan != null) {
                            add(ReportRange.Span(recordedSpan.from, recordedSpan.to) to KettuStrings.t("The recording"))
                        }
                        add(ReportRange.HOUR to KettuStrings.t("Last hour"))
                        add(ReportRange.TODAY to KettuStrings.t("Today"))
                        add(ReportRange.TWO_DAYS to KettuStrings.t("2 days"))
                    }
                    KettuSegmentedControl(
                        options = rangeOptions,
                        selected = range,
                        onSelect = {
                            range = it
                            built = null
                        },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    val activeSpan = range as? ReportRange.Span
                    if (activeSpan != null) {
                        val timeLocale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
                        val timeFmt = remember(timeLocale) { DateFormat.getTimeInstance(DateFormat.SHORT, timeLocale) }
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = KettuStrings.tf(
                                "Recorded %@ – %@",
                                timeFmt.format(Date(activeSpan.from.toLong())),
                                timeFmt.format(Date(activeSpan.to.toLong())),
                            ),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    Spacer(Modifier.height(12.dp))
                    HostSwitchRow(
                        title = KettuStrings.t("Include session titles"),
                        checked = includeTitles,
                        onCheckedChange = { includeTitles = it; built = null },
                    )
                    Spacer(Modifier.height(8.dp))
                    HostSwitchRow(
                        title = KettuStrings.t("Include recent messages"),
                        checked = includeMessages,
                        onCheckedChange = { includeMessages = it; built = null },
                    )
                    Spacer(Modifier.height(8.dp))
                    HostSwitchRow(
                        title = KettuStrings.t("Verbose runtime logs"),
                        checked = includeVerbose,
                        onCheckedChange = { includeVerbose = it; built = null },
                    )
                    Spacer(Modifier.height(8.dp))
                    HostSwitchRow(
                        title = KettuStrings.t("Crash & state dumps"),
                        checked = includeDumps,
                        onCheckedChange = { includeDumps = it; built = null },
                    )
                }
            }

            // 打包与预览
            item {
                KettuButton(
                    text = if (building) KettuStrings.t("Building diagnostic package…") else KettuStrings.t("Build diagnostic package"),
                    icon = KettuIcon.Package,
                    enabled = !building && description.trim().isNotEmpty(),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        building = true
                        error = null
                        submitted = null
                        val extras = buildList {
                            if (includeTitles) add(ReportExtra.TITLES)
                            if (includeMessages) add(ReportExtra.MESSAGES)
                            if (includeVerbose) add(ReportExtra.VERBOSE)
                            if (includeDumps) add(ReportExtra.DUMPS)
                        }
                        scope.launch {
                            runCatching { host.client.buildReport(description.trim(), range, extras) }
                                .onSuccess { built = it }
                                .onFailure { error = formatProblemReportFailure(it, hostUi.name) }
                            building = false
                        }
                    },
                )
            }

            built?.let { pkg ->
                item {
                    KettuSectionHeader(
                        title = KettuStrings.tf("Package preview · %@", formatByteSize(pkg.size.toDouble())),
                        count = pkg.files.size,
                    )
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        pkg.files.forEachIndexed { idx, file ->
                            if (idx > 0) {
                                Spacer(Modifier.height(5.dp))
                                HostCardDivider(startIndent = 0.dp)
                                Spacer(Modifier.height(5.dp))
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = file.path,
                                    style = KettuType.code,
                                    color = colors.ink2,
                                    modifier = Modifier.weight(1f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = formatByteSize(file.size.toDouble()),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                            }
                        }
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = if (saveOnly) {
                                KettuStrings.tf(
                                    "%@ in all. Tutti cloud is off, so the report is only saved or shared locally.",
                                    formatByteSize(pkg.size.toDouble()),
                                )
                            } else {
                                KettuStrings.tf(
                                    "%@ in all. Sending uses %@'s Tutti account; sharing hands you the file.",
                                    formatByteSize(pkg.size.toDouble()),
                                    hostUi.name,
                                )
                            },
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                        if (savedLocally) {
                            Spacer(Modifier.height(8.dp))
                            HostBanner(
                                text = KettuStrings.t("Saved locally. Attach the saved file to an issue if you want to share it."),
                                tone = "ok",
                            )
                        }
                        Spacer(Modifier.height(12.dp))
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Share the file"),
                                icon = KettuIcon.Share,
                                style = KettuButtonStyle.Subtle,
                                modifier = Modifier.weight(1f),
                                onClick = { shareZipLocally(pkg) },
                            )
                            if (saveOnly) {
                                KettuButton(
                                    text = KettuStrings.t("Save locally"),
                                    icon = KettuIcon.Save,
                                    modifier = Modifier.weight(1f),
                                    onClick = { saveZipLauncher.launch("kettu-report.zip") },
                                )
                            } else {
                                KettuButton(
                                    text = if (submitting) KettuStrings.t("Submitting…") else KettuStrings.t("Send to Kettu"),
                                    icon = KettuIcon.Send,
                                    enabled = !submitting,
                                    modifier = Modifier.weight(1f),
                                    onClick = {
                                        submitting = true
                                        error = null
                                        scope.launch {
                                            runCatching { host.client.submitReport(pkg.ref) }
                                                .onSuccess {
                                                    submitted = it
                                                    app.showToast(KettuStrings.t("Report submitted"))
                                                }
                                                .onFailure { error = formatProblemReportFailure(it, hostUi.name) }
                                            submitting = false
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

    confirmUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                confirmUrl = null
                openExternalUrl(context, url)
            },
            onDismiss = { confirmUrl = null },
        )
    }
}

// ============================================================================
// 2. AgentDetailScreen：单个 Agent 完整配置页
// ============================================================================

@Composable
fun AgentDetailScreen(
    app: AppModel,
    host: HostModel,
    agentId: String,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val haptics = rememberKettuHaptics()
    // 邮箱复制完成态与重置协程任务
    var emailCopied by remember(agentId) { mutableStateOf(false) }
    var emailCopyJob by remember(agentId) { mutableStateOf<Job?>(null) }

    var agent by remember(host.id, agentId) { mutableStateOf<AgentStatus?>(hostUi.agents.firstOrNull { it.id == agentId }) }
    var settings by remember(host.id, agentId) { mutableStateOf<HostSettings?>(null) }
    var compact by remember(host.id, agentId) { mutableStateOf<AutoCompactSettings?>(null) }
    var claude by remember(host.id, agentId) { mutableStateOf<ClaudeSettings?>(null) }
    var loading by remember(host.id, agentId) { mutableStateOf(host.isOnline) }
    var busy by remember(host.id, agentId) { mutableStateOf(false) }
    var error by remember(host.id, agentId) { mutableStateOf<String?>(null) }

    // 表单草稿
    var nameDraft by remember(host.id, agentId) {
        mutableStateOf(hostUi.agents.firstOrNull { it.id == agentId }?.name.orEmpty())
    }
    var binaryDraft by remember(host.id, agentId) { mutableStateOf("") }
    var apiKeyInput by remember(host.id, agentId) { mutableStateOf("") }
    var apiBaseUrlInput by remember(host.id, agentId) { mutableStateOf("") }
    var apiModelInput by remember(host.id, agentId) { mutableStateOf("") }
    var compactAllDraft by remember(host.id, agentId) { mutableStateOf("") }
    var providerKeyTarget by remember(host.id, agentId) { mutableStateOf<AgentProvider?>(null) }
    var providerKeyDraft by remember(host.id, agentId) { mutableStateOf("") }

    // Dangerous action confirmation & mode picker state.
    var confirmLogout by remember(host.id, agentId) { mutableStateOf(false) }
    var confirmRemove by remember(host.id, agentId) { mutableStateOf(false) }
    var removeTrashDir by remember(host.id, agentId) { mutableStateOf(false) }
    var showModeSheet by remember(host.id, agentId) { mutableStateOf(false) }

    suspend fun reload() {
        val cached = host.state.value.agents.firstOrNull { it.id == agentId }
        // 主机离线时直接展示本地缓存只读视图，避免误弹网络失败红框。
        if (!host.isOnline) {
            agent = cached
            if (cached != null && nameDraft.isEmpty()) nameDraft = cached.name
            loading = false
            return
        }
        loading = true
        error = null
        runCatching {
            val list = host.client.agents()
            val found = list.firstOrNull { it.id == agentId }
            agent = found
            val cfg = runCatching { host.client.hostSettings() }.getOrNull()
            settings = cfg
            if (found != null) {
                nameDraft = found.name
                val hId = found.harnessId ?: found.id
                binaryDraft = found.binaryOverride ?: cfg?.agents?.get(hId)?.binaryPath.orEmpty()
                compact = runCatching { host.client.autoCompact(agentId) }.getOrNull()
                compactAllDraft = compact?.all?.toString().orEmpty()
                if (hId.contains("claude", ignoreCase = true)) {
                    claude = runCatching { host.client.claudeSettings(agentId) }.getOrNull()
                }
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load agent details") }
        loading = false
    }

    LaunchedEffect(host.id, agentId, host.isOnline) { reload() }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = agent?.name ?: agentId,
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = { scope.launch { reload() } },
                )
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

            if (loading && agent == null) {
                item { HostLoadingCard(KettuStrings.t("Loading agent configuration…")) }
            } else if (agent == null) {
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Text(text = KettuStrings.t("Agent not found on this computer."), style = KettuType.body, color = colors.ink3)
                    }
                }
            } else {
                val a = agent!!
                val harnessId = a.harnessId ?: a.id
                val isEnabled = a.disabled != true

                // 顶部概览与启用开关
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(44.dp)
                                    .clip(RoundedCornerShape(12.dp))
                                    .background(colors.subtle),
                                contentAlignment = Alignment.Center,
                            ) {
                                AgentMark(agentId = a.id, size = 26.dp)
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(text = a.name, style = KettuType.navTitle, color = colors.ink)
                                val meta = buildList {
                                    a.harnessName?.let { add(it) }
                                    a.version?.let { add("v$it") }
                                    add(localizedAgentState(a.state))
                                }.joinToString(" · ")
                                Text(text = meta, style = KettuType.facts, color = colors.ink3)
                            }
                            KettuSwitch(
                                checked = isEnabled,
                                enabled = host.isOnline && !busy,
                                onCheckedChange = { enable ->
                                    val curDisabled = settings?.disabledAgents.orEmpty().toMutableList()
                                    if (enable) curDisabled.remove(a.id)
                                    else if (a.id !in curDisabled) curDisabled.add(a.id)
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            settings = host.client.updateHostSettings(HostSettingsPatch().disabledAgents(curDisabled))
                                            host.refreshAll()
                                            reload()
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }

                        // 自定义名称与颜色标记
                        Spacer(Modifier.height(12.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(12.dp))
                        val cleanedName = normalizedAgentName(nameDraft)
                        val nameTooLong = isAgentNameTooLong(nameDraft)
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                        ) {
                            HostTextField(
                                value = nameDraft,
                                onValueChange = { nameDraft = it },
                                placeholder = KettuStrings.t("Agent display name"),
                                enabled = host.isOnline && !busy,
                                modifier = Modifier.weight(1f),
                            )
                            KettuButton(
                                text = KettuStrings.t("Save"),
                                compact = true,
                                enabled = host.isOnline && !busy && cleanedName != null && cleanedName != a.name,
                                onClick = {
                                    val nextName = cleanedName ?: return@KettuButton
                                    busy = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            host.client.renameAgent(a.id, nextName)
                                            app.showToast(KettuStrings.t("Renamed"))
                                            host.refreshAll()
                                            reload()
                                        }.onFailure { error = it.message ?: KettuStrings.t("Couldn't change it") }
                                        busy = false
                                    }
                                },
                            )
                        }
                        if (nameTooLong) {
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = KettuStrings.t("At most 40 characters."),
                                style = KettuType.facts,
                                color = colors.dangerStrong,
                            )
                        }

                        // 仅支持颜色标记的新增智能体（由宿主下发 color 字段）展示颜色点选择，避免默认智能体点击报错
                        if (!a.color.isNullOrBlank()) {
                            Spacer(Modifier.height(10.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(text = KettuStrings.t("Color accent"), style = KettuType.facts, color = colors.ink2)
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    AgentStatus.COLORS.forEach { colorName ->
                                        val dot = agentColorValue(colorName) ?: colors.control
                                        val picked = a.color == colorName
                                        Box(
                                            modifier = Modifier
                                                .size(24.dp)
                                                .clip(CircleShape)
                                                .background(dot)
                                                .border(
                                                    width = if (picked) 2.5.dp else 0.5.dp,
                                                    color = if (picked) colors.ink else Color.Transparent,
                                                    shape = CircleShape,
                                                )
                                                .clickable {
                                                    scope.launch {
                                                        runCatching {
                                                            host.client.setAgentColor(a.id, colorName)
                                                            reload()
                                                        }.onFailure { error = it.message }
                                                    }
                                                },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 二进制路径覆盖
                item {
                    KettuSectionHeader(title = KettuStrings.t("Executable path"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val detected = a.cli?.installed?.path ?: a.binaryCommand ?: a.program?.command
                        if (!detected.isNullOrBlank()) {
                            Text(
                                text = KettuStrings.tf("Detected: %@", detected),
                                style = KettuType.code,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(8.dp))
                        }
                        HostTextField(
                            value = binaryDraft,
                            onValueChange = { binaryDraft = it },
                            placeholder = KettuStrings.t("Custom binary path override"),
                            mono = true,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Save path"),
                                compact = true,
                                enabled = !busy && binaryDraft.trim().isNotEmpty(),
                                onClick = {
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            settings = host.client.setAgentBinary(harnessId, binaryDraft.trim())
                                            app.showToast(KettuStrings.t("Binary path updated"))
                                            reload()
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                            if (!a.binaryOverride.isNullOrBlank()) {
                                KettuButton(
                                    text = KettuStrings.t("Use detected"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                settings = host.client.updateHostSettings(HostSettingsPatch().foundProgram(harnessId))
                                                binaryDraft = ""
                                                reload()
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                            }
                        }
                    }
                }

                // 账号与 API Key
                item {
                    KettuSectionHeader(title = KettuStrings.t("Account & credentials"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = a.account?.label ?: KettuStrings.t("No account linked"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                val tier = a.account?.tier?.trim()?.takeIf { it.isNotEmpty() }
                                if (tier != null) {
                                    Text(text = tier, style = KettuType.facts, color = colors.ink3)
                                }
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                KettuButton(
                                    text = KettuStrings.t("Refresh"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                host.client.refreshAccount(a.id)
                                                reload()
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                                if (a.canLogout == true) {
                                    KettuButton(
                                        text = KettuStrings.t("Log out"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = { confirmLogout = true },
                                    )
                                }
                            }
                        }

                        // 账号邮箱行：点击整行复制到剪贴板并展示图标与 Toast 反馈
                        val accountEmail = a.account?.email?.trim()?.takeIf { it.isNotEmpty() }
                        if (accountEmail != null) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(6.dp))
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable {
                                        clipboard.setText(AnnotatedString(accountEmail))
                                        haptics.confirm()
                                        emailCopied = true
                                        emailCopyJob?.cancel()
                                        emailCopyJob = scope.launch {
                                            delay(1_500L)
                                            emailCopied = false
                                        }
                                        app.showToast(KettuStrings.t("Copied"))
                                    }
                                    .padding(vertical = 6.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Text(
                                    text = KettuStrings.t("Email"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Row(
                                    modifier = Modifier.weight(1f),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp, Alignment.End),
                                ) {
                                    Text(
                                        text = accountEmail,
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.MiddleEllipsis,
                                        textAlign = TextAlign.End,
                                        modifier = Modifier.weight(1f, fill = false),
                                    )
                                    KettuIconView(
                                        icon = if (emailCopied) KettuIcon.Check else KettuIcon.Copy,
                                        size = 14.dp,
                                        tint = if (emailCopied) colors.success else colors.ink3,
                                    )
                                }
                            }
                        }

                        // Plan usage limits (active windows for this agent)
                        if (a.limits.isNotEmpty()) {
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            Text(
                                text = KettuStrings.t("Plan limits"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            Spacer(Modifier.height(8.dp))
                            val sortedLimits = a.limits.sortedWith(
                                compareByDescending<PlanLimit> { it.state == PlanLimit.State.REACHED }
                                    .thenByDescending { it.usedPercent ?: -1.0 },
                            )
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                sortedLimits.forEach { limit ->
                                    val pct = (limit.usedPercent ?: 0.0).coerceIn(0.0, 100.0)
                                    val barColor = when (limit.state) {
                                        PlanLimit.State.REACHED -> colors.dangerStrong
                                        PlanLimit.State.WARNING -> colors.warning
                                        PlanLimit.State.OK -> colors.control
                                    }
                                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                            verticalAlignment = Alignment.CenterVertically,
                                        ) {
                                            Text(
                                                text = limit.label,
                                                style = KettuType.facts,
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            Text(
                                                text = if (limit.usedPercent != null) "${pct.roundToInt()}%" else limit.state.rawValue,
                                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                                color = if (limit.state == PlanLimit.State.OK) colors.ink2 else barColor,
                                            )
                                        }
                                        Box(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .height(6.dp)
                                                .clip(RoundedCornerShape(999.dp))
                                                .background(colors.line),
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .fillMaxWidth((pct / 100.0).toFloat().coerceIn(0f, 1f))
                                                    .height(6.dp)
                                                    .clip(RoundedCornerShape(999.dp))
                                                    .background(barColor),
                                            )
                                        }
                                        limit.resetsAt?.let { resetsAt ->
                                            val diffMs = (resetsAt - System.currentTimeMillis()).toLong()
                                            if (diffMs > 0L) {
                                                val hours = diffMs / 3_600_000L
                                                val mins = (diffMs % 3_600_000L) / 60_000L
                                                val resetText = if (hours >= 24L) {
                                                    KettuStrings.tf("Resets in %lldd %lldh", hours / 24L, hours % 24L)
                                                } else if (hours > 0L) {
                                                    KettuStrings.tf("Resets in %lldh %lldm", hours, mins)
                                                } else {
                                                    KettuStrings.tf("Resets in %lldm", mins.coerceAtLeast(1L))
                                                }
                                                Text(text = resetText, style = KettuType.tag, color = colors.ink3)
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 单供应商 API Key 表单
                        if (a.apiKey != null) {
                            Spacer(Modifier.height(12.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(12.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(text = KettuStrings.t("API key"), style = KettuType.rowTitle, color = colors.ink)
                                KettuTag(
                                    text = if (a.apiKey!!.set) KettuStrings.t("Configured") else KettuStrings.t("Not set"),
                                    color = if (a.apiKey!!.set) colors.success else colors.ink3,
                                    background = if (a.apiKey!!.set) colors.successTint else colors.subtle,
                                )
                            }
                            Spacer(Modifier.height(8.dp))
                            HostTextField(
                                value = apiKeyInput,
                                onValueChange = { apiKeyInput = it },
                                placeholder = KettuStrings.t("Paste new API key"),
                                mono = true,
                                secret = true,
                            )
                            Spacer(Modifier.height(6.dp))
                            HostTextField(
                                value = apiBaseUrlInput,
                                onValueChange = { apiBaseUrlInput = it },
                                placeholder = KettuStrings.t("Custom base URL (optional)"),
                                mono = true,
                            )
                            Spacer(Modifier.height(6.dp))
                            HostTextField(
                                value = apiModelInput,
                                onValueChange = { apiModelInput = it },
                                placeholder = KettuStrings.t("Default model override (optional)"),
                                mono = true,
                            )
                            Spacer(Modifier.height(8.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuButton(
                                    text = KettuStrings.t("Save key"),
                                    compact = true,
                                    enabled = !busy && apiKeyInput.trim().isNotEmpty(),
                                    onClick = {
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                host.client.setApiKey(
                                                    agentId = a.id,
                                                    key = apiKeyInput.trim(),
                                                    baseUrl = apiBaseUrlInput.trim().ifBlank { null },
                                                    model = apiModelInput.trim().ifBlank { null },
                                                )
                                                apiKeyInput = ""
                                                app.showToast(KettuStrings.t("API key saved"))
                                                reload()
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                                if (a.apiKey!!.set) {
                                    KettuButton(
                                        text = KettuStrings.t("Clear key"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = !busy,
                                        onClick = {
                                            busy = true
                                            scope.launch {
                                                runCatching {
                                                    host.client.clearApiKey(a.id)
                                                    reload()
                                                }.onFailure { error = it.message }
                                                busy = false
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }
                }

                // 多供应商凭据列表（例如 OpenCode）
                val providers = a.providers.orEmpty()
                if (providers.isNotEmpty()) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Providers"), count = providers.size)
                        Spacer(Modifier.height(4.dp))
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            providers.forEach { provider ->
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(text = provider.name, style = KettuType.rowTitle, color = colors.ink)
                                            provider.activeAccount?.let { active ->
                                                Text(text = active.label, style = KettuType.facts, color = colors.success)
                                            }
                                        }
                                        if (provider.takesKey) {
                                            KettuButton(
                                                text = KettuStrings.t("Set API key"),
                                                icon = KettuIcon.Key,
                                                style = KettuButtonStyle.Subtle,
                                                compact = true,
                                                onClick = {
                                                    providerKeyDraft = ""
                                                    providerKeyTarget = provider
                                                },
                                            )
                                        }
                                    }
                                    provider.accounts.orEmpty().forEach { cred ->
                                        Spacer(Modifier.height(8.dp))
                                        HostCardDivider(startIndent = 0.dp)
                                        Spacer(Modifier.height(8.dp))
                                        Row(
                                            modifier = Modifier.fillMaxWidth(),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            Column(modifier = Modifier.weight(1f)) {
                                                Text(text = cred.label, style = KettuType.facts, color = colors.ink)
                                                Text(text = localizedCredentialMethod(cred.method), style = KettuType.tag, color = colors.ink3)
                                            }
                                            if (cred.active == true) {
                                                KettuTag(text = KettuStrings.t("Active"), color = colors.success, background = colors.successTint)
                                            } else if (cred.id != null) {
                                                KettuButton(
                                                    text = KettuStrings.t("Use"),
                                                    style = KettuButtonStyle.Subtle,
                                                    compact = true,
                                                    onClick = {
                                                        scope.launch {
                                                            runCatching {
                                                                host.client.activateProvider(a.id, provider.id, cred.id!!)
                                                                reload()
                                                            }.onFailure { error = it.message }
                                                        }
                                                    },
                                                )
                                            }
                                            if (cred.id != null && cred.method != "env") {
                                                KettuButton(
                                                    text = KettuStrings.t("Log out"),
                                                    style = KettuButtonStyle.Ghost,
                                                    compact = true,
                                                    onClick = {
                                                        scope.launch {
                                                            runCatching {
                                                                host.client.logOutProvider(a.id, provider.id, cred.id!!)
                                                                reload()
                                                            }.onFailure { error = it.message }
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
                }

                // New sessions: default start mode & Kettu tools (1:1 parity with iOS AgentPage)
                val supportsStartMode = harnessId.contains("claude", ignoreCase = true) ||
                    harnessId.contains("codex", ignoreCase = true)
                val modeChoices: List<ConfigOption.Choice> = hostUi.agentOptions
                    .firstOrNull { it.agentId == a.id }
                    ?.config
                    ?.firstOrNull { it.category == ConfigOption.Category.MODE && it.isSelect }
                    ?.choices
                    .orEmpty()
                val storedStartMode = settings?.startModes?.get(a.id)
                val kettuOffList = settings?.mcp?.kettu?.off
                if (supportsStartMode || kettuOffList != null) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("New sessions"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            if (supportsStartMode) {
                                val modeLabel = if (storedStartMode == null) {
                                    KettuStrings.tf("Follow %@", a.harnessName ?: a.name)
                                } else {
                                    modeChoices.firstOrNull { it.value == storedStartMode }?.name ?: storedStartMode
                                }
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = host.isOnline && settings != null && !busy) {
                                            showModeSheet = true
                                        },
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = KettuStrings.t("Mode for new sessions"),
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = KettuStrings.t("The permission mode a new session starts in, whatever a project's own settings say."),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    Text(
                                        text = modeLabel,
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                }
                            }
                            if (kettuOffList != null) {
                                if (supportsStartMode) {
                                    Spacer(Modifier.height(10.dp))
                                    HostCardDivider(startIndent = 0.dp)
                                    Spacer(Modifier.height(10.dp))
                                }
                                HostSwitchRow(
                                    title = KettuStrings.t("Kettu tools"),
                                    subtitle = KettuStrings.t("Plans, artifacts and sessions in its new sessions"),
                                    checked = a.id !in kettuOffList,
                                    enabled = host.isOnline && !busy,
                                    onCheckedChange = { on ->
                                        val nextOff = if (on) kettuOffList.filter { it != a.id } else (kettuOffList + a.id).distinct()
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                settings = host.client.updateHostSettings(HostSettingsPatch().kettuServerOff(nextOff))
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                            }
                        }
                    }
                }

                // 自动压缩设置（AutoCompactSettings）
                compact?.let { ac ->
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Auto-compact"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.tf("Unit: %@ (range %lld–%lld)", localizedCompactUnit(ac.unit), ac.min, ac.max),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(8.dp))
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                HostTextField(
                                    value = compactAllDraft,
                                    onValueChange = { compactAllDraft = it.filter { ch -> ch.isDigit() } },
                                    placeholder = KettuStrings.t("Default threshold (blank = agent default)"),
                                    mono = true,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Save"),
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        val num = compactAllDraft.toIntOrNull()
                                        if (num != null && !ac.takes(num)) {
                                            error = KettuStrings.tf("Value must be between %lld and %lld", ac.min, ac.max)
                                            return@KettuButton
                                        }
                                        busy = true
                                        scope.launch {
                                            runCatching {
                                                host.client.setAutoCompact(a.id, model = null, value = num)
                                                app.showToast(KettuStrings.t("Auto-compact saved"))
                                                reload()
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                            }
                            if (ac.all != null) {
                                Spacer(Modifier.height(6.dp))
                                KettuButton(
                                    text = KettuStrings.t("Reset to default"),
                                    style = KettuButtonStyle.Ghost,
                                    compact = true,
                                    onClick = {
                                        scope.launch {
                                            runCatching {
                                                host.client.setAutoCompact(a.id, model = null, value = null)
                                                reload()
                                            }.onFailure { error = it.message }
                                        }
                                    },
                                )
                            }
                        }
                    }
                }

                // Claude Code 专属设置
                claude?.let { cs ->
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Claude Code settings"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Prompt cache TTL"), style = KettuType.facts, color = colors.ink2)
                            Spacer(Modifier.height(6.dp))
                            KettuSegmentedControl(
                                options = listOf(
                                    "" to KettuStrings.t("Default"),
                                    "5m" to KettuStrings.t("5m"),
                                    "1h" to KettuStrings.t("1h"),
                                ),
                                selected = cs.promptCacheTtl.orEmpty(),
                                onSelect = { ttl ->
                                    scope.launch {
                                        runCatching {
                                            host.client.setClaudeSetting(
                                                a.id,
                                                ClaudeSettingChange.PromptCacheTtl(ttl.ifBlank { null }),
                                            )
                                            reload()
                                        }.onFailure { error = it.message }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )

                            Spacer(Modifier.height(12.dp))
                            Text(text = KettuStrings.t("Auto-compact window"), style = KettuType.facts, color = colors.ink2)
                            Spacer(Modifier.height(6.dp))
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                val choices: List<Int?> = listOf(null) + ClaudeSettings.windowSteps
                                choices.forEach { step ->
                                    val selected = cs.defaultWindow == step
                                    val label = if (step == null) KettuStrings.t("Auto") else "${step / 1000}K"
                                    Box(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(if (selected) colors.primaryBg else colors.subtle)
                                            .border(0.5.dp, if (selected) colors.control else colors.line, RoundedCornerShape(8.dp))
                                            .clickable {
                                                scope.launch {
                                                    runCatching {
                                                        host.client.setClaudeSetting(
                                                            a.id,
                                                            ClaudeSettingChange.AutoCompactWindow(model = null, tokens = step),
                                                        )
                                                        reload()
                                                    }.onFailure { error = it.message }
                                                }
                                            }
                                            .padding(horizontal = 10.dp, vertical = 6.dp),
                                    ) {
                                        Text(
                                            text = label,
                                            style = KettuType.buttonSmall,
                                            color = if (selected) colors.primaryInk else colors.ink2,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 卸载或删除额外添加的 Agent
                item {
                    KettuSectionHeader(title = KettuStrings.t("Danger zone"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                        val isAdded = a.isDefault == false
                        KettuButton(
                            text = if (isAdded) KettuStrings.t("Remove added agent") else KettuStrings.t("Uninstall harness"),
                            icon = KettuIcon.Trash,
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy,
                            onClick = {
                                removeTrashDir = false
                                confirmRemove = true
                            },
                        )
                    }
                }
            }
        }
    }

    // Mode for new sessions picker sheet.
    if (showModeSheet && agent != null) {
        val a = agent!!
        val modeChoices: List<ConfigOption.Choice> = hostUi.agentOptions
            .firstOrNull { it.agentId == a.id }
            ?.config
            ?.firstOrNull { it.category == ConfigOption.Category.MODE && it.isSelect }
            ?.choices
            .orEmpty()
        val currentMode = settings?.startModes?.get(a.id)
        AlertDialog(
            onDismissRequest = { showModeSheet = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Mode for new sessions"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    val entries: List<Pair<String?, String>> = listOf(
                        null to KettuStrings.tf("Follow %@", a.harnessName ?: a.name),
                    ) + modeChoices.map { it.value to it.name }
                    entries.forEach { (value, label) ->
                        val picked = currentMode == value
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (picked) colors.primaryBg else Color.Transparent)
                                .clickable {
                                    showModeSheet = false
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            settings = host.client.updateHostSettings(HostSettingsPatch().startMode(a.id, value))
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                }
                                .padding(horizontal = 10.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = label,
                                style = KettuType.rowTitle,
                                color = if (picked) colors.primaryInk else colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            if (picked) {
                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showModeSheet = false }) {
                    Text(KettuStrings.t("Close"), color = colors.ink2)
                }
            },
        )
    }

    // 供应商设置 API Key 弹窗
    providerKeyTarget?.let { prov ->
        AlertDialog(
            onDismissRequest = { providerKeyTarget = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Set API key for %@", prov.name), style = KettuType.navTitle, color = colors.ink) },
            text = {
                HostTextField(
                    value = providerKeyDraft,
                    onValueChange = { providerKeyDraft = it },
                    placeholder = KettuStrings.t("Paste API key"),
                    mono = true,
                    secret = true,
                )
            },
            confirmButton = {
                TextButton(
                    enabled = providerKeyDraft.trim().isNotEmpty(),
                    onClick = {
                        val key = providerKeyDraft.trim()
                        providerKeyTarget = null
                        scope.launch {
                            runCatching {
                                host.client.setProviderKey(agentId, prov.id, key)
                                app.showToast(KettuStrings.t("Provider key saved"))
                                reload()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Save"), color = colors.control) }
            },
            dismissButton = {
                TextButton(onClick = { providerKeyTarget = null }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmLogout) {
        AlertDialog(
            onDismissRequest = { confirmLogout = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Log out of this agent?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("You will need to sign in again before starting new sessions with it."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmLogout = false
                        scope.launch {
                            runCatching {
                                host.client.logOut(agentId)
                                reload()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Log out"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmLogout = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmRemove && agent != null) {
        val a = agent!!
        val isAdded = a.isDefault == false
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = if (isAdded) KettuStrings.tf("Remove %@?", a.name) else KettuStrings.tf("Uninstall %@?", a.name),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    Text(
                        text = KettuStrings.t("Existing session history stays intact, but this agent will no longer be available."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    if ((isAdded && a.configDir?.created == true) || (!isAdded && !a.uninstallCommand.isNullOrBlank())) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = if (isAdded) KettuStrings.t("Move config folder to Trash") else KettuStrings.t("Also uninstall CLI program"),
                                style = KettuType.facts,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            KettuSwitch(checked = removeTrashDir, onCheckedChange = { removeTrashDir = it })
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val flag = removeTrashDir
                        confirmRemove = false
                        busy = true
                        scope.launch {
                            runCatching {
                                if (isAdded) host.client.removeAgent(a.id, trash = flag)
                                else host.client.uninstallHarness(a.id, removeProgram = flag)
                                host.refreshAll()
                                app.showToast(KettuStrings.t("Removed"))
                                onBack()
                            }.onFailure { error = it.message }
                            busy = false
                        }
                    },
                ) { Text(KettuStrings.t("Confirm"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

// ============================================================================
// 3. HostSettingsScreen：主机端核心设置页（实时持久化修改）
// ============================================================================

@Composable
fun HostSettingsScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var settings by remember { mutableStateOf<HostSettings?>(null) }
    var details by remember { mutableStateOf<HostDetails?>(hostUi.hostDetails) }
    var diagnostics by remember { mutableStateOf<HostDiagnosticsStatus?>(hostUi.diagnosticsStatus) }
    var lightAgents by remember { mutableStateOf<List<LightAgent>>(emptyList()) }
    var workflowCfg by remember { mutableStateOf<WorkflowSettings?>(null) }
    var usageCfg by remember { mutableStateOf<UsageStatus?>(null) }
    var gitTools by remember { mutableStateOf<GitTools?>(null) }
    var memoryOv by remember { mutableStateOf<MemoryOverview?>(null) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    // 可编辑文本草稿
    var shellDraft by remember { mutableStateOf("") }
    var worktreeRootDraft by remember { mutableStateOf("") }
    var proxyUrlDraft by remember { mutableStateOf("") }
    var noProxyDraft by remember { mutableStateOf("") }
    var pinnedAgentId by remember { mutableStateOf("") }
    var pinnedModel by remember { mutableStateOf("") }

    // 危险确认弹窗
    var confirmClearUsage by remember { mutableStateOf(false) }
    var confirmRemoveAllSessions by remember { mutableStateOf(false) }
    var showDefaultAgentDialog by remember { mutableStateOf(false) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            val cfg = host.client.hostSettings()
            settings = cfg
            host.applyCloudEnabled(cfg.cloudEnabled)
            shellDraft = cfg.terminal.shellPath.orEmpty()
            worktreeRootDraft = cfg.git.worktreeRoot.orEmpty()
            (cfg.proxy as? HostSettings.Proxy.Custom)?.let {
                proxyUrlDraft = it.url
                noProxyDraft = it.noProxy
            }
            (cfg.general.lightModel as? HostSettings.LightModel.Pinned)?.let {
                pinnedAgentId = it.agentId
                pinnedModel = it.model
            }
            val fetchedDetails = runCatching { host.client.hostDetails() }.getOrNull()
            if (fetchedDetails != null) details = fetchedDetails
            if (fetchedDetails?.diagnostics != false) {
                runCatching { host.client.diagnosticsStatus() }.getOrNull()?.let { st ->
                    diagnostics = st
                    host.applyDiagnosticsStatus(st)
                }
            }
            lightAgents = runCatching { host.client.lightAgents() }.getOrDefault(emptyList())
            workflowCfg = runCatching { host.client.workflowSettings() }.getOrNull()
            usageCfg = runCatching { host.client.usageStatus() }.getOrNull()
            gitTools = runCatching { host.client.gitTools() }.getOrNull()
            memoryOv = runCatching { host.client.memoryOverview() }.getOrNull()
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load host settings") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    LaunchedEffect(host.id) {
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            when (val ev = HostAdminEvent.fromJson(obj)) {
                is HostAdminEvent.SettingsChanged -> {
                    settings = ev.settings
                    host.applyCloudEnabled(ev.settings.cloudEnabled)
                }
                is HostAdminEvent.DiagnosticsChanged -> {
                    diagnostics = ev.status
                    host.applyDiagnosticsStatus(ev.status)
                }
                else -> Unit
            }
        }
    }

    fun savePatch(patch: HostSettingsPatch, toast: String? = null) {
        busy = true
        error = null
        scope.launch {
            runCatching {
                settings = host.client.updateHostSettings(patch)
                if (toast != null) app.showToast(toast)
            }.onFailure { error = it.message ?: KettuStrings.t("Could not save setting") }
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
            title = KettuStrings.t("Host settings"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = { scope.launch { reload() } },
                )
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

            if (loading && settings == null) {
                item { HostLoadingCard(KettuStrings.t("Loading host settings…")) }
            } else if (settings != null) {
                val cfg = settings!!

                // 1. 常规（默认智能体、会话标题、建议下一条、轻量模型、空闲释放）
                item {
                    KettuSectionHeader(title = KettuStrings.t("General"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val setUpAgents = remember(hostUi.agents) {
                            hostUi.agents.filter { it.disabled != true && it.listedInstalled }
                        }
                        if (setUpAgents.isNotEmpty()) {
                            val selectedAgent = setUpAgents.firstOrNull { it.id == cfg.general.defaultAgent }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !busy) { showDefaultAgentDialog = true },
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = KettuStrings.t("Default agent"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.tf("Pre-selected when starting a new session on %@.", hostUi.name),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                                Text(
                                    text = selectedAgent?.name ?: KettuStrings.t("Ask each time"),
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                            }
                            Spacer(Modifier.height(12.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(12.dp))
                        }

                        HostSwitchRow(
                            title = KettuStrings.t("Auto-generate session titles"),
                            subtitle = KettuStrings.t("Use a fast background model to name new sessions"),
                            checked = cfg.general.sessionTitles,
                            enabled = !busy,
                            onCheckedChange = { savePatch(HostSettingsPatch().sessionTitles(it)) },
                        )

                        cfg.general.promptSuggestions?.let { suggestOn ->
                            Spacer(Modifier.height(12.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(12.dp))
                            HostSwitchRow(
                                title = KettuStrings.t("Suggest the next message"),
                                subtitle = KettuStrings.t(
                                    "After a turn, the empty box shows what you might say next. Tap the end button or swipe right to use it; press Tab on a hardware keyboard.",
                                ),
                                checked = suggestOn,
                                enabled = !busy,
                                onCheckedChange = { savePatch(HostSettingsPatch().promptSuggestions(it)) },
                            )
                        }

                        cfg.general.lightModel?.let { lm ->
                            Spacer(Modifier.height(12.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(12.dp))
                            Text(text = KettuStrings.t("Light tasks model"), style = KettuType.facts, color = colors.ink2)
                            Spacer(Modifier.height(6.dp))
                            val lmMode = when (lm) {
                                HostSettings.LightModel.Small -> "small"
                                HostSettings.LightModel.Session -> "session"
                                is HostSettings.LightModel.Pinned -> "pinned"
                                is HostSettings.LightModel.Other -> lm.mode
                            }
                            KettuSegmentedControl(
                                options = listOf(
                                    "small" to KettuStrings.t("Small model"),
                                    "session" to KettuStrings.t("Session"),
                                    "pinned" to KettuStrings.t("Pinned model"),
                                ),
                                selected = lmMode,
                                onSelect = { picked ->
                                    when (picked) {
                                        "small" -> savePatch(HostSettingsPatch().lightModel(HostSettings.LightModel.Small))
                                        "session" -> savePatch(HostSettingsPatch().lightModel(HostSettings.LightModel.Session))
                                        "pinned" -> {
                                            val defaultAgent = pinnedAgentId.ifBlank { lightAgents.firstOrNull()?.agentId ?: "claude-code" }
                                            pinnedAgentId = defaultAgent
                                            if (pinnedModel.isNotBlank()) {
                                                savePatch(HostSettingsPatch().lightModel(HostSettings.LightModel.Pinned(defaultAgent, pinnedModel)))
                                            } else {
                                                settings = cfg.copy(
                                                    general = cfg.general.copy(
                                                        lightModel = HostSettings.LightModel.Pinned(defaultAgent, ""),
                                                    ),
                                                )
                                            }
                                        }
                                    }
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            if (lmMode == "pinned") {
                                Spacer(Modifier.height(8.dp))
                                if (lightAgents.isNotEmpty()) {
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .horizontalScroll(rememberScrollState()),
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        lightAgents.forEach { la ->
                                            MemoryScopeChip(
                                                label = la.name,
                                                selected = pinnedAgentId == la.agentId,
                                                onClick = { pinnedAgentId = la.agentId },
                                            )
                                        }
                                    }
                                    Spacer(Modifier.height(6.dp))
                                }
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    HostTextField(
                                        value = pinnedModel,
                                        onValueChange = { pinnedModel = it },
                                        placeholder = KettuStrings.t("Model ID (e.g. claude-haiku-4-5)"),
                                        mono = true,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Save"),
                                        compact = true,
                                        enabled = !busy && pinnedAgentId.isNotBlank() && pinnedModel.trim().isNotEmpty(),
                                        onClick = {
                                            savePatch(
                                                HostSettingsPatch().lightModel(
                                                    HostSettings.LightModel.Pinned(pinnedAgentId, pinnedModel.trim()),
                                                ),
                                                toast = KettuStrings.t("Saved"),
                                            )
                                        },
                                    )
                                }
                            }
                        }

                        // 空闲会话进程回收策略
                        cfg.idleSessions?.let { idle ->
                            Spacer(Modifier.height(12.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(12.dp))
                            Text(text = KettuStrings.t("Release idle sessions"), style = KettuType.facts, color = colors.ink2)
                            Spacer(Modifier.height(6.dp))
                            KettuSegmentedControl(
                                options = listOf(
                                    "auto" to KettuStrings.t("Auto"),
                                    "custom" to KettuStrings.t("Custom"),
                                    "never" to KettuStrings.t("Never"),
                                ),
                                selected = idle.release,
                                onSelect = { mode ->
                                    savePatch(HostSettingsPatch().idleSessions(idle.copy(release = mode)))
                                },
                                modifier = Modifier.fillMaxWidth(),
                            )
                            if (idle.release == "custom") {
                                Spacer(Modifier.height(8.dp))
                                Text(
                                    text = KettuStrings.tf("Out of view: %lldm · In view: %lldm", idle.outOfView, idle.inView),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                Spacer(Modifier.height(6.dp))
                                Row(
                                    modifier = Modifier.horizontalScroll(rememberScrollState()),
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    HostSettings.IdleSessions.outOfViewMinutes.forEach { m ->
                                        MemoryScopeChip(
                                            label = KettuStrings.tf("%lldm", m),
                                            selected = idle.outOfView == m,
                                            onClick = { savePatch(HostSettingsPatch().idleSessions(idle.copy(outOfView = m))) },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 2. 终端 Shell 路径
                item {
                    KettuSectionHeader(title = KettuStrings.t("Terminal"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostTextField(
                            value = shellDraft,
                            onValueChange = { shellDraft = it },
                            placeholder = KettuStrings.t("System default shell (e.g. /bin/zsh)"),
                            mono = true,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Save shell"),
                                compact = true,
                                enabled = !busy && shellDraft.trim().isNotEmpty(),
                                onClick = {
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            settings = host.client.setShellPath(shellDraft.trim())
                                            app.showToast(KettuStrings.t("Shell path updated"))
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                            if (!cfg.terminal.shellPath.isNullOrBlank()) {
                                KettuButton(
                                    text = KettuStrings.t("Use default"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = !busy,
                                    onClick = {
                                        shellDraft = ""
                                        savePatch(HostSettingsPatch().defaultShell(), toast = KettuStrings.t("Restored default shell"))
                                    },
                                )
                            }
                        }
                    }
                }

                // 3. 云、代理与远程
                item {
                    KettuSectionHeader(title = KettuStrings.t("Cloud, network & remote"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        val isCustomProxy = cfg.proxy is HostSettings.Proxy.Custom
                        Text(text = KettuStrings.t("HTTP proxy"), style = KettuType.facts, color = colors.ink2)
                        Spacer(Modifier.height(6.dp))
                        KettuSegmentedControl(
                            options = listOf(false to KettuStrings.t("Environment"), true to KettuStrings.t("Custom")),
                            selected = isCustomProxy,
                            onSelect = { custom ->
                                if (!custom) {
                                    savePatch(HostSettingsPatch().proxy(HostSettings.Proxy.Environment))
                                } else {
                                    settings = cfg.copy(proxy = HostSettings.Proxy.Custom(proxyUrlDraft, noProxyDraft))
                                }
                            },
                            modifier = Modifier.fillMaxWidth(),
                        )
                        if (isCustomProxy) {
                            Spacer(Modifier.height(8.dp))
                            HostTextField(
                                value = proxyUrlDraft,
                                onValueChange = { proxyUrlDraft = it },
                                placeholder = "http://127.0.0.1:7890",
                                mono = true,
                            )
                            Spacer(Modifier.height(6.dp))
                            HostTextField(
                                value = noProxyDraft,
                                onValueChange = { noProxyDraft = it },
                                placeholder = KettuStrings.t("NO_PROXY hosts (comma-separated)"),
                                mono = true,
                            )
                            Spacer(Modifier.height(8.dp))
                            KettuButton(
                                text = KettuStrings.t("Save proxy"),
                                compact = true,
                                enabled = !busy && proxyUrlDraft.trim().isNotEmpty(),
                                onClick = {
                                    savePatch(
                                        HostSettingsPatch().proxy(HostSettings.Proxy.Custom(proxyUrlDraft.trim(), noProxyDraft.trim())),
                                        toast = KettuStrings.t("Proxy saved"),
                                    )
                                },
                            )
                        }
                    }
                    Spacer(Modifier.height(8.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                        if (app.account.workspace == null || hostUi.accountId == null) {
                            HostNavRow(
                                title = if (KettuStrings.isChinese()) "远程与中继" else "Remote & Relay",
                                icon = KettuIcon.Relay,
                                onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.RemoteAccess)) },
                            )
                            HostCardDivider()
                            HostNavRow(
                                title = if (KettuStrings.isChinese()) "云与同步" else "Cloud & Sync",
                                icon = KettuIcon.Cloud,
                                onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.CloudSync)) },
                            )
                            HostCardDivider()
                        }
                        HostNavRow(
                            title = KettuStrings.t("Sharing"),
                            icon = KettuIcon.Share,
                            onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Sharing)) },
                        )
                        HostCardDivider()
                        HostNavRow(
                            title = KettuStrings.t("Computer use"),
                            icon = KettuIcon.Cursor,
                            value = if (cfg.effectiveComputerUse.enabled) KettuStrings.t("On") else KettuStrings.t("Off"),
                            onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.ComputerUse)) },
                        )
                    }
                }

                // 4. 记忆开关与入口
                memoryOv?.let { ov ->
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Memory"))
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            Box(modifier = Modifier.padding(14.dp)) {
                                HostSwitchRow(
                                    title = KettuStrings.t("Enable host memory"),
                                    checked = ov.enabled,
                                    onCheckedChange = { on ->
                                        scope.launch {
                                            runCatching {
                                                host.client.setMemoryEnabled(on)
                                                memoryOv = host.client.memoryOverview()
                                            }.onFailure { error = it.message }
                                        }
                                    },
                                )
                            }
                            HostCardDivider()
                            HostNavRow(
                                title = KettuStrings.t("Browse & import memories"),
                                icon = KettuIcon.Brain,
                                value = "${ov.global.size + ov.projects.sumOf { it.count }}",
                                onClick = { onNavigate(AppRoute.HostManage(host.id, HostManagePage.Memory)) },
                            )
                        }
                    }
                }

                // 5. 用量采集、同步、重导入与清空
                item {
                    KettuSectionHeader(title = KettuStrings.t("Usage tracking"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Read agent logs from computer"),
                            subtitle = KettuStrings.t("Include terminal & external sessions in Usage stats"),
                            checked = cfg.usage.fromComputer,
                            enabled = !busy,
                            onCheckedChange = { savePatch(HostSettingsPatch().usageFromComputer(it)) },
                        )
                        usageCfg?.let { st ->
                            Spacer(Modifier.height(8.dp))
                            val syncedText = st.syncedAt?.let { KettuStrings.tf("Last synced %@", formatRelativeMs(it)) }
                                ?: KettuStrings.t("Not synced yet")
                            Text(text = syncedText, style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.height(8.dp))
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                KettuButton(
                                    text = KettuStrings.t("Sync now"),
                                    icon = KettuIcon.Refresh,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        scope.launch {
                                            runCatching {
                                                host.client.syncUsage()
                                                app.showToast(KettuStrings.t("Usage sync started"))
                                                usageCfg = runCatching { host.client.usageStatus() }.getOrNull()
                                            }.onFailure { error = it.message }
                                        }
                                    },
                                )
                                KettuButton(
                                    text = KettuStrings.t("Clear usage"),
                                    style = KettuButtonStyle.Danger,
                                    compact = true,
                                    onClick = { confirmClearUsage = true },
                                )
                            }
                            if (st.logs.isNotEmpty()) {
                                Spacer(Modifier.height(10.dp))
                                HostCardDivider(startIndent = 0.dp)
                                Spacer(Modifier.height(8.dp))
                                st.logs.forEach { log ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(text = log.agentId, style = KettuType.facts, color = colors.ink)
                                            Text(
                                                text = KettuStrings.tf("%lld records", log.rows),
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                            )
                                        }
                                        KettuButton(
                                            text = KettuStrings.t("Reimport"),
                                            style = KettuButtonStyle.Ghost,
                                            compact = true,
                                            onClick = {
                                                scope.launch {
                                                    runCatching {
                                                        host.client.reimportUsage(log.agentId)
                                                        app.showToast(KettuStrings.t("Reimporting logs…"))
                                                    }.onFailure { error = it.message }
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                // 6. Workflow 自动建议与并发上限
                item {
                    KettuSectionHeader(title = KettuStrings.t("Workflows"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        workflowCfg?.let { wf ->
                            HostSwitchRow(
                                title = KettuStrings.t("Suggest workflows automatically"),
                                subtitle = KettuStrings.t("Allow agents to propose multi-step workflows for large tasks"),
                                checked = wf.suggest,
                                enabled = !busy,
                                onCheckedChange = { on ->
                                    scope.launch {
                                        runCatching {
                                            workflowCfg = host.client.setWorkflowSettings(suggest = on)
                                        }.onFailure { error = it.message }
                                    }
                                },
                            )
                            if (wf.agents.isNotEmpty()) {
                                Spacer(Modifier.height(10.dp))
                                HostCardDivider(startIndent = 0.dp)
                                Spacer(Modifier.height(8.dp))
                                Text(text = KettuStrings.t("Auto-pick eligible agents"), style = KettuType.facts, color = colors.ink3)
                                Spacer(Modifier.height(6.dp))
                                wf.agents.forEach { ag ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(vertical = 4.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(text = ag.agentId, style = KettuType.facts, color = colors.ink)
                                        KettuSwitch(
                                            checked = ag.allowed,
                                            onCheckedChange = { on ->
                                                scope.launch {
                                                    runCatching {
                                                        workflowCfg = host.client.setWorkflowSettings(
                                                            autoPick = mapOf(ag.agentId to on),
                                                        )
                                                    }.onFailure { error = it.message }
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                        cfg.workflow?.let { wfLimit ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            Text(
                                text = KettuStrings.tf("Max parallel working steps: %lld", wfLimit.maxWorkingSteps),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            Spacer(Modifier.height(6.dp))
                            Row(
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                HostSettings.Workflow.workingStepLimits.forEach { n ->
                                    MemoryScopeChip(
                                        label = n.toString(),
                                        selected = wfLimit.maxWorkingSteps == n,
                                        onClick = { savePatch(HostSettingsPatch().maxWorkingSteps(n)) },
                                    )
                                }
                            }
                        }
                    }
                }

                // 7. Git 与 Worktree
                item {
                    KettuSectionHeader(title = KettuStrings.t("Git & Worktrees"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Background git fetch"),
                            subtitle = KettuStrings.t("Keep ahead/behind branch status up to date"),
                            checked = cfg.git.backgroundFetch,
                            enabled = !busy,
                            onCheckedChange = { savePatch(HostSettingsPatch().backgroundFetch(it)) },
                        )
                        Spacer(Modifier.height(10.dp))
                        HostTextField(
                            value = worktreeRootDraft,
                            onValueChange = { worktreeRootDraft = it },
                            placeholder = KettuStrings.t("Worktree root folder (blank = beside each project)"),
                            mono = true,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Save worktree root"),
                                compact = true,
                                enabled = !busy,
                                onClick = {
                                    savePatch(
                                        HostSettingsPatch().worktreeRoot(worktreeRootDraft.trim().ifBlank { null }),
                                        toast = KettuStrings.t("Saved"),
                                    )
                                },
                            )
                        }
                        gitTools?.let { gt ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(8.dp))
                            Text(
                                text = localizedGitToolsSummary(gt),
                                style = KettuType.code,
                                color = colors.ink3,
                            )
                        }
                    }
                }

                // 7.5. Advanced Diagnostics & Debug Mode (1:1 parity with iOS HostDiagnosticsSections)
                item {
                    HostDiagnosticsSection(
                        app = app,
                        host = host,
                        details = details ?: hostUi.hostDetails,
                        settings = cfg,
                        diagnostics = diagnostics ?: hostUi.diagnosticsStatus,
                        onSettingsUpdated = { updated ->
                            settings = updated
                            host.applyCloudEnabled(updated.cloudEnabled)
                        },
                        onDiagnosticsUpdated = { updated -> diagnostics = updated },
                        onError = { msg -> error = msg },
                        onNavigate = onNavigate,
                    )
                }

                // 8. 危险区：清空全部会话
                item {
                    KettuSectionHeader(title = KettuStrings.t("Danger zone"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                        SelectionContainer {
                            Text(
                                text = KettuStrings.t("Permanently remove every Kettu session record from this computer. Project files on disk are not touched."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        KettuButton(
                            text = KettuStrings.t("Delete all sessions on this computer"),
                            icon = KettuIcon.Trash,
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy,
                            onClick = { confirmRemoveAllSessions = true },
                        )
                    }
                }
            }
        }
    }

    if (showDefaultAgentDialog && settings != null) {
        val currentDefault = settings?.general?.defaultAgent
        val choices = hostUi.agents.filter { it.disabled != true && it.listedInstalled }
        AlertDialog(
            onDismissRequest = { showDefaultAgentDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Default agent"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(
                    modifier = Modifier.verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    val entries: List<Pair<String?, String>> = listOf(null to KettuStrings.t("Ask each time")) +
                        choices.map { it.id to it.name }
                    entries.forEach { (id, label) ->
                        val picked = currentDefault == id
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .background(if (picked) colors.primaryBg else Color.Transparent)
                                .clickable {
                                    showDefaultAgentDialog = false
                                    savePatch(HostSettingsPatch().defaultAgent(id))
                                }
                                .padding(horizontal = 10.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (id != null) {
                                AgentMark(agentId = id, size = 18.dp)
                            }
                            Text(
                                text = label,
                                style = KettuType.rowTitle,
                                color = if (picked) colors.primaryInk else colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            if (picked) {
                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                            }
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { showDefaultAgentDialog = false }) {
                    Text(KettuStrings.t("Close"), color = colors.ink2)
                }
            },
        )
    }

    if (confirmClearUsage) {
        AlertDialog(
            onDismissRequest = { confirmClearUsage = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Clear usage record?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("This clears Kettu's cached usage database on this computer."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmClearUsage = false
                        scope.launch {
                            runCatching {
                                host.client.clearUsageRecord()
                                app.showToast(KettuStrings.t("Usage cleared"))
                                usageCfg = runCatching { host.client.usageStatus() }.getOrNull()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Clear"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmClearUsage = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }

    if (confirmRemoveAllSessions) {
        AlertDialog(
            onDismissRequest = { confirmRemoveAllSessions = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete all sessions?"), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("Every session on this computer will be deleted permanently. This cannot be undone."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemoveAllSessions = false
                        scope.launch {
                            runCatching {
                                host.client.removeAllSessions()
                                host.refreshAll()
                                app.showToast(KettuStrings.t("All sessions deleted"))
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Delete all"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemoveAllSessions = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

// ============================================================================
// 4. HostNotificationsScreen：主机端发往本机的推送通知偏好设置
// ============================================================================

@Composable
fun HostNotificationsScreen(
    app: AppModel,
    host: HostModel,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current

    var state by remember { mutableStateOf<NotificationsState?>(null) }
    var choices by remember { mutableStateOf(NotificationChoices()) }
    var loading by remember { mutableStateOf(true) }
    var saving by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var systemEnabled by remember { mutableStateOf(NotificationManagerCompat.from(context).areNotificationsEnabled()) }

    val permLauncher = rememberLauncherForActivityResult(ActivityResultContracts.RequestPermission()) { granted ->
        systemEnabled = granted || NotificationManagerCompat.from(context).areNotificationsEnabled()
    }

    suspend fun reload() {
        loading = true
        error = null
        val remote = host.remote
        if (remote == null) {
            loading = false
            return
        }
        runCatching {
            val loaded = remote.notifications()
            state = loaded
            choices = loaded.choices
            host.rememberNotificationChoices(loaded.choices)
        }.onFailure { error = it.message ?: KettuStrings.t("Notifications are not supported by this host") }
        loading = false
    }

    LaunchedEffect(host.id) { reload() }

    fun applyUpdate(update: NotificationsUpdate, optimistic: NotificationChoices) {
        val prev = choices
        choices = optimistic
        val remote = host.remote ?: return
        saving = true
        error = null
        scope.launch {
            runCatching {
                val updated = remote.setNotifications(update)
                state = updated
                choices = updated.choices
                host.rememberNotificationChoices(updated.choices)
            }.onFailure {
                choices = prev
                error = it.message ?: KettuStrings.t("Could not save notification preferences")
            }
            saving = false
        }
    }

    val masterOn = choices.permission || choices.turnEnded || choices.errors || choices.routines

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        HostPageTopBar(
            title = KettuStrings.t("Notifications"),
            subtitle = hostUi.name,
            subtitlePlatform = hostUi.platform,
            onBack = onBack,
            trailing = {
                HostTopBarIconButton(
                    icon = KettuIcon.Refresh,
                    enabled = !loading,
                    onClick = { scope.launch { reload() } },
                )
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            if (!systemEnabled) {
                item {
                    HostBanner(
                        text = KettuStrings.t("Notifications are turned off for Kettu in Android system settings."),
                        icon = KettuIcon.BellOff,
                        tone = "warn",
                        actionLabel = KettuStrings.t("Enable"),
                        onAction = {
                            if (Build.VERSION.SDK_INT >= Build.VERSION_CODES.TIRAMISU &&
                                ContextCompat.checkSelfPermission(context, Manifest.permission.POST_NOTIFICATIONS) != PackageManager.PERMISSION_GRANTED
                            ) {
                                permLauncher.launch(Manifest.permission.POST_NOTIFICATIONS)
                            } else {
                                runCatching {
                                    val intent = Intent(Settings.ACTION_APP_NOTIFICATION_SETTINGS).apply {
                                        putExtra(Settings.EXTRA_APP_PACKAGE, context.packageName)
                                        addFlags(Intent.FLAG_ACTIVITY_NEW_TASK)
                                    }
                                    context.startActivity(intent)
                                }
                            }
                        },
                    )
                }
            }

            if (host.remote == null) {
                item {
                    HostBanner(
                        text = KettuStrings.t("Demo host preview: notification toggles are local only."),
                        icon = KettuIcon.Info,
                        tone = "info",
                    )
                }
            }

            if (!error.isNullOrBlank()) {
                item { HostBanner(text = error!!, tone = "danger") }
            }

            if (loading && state == null && host.remote != null) {
                item { HostLoadingCard(KettuStrings.t("Loading notification preferences…")) }
            } else {
                // 总开关
                item {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Notifications from this computer"),
                            subtitle = if (state?.signedIn == false) {
                                KettuStrings.t("Sign in to Kettu on this computer to receive push notifications.")
                            } else {
                                KettuStrings.t("Deliver real-time alerts to this phone")
                            },
                            checked = masterOn,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(
                                    update = NotificationsUpdate(
                                        permission = on,
                                        turnEnded = on,
                                        errors = on,
                                        routines = if (on) choices.routines else false,
                                    ),
                                    optimistic = choices.copy(
                                        permission = on,
                                        turnEnded = on,
                                        errors = on,
                                        routines = if (on) choices.routines else false,
                                    ),
                                )
                            },
                        )
                    }
                }

                // 通知事件分项开关
                item {
                    KettuSectionHeader(title = KettuStrings.t("Alert types"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        HostSwitchRow(
                            title = KettuStrings.t("Permissions & questions"),
                            subtitle = KettuStrings.t("When an agent pauses and needs your approval or answer"),
                            checked = choices.permission,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(NotificationsUpdate(permission = on), choices.copy(permission = on))
                            },
                        )
                        Spacer(Modifier.height(10.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        HostSwitchRow(
                            title = KettuStrings.t("Turn finished"),
                            subtitle = KettuStrings.t("When an agent finishes replying"),
                            checked = choices.turnEnded,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(NotificationsUpdate(turnEnded = on), choices.copy(turnEnded = on))
                            },
                        )
                        Spacer(Modifier.height(10.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        HostSwitchRow(
                            title = KettuStrings.t("Errors & failures"),
                            subtitle = KettuStrings.t("When a turn fails or stops unexpectedly"),
                            checked = choices.errors,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(NotificationsUpdate(errors = on), choices.copy(errors = on))
                            },
                        )
                        Spacer(Modifier.height(10.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        HostSwitchRow(
                            title = KettuStrings.t("Routines"),
                            subtitle = KettuStrings.t("Scheduled routine runs and reports"),
                            checked = choices.routines,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(NotificationsUpdate(routines = on), choices.copy(routines = on))
                            },
                        )

                        choices.tasks?.let { tasksOn ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            HostSwitchRow(
                                title = KettuStrings.t("Workflow tasks"),
                                subtitle = KettuStrings.t("When a workflow step needs review or completes"),
                                checked = tasksOn,
                                enabled = !saving,
                                onCheckedChange = { on ->
                                    applyUpdate(NotificationsUpdate(tasks = on), choices.copy(tasks = on))
                                },
                            )
                        }

                        choices.planLimits?.let { limitsOn ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            HostSwitchRow(
                                title = KettuStrings.t("Plan limits"),
                                subtitle = KettuStrings.t("When usage hits 90%, reaches limit, or resets"),
                                checked = limitsOn,
                                enabled = !saving,
                                onCheckedChange = { on ->
                                    applyUpdate(NotificationsUpdate(planLimits = on), choices.copy(planLimits = on))
                                },
                            )
                        }

                        choices.updates?.let { updatesOn ->
                            Spacer(Modifier.height(10.dp))
                            HostCardDivider(startIndent = 0.dp)
                            Spacer(Modifier.height(10.dp))
                            HostSwitchRow(
                                title = KettuStrings.t("Host updates"),
                                subtitle = KettuStrings.t("When a new Kettu version is ready on this computer"),
                                checked = updatesOn,
                                enabled = !saving,
                                onCheckedChange = { on ->
                                    applyUpdate(NotificationsUpdate(updates = on), choices.copy(updates = on))
                                },
                            )
                        }
                    }
                }

                // 静音策略与预览细节
                item {
                    val screenless = hostUi.hostDetails?.remoteSwitch == false
                    KettuSectionHeader(title = KettuStrings.t("Delivery & privacy"))
                    Spacer(Modifier.height(4.dp))
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        if (screenless) {
                            Text(
                                text = KettuStrings.tf(
                                    "%@ runs without a screen, so it can't tell when you're away from it. It sends what you pick as it happens.",
                                    hostUi.name,
                                ),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        } else {
                            HostSwitchRow(
                                title = KettuStrings.t("Only when away from computer"),
                                subtitle = KettuStrings.t("Stay quiet on this phone while you are actively using Kettu on the computer"),
                                checked = choices.onlyAway,
                                enabled = !saving,
                                onCheckedChange = { on ->
                                    applyUpdate(NotificationsUpdate(onlyAway = on), choices.copy(onlyAway = on))
                                },
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        HostCardDivider(startIndent = 0.dp)
                        Spacer(Modifier.height(10.dp))
                        HostSwitchRow(
                            title = KettuStrings.t("Show message previews"),
                            subtitle = KettuStrings.t("Include session title and request summary on the lock screen"),
                            checked = choices.details,
                            enabled = !saving,
                            onCheckedChange = { on ->
                                applyUpdate(NotificationsUpdate(details = on), choices.copy(details = on))
                            },
                        )
                    }
                }

                // 已静音的会话管理（可见 Unmute 按钮，替代隐式滑动取消静音）
                if (choices.muted.isNotEmpty()) {
                    item {
                        KettuSectionHeader(title = KettuStrings.t("Muted sessions"), count = choices.muted.size)
                        Spacer(Modifier.height(4.dp))
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            choices.muted.forEachIndexed { idx, sid ->
                                if (idx > 0) {
                                    Spacer(Modifier.height(8.dp))
                                    HostCardDivider(startIndent = 0.dp)
                                    Spacer(Modifier.height(8.dp))
                                }
                                val summary = host.sessionSummary(sid)
                                val title = summary?.title?.takeIf { it.isNotBlank() } ?: sid
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    if (summary != null) {
                                        AgentMark(agentId = summary.agentId, size = 18.dp)
                                    } else {
                                        KettuIconView(icon = KettuIcon.BellOff, size = 16.dp, tint = colors.ink3)
                                    }
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = title,
                                            style = KettuType.facts,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                        summary?.projectPath?.takeIf { it.isNotBlank() }?.let { path ->
                                            Text(
                                                text = path.substringAfterLast('/').substringAfterLast('\\').ifBlank { path },
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    KettuButton(
                                        text = KettuStrings.t("Unmute"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !saving,
                                        onClick = {
                                            val next = choices.muted.filter { it != sid }
                                            applyUpdate(NotificationsUpdate(muted = next), choices.copy(muted = next))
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
}

// ============================================================================
// 共享辅助组件（仅本文件内部使用）
// ============================================================================

@Composable
internal fun HostSwitchRow(
    title: String,
    checked: Boolean,
    onCheckedChange: (Boolean) -> Unit,
    subtitle: String? = null,
    enabled: Boolean = true,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(text = title, style = KettuType.rowTitle, color = colors.ink)
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
            }
        }
        KettuSwitch(checked = checked, onCheckedChange = onCheckedChange, enabled = enabled)
    }
}

/** Read-only On/Off indicator row for host-only remote access settings. */
@Composable
private fun HostReadOnlyStatusRow(
    title: String,
    on: Boolean,
    subtitle: String? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(text = title, style = KettuType.rowTitle, color = colors.ink)
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
            }
        }
        KettuTag(
            text = if (on) KettuStrings.t("On") else KettuStrings.t("Off"),
            color = if (on) colors.success else colors.ink3,
            background = if (on) colors.successTint else colors.subtle,
        )
    }
}

/** Read-only label/value row for host-only configuration values such as port or relay mode. */
@Composable
private fun HostReadOnlyValueRow(
    title: String,
    value: String,
    subtitle: String? = null,
    mono: Boolean = false,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Column(modifier = Modifier.weight(1f)) {
            Text(text = title, style = KettuType.rowTitle, color = colors.ink)
            if (!subtitle.isNullOrBlank()) {
                Spacer(Modifier.height(2.dp))
                Text(text = subtitle, style = KettuType.facts, color = colors.ink3)
            }
        }
        Text(
            text = value,
            style = if (mono) KettuType.code else KettuType.facts,
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun HostLoadingCard(text: String) {
    val colors = Palette.colors
    KettuCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            DotMatrix(size = 15.dp, color = colors.control)
            Text(text = text, style = KettuType.facts, color = colors.ink2)
        }
    }
}

private fun agentColorValue(name: String?): Color? = when (name?.lowercase(Locale.ROOT)) {
    "teal" -> Color(0xFF14B8A6)
    "violet" -> Color(0xFF8B5CF6)
    "amber" -> Color(0xFFF59E0B)
    "rose" -> Color(0xFFF43F5E)
    "green" -> Color(0xFF22C55E)
    "slate" -> Color(0xFF64748B)
    else -> null
}

/** 将主机环境变量解析来源映射为双语文案。 */
private fun localizedEnvSource(source: String): String = when (source.lowercase(Locale.ROOT)) {
    "pending" -> KettuStrings.t("Pending")
    "login-shell" -> KettuStrings.t("Login shell")
    "inherited" -> KettuStrings.t("Inherited")
    "fallback" -> KettuStrings.t("Fallback")
    else -> source
}

/** 将远程访问状态码映射为双语标签。 */
private fun localizedRemoteState(state: String): String = when (state.lowercase(Locale.ROOT)) {
    "on" -> KettuStrings.t("On")
    "off" -> KettuStrings.t("Off")
    "starting" -> KettuStrings.t("Starting")
    "failed" -> KettuStrings.t("Failed")
    else -> state
}

/** 将中继连接状态码映射为双语文案。 */
private fun localizedRelayState(state: String): String = when (state.lowercase(Locale.ROOT)) {
    "connected" -> KettuStrings.t("Connected")
    "connecting" -> KettuStrings.t("Connecting…")
    "retrying" -> KettuStrings.t("Retrying…")
    "conflict" -> KettuStrings.t("Conflict")
    "refused" -> KettuStrings.t("Refused")
    "failed" -> KettuStrings.t("Failed")
    "off" -> KettuStrings.t("Off")
    "signed_out" -> KettuStrings.t("Signed out")
    else -> state
}

/** 将局域网直连监听失败原因映射为双语文案。 */
private fun localizedDirectFailReason(reason: String): String = when (reason.lowercase(Locale.ROOT)) {
    "port_in_use" -> KettuStrings.t("port in use")
    "not_permitted" -> KettuStrings.t("not permitted")
    "other" -> KettuStrings.t("unknown error")
    else -> reason
}

/** 将自动更新不可用原因映射为双语文案。 */
private fun localizedUpdateOffReason(reason: String): String = when (reason.lowercase(Locale.ROOT)) {
    "unsupported" -> KettuStrings.t("unsupported")
    "dev", "development" -> KettuStrings.t("development build")
    "managed" -> KettuStrings.t("managed install")
    "disabled" -> KettuStrings.t("disabled")
    else -> reason
}

/** 将产物分享访问级别映射为双语标签。 */
private fun localizedShareAccess(access: ShareAccess): String = when (access) {
    ShareAccess.PUBLIC -> KettuStrings.t("Public")
    ShareAccess.CODE -> KettuStrings.t("Code")
    ShareAccess.PRIVATE -> KettuStrings.t("Private")
}

/** 将智能体状态码映射为双语文案。 */
private fun localizedAgentState(state: String): String = when (state.lowercase(Locale.ROOT)) {
    "ready" -> KettuStrings.t("Ready")
    "installed" -> KettuStrings.t("Installed")
    "available" -> KettuStrings.t("Available")
    "missing", "not_installed" -> KettuStrings.t("Not installed")
    "disabled" -> KettuStrings.t("Disabled")
    "error", "failed" -> KettuStrings.t("Error")
    "installing" -> KettuStrings.t("Installing…")
    "updating" -> KettuStrings.t("Updating…")
    "running" -> KettuStrings.t("Running")
    "idle" -> KettuStrings.t("Idle")
    else -> state
}

/** 将多供应商凭据认证方式映射为双语文案。 */
private fun localizedCredentialMethod(method: String): String = when (method.lowercase(Locale.ROOT)) {
    "oauth" -> KettuStrings.t("OAuth")
    "api-key", "api_key", "key" -> KettuStrings.t("API key")
    "env" -> KettuStrings.t("Environment")
    "keychain" -> KettuStrings.t("Keychain")
    else -> method
}

/** 将自动压缩阈值单位映射为双语文案。 */
private fun localizedCompactUnit(unit: String): String = when (unit.lowercase(Locale.ROOT)) {
    "percent" -> KettuStrings.t("percent")
    "tokens" -> KettuStrings.t("tokens")
    "window" -> KettuStrings.t("window")
    "trigger" -> KettuStrings.t("trigger")
    "reserve" -> KettuStrings.t("reserve")
    else -> unit
}

/** 将设备活动审计记录类型映射为双语文案。 */
private fun localizedDeviceActivityKind(kind: String): String = when (kind.lowercase(Locale.ROOT)) {
    "paired" -> KettuStrings.t("Paired")
    "connected" -> KettuStrings.t("Connected")
    "disconnected" -> KettuStrings.t("Disconnected")
    "renamed" -> KettuStrings.t("Renamed")
    "session", "session.start" -> KettuStrings.t("Session")
    "terminal" -> KettuStrings.t("Terminal")
    "permission" -> KettuStrings.t("Permission")
    else -> kind
}

/** 将主机 Git 与 GitHub CLI 工具状态格式化为双语摘要。 */
private fun localizedGitToolsSummary(gt: GitTools): String {
    val gitState = if (gt.git.found) gt.git.version ?: KettuStrings.t("Installed") else KettuStrings.t("Not installed")
    val ghState = when (gt.gh.state) {
        GitTools.GitHub.State.NOT_INSTALLED -> KettuStrings.t("Not installed")
        GitTools.GitHub.State.SIGNED_OUT -> KettuStrings.t("Not signed in")
        GitTools.GitHub.State.READY -> KettuStrings.t("Ready")
    }
    val ghAccount = gt.gh.account?.let { " ($it)" }.orEmpty()
    return "git: $gitState · gh: $ghState$ghAccount"
}

/** 主机远程访问页中「可被发现」只读行的展示信息。 */
internal data class HostDiscoverableStatusDisplay(
    val canDiscover: Boolean,
    val title: String,
    val subtitle: String,
)

/**
 * 根据主机中继模式（双中继 / 旧单中继）与开关状态，计算「可被发现」只读状态行的启用状态与准确说明文案。
 * 支持官方中继、自建中继以及双中继并行发现。
 */
internal fun resolveHostDiscoverableStatus(
    isDualRelay: Boolean,
    supportsOwnRelay: Boolean,
    officialOn: Boolean,
    ownOn: Boolean,
    currentChoice: HostSettings.RelayChoice,
): HostDiscoverableStatusDisplay {
    val officialActive = when {
        isDualRelay -> officialOn
        supportsOwnRelay -> currentChoice == HostSettings.RelayChoice.KETTU
        else -> officialOn
    }
    val ownActive = when {
        isDualRelay -> ownOn
        supportsOwnRelay -> currentChoice == HostSettings.RelayChoice.OWN
        else -> false
    }
    val canDiscover = officialActive || ownActive
    val (title, subtitle) = when {
        officialActive && ownActive -> KettuStrings.t("Discoverable on relays") to
            KettuStrings.t("Show this computer in Add a computer via your Kettu account or your own relay link.")
        ownActive -> KettuStrings.t("Discoverable on your relay") to
            KettuStrings.t("Show this computer in Add a computer on devices that have your relay link.")
        officialActive -> KettuStrings.t("Discoverable on your account") to
            KettuStrings.t("Show this computer in Add a computer on your other signed-in devices")
        else -> KettuStrings.t("Discoverable on relays") to
            KettuStrings.t("Turn on the Kettu relay or your own relay to make this computer discoverable.")
    }
    return HostDiscoverableStatusDisplay(
        canDiscover = canDiscover,
        title = title,
        subtitle = subtitle,
    )
}
