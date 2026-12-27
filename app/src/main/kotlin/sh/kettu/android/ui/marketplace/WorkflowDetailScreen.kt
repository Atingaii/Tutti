package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.Canvas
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
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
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
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.addCommunityWorkflow
import sh.kettu.kit.client.approveWorkflow
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.marketConnections
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.pinWorkflowStep
import sh.kettu.kit.client.refreshWorkflow
import sh.kettu.kit.client.removeWorkflow
import sh.kettu.kit.client.setWorkflowEnabled
import sh.kettu.kit.client.workflow
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.StepBy
import sh.kettu.kit.model.StepPick
import sh.kettu.kit.model.WorkflowApproval
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.WorkflowFile
import sh.kettu.kit.model.WorkflowOrigin
import sh.kettu.kit.model.WorkflowSource
import sh.kettu.kit.model.WorkflowStep
import sh.kettu.kit.model.modelWords
import java.text.DateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.abs

// ============================================================================
// WorkflowDetailScreen：Workflow 详情页（流程图、步骤指派、依赖、审批、启停与启动）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun WorkflowDetailScreen(
    app: AppModel,
    host: HostModel,
    workflowId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current

    var file by remember { mutableStateOf<WorkflowFile?>(null) }
    var marketSettings by remember { mutableStateOf<MarketSettings?>(null) }
    var connections by remember { mutableStateOf<Map<String, MarketConnection>>(emptyMap()) }
    var loading by remember { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var viewingFileSheet by remember { mutableStateOf(false) }
    var pinStepTarget by remember { mutableStateOf<WorkflowStep?>(null) }
    var confirmRemove by remember { mutableStateOf(false) }
    var showOverflowMenu by remember { mutableStateOf(false) }
    var communityUpdateVersion by remember(host.id, workflowId) { mutableStateOf<String?>(null) }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            file = host.client.workflow(workflowId)
            marketSettings = runCatching { host.client.marketplace() }.getOrNull()
            connections = runCatching { host.client.marketConnections() }.getOrDefault(emptyMap())
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load workflow") }
        loading = false
    }

    LaunchedEffect(host.id, workflowId) { reload() }

    val entry = file?.entry
    val workflow = entry?.workflow
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"
    val communityOrigin = entry?.origin as? WorkflowOrigin.Community
    val canRefresh = entry?.origin is WorkflowOrigin.GitHub
    val canDelete = entry != null && entry.source != WorkflowSource.OFFICIAL && entry.plugin.isNullOrBlank()

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = entry?.name ?: workflowId,
            subtitle = hostUi.name,
            onBack = onBack,
            trailing = {
                if (entry != null) {
                    Box {
                        MarketIconButton(
                            icon = KettuIcon.More,
                            enabled = !busy,
                            onClick = { showOverflowMenu = true },
                        )
                        DropdownMenu(
                            expanded = showOverflowMenu,
                            onDismissRequest = { showOverflowMenu = false },
                            containerColor = colors.raised,
                        ) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Check for updates"), color = colors.ink) },
                                leadingIcon = { KettuIconView(KettuIcon.Refresh, size = 18.dp, tint = colors.ink2) },
                                onClick = {
                                    showOverflowMenu = false
                                    busy = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            when {
                                                canRefresh -> {
                                                    val res = host.client.refreshWorkflow(workflowId)
                                                    file = file?.copy(entry = res.entry)
                                                    app.showToast(
                                                        if (res.changed) KettuStrings.t("Updated from GitHub — review and approve")
                                                        else KettuStrings.t("Up to date"),
                                                    )
                                                }
                                                communityOrigin != null -> {
                                                    val ci = host.client.communityInstalled(refresh = true)
                                                    host.marketplaceState.update { it.copy(communityInstalledState = ci) }
                                                    val nextVer = ci.standings[communityOrigin.listingId]
                                                        ?.updateFrom(communityOrigin.version)
                                                    communityUpdateVersion = nextVer
                                                    app.showToast(
                                                        if (nextVer != null) KettuStrings.tf("Update v%@ available", nextVer)
                                                        else KettuStrings.t("Up to date"),
                                                    )
                                                }
                                                else -> {
                                                    reload()
                                                    app.showToast(KettuStrings.t("Up to date"))
                                                }
                                            }
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                            if (communityOrigin != null) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("View in Discover"), color = colors.ink) },
                                    leadingIcon = { KettuIconView(KettuIcon.Marketplace, size = 18.dp, tint = colors.ink2) },
                                    onClick = {
                                        showOverflowMenu = false
                                        onNavigate(AppRoute.MarketItem(host.id, "community", communityOrigin.listingId))
                                    },
                                )
                            }
                            if (canDelete) {
                                HorizontalDivider(color = colors.lineSubtle)
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("Remove"), color = colors.dangerStrong) },
                                    leadingIcon = { KettuIconView(KettuIcon.Trash, size = 18.dp, tint = colors.dangerStrong) },
                                    onClick = {
                                        showOverflowMenu = false
                                        confirmRemove = true
                                    },
                                )
                            }
                        }
                    }
                }
            },
        )

        Box(modifier = Modifier.weight(1f)) {
            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 16.dp, bottom = 92.dp),
                verticalArrangement = Arrangement.spacedBy(14.dp),
            ) {
                if (!error.isNullOrBlank()) {
                    item { MarketBanner(text = error!!, tone = "danger") }
                }

                if (communityUpdateVersion != null && communityOrigin != null) {
                    item(key = "workflow_community_update") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Column(
                                    modifier = Modifier.weight(1f).padding(end = 10.dp),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = KettuStrings.t("Update available"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.tf("Update v%@ available", communityUpdateVersion!!),
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                    )
                                }
                                KettuButton(
                                    text = KettuStrings.t("Update"),
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    loading = busy,
                                    enabled = !busy,
                                    onClick = {
                                        busy = true
                                        error = null
                                        scope.launch {
                                            runCatching {
                                                host.client.addCommunityWorkflow(communityOrigin.listingId, approve = true)
                                                host.marketplaceState.markInstalledDirty()
                                                communityUpdateVersion = null
                                                reload()
                                                app.showToast(KettuStrings.t("Updated"))
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                            }
                        }
                    }
                }

                if (loading && entry == null) {
                    item { MarketLoadingCard(KettuStrings.t("Loading workflow…")) }
                } else if (entry == null) {
                    item {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(text = KettuStrings.t("Workflow not found."), style = KettuType.body, color = colors.ink3)
                        }
                    }
                } else {
                    val (shownTitle, shownDesc) = workflow?.text(locale) ?: (entry.name to "")

                    // 1. 头部概要、启停开关与统计指标
                    item {
                        val onToggleWorkflow: (Boolean) -> Unit = { on ->
                            scope.launch {
                                runCatching {
                                    val updated = host.client.setWorkflowEnabled(workflowId, on)
                                    host.marketplaceState.markInstalledDirty()
                                    file = file?.copy(entry = updated)
                                }.onFailure { error = it.message }
                            }
                        }
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .kettuSwitchRow(
                                        checked = entry.enabled,
                                        onCheckedChange = onToggleWorkflow,
                                    ),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = shownTitle,
                                    style = KettuType.pageTitle.copy(fontSize = 20.sp),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuTag(
                                    text = entry.approval.rawValue.uppercase(Locale.ROOT),
                                    color = if (entry.usable) colors.success else colors.warning,
                                    background = if (entry.usable) colors.successTint else colors.warningTint,
                                )
                                KettuSwitch(
                                    checked = entry.enabled,
                                    onCheckedChange = onToggleWorkflow,
                                    decorative = true,
                                )
                            }
                            if (!entry.plugin.isNullOrBlank()) {
                                Spacer(Modifier.height(6.dp))
                                Text(
                                    text = KettuStrings.tf("Included with plugin %@", entry.plugin!!),
                                    style = KettuType.tag,
                                    color = colors.primaryInk,
                                )
                            }
                            if (shownDesc.isNotBlank()) {
                                Spacer(Modifier.height(6.dp))
                                Text(text = shownDesc, style = KettuType.body, color = colors.ink2)
                            }
                            if (workflow != null) {
                                Spacer(Modifier.height(12.dp))
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    WorkflowStatPill(
                                        label = KettuStrings.t("Steps"),
                                        value = workflow.steps.size.toString(),
                                        modifier = Modifier.weight(1f),
                                    )
                                    WorkflowStatPill(
                                        label = KettuStrings.t("Reviews"),
                                        value = workflow.steps.count { it.youReview || it.by == StepBy.YOU }.toString(),
                                        modifier = Modifier.weight(1f),
                                    )
                                    WorkflowStatPill(
                                        label = KettuStrings.t("Send-back limit"),
                                        value = workflow.sendBackLimit.toString(),
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                        }
                    }

                    // 2. 审批横幅（Pending / Changed 时展示时间、查看 Diff 与批准按钮）
                    if (entry.approval == WorkflowApproval.PENDING || entry.approval == WorkflowApproval.CHANGED) {
                        val effectiveApprovedAt = file?.approved?.approvedAt ?: entry.approvedAt
                        val effectiveChangedAt = file?.approved?.changedAt ?: entry.changedAt
                        item {
                            KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.warning.copy(alpha = 0.35f)) {
                                SelectionContainer {
                                    Text(
                                        text = if (entry.approval == WorkflowApproval.CHANGED) {
                                            if (entry.origin is WorkflowOrigin.GitHub) {
                                                KettuStrings.t("It changed on GitHub since you approved it. New tasks can't use it until you approve this version.")
                                            } else {
                                                KettuStrings.t("It changed since you approved it. New tasks can't use it until you approve this version.")
                                            }
                                        } else {
                                            KettuStrings.t("Review the steps below before letting agents run this workflow.")
                                        },
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                    )
                                }
                                if (entry.approval == WorkflowApproval.CHANGED && (effectiveApprovedAt != null || effectiveChangedAt != null)) {
                                    Spacer(Modifier.height(6.dp))
                                    WorkflowChangedTimesRow(
                                        approvedAt = effectiveApprovedAt,
                                        changedAt = effectiveChangedAt,
                                    )
                                }
                                Spacer(Modifier.height(10.dp))
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    if (entry.approval == WorkflowApproval.CHANGED && (!file?.text.isNullOrBlank() || entry.file != null)) {
                                        KettuButton(
                                            text = KettuStrings.t("View changes"),
                                            icon = KettuIcon.GitCompare,
                                            style = KettuButtonStyle.Subtle,
                                            modifier = Modifier.weight(1f),
                                            onClick = { viewingFileSheet = true },
                                        )
                                    }
                                    KettuButton(
                                        text = if (busy) KettuStrings.t("Approving…") else KettuStrings.t("Approve & enable"),
                                        icon = KettuIcon.CheckCircle,
                                        enabled = !busy,
                                        modifier = Modifier.weight(1f),
                                        onClick = {
                                            busy = true
                                            error = null
                                            scope.launch {
                                                runCatching {
                                                    val approved = host.client.approveWorkflow(workflowId, entry.hash)
                                                    file = file?.copy(entry = approved, approved = null)
                                                    app.showToast(KettuStrings.t("Workflow approved"))
                                                }.onFailure {
                                                    error = it.message
                                                    reload()
                                                }
                                                busy = false
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }

                    // 3. 校验错误列表
                    if (entry.problems.isNotEmpty()) {
                        item {
                            KettuSectionHeader(title = KettuStrings.t("Validation issues"), count = entry.problems.size)
                            Spacer(Modifier.height(4.dp))
                            KettuCard(modifier = Modifier.fillMaxWidth(), borderColor = colors.dangerBorder) {
                                SelectionContainer {
                                    Column {
                                        entry.problems.forEachIndexed { idx, p ->
                                            if (idx > 0) {
                                                Spacer(Modifier.height(6.dp))
                                                MarketCardDivider(startIndent = 0.dp)
                                                Spacer(Modifier.height(6.dp))
                                            }
                                            Text(text = p.at, style = KettuType.code, color = colors.dangerStrong)
                                            Text(text = p.message, style = KettuType.facts, color = colors.ink2)
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 4. 步骤流程图可视化预览
                    if (workflow != null) {
                        item {
                            val flowchart = remember(workflow, locale) { workflow.toFlowchart(locale = locale) }
                            KettuSectionHeader(title = KettuStrings.t("Flowchart"), count = flowchart.nodes.size)
                            Spacer(Modifier.height(4.dp))
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                flowchart.nodes.forEachIndexed { idx, node ->
                                    val outgoing = flowchart.edges.filter { it.from == node.id }
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        verticalAlignment = Alignment.Top,
                                    ) {
                                        Column(horizontalAlignment = Alignment.CenterHorizontally) {
                                            Box(
                                                modifier = Modifier
                                                    .size(26.dp)
                                                    .clip(CircleShape)
                                                    .background(if (node.by == StepBy.YOU) colors.warningTint else colors.primaryBg)
                                                    .border(
                                                        0.5.dp,
                                                        if (node.by == StepBy.YOU) colors.warning else colors.control,
                                                        CircleShape,
                                                    ),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                Text(
                                                    text = "${idx + 1}",
                                                    style = KettuType.tag.copy(fontWeight = FontWeight.Bold),
                                                    color = if (node.by == StepBy.YOU) colors.warning else colors.primaryInk,
                                                )
                                            }
                                            if (idx < flowchart.nodes.lastIndex) {
                                                Canvas(modifier = Modifier.width(2.dp).height(28.dp)) {
                                                    drawLine(
                                                        color = colors.lineStrong,
                                                        start = Offset(size.width / 2f, 0f),
                                                        end = Offset(size.width / 2f, size.height),
                                                        strokeWidth = 2.dp.toPx(),
                                                        pathEffect = PathEffect.dashPathEffect(floatArrayOf(6f, 4f)),
                                                    )
                                                }
                                            }
                                        }

                                        Column(
                                            modifier = Modifier
                                                .weight(1f)
                                                .padding(bottom = if (idx < flowchart.nodes.lastIndex) 10.dp else 0.dp),
                                        ) {
                                            Row(
                                                verticalAlignment = Alignment.CenterVertically,
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                Text(text = node.name, style = KettuType.rowTitle, color = colors.ink)
                                                KettuTag(
                                                    text = if (node.by == StepBy.YOU) KettuStrings.t("You") else KettuStrings.t("Agent"),
                                                    color = if (node.by == StepBy.YOU) colors.warning else colors.primaryInk,
                                                    background = if (node.by == StepBy.YOU) colors.warningTint else colors.primaryBg,
                                                )
                                                if (node.youReview) {
                                                    KettuTag(
                                                        text = KettuStrings.t("Review (step)"),
                                                        color = colors.violet,
                                                        background = colors.violetTint,
                                                    )
                                                }
                                            }
                                            if (outgoing.isNotEmpty()) {
                                                Spacer(Modifier.height(4.dp))
                                                outgoing.forEach { edge ->
                                                    val dest = if (edge.to != null) {
                                                        workflow.stepName(edge.to!!, locale)
                                                    } else {
                                                        edge.end?.rawValue?.uppercase(Locale.ROOT) ?: "END"
                                                    }
                                                    val arrowPrefix = if (edge.back) "↩ " else "→ "
                                                    Text(
                                                        text = "$arrowPrefix${edge.outcome}: $dest",
                                                        style = KettuType.facts,
                                                        color = if (edge.back) colors.warning else colors.ink3,
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        // 5. Who does each step（步骤指派 Agent）
                        val agentSteps = workflow.steps.filter { it.by == StepBy.AGENT }
                        if (agentSteps.isNotEmpty()) {
                            item {
                                KettuSectionHeader(title = KettuStrings.t("Who does each step"), count = agentSteps.size)
                                Spacer(Modifier.height(4.dp))
                                KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                                    agentSteps.forEachIndexed { idx, step ->
                                        if (idx > 0) MarketCardDivider()
                                        val pin = entry.pins[step.id]
                                        val pinnedName = pin?.let { p ->
                                            val agName = hostUi.agents.firstOrNull { it.id == p.agentId }?.name ?: p.agentId
                                            modelWords(agName, hostUi.formatModelChoiceLabel(p.agentId, p.model))
                                        } ?: KettuStrings.t("Auto pick")
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { pinStepTarget = step }
                                                .padding(horizontal = 14.dp, vertical = 12.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            if (pin != null) {
                                                AgentMark(agentId = pin.agentId, size = 20.dp)
                                            } else {
                                                KettuIconView(icon = KettuIcon.Sparkles, size = 18.dp, tint = colors.ink3)
                                            }
                                            Column(modifier = Modifier.weight(1f)) {
                                                Text(text = workflow.stepName(step.id, locale), style = KettuType.rowTitle, color = colors.ink)
                                                Text(text = pinnedName, style = KettuType.facts, color = colors.ink3)
                                            }
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
                                        }
                                    }
                                }
                            }
                        }

                        // 6. Uses 工具依赖清单
                        val neededMcp = workflow.steps.flatMap { it.tools.mcp }.distinct()
                        val neededSkills = workflow.steps.flatMap { it.tools.skills }.distinct()
                        if (neededMcp.isNotEmpty() || neededSkills.isNotEmpty()) {
                            item {
                                KettuSectionHeader(title = KettuStrings.t("Uses"))
                                Spacer(Modifier.height(4.dp))
                                KettuCard(modifier = Modifier.fillMaxWidth()) {
                                    neededMcp.forEach { name ->
                                        val srv = marketSettings?.mcp?.firstOrNull { it.name == name || it.id == name }
                                        val conn = srv?.let { connections[it.id] }
                                        val ready = srv != null && srv.on && (srv.spec.oauthFlow == null || conn is MarketConnection.Connected)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(vertical = 4.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(text = "MCP · $name", style = KettuType.facts, color = colors.ink)
                                            KettuTag(
                                                text = if (ready) KettuStrings.t("Ready") else KettuStrings.t("Missing"),
                                                color = if (ready) colors.success else colors.warning,
                                                background = if (ready) colors.successTint else colors.warningTint,
                                            )
                                        }
                                    }
                                    neededSkills.forEach { name ->
                                        val sk = marketSettings?.skills?.firstOrNull { it.name == name || it.id == name }
                                        val ready = sk != null && sk.on
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .padding(vertical = 4.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.SpaceBetween,
                                        ) {
                                            Text(text = "Skill · $name", style = KettuType.facts, color = colors.ink)
                                            KettuTag(
                                                text = if (ready) KettuStrings.t("Ready") else KettuStrings.t("Missing"),
                                                color = if (ready) colors.success else colors.warning,
                                                background = if (ready) colors.successTint else colors.warningTint,
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }

                    // 7. 源文件与 Diff 查看入口
                    val rawSource = file?.text
                    val filePath = entry.file
                    if (!rawSource.isNullOrBlank() || !filePath.isNullOrBlank()) {
                        val effectiveApprovedAt = file?.approved?.approvedAt ?: entry.approvedAt
                        val effectiveChangedAt = file?.approved?.changedAt ?: entry.changedAt
                        item {
                            KettuCard(modifier = Modifier.fillMaxWidth()) {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { viewingFileSheet = true },
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(
                                        icon = if (entry.approval == WorkflowApproval.CHANGED) KettuIcon.GitCompare else KettuIcon.Doc,
                                        size = 18.dp,
                                        tint = colors.ink2,
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = if (entry.approval == WorkflowApproval.CHANGED) {
                                                KettuStrings.t("Changes")
                                            } else {
                                                KettuStrings.t("File")
                                            },
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                        )
                                        if (!filePath.isNullOrBlank()) {
                                            Text(
                                                text = filePath.substringAfterLast('/'),
                                                style = KettuType.code.copy(fontSize = 12.sp),
                                                color = colors.ink3,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                    if (!rawSource.isNullOrBlank()) {
                                        KettuButton(
                                            text = KettuStrings.t("Copy"),
                                            style = KettuButtonStyle.Ghost,
                                            compact = true,
                                            onClick = {
                                                clipboard.setText(AnnotatedString(rawSource))
                                                app.showToast(KettuStrings.t("Source copied"))
                                            },
                                        )
                                    }
                                    KettuIconView(
                                        icon = KettuIcon.ChevronRight,
                                        size = 16.dp,
                                        tint = colors.faint,
                                    )
                                }
                                if (entry.approval == WorkflowApproval.CHANGED && workflow == null &&
                                    (effectiveApprovedAt != null || effectiveChangedAt != null)
                                ) {
                                    Spacer(Modifier.height(8.dp))
                                    WorkflowChangedTimesRow(
                                        approvedAt = effectiveApprovedAt,
                                        changedAt = effectiveChangedAt,
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 底部吸底主操作按钮：使用该 Workflow 发起任务
            if (entry != null) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .background(colors.app)
                        .border(0.5.dp, colors.lineSubtle)
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                ) {
                    KettuButton(
                        text = KettuStrings.t("Start task with this workflow"),
                        icon = KettuIcon.Play,
                        enabled = entry.usable && entry.enabled,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            onNavigate(
                                AppRoute.NewSession(
                                    NewSessionTarget(
                                        hostId = host.id,
                                        draft = "Use workflow \"${entry.name}\": ",
                                    ),
                                ),
                            )
                        },
                    )
                }
            }
        }
    }

    // 步骤 Agent 指派 Sheet
    pinStepTarget?.let { step ->
        ModalBottomSheet(
            onDismissRequest = { pinStepTarget = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.desk,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 18.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = KettuStrings.tf("Assign agent for %@", workflow?.stepName(step.id, locale) ?: step.name),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            pinStepTarget = null
                            scope.launch {
                                runCatching {
                                    val updated = host.client.pinWorkflowStep(workflowId, step.id, null)
                                    file = file?.copy(entry = updated)
                                }.onFailure { error = it.message }
                            }
                        },
                    backgroundColor = colors.card,
                ) {
                    Text(text = KettuStrings.t("Auto pick (recommended)"), style = KettuType.rowTitle, color = colors.ink)
                }
                hostUi.agents.forEach { ag ->
                    KettuCard(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                pinStepTarget = null
                                scope.launch {
                                    runCatching {
                                        val updated = host.client.pinWorkflowStep(workflowId, step.id, StepPick(agentId = ag.id))
                                        file = file?.copy(entry = updated)
                                    }.onFailure { error = it.message }
                                }
                            },
                    ) {
                        Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                            AgentMark(agentId = ag.id, size = 20.dp)
                            Text(text = ag.name, style = KettuType.rowTitle, color = colors.ink)
                        }
                    }
                }
                Spacer(Modifier.height(8.dp))
            }
        }
    }

    if (viewingFileSheet && entry != null) {
        WorkflowFileSheet(
            host = host,
            entry = entry,
            initialFile = file,
            onCopy = { text ->
                clipboard.setText(AnnotatedString(text))
                app.showToast(KettuStrings.t("Source copied"))
            },
            onDismiss = { viewingFileSheet = false },
        )
    }

    if (confirmRemove && entry != null) {
        AlertDialog(
            onDismissRequest = { confirmRemove = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Remove %@?", entry.name), style = KettuType.navTitle, color = colors.ink) },
            text = { Text(KettuStrings.t("This workflow will be deleted from this computer."), style = KettuType.facts, color = colors.ink2) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmRemove = false
                        scope.launch {
                            runCatching {
                                host.client.removeWorkflow(workflowId)
                                host.marketplaceState.markInstalledDirty()
                                app.showToast(KettuStrings.t("Workflow removed"))
                                onBack()
                            }.onFailure { error = it.message }
                        }
                    },
                ) { Text(KettuStrings.t("Remove"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { confirmRemove = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

private enum class WorkflowFileSheetMode { CHANGES, FILE }

/** 格式化已变更 Workflow 的批准时间与修改时间（对齐 iOS `WorkflowChangedTimes.line`）。 */
internal fun formatWorkflowChangedTimes(
    approvedAt: Double?,
    changedAt: Double?,
    exact: Boolean = false,
    nowMs: Double = System.currentTimeMillis().toDouble(),
): String? {
    fun fmt(ms: Double): String {
        if (exact) {
            val dateLocale = if (KettuStrings.isChinese()) Locale.SIMPLIFIED_CHINESE else Locale.US
            return DateFormat.getDateTimeInstance(DateFormat.MEDIUM, DateFormat.SHORT, dateLocale)
                .format(Date(ms.toLong()))
        }
        val diffSec = ((nowMs - ms) / 1000.0).toLong()
        val absSec = abs(diffSec)
        val isZh = KettuStrings.isChinese()
        return when {
            absSec < 60L -> if (isZh) "刚刚" else "just now"
            absSec < 3600L -> {
                val m = absSec / 60L
                if (isZh) "${m} 分钟前" else "$m min ago"
            }
            absSec < 86_400L -> {
                val h = absSec / 3600L
                if (isZh) "${h} 小时前" else "$h hr ago"
            }
            else -> {
                val d = absSec / 86_400L
                if (isZh) "${d} 天前" else "${d}d ago"
            }
        }
    }

    val parts = buildList {
        if (approvedAt != null) add(KettuStrings.tf("Approved %@", fmt(approvedAt)))
        if (changedAt != null) add(KettuStrings.tf("Changed %@", fmt(changedAt)))
    }
    return parts.takeIf { it.isNotEmpty() }?.joinToString(" · ")
}

@Composable
private fun WorkflowChangedTimesRow(
    approvedAt: Double?,
    changedAt: Double?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var exact by remember(approvedAt, changedAt) { mutableStateOf(false) }
    val text = formatWorkflowChangedTimes(approvedAt = approvedAt, changedAt = changedAt, exact = exact) ?: return
    Text(
        text = text,
        style = KettuType.tag,
        color = colors.ink3,
        modifier = modifier
            .clip(RoundedCornerShape(6.dp))
            .clickable { exact = !exact }
            .padding(vertical = 2.dp),
    )
}

/** Workflow YAML 源码与审批变更 Diff 查看弹窗。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun WorkflowFileSheet(
    host: HostModel,
    entry: WorkflowEntry,
    initialFile: WorkflowFile?,
    onCopy: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var loaded by remember(entry.id, entry.hash, entry.approval) { mutableStateOf(initialFile) }
    var loading by remember(entry.id, entry.hash, entry.approval) { mutableStateOf(initialFile == null) }
    var failure by remember(entry.id, entry.hash, entry.approval) { mutableStateOf<String?>(null) }
    var attempt by remember(entry.id, entry.hash, entry.approval) { mutableStateOf(0) }
    var mode by remember(entry.id, entry.hash, entry.approval) { mutableStateOf(WorkflowFileSheetMode.CHANGES) }

    LaunchedEffect(entry.id, entry.hash, entry.approval, attempt) {
        if (attempt == 0 && loaded != null) return@LaunchedEffect
        loading = true
        failure = null
        runCatchingActive { host.client.workflow(entry.id) }
            .onSuccess { loaded = it }
            .onFailure { failure = it.message ?: KettuStrings.t("Couldn't read the file") }
        loading = false
    }

    val currentEntry = loaded?.entry ?: entry
    val isChanged = currentEntry.approval == WorkflowApproval.CHANGED
    val approvedAt = loaded?.approved?.approvedAt ?: currentEntry.approvedAt
    val changedAt = loaded?.approved?.changedAt ?: currentEntry.changedAt
    val hasTimes = isChanged && (approvedAt != null || changedAt != null)
    val diff = remember(loaded?.text, loaded?.approved?.text, isChanged) {
        val oldText = loaded?.approved?.text
        val newText = loaded?.text
        if (isChanged && oldText != null && newText != null) {
            LineDiff.compute(oldText, newText, context = 3)
        } else {
            null
        }
    }
    val hasDiff = diff != null
    val showingDiff = hasDiff && mode == WorkflowFileSheetMode.CHANGES
    val fileTitle = currentEntry.file?.substringAfterLast('/')?.ifBlank { null } ?: currentEntry.name

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
        shape = RoundedCornerShape(topStart = 20.dp, topEnd = 20.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = fileTitle,
                    style = KettuType.navTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                val copySource = loaded?.text
                if (!copySource.isNullOrBlank()) {
                    KettuButton(
                        text = KettuStrings.t("Copy"),
                        style = KettuButtonStyle.Ghost,
                        compact = true,
                        onClick = { onCopy(copySource) },
                    )
                }
            }

            if (hasDiff) {
                KettuSegmentedControl(
                    options = listOf(
                        WorkflowFileSheetMode.CHANGES to KettuStrings.t("Changes"),
                        WorkflowFileSheetMode.FILE to KettuStrings.t("Full file"),
                    ),
                    selected = mode,
                    onSelect = { mode = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            if (hasTimes || (showingDiff && (diff.insertions > 0 || diff.deletions > 0))) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.SpaceBetween,
                ) {
                    if (hasTimes) {
                        WorkflowChangedTimesRow(
                            approvedAt = approvedAt,
                            changedAt = changedAt,
                            modifier = Modifier.weight(1f),
                        )
                    } else {
                        Spacer(Modifier.weight(1f))
                    }
                    if (showingDiff && (diff.insertions > 0 || diff.deletions > 0)) {
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            if (diff.insertions > 0) {
                                Text(
                                    text = "+${diff.insertions}",
                                    style = KettuType.code.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.success,
                                )
                            }
                            if (diff.deletions > 0) {
                                Text(
                                    text = "-${diff.deletions}",
                                    style = KettuType.code.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.dangerStrong,
                                )
                            }
                        }
                    }
                }
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 180.dp, max = 460.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.codeBlock)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
            ) {
                when {
                    loading -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(180.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                        }
                    }
                    failure != null -> {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(16.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Text(text = KettuStrings.t("Couldn't read the file"), style = KettuType.rowTitle, color = colors.ink)
                            SelectionContainer {
                                Text(text = failure!!, style = KettuType.facts, color = colors.dangerStrong)
                            }
                            KettuButton(
                                text = KettuStrings.t("Try again"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = { attempt++ },
                            )
                        }
                    }
                    showingDiff -> {
                        if (diff.hunks.isEmpty()) {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(24.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                Text(
                                    text = KettuStrings.t("No differences"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        } else {
                            SelectionContainer {
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .verticalScroll(rememberScrollState())
                                        .horizontalScroll(rememberScrollState())
                                        .padding(vertical = 8.dp),
                                ) {
                                    diff.hunks.forEachIndexed { hunkIdx, hunk ->
                                        if (hunkIdx > 0 || hunk.start > 0) {
                                            Text(
                                                text = hunk.header,
                                                style = KettuType.code.copy(fontSize = 11.sp),
                                                color = colors.ink3,
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .background(colors.subtle)
                                                    .padding(horizontal = 10.dp, vertical = 3.dp),
                                            )
                                        }
                                        for (i in hunk.range) {
                                            val line = diff.lines[i]
                                            val bg = when (line.kind) {
                                                DiffLine.Kind.ADDED -> colors.successTint
                                                DiffLine.Kind.REMOVED -> colors.dangerTint
                                                DiffLine.Kind.CONTEXT -> Color.Transparent
                                            }
                                            val fg = when (line.kind) {
                                                DiffLine.Kind.ADDED -> colors.success
                                                DiffLine.Kind.REMOVED -> colors.dangerStrong
                                                DiffLine.Kind.CONTEXT -> colors.ink2
                                            }
                                            val prefix = when (line.kind) {
                                                DiffLine.Kind.ADDED -> "+"
                                                DiffLine.Kind.REMOVED -> "-"
                                                DiffLine.Kind.CONTEXT -> " "
                                            }
                                            val lineNo = (line.newNumber ?: line.oldNumber)?.toString()?.padStart(3, ' ') ?: "   "
                                            Text(
                                                text = "$lineNo $prefix ${line.text}",
                                                style = KettuType.code.copy(fontSize = 11.5.sp, lineHeight = 17.sp),
                                                color = fg,
                                                modifier = Modifier
                                                    .fillMaxWidth()
                                                    .background(bg)
                                                    .padding(horizontal = 10.dp, vertical = 1.dp),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                    !loaded?.text.isNullOrEmpty() -> {
                        SelectionContainer {
                            Text(
                                text = loaded!!.text!!,
                                style = KettuType.code.copy(fontSize = 11.5.sp, lineHeight = 17.sp),
                                color = colors.ink2,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .verticalScroll(rememberScrollState())
                                    .horizontalScroll(rememberScrollState())
                                    .padding(12.dp),
                            )
                        }
                    }
                    else -> {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(24.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            Text(
                                text = KettuStrings.t("The file is gone."),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }
        }
    }
}
