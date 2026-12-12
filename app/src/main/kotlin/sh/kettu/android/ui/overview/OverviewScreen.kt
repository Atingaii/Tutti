package cn.sparkon.tutti.ui.overview

import android.content.Context
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Snackbar
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.BatchPermissionTarget
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.app.executeBatchPermissionAnswers
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.deliverableFileDisplayName
import cn.sparkon.tutti.ui.common.openDeliverableFile
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.PlanProgressRing
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.home.HomeChild
import cn.sparkon.tutti.ui.home.HomeNode
import cn.sparkon.tutti.ui.home.SessionAgentBubble
import cn.sparkon.tutti.ui.home.buildHostHomeTree
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.formatElapsedSince
import cn.sparkon.tutti.ui.home.formatRelativeClock
import cn.sparkon.tutti.ui.home.formatShortAgo
import cn.sparkon.tutti.ui.home.hostHomeDerivedCache
import cn.sparkon.tutti.ui.home.isWaitingUser
import cn.sparkon.tutti.ui.home.isWorking
import cn.sparkon.tutti.ui.home.projectDisplayName
import cn.sparkon.tutti.ui.home.toSegmentStates
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import cn.sparkon.tutti.ui.requests.NeedItemMark
import cn.sparkon.tutti.ui.requests.formatCompactRelativeMs
import cn.sparkon.tutti.ui.requests.rememberGlobalWaitingEntries
import sh.kettu.kit.client.sessionOutputs
import sh.kettu.kit.client.task
import sh.kettu.kit.model.BlockedReason
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PlanItem
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskDeliveryEntry
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadRequest
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

// ============================================================================
// Overview 聚合模型与四态分类（1:1 复刻 iOS OverviewModel.swift）
// ============================================================================

/** 总览视图三种呈现模式：收件箱 / 流程卡 / 时间轴。 */
private enum class OverviewMode(val key: String) {
    Inbox("inbox"),
    Flow("flow"),
    Timeline("timeline");

    companion object {
        fun fromKey(raw: String?): OverviewMode = entries.firstOrNull { it.key == raw } ?: Inbox
    }
}

/** Flow 视图分组维度：按状态 / 按项目。 */
private enum class OverviewGrouping { ByState, ByProject }

/** 工作四态桶（严格对齐 iOS OverviewModel 优先级）。 */
internal enum class OverviewBucket {
    NeedsYou,
    Ready,
    Running,
    Stopped,
}

/** 一条总览工作项（由 HomeNode + 异步拉取的 SessionOutputs / TaskView 拼装而成）。 */
private data class OverviewWorkItem(
    val node: HomeNode,
    val bucket: OverviewBucket,
    val outputs: SessionOutputs? = null,
    val taskView: TaskView? = null,
) {
    val id: String get() = node.id
    val title: String get() = node.session?.displayTitle ?: node.task?.title ?: KettuStrings.t("Untitled")
    val updatedAt: Double get() = node.updatedAt
    val projectLabel: String
        get() = if (node.scratch) KettuStrings.t("No project") else node.hostState.projectDisplayName(node.projectPath)

    val artifactsCount: Int
        get() = (outputs?.artifacts?.size ?: 0) +
            (taskView?.deliverables?.count { it is TaskDeliveryEntry.Deliverable.Document } ?: 0)

    val prUrls: List<String>
        get() = buildList {
            node.session?.prs?.forEach { add(it.url) }
            node.session?.pr?.url?.let { if (it !in this) add(it) }
            outputs?.references?.filter { "/pull/" in it }?.forEach { if (it !in this) add(it) }
            taskView?.deliverables?.filterIsInstance<TaskDeliveryEntry.Deliverable.PullRequest>()
                ?.forEach { if (it.url !in this) add(it.url) }
        }

    val summaryLine: String?
        get() {
            taskView?.needs?.firstOrNull()?.let { need ->
                return describeTaskNeed(need, taskView)
            }
            outputs?.reply?.lineSequence()?.firstOrNull { it.isNotBlank() }?.let { return it.trim() }
            node.session?.description?.takeIf { it.isNotBlank() }?.let { return it }
            return taskView?.text?.lineSequence()?.firstOrNull { it.isNotBlank() }?.trim()
        }
}

/** 计算给定 HomeNode 的 Overview 状态归属（同时供顶部角标使用）。 */
internal fun classifyOverviewBucket(
    node: HomeNode,
    outputs: SessionOutputs? = null,
    nowMs: Long = System.currentTimeMillis(),
): OverviewBucket {
    if (node.needsYou) return OverviewBucket.NeedsYou
    if (node.running || node.task?.status == TaskStatus.RUNNING) return OverviewBucket.Running

    val task = node.task
    if (task != null) {
        return when (task.status) {
            TaskStatus.DONE -> OverviewBucket.Ready
            else -> OverviewBucket.Stopped
        }
    }

    val session = node.session ?: return OverviewBucket.Stopped
    val failed = session.status == SessionStatus.FAILED ||
        session.endedReason == LastTurn.Reason.FAILED ||
        session.endedReason == LastTurn.Reason.LIMIT ||
        session.endedReason == LastTurn.Reason.CANCELLED
    if (failed) return OverviewBucket.Stopped

    val hasDeliverable = !session.prs.isNullOrEmpty() || session.pr != null ||
        (outputs?.artifacts?.isNotEmpty() == true)
    val planDone = session.plan != null && session.plan!!.total > 0 && session.plan!!.done >= session.plan!!.total
    val recentlyActive = (nowMs - session.updatedAt.toLong()) <= 24 * 3600_000L
    return if (hasDeliverable || planDone || (session.endedReason == LastTurn.Reason.END_TURN && recentlyActive)) {
        OverviewBucket.Ready
    } else {
        OverviewBucket.Stopped
    }
}

/** 计算主顶栏 Overview 按钮待处理角标数（所有主机 NeedsYou 总和，复用单槽建树缓存）。 */
internal fun computeOverviewAttentionCount(hosts: List<Pair<cn.sparkon.tutti.app.HostModel, cn.sparkon.tutti.app.HostUiState>>): Int {
    var count = 0
    for ((host, state) in hosts) {
        count += hostHomeDerivedCache(host, state).overviewAttentionCount
    }
    return count
}

// ============================================================================
// Overview 主屏幕（Inbox / Flow / Timeline 三态底栏）
// ============================================================================

@Composable
fun OverviewScreen(
    app: AppModel,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val prefs = remember { context.getSharedPreferences("kettu_overview_prefs", Context.MODE_PRIVATE) }
    val ui by app.state.collectAsState()
    val requestSnapshot by app.requests.state.collectAsState()
    val (globalWaitingEntries, allHostStates) = rememberGlobalWaitingEntries(app)
    val colors = Palette.colors

    var mode by remember { mutableStateOf(OverviewMode.fromKey(prefs.getString("mode", "inbox"))) }
    var grouping by remember { mutableStateOf(OverviewGrouping.ByState) }
    var flowBucketFilter by remember { mutableStateOf<OverviewBucket?>(null) }
    var inboxFilter by remember { mutableStateOf(InboxRequestFilter.All) }
    var selecting by remember { mutableStateOf(false) }
    var selectedIds by remember { mutableStateOf<Set<String>>(emptySet()) }
    var batchBusy by remember { mutableStateOf(false) }
    var menuExpanded by remember { mutableStateOf(false) }
    var refreshNonce by remember { mutableStateOf(0) }
    val snackbarHostState = remember { SnackbarHostState() }

    // Fold state: Running and Stopped stay folded in Inbox by default.
    var inboxRunningExpanded by remember { mutableStateOf(false) }
    var inboxStoppedExpanded by remember { mutableStateOf(false) }
    val expandedFlowCards = remember { mutableStateMapOf<String, Boolean>() }
    var selectedTimelineId by remember { mutableStateOf<String?>(null) }

    val scopedHosts = remember(ui.hosts, ui.hostFilter) {
        val chosen = ui.hostFilter?.let { id -> ui.hosts.firstOrNull { it.id == id } }
        if (chosen != null) listOf(chosen) else ui.hosts
    }
    val hostStates = scopedHosts.associate { it.id to it.state.collectAsState().value }
    val answersByHost = scopedHosts.associate { it.id to it.answers.state.collectAsState().value }
    val multipleHosts = scopedHosts.size > 1
    val showHostInInboxRows = ui.hostFilter == null && ui.hosts.size > 1

    val scopedWaitingEntries = remember(globalWaitingEntries, ui.hostFilter) {
        val filter = ui.hostFilter
        if (filter == null) globalWaitingEntries else globalWaitingEntries.filter { it.host.id == filter }
    }
    val filteredWaitingEntries = remember(scopedWaitingEntries, inboxFilter) {
        filterInboxEntries(scopedWaitingEntries, inboxFilter)
    }
    val filterCounts = remember(scopedWaitingEntries) {
        countInboxFilters(scopedWaitingEntries)
    }
    val visibleSafeIds = remember(filteredWaitingEntries) {
        filteredWaitingEntries.filter(::isInboxEntryBatchEligible).map { it.id }.toSet()
    }
    val activeSelectedEntries = remember(filteredWaitingEntries, selectedIds) {
        filteredWaitingEntries.filter { it.id in selectedIds && isInboxEntryBatchEligible(it) }
    }

    // Drop stale selections and exit Select mode when leaving Inbox or when nothing waits.
    LaunchedEffect(mode, scopedWaitingEntries, visibleSafeIds) {
        if (mode != OverviewMode.Inbox || scopedWaitingEntries.isEmpty()) {
            selecting = false
            selectedIds = emptySet()
        } else if (selectedIds.isNotEmpty()) {
            val cleaned = selectedIds.intersect(visibleSafeIds)
            if (cleaned != selectedIds) selectedIds = cleaned
        }
    }

    // Predictive back exits Select mode first before popping Overview.
    BackHandler(enabled = selecting) {
        selecting = false
        selectedIds = emptySet()
    }

    // Periodically tick relative wait durations while Overview is on screen.
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    val allNodes = remember(scopedHosts, hostStates) {
        scopedHosts.flatMap { host ->
            val st = hostStates[host.id] ?: return@flatMap emptyList()
            buildHostHomeTree(host, st)
        }.sortedByDescending { it.updatedAt }
    }

    // Concurrently fetch outputs/task views for the 24 most recent online nodes.
    val outputsCache = remember { mutableStateMapOf<String, SessionOutputs>() }
    val taskViewCache = remember { mutableStateMapOf<String, TaskView>() }
    val fetchSignature = remember(allNodes, refreshNonce) {
        allNodes.take(24).joinToString("|") { "${it.id}:${it.updatedAt.toLong()}" }
    }
    LaunchedEffect(fetchSignature) {
        val targets = allNodes
            .filter { it.hostState.linkVisual == HostLinkVisual.Online }
            .take(24)
        coroutineScope {
            targets.map { node ->
                async {
                    val s = node.session
                    val t = node.task
                    if (s != null) {
                        runCatching { node.host.client.sessionOutputs(s.id) }
                            .onSuccess { out ->
                                outputsCache[node.id] = out
                                app.requests.recordLastAgentText(node.host.id, s.id, out.reply)
                            }
                    } else if (t != null) {
                        runCatching { node.host.client.task(t.id) }
                            .onSuccess { taskViewCache[node.id] = it }
                    }
                }
            }.awaitAll()
        }
    }

    val items = remember(allNodes, outputsCache.toMap(), taskViewCache.toMap()) {
        allNodes.map { node ->
            val out = outputsCache[node.id]
            val tv = taskViewCache[node.id]
            OverviewWorkItem(
                node = node,
                bucket = classifyOverviewBucket(node, out),
                outputs = out,
                taskView = tv,
            )
        }
    }

    val needsYouItems = remember(items) { items.filter { it.bucket == OverviewBucket.NeedsYou } }
    val readyItems = remember(items) { items.filter { it.bucket == OverviewBucket.Ready } }
    val runningItems = remember(items) { items.filter { it.bucket == OverviewBucket.Running } }
    val stoppedItems = remember(items) { items.filter { it.bucket == OverviewBucket.Stopped } }

    fun runBatchAction(allow: Boolean) {
        if (batchBusy || activeSelectedEntries.isEmpty()) return
        val targets = activeSelectedEntries.mapNotNull { entry ->
            val sid = entry.sessionId ?: return@mapNotNull null
            val permReq = entry.request as? ThreadRequest.Permission ?: return@mapNotNull null
            BatchPermissionTarget(
                entryId = entry.id,
                sessionId = sid,
                request = permReq,
                answerer = entry.host.answers,
                onAnswered = {
                    app.requests.invalidateSession(entry.host.id, sid)
                    entry.host.scheduleRefresh()
                },
            )
        }
        if (targets.isEmpty()) return
        batchBusy = true
        scope.launch {
            val dispatch = try {
                executeBatchPermissionAnswers(
                    targets = targets,
                    allow = allow,
                    verifyBatchAllow = { app.lock.mayAllow() },
                )
            } finally {
                batchBusy = false
            }
            if (!dispatch.verified) return@launch
            selectedIds = emptySet()
            selecting = false
            val count = dispatch.dispatchedIds.size
            if (count > 0) {
                val msg = if (dispatch.failedIds.isNotEmpty()) {
                    KettuStrings.t("Some answers failed")
                } else if (allow) {
                    KettuStrings.tf("Allowed %lld permissions", count.toLong())
                } else {
                    KettuStrings.tf("Denied %lld permissions", count.toLong())
                }
                snackbarHostState.showSnackbar(msg)
            }
        }
    }

    val showBatchBar = mode == OverviewMode.Inbox && selecting && activeSelectedEntries.isNotEmpty()
    val showInboxSelectAction = mode == OverviewMode.Inbox && scopedWaitingEntries.isNotEmpty()

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            SecondaryTopBar(
                title = KettuStrings.t("Overview"),
                subtitle = if (ui.hostFilter != null) {
                    scopedHosts.firstOrNull()?.let { hostStates[it.id]?.name }
                } else {
                    null
                },
                onBack = {
                    if (selecting) {
                        selecting = false
                        selectedIds = emptySet()
                    } else {
                        onBack()
                    }
                },
                trailing = {
                    if (showInboxSelectAction) {
                        Text(
                            text = if (selecting) KettuStrings.t("Done") else KettuStrings.t("Select"),
                            style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .clickable {
                                    if (selecting) {
                                        selecting = false
                                        selectedIds = emptySet()
                                    } else {
                                        selecting = true
                                    }
                                }
                                .padding(horizontal = 10.dp, vertical = 8.dp),
                        )
                    } else {
                        Box {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(colors.card)
                                    .border(0.5.dp, colors.line, CircleShape)
                                    .clickable { menuExpanded = true },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.More, size = 18.dp, tint = colors.ink)
                            }
                            DropdownMenu(
                                expanded = menuExpanded,
                                onDismissRequest = { menuExpanded = false },
                                modifier = Modifier.background(colors.card),
                            ) {
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = KettuStrings.t("Group by state"),
                                            style = KettuType.buttonSmall,
                                            color = colors.ink,
                                        )
                                    },
                                    leadingIcon = {
                                        if (grouping == OverviewGrouping.ByState) {
                                            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                        }
                                    },
                                    onClick = {
                                        grouping = OverviewGrouping.ByState
                                        menuExpanded = false
                                    },
                                )
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = KettuStrings.t("Group by project"),
                                            style = KettuType.buttonSmall,
                                            color = colors.ink,
                                        )
                                    },
                                    leadingIcon = {
                                        if (grouping == OverviewGrouping.ByProject) {
                                            KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                        }
                                    },
                                    onClick = {
                                        grouping = OverviewGrouping.ByProject
                                        menuExpanded = false
                                    },
                                )
                                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = KettuStrings.t("Refresh"),
                                            style = KettuType.buttonSmall,
                                            color = colors.ink,
                                        )
                                    },
                                    leadingIcon = {
                                        KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.ink2)
                                    },
                                    onClick = {
                                        refreshNonce++
                                        menuExpanded = false
                                    },
                                )
                            }
                        }
                    }
                },
            )

            if (items.isEmpty() && scopedWaitingEntries.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(bottom = 84.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                        modifier = Modifier.padding(32.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Overview, size = 34.dp, tint = colors.faint)
                        Text(
                            text = KettuStrings.t("Nothing active across your computers"),
                            style = KettuType.rowTitle,
                            color = colors.ink2,
                        )
                        Text(
                            text = KettuStrings.t("Sessions and workflow tasks appear here as they run or finish."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                when (mode) {
                    OverviewMode.Inbox -> OverviewInboxContent(
                        allWaitingEntries = scopedWaitingEntries,
                        visibleEntries = filteredWaitingEntries,
                        filter = inboxFilter,
                        filterCounts = filterCounts,
                        onSelectFilter = { inboxFilter = it },
                        selecting = selecting,
                        selectedIds = selectedIds,
                        visibleSafeIds = visibleSafeIds,
                        onToggleSelectEntry = { entryId ->
                            selectedIds = if (entryId in selectedIds) selectedIds - entryId else selectedIds + entryId
                        },
                        onToggleSelectAllSafe = {
                            val allSelected = visibleSafeIds.isNotEmpty() && visibleSafeIds.all { it in selectedIds }
                            selectedIds = if (allSelected) selectedIds - visibleSafeIds else selectedIds + visibleSafeIds
                        },
                        onOpenRequest = { entry ->
                            app.requests.openSheet(
                                entryId = entry.id,
                                orderedIds = filteredWaitingEntries.map { it.id },
                            )
                        },
                        hostStates = allHostStates,
                        answersByHost = answersByHost,
                        requestSnapshot = requestSnapshot,
                        showHostInRows = showHostInInboxRows,
                        nowMs = nowMs,
                        ready = readyItems,
                        running = runningItems,
                        stopped = stoppedItems,
                        runningExpanded = inboxRunningExpanded,
                        stoppedExpanded = inboxStoppedExpanded,
                        onToggleRunning = { inboxRunningExpanded = !inboxRunningExpanded },
                        onToggleStopped = { inboxStoppedExpanded = !inboxStoppedExpanded },
                        multipleHosts = multipleHosts,
                        onOpenDetail = { item ->
                            onNavigate(AppRoute.OverviewDetail(item.node.host.id, item.node.parentId))
                        },
                        onOpenWork = { item -> navigateToWork(item.node, onNavigate) },
                    )
                    OverviewMode.Flow -> OverviewFlowContent(
                        items = items,
                        needsCount = needsYouItems.size,
                        readyCount = readyItems.size,
                        runningCount = runningItems.size,
                        stoppedCount = stoppedItems.size,
                        bucketFilter = flowBucketFilter,
                        onSelectFilter = { flowBucketFilter = it },
                        grouping = grouping,
                        multipleHosts = multipleHosts,
                        expandedCards = expandedFlowCards,
                        onToggleExpand = { id -> expandedFlowCards[id] = !(expandedFlowCards[id] ?: false) },
                        onOpenDetail = { item ->
                            onNavigate(AppRoute.OverviewDetail(item.node.host.id, item.node.parentId))
                        },
                        onOpenWork = { item -> navigateToWork(item.node, onNavigate) },
                        onNavigate = onNavigate,
                    )
                    OverviewMode.Timeline -> OverviewTimelineContent(
                        items = items,
                        multipleHosts = multipleHosts,
                        selectedId = selectedTimelineId,
                        onSelect = { id -> selectedTimelineId = if (selectedTimelineId == id) null else id },
                        onOpenDetail = { item ->
                            onNavigate(AppRoute.OverviewDetail(item.node.host.id, item.node.parentId))
                        },
                        onOpenWork = { item -> navigateToWork(item.node, onNavigate) },
                    )
                }
            }
        }

        // Bottom snackbar above the floating capsule / batch action bar.
        SnackbarHost(
            hostState = snackbarHostState,
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .navigationBarsPadding()
                .padding(start = 16.dp, end = 16.dp, bottom = 80.dp),
        ) { data ->
            Snackbar(
                snackbarData = data,
                containerColor = colors.toast,
                contentColor = colors.toastInk,
                shape = RoundedCornerShape(12.dp),
            )
        }

        if (showBatchBar) {
            OverviewBatchActionBar(
                selectedCount = activeSelectedEntries.size,
                busy = batchBusy,
                onDenyAll = { runBatchAction(allow = false) },
                onAllowAllOnce = { runBatchAction(allow = true) },
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth(),
            )
        } else {
            OverviewBottomModeCapsule(
                mode = mode,
                needsBadge = scopedWaitingEntries.size,
                onSelect = { next ->
                    mode = next
                    prefs.edit().putString("mode", next.key).apply()
                },
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(bottom = 14.dp),
            )
        }
    }
}

// ============================================================================
// Inbox view (one row per waiting request + Ready to deliver + folded Running/Stopped)
// ============================================================================

@Composable
private fun OverviewInboxContent(
    allWaitingEntries: List<WaitingRequestEntry>,
    visibleEntries: List<WaitingRequestEntry>,
    filter: InboxRequestFilter,
    filterCounts: InboxFilterCounts,
    onSelectFilter: (InboxRequestFilter) -> Unit,
    selecting: Boolean,
    selectedIds: Set<String>,
    visibleSafeIds: Set<String>,
    onToggleSelectEntry: (String) -> Unit,
    onToggleSelectAllSafe: () -> Unit,
    onOpenRequest: (WaitingRequestEntry) -> Unit,
    hostStates: Map<String, HostUiState>,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    requestSnapshot: RequestStore.Snapshot,
    showHostInRows: Boolean,
    nowMs: Long,
    ready: List<OverviewWorkItem>,
    running: List<OverviewWorkItem>,
    stopped: List<OverviewWorkItem>,
    runningExpanded: Boolean,
    stoppedExpanded: Boolean,
    onToggleRunning: () -> Unit,
    onToggleStopped: () -> Unit,
    multipleHosts: Boolean,
    onOpenDetail: (OverviewWorkItem) -> Unit,
    onOpenWork: (OverviewWorkItem) -> Unit,
) {
    val colors = Palette.colors
    val allSafeSelected = visibleSafeIds.isNotEmpty() && visibleSafeIds.all { it in selectedIds }

    Column(modifier = Modifier.fillMaxSize()) {
        if (allWaitingEntries.isNotEmpty()) {
            val chips = listOf(
                InboxRequestFilter.All to KettuStrings.t("All"),
                InboxRequestFilter.Permissions to KettuStrings.t("Permissions (inbox)"),
                InboxRequestFilter.Questions to KettuStrings.t("Questions (inbox)"),
                InboxRequestFilter.Plans to KettuStrings.t("Plans"),
            )
            LazyRow(
                modifier = Modifier.fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(chips, key = { it.first.name }) { (chipFilter, label) ->
                    val selected = filter == chipFilter
                    val count = filterCounts.countFor(chipFilter)
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (selected) colors.inkFill else colors.card)
                            .border(0.5.dp, if (selected) colors.inkFill else colors.line, RoundedCornerShape(999.dp))
                            .clickable { onSelectFilter(chipFilter) }
                            .padding(horizontal = 12.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Text(
                            text = label,
                            style = KettuType.pill,
                            color = if (selected) colors.onFill else colors.ink,
                        )
                        Text(
                            text = count.toString(),
                            style = KettuType.tag.tabular,
                            color = if (selected) colors.onFill.copy(alpha = 0.78f) else colors.ink3,
                        )
                    }
                }
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = 16.dp,
                end = 16.dp,
                top = if (allWaitingEntries.isNotEmpty()) 2.dp else 12.dp,
                bottom = 112.dp,
            ),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (allWaitingEntries.isEmpty() && ready.isEmpty()) {
                item(key = "inbox_clear", contentType = "overview_inbox_clear") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(38.dp)
                                    .clip(CircleShape)
                                    .background(colors.successTint),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Check, size = 18.dp, tint = colors.success)
                            }
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = KettuStrings.t("All caught up"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("No pending questions or deliveries waiting for review."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                }
            }

            if (allWaitingEntries.isNotEmpty()) {
                item(key = "hdr_needs", contentType = "overview_section_header") {
                    KettuSectionHeader(
                        title = KettuStrings.t("Needs you"),
                        count = if (filter == InboxRequestFilter.All) allWaitingEntries.size else visibleEntries.size,
                        trailing = if (selecting && visibleSafeIds.isNotEmpty()) {
                            {
                                Text(
                                    text = if (allSafeSelected) {
                                        KettuStrings.t("Deselect all")
                                    } else {
                                        KettuStrings.t("Select all safe permissions")
                                    },
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.primaryInk,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable(onClick = onToggleSelectAllSafe)
                                        .padding(horizontal = 6.dp, vertical = 4.dp),
                                )
                            }
                        } else {
                            null
                        },
                    )
                }

                if (visibleEntries.isEmpty()) {
                    item(key = "inbox_filter_empty", contentType = "overview_inbox_empty_filter") {
                        KettuCard(
                            modifier = Modifier.fillMaxWidth(),
                            padding = PaddingValues(horizontal = 14.dp, vertical = 14.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("No matching requests"),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                } else {
                    items(visibleEntries, key = { "req/${it.id}" }, contentType = { "overview_inbox_request_row" }) { entry ->
                        val sessionAnswers = entry.sessionId
                            ?.let { sid -> answersByHost[entry.host.id]?.get(sid) }
                            ?: SessionAnswers()
                        val row = buildInboxRowModel(
                            entry = entry,
                            hostStates = hostStates,
                            snapshot = requestSnapshot,
                            sessionAnswers = sessionAnswers,
                            showHost = showHostInRows,
                        )
                        val checked = entry.id in selectedIds
                        OverviewInboxRequestRow(
                            entry = entry,
                            row = row,
                            hostStates = hostStates,
                            selecting = selecting,
                            checked = checked,
                            nowMs = nowMs,
                            onClick = {
                                if (selecting) {
                                    if (row.batchEligible) onToggleSelectEntry(entry.id)
                                } else {
                                    onOpenRequest(entry)
                                }
                            },
                        )
                    }
                }
            }

            if (ready.isNotEmpty()) {
                item(key = "hdr_ready", contentType = "overview_section_header") {
                    KettuSectionHeader(
                        title = KettuStrings.t("Ready to deliver"),
                        count = ready.size,
                        modifier = Modifier.padding(horizontal = 0.dp),
                    )
                }
                items(ready, key = { "ready/${it.id}" }, contentType = { "overview_work_card" }) { item ->
                    OverviewWorkCard(
                        item = item,
                        multipleHosts = multipleHosts,
                        expandedChildren = false,
                        onToggleChildren = null,
                        onOpenDetail = { onOpenDetail(item) },
                        onOpenWork = { onOpenWork(item) },
                        onNavigate = {},
                    )
                }
            }

            if (running.isNotEmpty()) {
                item(key = "fold_running", contentType = "overview_fold_row") {
                    OverviewFoldRow(
                        title = KettuStrings.t("Running"),
                        count = running.size,
                        accent = colors.fox,
                        expanded = runningExpanded,
                        onClick = onToggleRunning,
                    )
                }
                if (runningExpanded) {
                    items(running, key = { "run/${it.id}" }, contentType = { "overview_work_card" }) { item ->
                        OverviewWorkCard(
                            item = item,
                            multipleHosts = multipleHosts,
                            expandedChildren = false,
                            onToggleChildren = null,
                            onOpenDetail = { onOpenDetail(item) },
                            onOpenWork = { onOpenWork(item) },
                            onNavigate = {},
                        )
                    }
                }
            }

            if (stopped.isNotEmpty()) {
                item(key = "fold_stopped", contentType = "overview_fold_row") {
                    OverviewFoldRow(
                        title = KettuStrings.t("Stopped"),
                        count = stopped.size,
                        accent = colors.ink3,
                        expanded = stoppedExpanded,
                        onClick = onToggleStopped,
                    )
                }
                if (stoppedExpanded) {
                    items(stopped, key = { "stop/${it.id}" }, contentType = { "overview_work_card" }) { item ->
                        OverviewWorkCard(
                            item = item,
                            multipleHosts = multipleHosts,
                            expandedChildren = false,
                            onToggleChildren = null,
                            onOpenDetail = { onOpenDetail(item) },
                            onOpenWork = { onOpenWork(item) },
                            onNavigate = {},
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun OverviewInboxRequestRow(
    entry: WaitingRequestEntry,
    row: OverviewInboxRowModel,
    hostStates: Map<String, HostUiState>,
    selecting: Boolean,
    checked: Boolean,
    nowMs: Long,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val rowEnabled = !selecting || row.batchEligible
    val kindColor = when (row.kindTone) {
        InboxKindTone.Destructive -> colors.dangerStrong
        InboxKindTone.Risky -> colors.att
        InboxKindTone.Normal -> colors.ink3
    }

    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(enabled = rowEnabled, onClick = onClick),
        backgroundColor = if (selecting && checked) colors.controlTint else colors.card,
        borderColor = if (selecting && checked) colors.control else colors.line,
        padding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (selecting) {
                InboxSelectionCircle(
                    checked = checked,
                    enabled = row.batchEligible,
                )
            }
            NeedItemMark(
                item = entry.needItem,
                bot = entry.needItem.bot(hostStates),
                size = if (selecting) 28.dp else 30.dp,
            )
            Column(
                modifier = Modifier
                    .weight(1f)
                    .alpha(if (selecting && !row.batchEligible) 0.55f else 1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = row.title,
                    style = if (row.isTitleMono) {
                        KettuType.code.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium)
                    } else {
                        KettuType.rowTitle
                    },
                    color = colors.ink,
                    maxLines = if (row.isTitleMono) 1 else 2,
                    overflow = TextOverflow.Ellipsis,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = row.kindLabel,
                        style = KettuType.facts.copy(
                            fontWeight = if (row.kindTone == InboxKindTone.Destructive) FontWeight.Medium else FontWeight.Normal,
                        ),
                        color = kindColor,
                        maxLines = 1,
                    )
                    Text(
                        text = "·",
                        style = KettuType.facts,
                        color = colors.faint,
                    )
                    Text(
                        text = row.sessionName,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (row.showHost) {
                        Text(
                            text = "·",
                            style = KettuType.facts,
                            color = colors.faint,
                        )
                        HostSystemIcon(
                            system = row.hostPlatform,
                            size = 11.dp,
                            tint = colors.ink3,
                        )
                        Text(
                            text = row.hostName,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (!row.failureMessage.isNullOrBlank()) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.AlertCircle, size = 12.dp, tint = colors.dangerStrong)
                        Text(
                            text = row.failureMessage,
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
            Text(
                text = formatCompactRelativeMs(row.askedAt.toLong(), nowMs),
                style = KettuType.tag.tabular,
                color = colors.faint,
            )
        }
    }
}

@Composable
private fun InboxSelectionCircle(
    checked: Boolean,
    enabled: Boolean,
) {
    val colors = Palette.colors
    when {
        !enabled -> Box(
            modifier = Modifier
                .size(20.dp)
                .alpha(0.38f)
                .clip(CircleShape)
                .background(colors.subtle)
                .border(1.25.dp, colors.lineStrong, CircleShape),
        )
        checked -> Box(
            modifier = Modifier
                .size(20.dp)
                .clip(CircleShape)
                .background(colors.control),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
        }
        else -> Box(
            modifier = Modifier
                .size(20.dp)
                .clip(CircleShape)
                .border(1.5.dp, colors.lineStrong, CircleShape),
        )
    }
}

@Composable
private fun OverviewBatchActionBar(
    selectedCount: Int,
    busy: Boolean,
    onDenyAll: () -> Unit,
    onAllowAllOnce: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Surface(
        modifier = modifier
            .shadow(elevation = 10.dp),
        color = colors.card,
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
                horizontalArrangement = Arrangement.spacedBy(10.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                KettuButton(
                    text = KettuStrings.tf("Deny all (%lld)", selectedCount.toLong()),
                    style = KettuButtonStyle.Subtle,
                    enabled = !busy,
                    onClick = onDenyAll,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.tf("Allow all once (%lld)", selectedCount.toLong()),
                    style = KettuButtonStyle.Primary,
                    enabled = !busy,
                    onClick = onAllowAllOnce,
                    modifier = Modifier.weight(1.2f),
                )
            }
        }
    }
}

@Composable
private fun OverviewFoldRow(
    title: String,
    count: Int,
    accent: Color,
    expanded: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick),
        padding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(8.dp)
                    .clip(CircleShape)
                    .background(accent),
            )
            Text(
                text = title,
                style = KettuType.rowTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            Text(text = count.toString(), style = KettuType.facts, color = colors.ink3)
            KettuIconView(
                icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                size = 16.dp,
                tint = colors.faint,
            )
        }
    }
}

// ============================================================================
// Flow 视图（主干工作 + 分支子会话树 + 四态筛选芯片）
// ============================================================================

@Composable
private fun OverviewFlowContent(
    items: List<OverviewWorkItem>,
    needsCount: Int,
    readyCount: Int,
    runningCount: Int,
    stoppedCount: Int,
    bucketFilter: OverviewBucket?,
    onSelectFilter: (OverviewBucket?) -> Unit,
    grouping: OverviewGrouping,
    multipleHosts: Boolean,
    expandedCards: Map<String, Boolean>,
    onToggleExpand: (String) -> Unit,
    onOpenDetail: (OverviewWorkItem) -> Unit,
    onOpenWork: (OverviewWorkItem) -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val filtered = remember(items, bucketFilter) {
        if (bucketFilter == null) items else items.filter { it.bucket == bucketFilter }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // 顶部四态计数过滤胶囊
        LazyRow(
            modifier = Modifier.fillMaxWidth(),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 10.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val chips = listOf(
                Triple(null, KettuStrings.t("All"), items.size),
                Triple(OverviewBucket.NeedsYou, KettuStrings.t("Needs you"), needsCount),
                Triple(OverviewBucket.Ready, KettuStrings.t("Ready"), readyCount),
                Triple(OverviewBucket.Running, KettuStrings.t("Running"), runningCount),
                Triple(OverviewBucket.Stopped, KettuStrings.t("Stopped"), stoppedCount),
            )
            items(chips, key = { it.first?.name ?: "ALL" }) { (bucket, label, count) ->
                val selected = bucketFilter == bucket
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(if (selected) colors.inkFill else colors.card)
                        .border(0.5.dp, if (selected) colors.inkFill else colors.line, RoundedCornerShape(999.dp))
                        .clickable { onSelectFilter(bucket) }
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = label,
                        style = KettuType.pill,
                        color = if (selected) colors.onFill else colors.ink,
                    )
                    Text(
                        text = count.toString(),
                        style = KettuType.tag,
                        color = if (selected) colors.onFill.copy(alpha = 0.78f) else colors.ink3,
                    )
                }
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 2.dp, bottom = 104.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (grouping == OverviewGrouping.ByProject) {
                val byProject = filtered.groupBy { it.projectLabel }.entries.sortedBy { it.key.lowercase() }
                byProject.forEach { (project, groupItems) ->
                    val sampleNode = groupItems.firstOrNull()?.node
                    val projectIcon = if (sampleNode == null || sampleNode.scratch) {
                        null
                    } else {
                        sampleNode.hostState.projectIcon(sampleNode.projectPath)
                    }
                    item(key = "proj_hdr/$project", contentType = "overview_project_header") {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 6.dp, bottom = 2.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            if (sampleNode?.scratch == true) {
                                KettuIconView(icon = KettuIcon.Chat, size = 14.dp, tint = colors.ink3)
                            } else {
                                ProjectIconMark(
                                    icon = projectIcon,
                                    size = 15.dp,
                                    defaultTint = colors.folder,
                                    iconDefaultTint = colors.iconInk,
                                )
                            }
                            Text(
                                text = project,
                                style = KettuType.section,
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = groupItems.size.toString(),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                    }
                    items(groupItems, key = { "flow/${it.id}" }, contentType = { "overview_work_card" }) { item ->
                        OverviewWorkCard(
                            item = item,
                            multipleHosts = multipleHosts,
                            expandedChildren = expandedCards[item.id] ?: item.node.defaultOpen,
                            onToggleChildren = if (item.node.children.isNotEmpty() || item.node.subagents.isNotEmpty()) {
                                { onToggleExpand(item.id) }
                            } else {
                                null
                            },
                            onOpenDetail = { onOpenDetail(item) },
                            onOpenWork = { onOpenWork(item) },
                            onNavigate = onNavigate,
                        )
                    }
                }
            } else {
                val bucketsOrder = listOf(
                    OverviewBucket.NeedsYou to KettuStrings.t("Needs you"),
                    OverviewBucket.Running to KettuStrings.t("Running"),
                    OverviewBucket.Ready to KettuStrings.t("Ready to deliver"),
                    OverviewBucket.Stopped to KettuStrings.t("Stopped"),
                )
                bucketsOrder.forEach { (bucket, title) ->
                    val list = filtered.filter { it.bucket == bucket }
                    if (list.isNotEmpty()) {
                        item(key = "bucket_hdr/${bucket.name}", contentType = "overview_section_header") {
                            KettuSectionHeader(
                                title = title,
                                count = list.size,
                                modifier = Modifier.padding(horizontal = 0.dp),
                            )
                        }
                        items(list, key = { "flow/${it.id}" }, contentType = { "overview_work_card" }) { item ->
                            OverviewWorkCard(
                                item = item,
                                multipleHosts = multipleHosts,
                                expandedChildren = expandedCards[item.id] ?: item.node.defaultOpen,
                                onToggleChildren = if (item.node.children.isNotEmpty() || item.node.subagents.isNotEmpty()) {
                                    { onToggleExpand(item.id) }
                                } else {
                                    null
                                },
                                onOpenDetail = { onOpenDetail(item) },
                                onOpenWork = { onOpenWork(item) },
                                onNavigate = onNavigate,
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 总览主工作卡片（同时用于 Inbox 与 Flow）。 */
@Composable
private fun OverviewWorkCard(
    item: OverviewWorkItem,
    multipleHosts: Boolean,
    expandedChildren: Boolean,
    onToggleChildren: (() -> Unit)?,
    onOpenDetail: () -> Unit,
    onOpenWork: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val node = item.node
    val totalBranches = node.children.size + node.subagents.size

    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpenDetail),
        padding = PaddingValues(14.dp),
    ) {
        // 顶行：状态徽标 + 标题 + 时间
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (node.task != null) {
                WorkflowSegmentedRing(steps = node.task.toSegmentStates(), size = 26.dp, strokeWidth = 3.dp)
            } else if (node.session != null) {
                SessionAgentBubble(agentId = node.session.agentId)
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = item.title,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                val subtitle = buildList {
                    if (multipleHosts) add(node.hostState.name)
                    add(item.projectLabel)
                    (node.session?.branch ?: node.task?.branch)?.takeIf { it.isNotBlank() }?.let { add(it) }
                }.joinToString(" · ")
                Text(
                    text = subtitle,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Column(horizontalAlignment = Alignment.End, verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Text(
                    text = formatRelativeClock(item.updatedAt),
                    style = KettuType.tag,
                    color = colors.faint,
                )
                when (item.bucket) {
                    OverviewBucket.NeedsYou -> AttentionDot(size = 7.dp)
                    OverviewBucket.Running -> TypingDotsCapsule(
                        connected = node.hostState.linkVisual == HostLinkVisual.Online,
                        compact = true,
                    )
                    OverviewBucket.Ready -> KettuTag(
                        text = KettuStrings.t("Ready"),
                        color = colors.success,
                        background = colors.successTint,
                    )
                    OverviewBucket.Stopped -> Unit
                }
            }
        }

        // 进展摘要或阻塞提示
        item.summaryLine?.let { line ->
            Spacer(Modifier.height(8.dp))
            Text(
                text = line,
                style = KettuType.facts,
                color = if (item.bucket == OverviewBucket.NeedsYou) colors.att else colors.ink2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }

        // 底部指标胶囊行（步骤进度 / PR / Artifacts / 分支数 + 打开快捷入口）
        Spacer(Modifier.height(10.dp))
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val plan = node.session?.plan
            val task = node.task
            val outPlan = item.outputs?.plan
            when {
                task != null && task.steps.isNotEmpty() -> {
                    val done = task.steps.count { it.state == StepState.DONE }
                    KettuTag(
                        text = KettuStrings.tf("%lld/%lld steps", done, task.steps.size),
                        color = colors.ink2,
                        background = colors.subtle,
                    )
                }
                plan != null && plan.total > 0 -> {
                    PlanProgressRing(completed = plan.done, total = plan.total, size = 13.dp)
                }
                !outPlan.isNullOrEmpty() -> {
                    val done = outPlan.count { it.status == PlanItem.Status.COMPLETED }
                    PlanProgressRing(completed = done, total = outPlan.size, size = 13.dp)
                }
                else -> {
                    Text(text = KettuStrings.t("No plan"), style = KettuType.tag, color = colors.faint)
                }
            }

            if (item.prUrls.isNotEmpty()) {
                KettuTag(
                    text = KettuStrings.tf("%lld PR", item.prUrls.size),
                    color = colors.ghOpen,
                    background = colors.successTint,
                )
            }
            if (item.artifactsCount > 0) {
                KettuTag(
                    text = KettuStrings.tf("%lld artifacts", item.artifactsCount),
                    color = colors.control,
                    background = colors.controlTint,
                )
            }

            Spacer(Modifier.weight(1f))

            if (onToggleChildren != null && totalBranches > 0) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.subtle)
                        .clickable(onClick = onToggleChildren)
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Subsession, size = 13.dp, tint = colors.ink2)
                    Text(text = totalBranches.toString(), style = KettuType.tag, color = colors.ink2)
                    KettuIconView(
                        icon = if (expandedChildren) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                        size = 12.dp,
                        tint = colors.ink3,
                    )
                }
            }

            Text(
                text = KettuStrings.t("Open"),
                style = KettuType.buttonSmall,
                color = colors.control,
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.primaryBg)
                    .clickable(onClick = onOpenWork)
                    .padding(horizontal = 10.dp, vertical = 4.dp),
            )
        }

        // Flow 模式下展开的分支子会话与子 Agent 树
        AnimatedVisibility(visible = expandedChildren && totalBranches > 0) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 10.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Spacer(Modifier.height(2.dp))
                node.children.forEach { child ->
                    OverviewBranchRow(
                        child = child,
                        onClick = {
                            val sid = child.sessionId
                            if (sid != null) {
                                onNavigate(AppRoute.Session(SessionRef(node.host.id, sid)))
                            } else if (node.task != null) {
                                onNavigate(AppRoute.Task(TaskRef(node.host.id, node.task.id)))
                            }
                        },
                    )
                }
                node.subagents.forEach { sub ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle)
                            .clickable { onNavigate(AppRoute.Session(SessionRef(node.host.id, sub.id))) }
                            .padding(horizontal = 10.dp, vertical = 7.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        AgentMark(agentId = sub.agentId, size = 16.dp)
                        Text(
                            text = sub.displayTitle,
                            style = KettuType.facts,
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (sub.isWaitingUser) {
                            AttentionDot(size = 6.dp)
                        } else if (sub.isWorking) {
                            TypingDotsCapsule(compact = true)
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun OverviewBranchRow(
    child: HomeChild,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val title = child.step?.name ?: child.session?.displayTitle ?: KettuStrings.t("Sub-session")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = if (child.level > 1) 14.dp else 0.dp)
            .clip(RoundedCornerShape(8.dp))
            .background(colors.subtle)
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        val aid = child.agentId
        if (aid != null) {
            AgentMark(agentId = aid, size = 16.dp)
        } else {
            KettuIconView(icon = KettuIcon.Subsession, size = 15.dp, tint = colors.ink3)
        }
        Text(
            text = title,
            style = KettuType.facts,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        when {
            child.waits -> AttentionDot(size = 6.dp)
            child.running -> TypingDotsCapsule(compact = true)
            child.step?.state == StepState.DONE -> KettuIconView(icon = KettuIcon.CheckCircle, size = 14.dp, tint = colors.ok)
            child.step?.state == StepState.ERROR -> KettuIconView(icon = KettuIcon.AlertCircle, size = 14.dp, tint = colors.dangerStrong)
        }
    }
}

// ============================================================================
// Timeline 视图（近 2 小时跨主机可视化时间轴）
// ============================================================================

@Composable
private fun OverviewTimelineContent(
    items: List<OverviewWorkItem>,
    multipleHosts: Boolean,
    selectedId: String?,
    onSelect: (String) -> Unit,
    onOpenDetail: (OverviewWorkItem) -> Unit,
    onOpenWork: (OverviewWorkItem) -> Unit,
) {
    val colors = Palette.colors
    val nowMs = remember(items) { System.currentTimeMillis() }
    val windowMs = 2 * 3600_000L
    val startWindowMs = nowMs - windowMs
    val timeFmt = remember { SimpleDateFormat("HH:mm", Locale.getDefault()) }

    val sorted = remember(items) { items.sortedByDescending { it.updatedAt } }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 12.dp, bottom = 104.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // 顶部 2 小时时间刻度轴头
        item(key = "tl_axis", contentType = "overview_timeline_axis") {
            KettuCard(padding = PaddingValues(horizontal = 14.dp, vertical = 10.dp)) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.SpaceBetween,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    val ticks = listOf(0L, 30L, 60L, 90L)
                    ticks.forEach { mins ->
                        Text(
                            text = timeFmt.format(Date(startWindowMs + mins * 60_000L)),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    Text(
                        text = KettuStrings.t("Now (axis)"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.fox,
                    )
                }
            }
        }

        items(sorted, key = { "tl/${it.id}" }, contentType = { "overview_timeline_row" }) { item ->
            val selected = selectedId == item.id
            val barColor = when (item.bucket) {
                OverviewBucket.Running -> colors.fox
                OverviewBucket.NeedsYou -> colors.limitWarn
                OverviewBucket.Ready -> colors.ok
                OverviewBucket.Stopped -> {
                    val failed = item.node.session?.status == SessionStatus.FAILED ||
                        item.node.session?.endedReason == LastTurn.Reason.FAILED ||
                        item.node.task?.error == true
                    if (failed) colors.dangerStrong else colors.faint
                }
            }
            val startTs = (item.node.session?.turnStartedAt ?: item.node.session?.createdAt ?: item.node.task?.createdAt ?: item.updatedAt).toLong()
            val endTs = if (item.bucket == OverviewBucket.Running || item.bucket == OverviewBucket.NeedsYou) {
                nowMs
            } else {
                item.updatedAt.toLong().coerceAtLeast(startTs + 120_000L)
            }
            val startRatio = ((startTs - startWindowMs).toFloat() / windowMs.toFloat()).coerceIn(0f, 0.94f)
            val endRatio = ((endTs - startWindowMs).toFloat() / windowMs.toFloat()).coerceIn(startRatio + 0.05f, 1f)

            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { onSelect(item.id) },
                borderColor = if (selected) colors.control else colors.line,
                padding = PaddingValues(12.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (item.node.session != null) {
                        AgentMark(agentId = item.node.session.agentId, size = 16.dp)
                    } else {
                        KettuIconView(icon = KettuIcon.Workflow, size = 16.dp, tint = colors.ink2)
                    }
                    Text(
                        text = item.title,
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = formatShortAgo(item.updatedAt),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }

                Spacer(Modifier.height(8.dp))

                // 阶段色条 Canvas（含 30 分钟刻度网格、等待态斜纹与右侧狐狸橙 Now 线）
                val gridColor = colors.lineSubtle
                val trackColor = colors.subtle
                val foxColor = colors.fox
                val striped = item.bucket == OverviewBucket.NeedsYou
                Canvas(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(18.dp),
                ) {
                    val h = size.height
                    val w = size.width
                    drawRoundRect(
                        color = trackColor,
                        cornerRadius = CornerRadius(6.dp.toPx(), 6.dp.toPx()),
                    )
                    // 30 分钟纵向虚线刻度
                    for (i in 1..3) {
                        val x = w * (i / 4f)
                        drawLine(
                            color = gridColor,
                            start = Offset(x, 0f),
                            end = Offset(x, h),
                            strokeWidth = 1.dp.toPx(),
                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(4f, 4f)),
                        )
                    }
                    // 工作活动色条
                    val left = w * startRatio
                    val barW = (w * (endRatio - startRatio)).coerceAtLeast(10.dp.toPx())
                    drawRoundRect(
                        color = barColor.copy(alpha = if (striped) 0.25f else 0.88f),
                        topLeft = Offset(left, 2.dp.toPx()),
                        size = Size(barW.coerceAtMost(w - left), h - 4.dp.toPx()),
                        cornerRadius = CornerRadius(5.dp.toPx(), 5.dp.toPx()),
                    )
                    if (striped) {
                        var sx = left
                        val step = 7.dp.toPx()
                        val right = (left + barW).coerceAtMost(w)
                        while (sx < right) {
                            drawLine(
                                color = barColor,
                                start = Offset(sx, h - 2.dp.toPx()),
                                end = Offset((sx + 6.dp.toPx()).coerceAtMost(right), 2.dp.toPx()),
                                strokeWidth = 1.6.dp.toPx(),
                            )
                            sx += step
                        }
                    }
                    // 右侧狐狸橙 Now 基准线
                    drawLine(
                        color = foxColor,
                        start = Offset(w - 1.dp.toPx(), 0f),
                        end = Offset(w - 1.dp.toPx(), h),
                        strokeWidth = 2.dp.toPx(),
                    )
                }

                // 点击卡片时展开详情提示气泡
                AnimatedVisibility(visible = selected) {
                    Column(modifier = Modifier.padding(top = 10.dp), verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        val meta = buildList {
                            if (multipleHosts) add(item.node.hostState.name)
                            add(item.projectLabel)
                            item.node.session?.turnStartedAt?.let {
                                if (item.bucket == OverviewBucket.Running) {
                                    add(KettuStrings.tf("Running %@", formatElapsedSince(it)))
                                }
                            }
                        }.joinToString(" · ")
                        Text(text = meta, style = KettuType.facts, color = colors.ink2)
                        item.summaryLine?.let {
                            Text(
                                text = it,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                            KettuButton(
                                text = KettuStrings.t("Details"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = { onOpenDetail(item) },
                            )
                            KettuButton(
                                text = if (item.node.isTask) KettuStrings.t("Open task") else KettuStrings.t("Open session"),
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                onClick = { onOpenWork(item) },
                            )
                        }
                    }
                }
            }
        }
    }
}

/** 底部三态浮动模式切换胶囊（Inbox / Flow / Timeline）。 */
@Composable
private fun OverviewBottomModeCapsule(
    mode: OverviewMode,
    needsBadge: Int,
    onSelect: (OverviewMode) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val tabs = listOf(
        Triple(OverviewMode.Inbox, KettuStrings.t("Inbox"), KettuIcon.Inbox),
        Triple(OverviewMode.Flow, KettuStrings.t("Flow"), KettuIcon.Flow),
        Triple(OverviewMode.Timeline, KettuStrings.t("Timeline"), KettuIcon.Clock),
    )
    Surface(
        modifier = modifier
            .shadow(elevation = 10.dp, shape = CircleShape)
            .border(0.5.dp, colors.line, CircleShape),
        shape = CircleShape,
        color = colors.card.copy(alpha = 0.96f),
    ) {
        Row(
            modifier = Modifier.padding(horizontal = 6.dp, vertical = 5.dp),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            tabs.forEach { (itemMode, label, icon) ->
                val selected = mode == itemMode
                Row(
                    modifier = Modifier
                        .clip(CircleShape)
                        .background(if (selected) colors.inkFill else Color.Transparent)
                        .clickable { onSelect(itemMode) }
                        .padding(horizontal = 14.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(
                        icon = icon,
                        size = 16.dp,
                        tint = if (selected) colors.onFill else colors.ink2,
                    )
                    Text(
                        text = label,
                        style = KettuType.buttonSmall,
                        color = if (selected) colors.onFill else colors.ink2,
                    )
                    if (itemMode == OverviewMode.Inbox && needsBadge > 0) {
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (selected) colors.fox else colors.attTint)
                                .padding(horizontal = 5.dp, vertical = 1.dp),
                        ) {
                            Text(
                                text = if (needsBadge > 99) "99+" else needsBadge.toString(),
                                style = KettuType.tag.tabular,
                                color = if (selected) Color.White else colors.att,
                            )
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// Overview 详情页（1:1 复刻 iOS OverviewDetail.swift）
// ============================================================================

@Composable
fun OverviewDetailScreen(
    app: AppModel,
    hostId: String,
    parentId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val _langGuard = langVersion
    val context = LocalContext.current
    val colors = Palette.colors
    val host = remember(hostId) { app.hostById(hostId) }

    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    if (host == null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.desk)
                .navigationBarsPadding(),
        ) {
            SecondaryTopBar(title = KettuStrings.t("Overview"), onBack = onBack)
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = KettuStrings.t("Computer not found"), style = KettuType.body, color = colors.ink3)
            }
        }
        return
    }

    val hostState by host.state.collectAsState()
    val node = remember(hostState, parentId) {
        buildHostHomeTree(host, hostState).firstOrNull { it.parentId == parentId }
    }

    var outputs by remember { mutableStateOf<SessionOutputs?>(null) }
    var taskView by remember { mutableStateOf<TaskView?>(null) }

    LaunchedEffect(hostId, parentId, hostState.linkVisual) {
        if (hostState.linkVisual != HostLinkVisual.Online) return@LaunchedEffect
        val target = buildHostHomeTree(host, hostState).firstOrNull { it.parentId == parentId } ?: return@LaunchedEffect
        if (target.session != null) {
            runCatching { host.client.sessionOutputs(target.session.id) }.onSuccess { outputs = it }
        } else if (target.task != null) {
            runCatching { host.client.task(target.task.id) }.onSuccess { taskView = it }
        }
    }

    if (node == null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.desk)
                .navigationBarsPadding(),
        ) {
            SecondaryTopBar(title = KettuStrings.t("Overview"), onBack = onBack)
            Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                Text(text = KettuStrings.t("Session or task no longer exists"), style = KettuType.body, color = colors.ink3)
            }
        }
        return
    }

    val item = remember(node, outputs, taskView) {
        OverviewWorkItem(
            node = node,
            bucket = classifyOverviewBucket(node, outputs),
            outputs = outputs,
            taskView = taskView,
        )
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        Column(modifier = Modifier.fillMaxSize()) {
            SecondaryTopBar(
                title = if (node.isTask) KettuStrings.t("Task overview") else KettuStrings.t("Session overview"),
                subtitle = hostState.name,
                onBack = onBack,
            )

            LazyColumn(
                modifier = Modifier.fillMaxSize(),
                contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 14.dp, bottom = 104.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // 顶部摘要主卡片
                item(key = "detail_hero") {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            OverviewBucketBadge(item.bucket)
                            Spacer(Modifier.weight(1f))
                            Text(
                                text = formatRelativeClock(item.updatedAt),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        Spacer(Modifier.height(10.dp))
                        Text(
                            text = item.title,
                            style = KettuType.hello,
                            color = colors.ink,
                        )
                        Spacer(Modifier.height(8.dp))
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            HostSystemIcon(system = hostState.platform, size = 14.dp, tint = colors.ink3)
                            Text(
                                text = "${hostState.name} · ${item.projectLabel}",
                                style = KettuType.facts,
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        val branch = node.session?.branch ?: node.task?.branch
                        if (!branch.isNullOrBlank()) {
                            Spacer(Modifier.height(4.dp))
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Branch, size = 13.dp, tint = colors.ink3)
                                Text(text = branch, style = KettuType.code, color = colors.ink2)
                            }
                        }
                    }
                }

                // 最新进展 / 阻塞摘要
                item.summaryLine?.let { summary ->
                    item(key = "detail_summary") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.t("Summary"),
                                style = KettuType.section,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(6.dp))
                            Text(
                                text = summary,
                                style = KettuType.body,
                                color = colors.ink,
                            )
                        }
                    }
                }

                // To take 产出与交付物区（PR / Artifact / Files / Links）
                val deliverables = taskView?.deliverables.orEmpty()
                val artifacts = outputs?.artifacts.orEmpty()
                if (item.prUrls.isNotEmpty() || artifacts.isNotEmpty() || deliverables.isNotEmpty()) {
                    item(key = "detail_outputs") {
                        KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                            Text(
                                text = KettuStrings.t("To take"),
                                style = KettuType.section,
                                color = colors.ink3,
                                modifier = Modifier.padding(start = 14.dp, end = 14.dp, top = 12.dp, bottom = 6.dp),
                            )
                            item.prUrls.forEach { url ->
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { pendingExternalUrl = url }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Pr, size = 17.dp, tint = colors.ghOpen)
                                    Text(
                                        text = url.removePrefix("https://github.com/"),
                                        style = KettuType.buttonSmall,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.faint)
                                }
                            }
                            artifacts.forEach { art ->
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onNavigate(AppRoute.Artifact(host.id, art.id)) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Artifacts, size = 17.dp, tint = colors.control)
                                    Text(
                                        text = art.title.ifBlank { KettuStrings.t("Artifact") },
                                        style = KettuType.buttonSmall,
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                }
                            }
                            deliverables.forEach { d ->
                                when (d) {
                                    is TaskDeliveryEntry.Deliverable.Document -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { onNavigate(AppRoute.Artifact(host.id, d.artifactId)) }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.Doc, size = 17.dp, tint = colors.control)
                                            Text(
                                                text = d.title,
                                                style = KettuType.buttonSmall,
                                                color = colors.ink,
                                                modifier = Modifier.weight(1f),
                                            )
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.File -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        val deliverableProjectPath = taskView?.summary?.projectPath
                                            ?.takeIf { it.isNotBlank() }
                                            ?: node.projectPath
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable {
                                                    openDeliverableFile(
                                                        hostId = host.id,
                                                        projectPath = deliverableProjectPath,
                                                        rawPath = d.path,
                                                        onNavigate = onNavigate,
                                                        onError = { app.showToast(it) },
                                                    )
                                                }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.File, size = 17.dp, tint = colors.ink2)
                                            Column(modifier = Modifier.weight(1f)) {
                                                Text(
                                                    text = d.title.ifBlank { deliverableFileDisplayName(d.path) },
                                                    style = KettuType.buttonSmall,
                                                    color = colors.ink,
                                                )
                                                Text(text = d.path, style = KettuType.code, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                            }
                                            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.Link -> {
                                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clickable { pendingExternalUrl = d.url }
                                                .padding(horizontal = 14.dp, vertical = 11.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = KettuIcon.Link, size = 17.dp, tint = colors.control)
                                            Text(text = d.title, style = KettuType.buttonSmall, color = colors.ink, modifier = Modifier.weight(1f))
                                            KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.faint)
                                        }
                                    }
                                    is TaskDeliveryEntry.Deliverable.PullRequest -> Unit // 已去重归入 prUrls
                                }
                            }
                        }
                    }
                }

                // Steps 区块（Workflow 步骤或 Session Plan 清单）
                val taskSteps = node.task?.steps.orEmpty()
                val planItems = outputs?.plan.orEmpty()
                if (taskSteps.isNotEmpty() || planItems.isNotEmpty()) {
                    item(key = "detail_steps") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.t("Steps"),
                                style = KettuType.section,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(10.dp))
                            if (taskSteps.isNotEmpty()) {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    taskSteps.forEach { step ->
                                        val (icon, tint) = when (step.state) {
                                            StepState.DONE -> KettuIcon.CheckCircle to colors.ok
                                            StepState.RUNNING -> KettuIcon.Play to colors.fox
                                            StepState.NEEDS_YOU -> KettuIcon.AlertCircle to colors.limitWarn
                                            StepState.ERROR -> KettuIcon.XCircle to colors.dangerStrong
                                            else -> KettuIcon.Circle to colors.faint
                                        }
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(8.dp))
                                                .clickable(enabled = step.sessionId != null) {
                                                    step.sessionId?.let { sid ->
                                                        onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
                                                    }
                                                }
                                                .padding(vertical = 4.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(icon = icon, size = 16.dp, tint = tint)
                                            Text(
                                                text = step.name,
                                                style = KettuType.buttonSmall,
                                                color = colors.ink,
                                                modifier = Modifier.weight(1f),
                                            )
                                            step.agentId?.let { AgentMark(agentId = it, size = 16.dp) }
                                            if (step.rounds > 1) {
                                                Text(
                                                    text = KettuStrings.tf("R%lld", step.rounds),
                                                    style = KettuType.tag,
                                                    color = colors.ink3,
                                                )
                                            }
                                        }
                                    }
                                }
                            } else {
                                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                    planItems.forEach { step ->
                                        val (icon, tint) = when (step.status) {
                                            PlanItem.Status.COMPLETED -> KettuIcon.CheckCircle to colors.ok
                                            PlanItem.Status.IN_PROGRESS -> KettuIcon.Play to colors.fox
                                            PlanItem.Status.PENDING -> KettuIcon.Circle to colors.faint
                                        }
                                        Row(
                                            verticalAlignment = Alignment.Top,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            KettuIconView(
                                                icon = icon,
                                                size = 16.dp,
                                                tint = tint,
                                                modifier = Modifier.padding(top = 2.dp),
                                            )
                                            Text(
                                                text = step.content,
                                                style = KettuType.facts,
                                                color = if (step.status == PlanItem.Status.COMPLETED) colors.ink3 else colors.ink,
                                                modifier = Modifier.weight(1f),
                                            )
                                        }
                                    }
                                }
                            }
                        }
                    }
                }

                // 子会话与子 Agent 树
                if (node.children.isNotEmpty() || node.subagents.isNotEmpty()) {
                    item(key = "detail_subsessions") {
                        KettuCard(modifier = Modifier.fillMaxWidth()) {
                            Text(
                                text = KettuStrings.t("Sub-sessions"),
                                style = KettuType.section,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(10.dp))
                            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                node.children.forEach { child ->
                                    OverviewBranchRow(
                                        child = child,
                                        onClick = {
                                            val sid = child.sessionId
                                            if (sid != null) {
                                                onNavigate(AppRoute.Session(SessionRef(host.id, sid)))
                                            }
                                        },
                                    )
                                }
                                node.subagents.forEach { sub ->
                                    Row(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(8.dp))
                                            .background(colors.subtle)
                                            .clickable { onNavigate(AppRoute.Session(SessionRef(host.id, sub.id))) }
                                            .padding(horizontal = 10.dp, vertical = 8.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                                    ) {
                                        AgentMark(agentId = sub.agentId, size = 16.dp)
                                        Text(
                                            text = sub.displayTitle,
                                            style = KettuType.facts,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                            modifier = Modifier.weight(1f),
                                        )
                                        Text(
                                            text = formatShortAgo(sub.updatedAt),
                                            style = KettuType.tag,
                                            color = colors.faint,
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }

        // 底部固定直达主按钮栏
        Column(
            modifier = Modifier
                .align(Alignment.BottomCenter)
                .fillMaxWidth()
                .background(colors.app)
                .navigationBarsPadding(),
        ) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 12.dp),
            ) {
                KettuButton(
                    text = if (node.isTask) KettuStrings.t("Open task") else KettuStrings.t("Open session"),
                    icon = if (node.isTask) KettuIcon.Workflow else KettuIcon.Chat,
                    style = KettuButtonStyle.InkFill,
                    onClick = { navigateToWork(node, onNavigate) },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

@Composable
private fun OverviewBucketBadge(bucket: OverviewBucket) {
    val colors = Palette.colors
    val (label, fg, bg) = when (bucket) {
        OverviewBucket.NeedsYou -> Triple(KettuStrings.t("Needs you"), colors.att, colors.attTint)
        OverviewBucket.Ready -> Triple(KettuStrings.t("Ready to deliver"), colors.success, colors.successTint)
        OverviewBucket.Running -> Triple(KettuStrings.t("Running"), colors.fox, colors.attTint)
        OverviewBucket.Stopped -> Triple(KettuStrings.t("Stopped"), colors.ink2, colors.subtle)
    }
    KettuTag(text = label, color = fg, background = bg)
}

private fun navigateToWork(node: HomeNode, onNavigate: (AppRoute) -> Unit) {
    when {
        node.session != null -> onNavigate(AppRoute.Session(SessionRef(node.host.id, node.session.id)))
        node.task != null -> onNavigate(AppRoute.Task(TaskRef(node.host.id, node.task.id)))
    }
}

private fun describeTaskNeed(need: TaskNeed, view: TaskView): String {
    val stepName = need.stepIdOrNull?.let { view.workflow.stepName(it) } ?: ""
    return when (need) {
        is TaskNeed.Person -> KettuStrings.tf("Your input is needed for %@", stepName)
        is TaskNeed.Review -> KettuStrings.tf("Ready for your review: %@", stepName)
        is TaskNeed.Asking -> KettuStrings.tf("Agent is asking in %@", stepName)
        is TaskNeed.Blocked -> when (val r = need.reason) {
            is BlockedReason.Limit -> KettuStrings.tf("Paused at limit for %@", r.agentId)
            is BlockedReason.Unusable -> KettuStrings.tf("%@ unavailable: %@", r.agentId, r.why)
            BlockedReason.NoAgent -> KettuStrings.t("No available agent for this step")
            BlockedReason.NoPicker -> KettuStrings.t("Waiting for agent selection")
            is BlockedReason.Picking -> KettuStrings.t("Picking the next agent…")
            BlockedReason.Unknown -> KettuStrings.tf("Blocked at %@", stepName)
        }
        is TaskNeed.Stuck -> need.detail?.takeIf { it.isNotBlank() } ?: KettuStrings.tf("Stuck at %@", stepName)
        is TaskNeed.EndMerge -> need.error?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Merge conflicts need attention")
        TaskNeed.Unknown -> KettuStrings.t("Needs your attention")
    }
}
