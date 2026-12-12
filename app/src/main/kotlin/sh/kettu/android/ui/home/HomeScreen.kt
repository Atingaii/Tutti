package cn.sparkon.tutti.ui.home

import androidx.activity.compose.ReportDrawnWhen
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollBy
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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.CornerRadius
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.geometry.Size
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.PathEffect
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppUiState
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotAvatarView
import cn.sparkon.tutti.ui.bots.BotPanelSection
import cn.sparkon.tutti.ui.bots.BotSettingsTab
import cn.sparkon.tutti.ui.bots.BotV2Labels
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuDialogTextField
import cn.sparkon.tutti.ui.common.KettuRaise
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.LocalTopBarOverlayPadding
import cn.sparkon.tutti.ui.common.LocalTopBarScrollReporter
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectIconPickerSheet
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.kettuRaised
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.rememberLazyListScrolledState
import cn.sparkon.tutti.ui.hosts.PendingPairingBanner
import cn.sparkon.tutti.ui.main.ComputerDot
import cn.sparkon.tutti.ui.main.pickerConnection
import cn.sparkon.tutti.ui.overview.OverviewBucket
import cn.sparkon.tutti.ui.overview.classifyOverviewBucket
import cn.sparkon.tutti.ui.projects.ProjectRemovalDialog
import cn.sparkon.tutti.ui.requests.rememberGlobalNeedItems
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.HomeProjectLayout
import sh.kettu.kit.model.HomeProjectSort
import sh.kettu.kit.model.HomeProjectStyle
import sh.kettu.kit.model.HomeTreeProjectMeta
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.homeProjectFoldKey
import sh.kettu.kit.model.resolveHomeShowBots
import sh.kettu.kit.model.resolveHomeTreeExpanded
import sh.kettu.kit.model.shouldShowHomeBotsSection

/** 首页仅需订阅的全局设置与主机切片，隔离 toast、section 等无关顶层状态变化引发的整页重组。 */
@Immutable
private data class HomeAppSlice(
    val hosts: List<HostModel>,
    val hostFilter: String?,
    val homeProjectLayout: HomeProjectLayout,
    val homeProjectStyle: HomeProjectStyle,
    val homeProjectSort: HomeProjectSort,
    val homeShowEmptyProjects: Boolean,
    val homeShowBots: Boolean?,
    val homeFlatProjectOrder: List<String>,
    val homeBotOrder: List<String>,
    val homeFolds: Map<String, Boolean>,
) {
    fun isHomeFoldOpen(key: String, defaultOpen: Boolean = true): Boolean = homeFolds[key] ?: defaultOpen

    companion object {
        fun from(state: AppUiState): HomeAppSlice = HomeAppSlice(
            hosts = state.hosts,
            hostFilter = state.hostFilter,
            homeProjectLayout = state.homeProjectLayout,
            homeProjectStyle = state.homeProjectStyle,
            homeProjectSort = state.homeProjectSort,
            homeShowEmptyProjects = state.homeShowEmptyProjects,
            homeShowBots = state.homeShowBots,
            homeFlatProjectOrder = state.homeFlatProjectOrder,
            homeBotOrder = state.homeBotOrder,
            homeFolds = state.homeFolds,
        )
    }
}

/** 隔离配对横幅状态订阅，避免 pairingRequests 变更导致整个 HomeScreen 重组。 */
@Composable
private fun HomePairingBannerSlot(app: AppModel) {
    val hasDismissed by app.pairingRequests.state.collectSliceAsState { it.dismissedCards.isNotEmpty() }
    if (hasDismissed) {
        PendingPairingBanner(
            app = app,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
        )
    }
}

/** 隔离问候头部所需的账号、全局请求与中继快照订阅，防止请求轮询与账号状态波及下方整棵项目树。 */
@Composable
private fun HomeGreetingHeaderSlot(
    app: AppModel,
    chosenState: HostUiState?,
    isEmpty: Boolean,
    reachingPairs: List<Pair<HostModel, HostUiState>>,
    scopedHostIds: Set<String>,
    runningCount: Int,
    runningAgents: List<String>,
    readyCount: Int,
    regionSnapshot: sh.kettu.kit.remote.RelayRegionService.Snapshot,
    nowMs: Long,
) {
    val accountStatus by app.account.status.collectAsState()
    val (globalNeeds, _) = rememberGlobalNeedItems(app)
    val scopedNeeds = remember(globalNeeds, scopedHostIds) {
        globalNeeds.filter { it.host.id in scopedHostIds }
    }
    val requestAgents = remember(scopedNeeds) { scopedNeeds.flatMap { it.agentIds } }
    val profileName = (accountStatus as? AccountStatus.SignedIn)?.account?.profile?.name

    HomeGreetingHeader(
        chosenState = chosenState,
        profileName = profileName,
        isEmpty = isEmpty,
        reachingPairs = reachingPairs,
        requestsCount = scopedNeeds.size,
        requestAgents = requestAgents,
        runningCount = runningCount,
        runningAgents = runningAgents,
        readyCount = readyCount,
        regionSnapshot = regionSnapshot,
        relayMain = app.regions.main,
        nowMs = nowMs,
    )
}

/**
 * Home — the Sessions tab root (1:1 parity with iOS `HomeView.swift`, `HomeGreeting.swift`,
 * `HomeBotsSection.swift`, and `HomeProjects.swift`):
 * 1. Greeting header with live status line & scoped offline retry banner.
 * 2. Horizontal scrolling Bots strip in per-device persisted order (`HomeBotOrder`).
 * 3. Stable 2-line Projects list (`No project` first, then each computer's non-archived projects
 *    in desktop sidebar order) with swipe-to-read, context menus, `Edit order` mode, and
 *    `Archived sessions` menu.
 */
@Composable
fun HomeScreen(
    app: AppModel,
    onNavigate: (AppRoute) -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val context = LocalContext.current
    val dustCoordinator = LocalDustCoordinator.current
    val scope = rememberCoroutineScope()
    val appState by app.state.collectSliceAsState { HomeAppSlice.from(it) }
    val regionSnapshot by app.regionSnapshot.collectAsState()
    val requestBarHeightDp by app.requests.state.collectSliceAsState { it.barHeightDp }
    val routinesByHost by app.requests.state.collectSliceAsState { it.routinesByHost }

    val allHosts = appState.hosts
    val allHostStates = allHosts.associate { it.id to it.state.collectAsState().value }
    val filteredHost = appState.hostFilter?.let { id -> allHosts.firstOrNull { it.id == id } }
    val filteredState = filteredHost?.let { allHostStates[it.id] }
    val visibleHosts = remember(allHosts, filteredHost) {
        if (filteredHost != null) listOf(filteredHost) else allHosts
    }
    val visiblePairs = visibleHosts.mapNotNull { h -> allHostStates[h.id]?.let { h to it } }
    val several = allHosts.size > 1 && filteredHost == null
    val isGrouped = several && appState.homeProjectLayout == HomeProjectLayout.COMPUTER
    val isTreeStyle = appState.homeProjectStyle == HomeProjectStyle.TREE

    val allTreesByHost = remember(visiblePairs) {
        visiblePairs.associate { (h, st) -> h.id to buildHostHomeTree(h, st) }
    }
    val visibleNodes = remember(allTreesByHost) { allTreesByHost.values.flatten() }
    val snapshot = remember(
        visiblePairs,
        several,
        appState.homeProjectLayout,
        appState.homeProjectSort,
        appState.homeShowEmptyProjects,
        appState.homeFlatProjectOrder,
    ) {
        HomeProjectsSnapshot.build(
            hostPairs = visiblePairs,
            several = several,
            layout = appState.homeProjectLayout,
            sort = appState.homeProjectSort,
            showEmpty = appState.homeShowEmptyProjects,
            flatOrder = appState.homeFlatProjectOrder,
        )
    }

    val visibleBots = remember(visiblePairs, appState.homeBotOrder) {
        val raw = visiblePairs.flatMap { (h, st) ->
            st.bots.map { bot -> HomeBotItem(host = h, hostState = st, bot = bot) }
        }
        HomeBotOrder.ordered(
            items = raw,
            savedOrder = appState.homeBotOrder,
            keyOf = { it.key },
            createdAtOf = { it.bot.createdAt },
        )
    }

    val isEmpty = remember(allHosts, allHostStates) {
        val anyLoaded = allHosts.isEmpty() || allHostStates.values.any { it.loaded }
        val nothingAnywhere = allHosts.all { h ->
            val st = allHostStates[h.id] ?: return@all true
            buildHostHomeTree(h, st).isEmpty() &&
                st.bots.isEmpty() &&
                st.waitingBotWorkSessions.isEmpty() &&
                st.projects.none { it.archivedAt == null }
        }
        anyLoaded && nothingAnywhere
    }

    ReportDrawnWhen { allHosts.isEmpty() || allHostStates.values.any { it.loaded } }

    var editing by remember { mutableStateOf(false) }
    var orderTab by remember { mutableStateOf(HomeOrderTab.PROJECTS) }
    var archivedPickerOpen by remember { mutableStateOf(false) }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var idleCleanupOpen by remember { mutableStateOf(false) }
    var customizingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var removingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var renamingSession by remember { mutableStateOf<Pair<HostModel, SessionSummary>?>(null) }
    var renameText by remember { mutableStateOf("") }
    var pendingDeleteSession by remember { mutableStateOf<Pair<HostModel, SessionSummary>?>(null) }
    var pendingDeleteTask by remember { mutableStateOf<Pair<HostModel, TaskSummary>?>(null) }

    LaunchedEffect(appState.hostFilter, appState.homeProjectLayout, appState.homeProjectStyle) {
        editing = false
        orderTab = HomeOrderTab.PROJECTS
        openedSwipeKey = null
    }

    // 每 30 秒刷新一次进行中或等待审批项目的相对时间
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val anyLiveActivity = remember(snapshot.allDisplayedItems) {
        snapshot.allDisplayedItems.any { p ->
            val l = p.line
            (l is HomeProject.Line.Waiting || l is HomeProject.Line.Running) &&
                p.hostState.effectiveLinkVisual() == HostLinkVisual.Online
        }
    }
    LaunchedEffect(anyLiveActivity) {
        while (anyLiveActivity) {
            delay(30_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    val allHostsCollapsed = remember(visibleHosts, appState.homeFolds) {
        visibleHosts.isNotEmpty() && visibleHosts.all {
            !appState.isHomeFoldOpen(homeHostFoldKey(it.id), defaultOpen = true)
        }
    }

    // 展开树模式下计算所有可见项目的默认/持久化展开状态映射
    val treeExpandedMap = remember(snapshot.allDisplayedItems, appState.homeFolds) {
        val metas = snapshot.allDisplayedItems.map { item ->
            HomeTreeProjectMeta(
                id = homeProjectFoldKey(item.host.id, item.project?.path),
                isEmpty = item.nodes.isEmpty(),
                hasActiveAttention = item.nodes.any { it.needsYou || it.running },
            )
        }
        resolveHomeTreeExpanded(metas, savedFolds = appState.homeFolds)
    }

    val nonEmptyDisplayedProjects = remember(snapshot.allDisplayedItems) {
        snapshot.allDisplayedItems.filter { it.nodes.isNotEmpty() }
    }

    val allProjectsCollapsed = remember(nonEmptyDisplayedProjects, treeExpandedMap) {
        nonEmptyDisplayedProjects.isNotEmpty() && nonEmptyDisplayedProjects.all { item ->
            treeExpandedMap[homeProjectFoldKey(item.host.id, item.project?.path)] != true
        }
    }

    // 进入拖拽排序态：非自定义排序时自动切回自定义（平铺多机先写入当前视觉序列做种子防跳变）；
    // 展开树模式下进入编辑态会自动收起子会话，退出 Done 后按 homeFolds 无损恢复原展开态。
    val enterEditOrder: () -> Unit = {
        if (appState.homeProjectSort != HomeProjectSort.CUSTOM) {
            if (several && appState.homeProjectLayout == HomeProjectLayout.FLAT) {
                app.seedFlatProjectOrder(snapshot.flatItems.map { it.id })
            }
            app.setHomeProjectSort(HomeProjectSort.CUSTOM)
        }
        orderTab = HomeOrderTab.PROJECTS
        openedSwipeKey = null
        editing = true
    }

    // 一键全部折叠或全部展开当前可见主机分组（两层列表 + 多机分组态）
    val toggleCollapseAll: () -> Unit = {
        val nextOpen = allHostsCollapsed
        app.setHomeFolds(visibleHosts.associate { homeHostFoldKey(it.id) to nextOpen })
    }

    // 一键全部折叠或全部展开当前所有可见非空项目（展开树模式，单机与多机均支持）
    val toggleCollapseAllProjects: () -> Unit = {
        val nextOpen = allProjectsCollapsed
        app.setHomeFolds(
            nonEmptyDisplayedProjects.associate { item ->
                homeProjectFoldKey(item.host.id, item.project?.path) to nextOpen
            },
        )
    }

    val scopedHostIds = remember(visibleHosts) { visibleHosts.map { it.id }.toSet() }
    val runningNodes = remember(visibleNodes) { visibleNodes.filter { it.group == HomeGroup.Running } }
    val runningAgents = remember(runningNodes) { runningNodes.flatMap { it.runningAgents } }
    val readyCount = remember(visibleNodes) {
        visibleNodes.count { classifyOverviewBucket(it) == OverviewBucket.Ready }
    }

    val reachingPairs = remember(visiblePairs) {
        if (visiblePairs.any { it.second.effectiveLinkVisual() == HostLinkVisual.Online }) {
            emptyList()
        } else {
            val busy = visiblePairs.filter {
                val v = it.second.effectiveLinkVisual()
                v == HostLinkVisual.Connecting || v == HostLinkVisual.Reconnecting
            }
            busy.ifEmpty { visiblePairs }
        }
    }

    val listState = rememberLazyListState()
    val reorderState = rememberVerticalDragReorderState(listState)
    LaunchedEffect(editing, orderTab) {
        reorderState.endDrag(cancelled = true)
    }
    val topBarOverlayPad = LocalTopBarOverlayPadding.current
    val reportTopBarScrolled = LocalTopBarScrollReporter.current
    val topBarScrolled by rememberLazyListScrolledState(listState)
    LaunchedEffect(topBarScrolled, reportTopBarScrolled) {
        reportTopBarScrolled?.invoke(topBarScrolled)
    }
    val bottomPad = 110.dp + requestBarHeightDp.dp
    val idleBots = remember(visibleBots, routinesByHost, nowMs) {
        visibleBots.filter { item ->
            if (item.hostState.effectiveLinkVisual(nowMs) != HostLinkVisual.Online) return@filter false
            val isChannelDefault = item.hostState.botChannels.any {
                it.config.defaultBotId == item.bot.id || it.connection(item.bot.id) != null
            }
            val hostRoutines = routinesByHost[item.host.id].orEmpty()
            val hasRoutine = hostRoutines.any {
                it.enabled && (it.agentId == item.bot.id || it.agentId == "bot:${item.bot.id}")
            }
            item.bot.isIdleEligible(
                now = nowMs.toDouble(),
                hasRoutine = hasRoutine,
                isChannelDefault = isChannelDefault,
            )
        }
    }

    val onlineHosts = remember(visiblePairs, nowMs) {
        visiblePairs.filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
    }

    val foldKeyOf: (HomeProject) -> String = remember {
        { item: HomeProject -> homeProjectFoldKey(item.host.id, item.project?.path) }
    }
    val onOpenProjectItem: (HomeProject) -> Unit = remember(onNavigate) {
        { item: HomeProject ->
            if (item.project != null) {
                onNavigate(AppRoute.Project(item.host.id, item.project.path))
            } else {
                onNavigate(AppRoute.NoProject(item.host.id))
            }
        }
    }
    val onNewSessionForProject: (HomeProject) -> Unit = remember(onNavigate) {
        { item: HomeProject ->
            onNavigate(
                AppRoute.NewSession(
                    NewSessionTarget(
                        hostId = item.host.id,
                        projectPath = item.project?.path,
                        noProject = item.project == null,
                    ),
                ),
            )
        }
    }
    val onMarkProjectRead: (HomeProject) -> Unit = remember {
        { item: HomeProject ->
            item.host.markProjectAllRead(
                projectPath = item.project?.path,
                scratchOnly = item.project == null,
            )
        }
    }
    val onOpenProjectPanel: (HomeProject, SessionPanelKind) -> Unit = remember(onNavigate) {
        { item: HomeProject, kind: SessionPanelKind ->
            val sid = item.panelSession?.id
            if (sid != null) {
                onNavigate(AppRoute.SessionPanel(SessionRef(item.host.id, sid), kind))
            } else if (item.project != null) {
                onNavigate(AppRoute.Project(item.host.id, item.project.path))
            }
        }
    }

    LazyColumn(
        state = listState,
        userScrollEnabled = reorderState.draggingItemKey == null,
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
        contentPadding = PaddingValues(top = topBarOverlayPad + 6.dp, bottom = bottomPad),
    ) {
        item(key = "home_pairing_banner", contentType = "home_pairing_banner") {
            HomePairingBannerSlot(app = app)
        }

        // 1. Greeting header + live status line
        item(key = "home_greeting", contentType = "home_greeting") {
            HomeGreetingHeaderSlot(
                app = app,
                chosenState = filteredState,
                isEmpty = isEmpty,
                reachingPairs = reachingPairs,
                scopedHostIds = scopedHostIds,
                runningCount = runningNodes.size,
                runningAgents = runningAgents,
                readyCount = readyCount,
                regionSnapshot = regionSnapshot,
                nowMs = nowMs,
            )
        }

        // Scoped restarting / offline banner
        if (filteredHost != null && filteredState != null) {
            if (filteredState.linkVisual != HostLinkVisual.Online &&
                filteredState.isActivelyRestartingForUpdate(nowMs)
            ) {
                item(key = "home_restarting_banner", contentType = "home_status_banner") {
                    RestartingHostBanner(
                        hostName = filteredState.name,
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                    )
                }
            } else if (filteredState.effectiveLinkVisual(nowMs) == HostLinkVisual.Offline) {
                item(key = "home_offline_banner", contentType = "home_status_banner") {
                    OfflineHostBanner(
                        onRetry = { filteredHost.remote?.retry() },
                        modifier = Modifier.padding(horizontal = 16.dp, vertical = 6.dp),
                    )
                }
            }
        }

        // 2. 顶部跨机 Bots 横排（B3 方案 + A1 显隐策略）+ 30 天闲置清理提示
        val showBotsInMenu = resolveHomeShowBots(
            preference = appState.homeShowBots,
            hasBots = visibleBots.isNotEmpty(),
        )
        val showBotsSection = shouldShowHomeBotsSection(
            preference = appState.homeShowBots,
            hasBots = visibleBots.isNotEmpty(),
            hasOnlineHost = onlineHosts.isNotEmpty(),
        )
        if (showBotsSection) {
            item(key = "home_bots_strip", contentType = "home_bots_strip") {
                HomeBotsStrip(
                    bots = visibleBots,
                    idleBots = idleBots,
                    allHostStates = allHostStates,
                    onlineHosts = onlineHosts,
                    several = several,
                    editing = editing,
                    onOpenBot = { hostId, botId -> onNavigate(AppRoute.BotPage(hostId, botId)) },
                    onNewBot = { host -> onNavigate(AppRoute.NewBot(hostId = host.id)) },
                    onNewBotChat = { item ->
                        scope.launch {
                            val result = item.host.newBotChat(item.bot.id).getOrNull()
                            if (result != null) {
                                onNavigate(AppRoute.BotChat(item.host.id, item.bot.id, chatId = result.chatId))
                            } else {
                                onNavigate(AppRoute.BotPage(item.host.id, item.bot.id))
                            }
                        }
                    },
                    onOpenBotTasks = { hostId, botId ->
                        onNavigate(AppRoute.BotPanel(hostId, botId, BotPanelSection.Tasks))
                    },
                    onOpenBotSettings = { hostId, botId ->
                        onNavigate(AppRoute.BotSettings(hostId, botId, BotSettingsTab.Brain))
                    },
                    onTogglePause = { item -> item.host.setBotPaused(item.bot.id, !item.bot.paused) },
                    onEditOrder = enterEditOrder,
                    onMoveBot = { movingKey, targetKey ->
                        val next = HomeBotOrder.move(
                            movingKey = movingKey,
                            targetKey = targetKey,
                            shownKeys = visibleBots.map { it.key },
                            savedOrder = appState.homeBotOrder,
                        )
                        if (next != null) app.setHomeBotOrder(next)
                    },
                    onReviewIdleBots = { idleCleanupOpen = true },
                    onDismissIdleBots = { items ->
                        val grouped = items.groupBy { it.host.id }
                        grouped.values.forEach { group ->
                            val targetHost = group.firstOrNull()?.host ?: return@forEach
                            val ids = group.map { it.bot.id }
                            scope.launch { targetHost.dismissIdleBots(ids) }
                        }
                    },
                )
            }
        }

        if (isEmpty) {
            item(key = "home_empty_state", contentType = "home_empty_state") {
                HomeEmptyCard(
                    hasHosts = allHosts.isNotEmpty(),
                    onNewSession = { onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = appState.hostFilter))) },
                    onAddComputer = { onNavigate(AppRoute.AddComputer) },
                )
            }
        } else {
            // 3. Projects 标题栏与 M1 展示配置菜单（编辑态替换为蓝色 Done）
            item(key = "home_projects_header", contentType = "home_projects_header") {
                HomeProjectsSectionBar(
                    count = snapshot.visibleProjectCount,
                    several = several,
                    grouped = isGrouped,
                    editing = editing,
                    style = appState.homeProjectStyle,
                    layout = appState.homeProjectLayout,
                    sort = appState.homeProjectSort,
                    showEmptyProjects = appState.homeShowEmptyProjects,
                    showBots = showBotsInMenu,
                    hiddenEmptyCount = snapshot.hiddenEmptyCount,
                    allCollapsed = allHostsCollapsed,
                    allProjectsCollapsed = allProjectsCollapsed,
                    hasCollapsibleProjects = nonEmptyDisplayedProjects.isNotEmpty(),
                    hostCount = visibleHosts.size,
                    onSelectStyle = { app.setHomeProjectStyle(it) },
                    onSelectLayout = { app.setHomeProjectLayout(it) },
                    onSelectSort = { app.setHomeProjectSort(it) },
                    onToggleShowEmpty = { app.setHomeShowEmptyProjects(!appState.homeShowEmptyProjects) },
                    onToggleShowBots = { app.setHomeShowBots(!showBotsInMenu) },
                    onToggleCollapseAll = toggleCollapseAll,
                    onToggleCollapseAllProjects = toggleCollapseAllProjects,
                    onEnterEditOrder = enterEditOrder,
                    onDoneEditing = { editing = false },
                    onOpenArchived = {
                        if (visibleHosts.size == 1) {
                            onNavigate(AppRoute.ArchivedSessions(visibleHosts.first().id))
                        } else if (visibleHosts.size > 1) {
                            archivedPickerOpen = true
                        }
                    },
                )
            }

            if (snapshot.flatItems.isEmpty() && snapshot.hiddenEmptyCount == 0 && filteredState != null) {
                item(key = "home_projects_empty_scoped", contentType = "home_projects_empty_note") {
                    Text(
                        text = if (filteredState.effectiveLinkVisual(nowMs) == HostLinkVisual.Online) {
                            KettuStrings.tf("No projects on %@ yet.", filteredState.name)
                        } else {
                            KettuStrings.tf("%@ is offline. Its projects show here once it is back.", filteredState.name)
                        },
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                    )
                }
            } else if (editing) {
                // 双模式真手势拖拽编辑态：
                // - 多机按电脑分组：提供 Projects | Computers 分段（项目同步桌面，电脑顺序存本机）；
                // - 多机平铺：单列表跨机自由拖拽（存本机 homeFlatProjectOrder）；
                // - 单机视角：直接拖拽该项目列表（同步桌面）。
                if (isGrouped) {
                    item(key = "home_edit_order_tabs", contentType = "home_edit_order_tabs") {
                        KettuSegmentedControl(
                            options = listOf(
                                HomeOrderTab.PROJECTS to KettuStrings.t("Projects"),
                                HomeOrderTab.COMPUTERS to KettuStrings.t("Computers"),
                            ),
                            selected = orderTab,
                            onSelect = { orderTab = it },
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(start = 20.dp, end = 20.dp, top = 4.dp, bottom = 8.dp),
                        )
                    }
                    if (orderTab == HomeOrderTab.COMPUTERS) {
                        homeOrderComputersItems(
                            visiblePairs = visiblePairs,
                            regionSnapshot = regionSnapshot,
                            relayMain = app.regions.main,
                            nowMs = nowMs,
                            reorderState = reorderState,
                            onMoveHost = { fromIdx, toIdx -> app.moveHost(fromIdx, toIdx) },
                        )
                    } else {
                        homeOrderGroupedProjectItems(
                            visiblePairs = visiblePairs,
                            several = several,
                            nowMs = nowMs,
                            reorderState = reorderState,
                        )
                    }
                } else if (several) {
                    homeOrderFlatProjectItems(
                        items = snapshot.allFlatEditableItems,
                        nowMs = nowMs,
                        reorderState = reorderState,
                        onMoveFlat = { shownIds, fromIdx, toIdx ->
                            app.moveFlatProject(shownIds, fromIdx, toIdx)
                        },
                    )
                } else {
                    homeOrderGroupedProjectItems(
                        visiblePairs = visiblePairs,
                        several = false,
                        nowMs = nowMs,
                        reorderState = reorderState,
                    )
                }
            } else if (isGrouped) {
                // 正常浏览态：按电脑分组（H1 紧凑分组头 + 可折叠持久化 + 隐藏行尾机器胶囊）
                snapshot.groups.forEachIndexed { index, group ->
                    val foldKey = homeHostFoldKey(group.id)
                    val isOpen = appState.isHomeFoldOpen(foldKey, defaultOpen = true)
                    item(key = "host_hdr_${group.id}", contentType = "home_host_header") {
                        HomeHostSectionHeader(
                            group = group,
                            isFirst = index == 0,
                            collapsed = !isOpen,
                            regionSnapshot = regionSnapshot,
                            relayMain = app.regions.main,
                            nowMs = nowMs,
                            onToggle = { app.setHomeFold(foldKey, !isOpen) },
                            onShowOnlyHost = { app.pickComputer(group.id) },
                            onEditOrder = enterEditOrder,
                            onOpenSettings = { onNavigate(AppRoute.Host(group.id)) },
                        )
                    }
                    if (isOpen) {
                        if (group.items.isEmpty() && group.hiddenEmptyCount > 0) {
                            item(key = "host_empty_${group.id}", contentType = "home_projects_empty_note") {
                                HomeHostEmptyProjectsNote(
                                    hiddenCount = group.hiddenEmptyCount,
                                    onShowAll = { app.setHomeShowEmptyProjects(true) },
                                )
                            }
                        } else if (group.items.isEmpty()) {
                            item(key = "host_noproj_${group.id}", contentType = "home_projects_empty_note") {
                                HomeHostNoProjectsHint(hostState = group.hostState, nowMs = nowMs)
                            }
                        } else if (isTreeStyle) {
                            // 拆平为独立 LazyColumn 槽位，按需组合与复用每一条子会话行
                            homeTreeProjectItems(
                                items = group.items,
                                treeExpandedMap = treeExpandedMap,
                                foldKeyOf = foldKeyOf,
                                showHostPill = false,
                                nowMs = nowMs,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onToggleExpand = { item, wasExpanded ->
                                    app.setHomeFold(foldKeyOf(item), !wasExpanded)
                                },
                                onOpenProject = onOpenProjectItem,
                                onNewSession = onNewSessionForProject,
                                onMarkAllRead = onMarkProjectRead,
                                onOpenPanel = onOpenProjectPanel,
                                onCustomizeIcon = { item ->
                                    item.project?.let { customizingProject = item.host to it }
                                },
                                onRemoveProject = { item ->
                                    item.project?.let { removingProject = item.host to it }
                                },
                                onOpenSession = { item, sid ->
                                    onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                                },
                                onOpenTask = { item, tid ->
                                    onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                                },
                                onPinSession = { item, s -> item.host.togglePinSession(s.id, !s.isPinned) },
                                onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                                onRenameSession = { item, s ->
                                    renamingSession = item.host to s
                                    renameText = s.title.orEmpty()
                                },
                                onArchiveSession = { item, s -> item.host.archiveSession(s.id) },
                                onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                                onPinTask = { item, t -> item.host.togglePinTask(t.id, t.pinnedAt == null) },
                                onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                                onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                            )
                        } else {
                            items(
                                items = group.items,
                                key = { it.id },
                                contentType = { "home_project_row" },
                            ) { item ->
                                HomeProjectRowItem(
                                    item = item,
                                    several = several,
                                    showHostPill = false,
                                    nowMs = nowMs,
                                    openedSwipeKey = openedSwipeKey,
                                    onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                    onOpen = { onOpenProjectItem(item) },
                                    onNewSession = { onNewSessionForProject(item) },
                                    onMarkAllRead = { onMarkProjectRead(item) },
                                    onOpenPanel = { kind -> onOpenProjectPanel(item, kind) },
                                    onCustomizeIcon = {
                                        item.project?.let { customizingProject = item.host to it }
                                    },
                                    onRemoveProject = {
                                        item.project?.let { removingProject = item.host to it }
                                    },
                                )
                            }
                        }
                    }
                }
            } else {
                // 正常浏览态：平铺列表或单机视图
                if (snapshot.flatItems.isEmpty() && snapshot.hiddenEmptyCount > 0) {
                    item(key = "flat_empty_note", contentType = "home_projects_empty_note") {
                        HomeHostEmptyProjectsNote(
                            hiddenCount = snapshot.hiddenEmptyCount,
                            onShowAll = { app.setHomeShowEmptyProjects(true) },
                        )
                    }
                } else if (isTreeStyle) {
                    homeTreeProjectItems(
                        items = snapshot.flatItems,
                        treeExpandedMap = treeExpandedMap,
                        foldKeyOf = foldKeyOf,
                        showHostPill = several,
                        nowMs = nowMs,
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = { openedSwipeKey = it },
                        onToggleExpand = { item, wasExpanded ->
                            app.setHomeFold(foldKeyOf(item), !wasExpanded)
                        },
                        onOpenProject = onOpenProjectItem,
                        onNewSession = onNewSessionForProject,
                        onMarkAllRead = onMarkProjectRead,
                        onOpenPanel = onOpenProjectPanel,
                        onCustomizeIcon = { item ->
                            item.project?.let { customizingProject = item.host to it }
                        },
                        onRemoveProject = { item ->
                            item.project?.let { removingProject = item.host to it }
                        },
                        onOpenSession = { item, sid ->
                            onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                        },
                        onOpenTask = { item, tid ->
                            onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                        },
                        onPinSession = { item, s -> item.host.togglePinSession(s.id, !s.isPinned) },
                        onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                        onRenameSession = { item, s ->
                            renamingSession = item.host to s
                            renameText = s.title.orEmpty()
                        },
                        onArchiveSession = { item, s -> item.host.archiveSession(s.id) },
                        onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                        onPinTask = { item, t -> item.host.togglePinTask(t.id, t.pinnedAt == null) },
                        onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                        onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                    )
                } else {
                    items(
                        items = snapshot.flatItems,
                        key = { it.id },
                        contentType = { "home_project_row" },
                    ) { item ->
                        HomeProjectRowItem(
                            item = item,
                            several = several,
                            showHostPill = several,
                            nowMs = nowMs,
                            openedSwipeKey = openedSwipeKey,
                            onOpenedSwipeKeyChange = { openedSwipeKey = it },
                            onOpen = { onOpenProjectItem(item) },
                            onNewSession = { onNewSessionForProject(item) },
                            onMarkAllRead = { onMarkProjectRead(item) },
                            onOpenPanel = { kind -> onOpenProjectPanel(item, kind) },
                            onCustomizeIcon = {
                                item.project?.let { customizingProject = item.host to it }
                            },
                            onRemoveProject = {
                                item.project?.let { removingProject = item.host to it }
                            },
                        )
                    }
                }
            }
        }
    }

    // Per-host picker when opening "Archived sessions" across multiple computers
    if (archivedPickerOpen) {
        AlertDialog(
            onDismissRequest = { archivedPickerOpen = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Archived sessions"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    visiblePairs.forEach { (host, st) ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(10.dp))
                                .clickable {
                                    archivedPickerOpen = false
                                    onNavigate(AppRoute.ArchivedSessions(host.id))
                                }
                                .padding(horizontal = 10.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            HostSystemIcon(system = st.platform, size = 18.dp, tint = colors.ink)
                            Text(
                                text = st.name,
                                style = KettuType.rowTitle,
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            val archivedCount = st.archivedSessions.size
                            if (archivedCount > 0) {
                                Text(
                                    text = archivedCount.toString(),
                                    style = KettuType.facts.tabular,
                                    color = colors.ink3,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                        }
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { archivedPickerOpen = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    // 30-day idle Bots cleanup sheet
    if (idleCleanupOpen) {
        if (idleBots.isEmpty()) {
            idleCleanupOpen = false
        } else {
            IdleBotsCleanupSheet(
                items = idleBots,
                onToast = { app.showToast(it) },
                onDismiss = { idleCleanupOpen = false },
            )
        }
    }

    // Customize project icon sheet
    customizingProject?.let { (host, project) ->
        val hostSt by host.state.collectAsState()
        ProjectIconPickerSheet(
            project = project,
            online = hostSt.effectiveLinkVisual() == HostLinkVisual.Online,
            onDismiss = { customizingProject = null },
            onSave = { icon -> host.updateProjectIcon(project.path, icon) },
            onSaved = { customizingProject = null },
        )
    }

    // Remove project confirmation dialog
    removingProject?.let { (host, project) ->
        ProjectRemovalDialog(
            host = host,
            project = project,
            onDismiss = { removingProject = null },
        )
    }

    // 展开树子会话重命名对话框
    renamingSession?.let { (host, target) ->
        AlertDialog(
            onDismissRequest = { renamingSession = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename session"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                KettuDialogTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    placeholder = KettuStrings.t("Session name"),
                    singleLine = true,
                )
            },
            dismissButton = {
                TextButton(onClick = { renamingSession = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        host.renameSession(target.id, renameText)
                        renamingSession = null
                    },
                ) {
                    Text(KettuStrings.t("Save"), color = colors.control)
                }
            },
        )
    }

    // 展开树子会话删除确认对话框（联动 RowDust 粒子消散）
    pendingDeleteSession?.let { (host, target) ->
        AlertDialog(
            onDismissRequest = { pendingDeleteSession = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete session?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("This permanently deletes \"%@\".", target.displayTitle),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteSession = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val sid = target.id
                        pendingDeleteSession = null
                        if (dustCoordinator != null) {
                            dustCoordinator.deleteSession(host, sid, context)
                        } else {
                            host.deleteSession(sid)
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.danger)
                }
            },
        )
    }

    // 展开树工作流任务删除确认对话框（联动 RowDust 粒子消散）
    pendingDeleteTask?.let { (host, target) ->
        AlertDialog(
            onDismissRequest = { pendingDeleteTask = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete task?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("This permanently deletes \"%@\".", target.title),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { pendingDeleteTask = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val tid = target.id
                        pendingDeleteTask = null
                        if (dustCoordinator != null) {
                            dustCoordinator.deleteTask(host, tid, context)
                        } else {
                            host.deleteTask(tid)
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.danger)
                }
            },
        )
    }
}

// ============================================================================
// 1. Greeting header with live status line
// ============================================================================

@Composable
private fun HomeGreetingHeader(
    chosenState: HostUiState?,
    profileName: String?,
    isEmpty: Boolean,
    reachingPairs: List<Pair<HostModel, HostUiState>>,
    requestsCount: Int,
    requestAgents: List<String>,
    runningCount: Int,
    runningAgents: List<String>,
    readyCount: Int,
    regionSnapshot: sh.kettu.kit.remote.RelayRegionService.Snapshot,
    relayMain: String,
    nowMs: Long,
) {
    val colors = Palette.colors
    val titleText = if (chosenState != null) {
        KettuStrings.tf("On %@", chosenState.name)
    } else {
        greetingForNow(profileName)
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Text(
            text = titleText,
            style = KettuType.hello,
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
            modifier = Modifier.fillMaxWidth(),
        ) {
            when {
                isEmpty -> {
                    Text(
                        text = KettuStrings.t("No sessions yet"),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
                reachingPairs.isNotEmpty() && chosenState == null -> {
                    val first = reachingPairs.first().second
                    val firstVisual = first.effectiveLinkVisual(nowMs)
                    ConnectionStatusDot(state = firstVisual, size = 8.dp)
                    val reachingText = when {
                        reachingPairs.size == 1 -> {
                            if (firstVisual == HostLinkVisual.Connecting || firstVisual == HostLinkVisual.Reconnecting) {
                                KettuStrings.tf("Connecting to %@…", first.name)
                            } else {
                                "${first.name} · ${first.pickerConnection(regionSnapshot, relayMain, nowMs)}"
                            }
                        }
                        reachingPairs.any {
                            val v = it.second.effectiveLinkVisual(nowMs)
                            v != HostLinkVisual.Connecting && v != HostLinkVisual.Reconnecting
                        } -> KettuStrings.t("None of your computers is connected")
                        else -> KettuStrings.tf("Connecting to %d computers…", reachingPairs.size)
                    }
                    Text(
                        text = reachingText,
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                else -> {
                    val hasCounts = requestsCount > 0 || runningCount > 0 || readyCount > 0
                    if (!hasCounts && chosenState == null) {
                        Text(
                            text = KettuStrings.t("Nothing needs you here"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                    if (requestsCount > 0) {
                        CompactHarnessMarks(requestAgents)
                        Text(
                            text = KettuStrings.tf("%d need you", requestsCount),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium).tabular,
                            color = colors.ink,
                        )
                    }
                    if (runningCount > 0) {
                        if (requestsCount > 0) Text("·", style = KettuType.facts, color = colors.ink3)
                        CompactHarnessMarks(runningAgents)
                        Text(
                            text = KettuStrings.tf("%d running", runningCount),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium).tabular,
                            color = colors.ink,
                        )
                    }
                    if (readyCount > 0) {
                        if (requestsCount > 0 || runningCount > 0) {
                            Text("·", style = KettuType.facts, color = colors.ink3)
                        }
                        Text(
                            text = KettuStrings.tf("%d ready", readyCount),
                            style = KettuType.facts.tabular,
                            color = colors.ink2,
                        )
                    }
                    if (chosenState != null) {
                        if (hasCounts) Text("·", style = KettuType.facts, color = colors.ink3)
                        ComputerDot(hostState = chosenState, size = 8.dp)
                        Text(
                            text = chosenState.pickerConnection(regionSnapshot, relayMain, nowMs),
                            style = KettuType.facts,
                            color = if (chosenState.needsKettuUpdate) colors.warning else colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun CompactHarnessMarks(agentIds: List<String>) {
    val distinct = remember(agentIds) {
        val seen = LinkedHashSet<String>()
        agentIds.filter { seen.add(it.substringBefore("~")) }.take(3)
    }
    if (distinct.isEmpty()) return
    Row(horizontalArrangement = Arrangement.spacedBy(2.dp), verticalAlignment = Alignment.CenterVertically) {
        distinct.forEach { agentId ->
            AgentMark(agentId = agentId, size = 15.dp)
        }
    }
}

@Composable
private fun OfflineHostBanner(
    onRetry: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = colors.warningTint,
        border = BorderStroke(0.5.dp, colors.warning.copy(alpha = 0.25f)),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.WifiOff, size = 16.dp, tint = colors.warning)
            SelectionContainer(modifier = Modifier.weight(1f)) {
                Text(
                    text = KettuStrings.t("Showing what it last synced. New sessions and requests appear once it’s back."),
                    style = KettuType.facts,
                    color = colors.ink,
                )
            }
            KettuButton(
                text = KettuStrings.t("Retry"),
                style = KettuButtonStyle.Subtle,
                compact = true,
                onClick = onRetry,
            )
        }
    }
}

@Composable
private fun RestartingHostBanner(
    hostName: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Surface(
        modifier = modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = colors.controlTint,
        border = BorderStroke(0.5.dp, colors.control.copy(alpha = 0.22f)),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            DotMatrix(size = 14.dp, color = colors.control, animated = true)
            SelectionContainer(modifier = Modifier.weight(1f)) {
                Text(
                    text = KettuStrings.tf("%@ is restarting to install an update.", hostName),
                    style = KettuType.facts,
                    color = colors.ink,
                )
            }
        }
    }
}

// ============================================================================
// 2. 顶部跨机 Bots 横排（B3 方案：多机标电脑名 + 多在线机新建菜单 + 跨机拖拽排序）
// ============================================================================

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomeBotsStrip(
    bots: List<HomeBotItem>,
    idleBots: List<HomeBotItem>,
    allHostStates: Map<String, HostUiState>,
    onlineHosts: List<Pair<HostModel, HostUiState>>,
    several: Boolean,
    editing: Boolean,
    onOpenBot: (hostId: String, botId: String) -> Unit,
    onNewBot: (HostModel) -> Unit,
    onNewBotChat: (HomeBotItem) -> Unit,
    onOpenBotTasks: (hostId: String, botId: String) -> Unit,
    onOpenBotSettings: (hostId: String, botId: String) -> Unit,
    onTogglePause: (HomeBotItem) -> Unit,
    onEditOrder: () -> Unit,
    onMoveBot: (movingKey: String, targetKey: String) -> Unit,
    onReviewIdleBots: () -> Unit,
    onDismissIdleBots: (List<HomeBotItem>) -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val kettuHaptics = rememberKettuHaptics()
    val density = LocalDensity.current
    val scrollState = rememberScrollState()

    var headerNewBotMenuOpen by remember { mutableStateOf(false) }
    var headerNewBotMenuEverOpened by remember { mutableStateOf(false) }
    var emptyNewBotMenuOpen by remember { mutableStateOf(false) }
    var emptyNewBotMenuEverOpened by remember { mutableStateOf(false) }
    var draggingBotKey by remember { mutableStateOf<String?>(null) }
    var dragOffsetX by remember { mutableFloatStateOf(0f) }

    LaunchedEffect(editing) {
        if (!editing) {
            draggingBotKey = null
            dragOffsetX = 0f
        }
    }

    val latestBots by rememberUpdatedState(bots)
    val latestOnMoveBot by rememberUpdatedState(onMoveBot)
    // 每个 Bot 卡片宽度 70dp + 间距 4dp = 74dp 槽位步长
    val slotStepPx = remember(density) { with(density) { 74.dp.toPx() } }
    val tileWidthPx = remember(density) { with(density) { 70.dp.toPx() } }
    val rowPadPx = remember(density) { with(density) { 14.dp.toPx() } }
    val autoScrollEdgePx = remember(density) { with(density) { 44.dp.toPx() } }

    // 超过一屏的 Bots 拖拽至左右边缘时自动横滚并同步更新槽位，确保跨屏拖拽顺滑
    LaunchedEffect(draggingBotKey) {
        val activeKey = draggingBotKey ?: return@LaunchedEffect
        while (draggingBotKey == activeKey) {
            withFrameNanos { }
            val viewport = scrollState.viewportSize.toFloat()
            if (viewport <= 0f) continue
            val listNow = latestBots
            val curIdx = listNow.indexOfFirst { it.key == activeKey }
            if (curIdx < 0) break
            val visualLeft = (rowPadPx + curIdx * slotStepPx + dragOffsetX) - scrollState.value
            val visualRight = visualLeft + tileWidthPx
            val step = when {
                visualRight > viewport - autoScrollEdgePx && scrollState.canScrollForward -> 10f
                visualLeft < autoScrollEdgePx && scrollState.canScrollBackward -> -10f
                else -> 0f
            }
            if (step != 0f) {
                val consumed = scrollState.scrollBy(step)
                if (consumed != 0f) {
                    dragOffsetX += consumed
                    val afterIdx = latestBots.indexOfFirst { it.key == activeKey }
                    if (afterIdx >= 0) {
                        if (dragOffsetX >= slotStepPx * 0.55f && afterIdx < latestBots.lastIndex) {
                            latestOnMoveBot(activeKey, latestBots[afterIdx + 1].key)
                            dragOffsetX -= slotStepPx
                            kettuHaptics.segmentTick()
                        } else if (dragOffsetX <= -slotStepPx * 0.55f && afterIdx > 0) {
                            latestOnMoveBot(activeKey, latestBots[afterIdx - 1].key)
                            dragOffsetX += slotStepPx
                            kettuHaptics.segmentTick()
                        }
                    }
                }
            }
        }
    }

    Column(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 14.dp, top = 10.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(
                text = KettuStrings.t("Bots"),
                style = KettuType.section.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink2,
            )
            if (bots.isNotEmpty()) {
                Spacer(modifier = Modifier.width(6.dp))
                Text(
                    text = bots.size.toString(),
                    style = KettuType.facts.tabular,
                    color = colors.ink3,
                )
            }
            Spacer(modifier = Modifier.weight(1f))
            if (bots.isNotEmpty() && onlineHosts.isNotEmpty() && !editing) {
                val newBotDesc = KettuStrings.t("New Bot")
                Box {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .semantics { contentDescription = newBotDesc }
                            .clickable {
                                if (onlineHosts.size == 1) {
                                    onNewBot(onlineHosts.first().first)
                                } else {
                                    headerNewBotMenuEverOpened = true
                                    headerNewBotMenuOpen = true
                                }
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Plus, size = 16.dp, tint = colors.ink2)
                    }
                    if (onlineHosts.size > 1 && (headerNewBotMenuEverOpened || headerNewBotMenuOpen)) {
                        DropdownMenu(
                            expanded = headerNewBotMenuOpen,
                            onDismissRequest = { headerNewBotMenuOpen = false },
                        ) {
                            onlineHosts.forEach { (host, st) ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = st.name,
                                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    },
                                    leadingIcon = {
                                        HostSystemIcon(system = st.platform, size = 16.dp, tint = colors.ink)
                                    },
                                    onClick = {
                                        headerNewBotMenuOpen = false
                                        onNewBot(host)
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(scrollState, enabled = draggingBotKey == null)
                .padding(
                    start = 14.dp,
                    end = 14.dp,
                    top = if (editing) 7.dp else 4.dp,
                    bottom = 2.dp,
                ),
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalAlignment = Alignment.Top,
        ) {
            bots.forEachIndexed { idx, item ->
                var menuOpen by remember(item.key) { mutableStateOf(false) }
                var menuEverOpened by remember(item.key) { mutableStateOf(false) }
                val bot = item.bot
                val hostState = item.hostState
                val offline = hostState.effectiveLinkVisual() == HostLinkVisual.Offline
                val online = hostState.effectiveLinkVisual() == HostLinkVisual.Online
                val asks = bot.totalWaitingCount > 0 ||
                    bot.effectiveStatus == BotStatus.NEEDS_YOU ||
                    hostState.waitingBotWorkCount(bot.id) > 0
                val runs = bot.activeCount > 0 || bot.effectiveStatus == BotStatus.RUNNING
                val waitingHostId = remember(hostState.botRequests, bot.id) {
                    hostState.botRequests.firstOrNull {
                        it.botId == bot.id && it.status == BotRequestStatus.WaitingHost
                    }?.targetHostId
                }
                val waitingHostPlatform = waitingHostId?.let { allHostStates[it]?.platform }
                val hasWaitingHost = bot.pendingHostCount > 0
                val faded = bot.paused || offline || (hasWaitingHost && !runs)
                val botUnread = bot.unread ||
                    bot.allChats.any { chat ->
                        chat.unread == true ||
                            chat.sessionId?.let { sid ->
                                item.hostState.session(sid)?.attention == SessionAttention.UNREAD
                            } == true
                    } ||
                    bot.mainSessionId?.let { mid ->
                        item.hostState.session(mid)?.attention == SessionAttention.UNREAD
                    } == true

                val isDragging = draggingBotKey == item.key
                val tileLabel = if (several) "${bot.name}, ${hostState.name}" else bot.name
                val canDragBot = editing && bots.size > 1
                val a11yActions = if (canDragBot) {
                    buildList {
                        if (idx > 0) {
                            add(CustomAccessibilityAction("Move left") {
                                latestOnMoveBot(item.key, bots[idx - 1].key)
                                true
                            })
                        }
                        if (idx < bots.lastIndex) {
                            add(CustomAccessibilityAction("Move right") {
                                latestOnMoveBot(item.key, bots[idx + 1].key)
                                true
                            })
                        }
                    }
                } else {
                    emptyList()
                }

                Box(
                    modifier = Modifier
                        .zIndex(if (isDragging) 10f else 0f)
                        .graphicsLayer {
                            if (isDragging) {
                                translationX = dragOffsetX
                                scaleX = 1.06f
                                scaleY = 1.06f
                            }
                        },
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(5.dp),
                        modifier = Modifier
                            .width(70.dp)
                            .semantics(mergeDescendants = true) {
                                contentDescription = tileLabel
                                if (a11yActions.isNotEmpty()) {
                                    customActions = a11yActions
                                }
                            }
                            .then(
                                if (canDragBot) {
                                    // 仅绑定稳定 key，确保拖拽换位重组时手势协程持续有效
                                    Modifier.pointerInput(item.key, editing) {
                                        awaitEachGesture {
                                            val down = awaitFirstDown(requireUnconsumed = false)
                                            val touchSlop = viewConfiguration.touchSlop
                                            var activeDrag = false
                                            var cancelledByVertical = false
                                            try {
                                                while (true) {
                                                    val event = awaitPointerEvent()
                                                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                                    if (!change.pressed) break
                                                    val totalDx = change.position.x - down.position.x
                                                    val totalDy = change.position.y - down.position.y
                                                    if (!activeDrag) {
                                                        if (abs(totalDy) > touchSlop && abs(totalDy) > abs(totalDx)) {
                                                            cancelledByVertical = true
                                                            break
                                                        }
                                                        if (abs(totalDx) > touchSlop && abs(totalDx) >= abs(totalDy)) {
                                                            activeDrag = true
                                                            draggingBotKey = item.key
                                                            dragOffsetX = totalDx
                                                            kettuHaptics.threshold()
                                                            change.consume()
                                                        }
                                                    } else {
                                                        val deltaX = change.position.x - change.previousPosition.x
                                                        change.consume()
                                                        dragOffsetX += deltaX
                                                        val listNow = latestBots
                                                        val curIdx = listNow.indexOfFirst { it.key == item.key }
                                                        if (curIdx >= 0) {
                                                            if (dragOffsetX >= slotStepPx * 0.55f && curIdx < listNow.lastIndex) {
                                                                latestOnMoveBot(item.key, listNow[curIdx + 1].key)
                                                                dragOffsetX -= slotStepPx
                                                                kettuHaptics.segmentTick()
                                                            } else if (dragOffsetX <= -slotStepPx * 0.55f && curIdx > 0) {
                                                                latestOnMoveBot(item.key, listNow[curIdx - 1].key)
                                                                dragOffsetX += slotStepPx
                                                                kettuHaptics.segmentTick()
                                                            }
                                                        }
                                                    }
                                                }
                                            } finally {
                                                if (activeDrag && draggingBotKey == item.key) {
                                                    draggingBotKey = null
                                                    dragOffsetX = 0f
                                                }
                                                if (cancelledByVertical && draggingBotKey == item.key) {
                                                    draggingBotKey = null
                                                    dragOffsetX = 0f
                                                }
                                            }
                                        }
                                    }
                                } else {
                                    Modifier.combinedClickable(
                                        onClick = {
                                            if (!editing) onOpenBot(item.host.id, bot.id)
                                        },
                                        onLongClick = {
                                            if (!editing) {
                                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                                menuEverOpened = true
                                                menuOpen = true
                                            }
                                        },
                                    )
                                },
                            )
                            .padding(vertical = 2.dp),
                    ) {
                        Box {
                            Box(modifier = Modifier.alpha(if (faded) 0.5f else 1f)) {
                                BotAvatarView(
                                    avatar = bot.avatar,
                                    name = bot.name,
                                    size = 54.dp,
                                    botId = bot.id,
                                    host = item.host,
                                    status = bot.effectiveStatus,
                                    unread = botUnread,
                                    isPrivate = bot.isPrivate,
                                    offline = offline,
                                    ground = colors.app,
                                )
                            }
                            if (editing) {
                                // 编辑态：头像浅蓝圆角描边 + 左上角轻量拖拽角标
                                Box(
                                    modifier = Modifier
                                        .size(54.dp)
                                        .border(
                                            width = 1.5.dp,
                                            color = colors.control.copy(alpha = if (isDragging) 0.72f else 0.35f),
                                            shape = RoundedCornerShape(15.dp),
                                        ),
                                )
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopStart)
                                        .offset(x = (-4).dp, y = (-4).dp)
                                        .size(18.dp)
                                        .kettuRaised(
                                            raise = KettuRaise.Card,
                                            shape = CircleShape,
                                            fill = colors.card,
                                            borderColor = colors.line,
                                        ),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuIconView(
                                        icon = KettuIcon.Drag,
                                        size = 10.5.dp,
                                        tint = if (isDragging) colors.control else colors.ink3,
                                    )
                                }
                            }
                            if (asks) {
                                Box(
                                    modifier = Modifier
                                        .align(Alignment.TopEnd)
                                        .offset(x = 4.dp, y = (-4).dp)
                                        .size(14.dp)
                                        .clip(CircleShape)
                                        .background(colors.app),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    AttentionDot(size = 10.dp)
                                }
                            }
                            if (runs) {
                                TypingDotsCapsule(
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .offset(x = 5.dp, y = 4.dp),
                                )
                            } else if (botUnread) {
                                Surface(
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .offset(x = 4.dp, y = 4.dp)
                                        .size(20.dp),
                                    shape = CircleShape,
                                    color = colors.card,
                                    border = BorderStroke(0.5.dp, colors.line),
                                    shadowElevation = 2.dp,
                                ) {
                                    Box(contentAlignment = Alignment.Center) {
                                        KettuIconView(icon = KettuIcon.Check, size = 11.dp, tint = colors.success)
                                    }
                                }
                            } else if (hasWaitingHost) {
                                Surface(
                                    modifier = Modifier
                                        .align(Alignment.BottomEnd)
                                        .offset(x = 4.dp, y = 4.dp)
                                        .size(20.dp),
                                    shape = CircleShape,
                                    color = colors.card,
                                    border = BorderStroke(0.5.dp, colors.line),
                                    shadowElevation = 2.dp,
                                ) {
                                    Box(contentAlignment = Alignment.Center) {
                                        if (waitingHostPlatform != null) {
                                            HostSystemIcon(system = waitingHostPlatform, size = 11.dp, tint = colors.ink2)
                                        } else {
                                            KettuIconView(icon = KettuIcon.Computer, size = 11.dp, tint = colors.ink2)
                                        }
                                    }
                                }
                            }
                        }

                        // Bot 名称 + 多机（All）视野下的轻量所属电脑标识（B3）
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                            modifier = Modifier.widthIn(max = 68.dp),
                        ) {
                            Text(
                                text = bot.name,
                                style = KettuType.tag.copy(
                                    fontSize = 12.5.sp,
                                    fontWeight = if (asks) FontWeight.Medium else FontWeight.Normal,
                                ),
                                color = if (asks) colors.att else colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                textAlign = TextAlign.Center,
                                modifier = Modifier.padding(horizontal = 2.dp),
                            )
                            if (several) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(2.5.dp),
                                    modifier = Modifier.padding(horizontal = 2.dp),
                                ) {
                                    HostSystemIcon(
                                        system = hostState.platform,
                                        size = 9.dp,
                                        tint = colors.faint,
                                    )
                                    Text(
                                        text = hostState.name,
                                        style = KettuType.tag.copy(fontSize = 10.5.sp),
                                        color = colors.faint,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                    }

                    // Bot 长按快捷菜单（懒挂载，未长按前零 DropdownMenu 节点开销）
                    if (menuEverOpened || menuOpen) {
                        DropdownMenu(
                            expanded = menuOpen,
                            onDismissRequest = { menuOpen = false },
                        ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Open Bot"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Chat, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onOpenBot(item.host.id, bot.id)
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("New chat"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                menuOpen = false
                                onNewBotChat(item)
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Tasks"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.TaskDaily, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onOpenBotTasks(item.host.id, bot.id)
                            },
                        )
                        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = if (bot.paused) KettuStrings.t("Resume") else KettuStrings.t("Pause"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = {
                                KettuIconView(
                                    icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                                    size = 16.dp,
                                    tint = colors.ink,
                                )
                            },
                            enabled = online,
                            onClick = {
                                menuOpen = false
                                onTogglePause(item)
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Bot settings"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Settings, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                menuOpen = false
                                onOpenBotSettings(item.host.id, bot.id)
                            },
                        )
                        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Edit order"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Drag, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onEditOrder()
                            },
                        )
                        }
                    }
                }
            }

            // 无 Bot 时的虚线新建占位块：仅一台在线直接新建，多台在线弹菜单选目标电脑
            if (bots.isEmpty() && onlineHosts.isNotEmpty()) {
                val dashedBoxStroke = remember(density) {
                    with(density) {
                        Stroke(
                            width = 1.dp.toPx(),
                            pathEffect = PathEffect.dashPathEffect(floatArrayOf(4.dp.toPx(), 3.dp.toPx())),
                        )
                    }
                }
                val dashedBoxRadiusPx = remember(density) { with(density) { 15.dp.toPx() } }
                Box {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                        modifier = Modifier
                            .width(70.dp)
                            .clip(RoundedCornerShape(14.dp))
                            .clickable {
                                if (onlineHosts.size == 1) {
                                    onNewBot(onlineHosts.first().first)
                                } else {
                                    emptyNewBotMenuEverOpened = true
                                    emptyNewBotMenuOpen = true
                                }
                            }
                            .padding(vertical = 4.dp),
                    ) {
                        Box(
                            modifier = Modifier.size(54.dp),
                            contentAlignment = Alignment.Center,
                        ) {
                            val lineColor = colors.line
                            Canvas(modifier = Modifier.fillMaxSize()) {
                                drawRoundRect(
                                    color = lineColor,
                                    cornerRadius = CornerRadius(dashedBoxRadiusPx, dashedBoxRadiusPx),
                                    style = dashedBoxStroke,
                                )
                            }
                            KettuIconView(icon = KettuIcon.Plus, size = 20.dp, tint = colors.ink3)
                        }
                        Text(
                            text = KettuStrings.t("New Bot"),
                            style = KettuType.tag.copy(fontSize = 12.sp),
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (onlineHosts.size > 1 && (emptyNewBotMenuEverOpened || emptyNewBotMenuOpen)) {
                        DropdownMenu(
                            expanded = emptyNewBotMenuOpen,
                            onDismissRequest = { emptyNewBotMenuOpen = false },
                        ) {
                            onlineHosts.forEach { (host, st) ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = st.name,
                                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    },
                                    leadingIcon = {
                                        HostSystemIcon(system = st.platform, size = 16.dp, tint = colors.ink)
                                    },
                                    onClick = {
                                        emptyNewBotMenuOpen = false
                                        onNewBot(host)
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }

        // 30-day idle Bots suggestion banner
        if (idleBots.isNotEmpty() && !editing) {
            val idleLabel = if (idleBots.size == 1) {
                KettuStrings.t("1 Bot idle for 30+ days")
            } else {
                KettuStrings.tf("%d Bots idle for 30+ days", idleBots.size)
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 16.dp, end = 16.dp, top = 8.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Clock, size = 14.dp, tint = colors.ink3)
                Text(
                    text = idleLabel,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = KettuStrings.t("Review"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.primaryInk,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onReviewIdleBots)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
                Box(
                    modifier = Modifier
                        .size(22.dp)
                        .clip(CircleShape)
                        .clickable { onDismissIdleBots(idleBots) },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 13.dp, tint = colors.ink3)
                }
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun IdleBotsCleanupSheet(
    items: List<HomeBotItem>,
    onToast: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val dustCoordinator = LocalDustCoordinator.current
    val scope = rememberCoroutineScope()
    var selectedKeys by remember(items) { mutableStateOf(items.map { it.key }.toSet()) }
    var working by remember { mutableStateOf(false) }

    ModalBottomSheet(
        onDismissRequest = { if (!working) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Clean up idle Bots"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(enabled = !working, onClick = onDismiss) {
                    Text(KettuStrings.t("Close"), color = colors.ink2)
                }
            }

            Text(
                text = KettuStrings.t("Idle for 30+ days"),
                style = KettuType.section,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )

            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 16.dp,
                padding = PaddingValues(0.dp),
            ) {
                items.forEachIndexed { idx, item ->
                    if (idx > 0) {
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.lineSubtle,
                            modifier = Modifier.padding(start = 52.dp),
                        )
                    }
                    val picked = item.key in selectedKeys
                    val lastActive = item.bot.lastWorkTimestamp?.let { ts ->
                        KettuStrings.tf("Last active %@", BotV2Labels.formatRelativeTime(ts))
                    } ?: KettuStrings.t("Never active")
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = !working) {
                                selectedKeys = if (picked) selectedKeys - item.key else selectedKeys + item.key
                            }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        KettuIconView(
                            icon = if (picked) KettuIcon.CheckCircle else KettuIcon.Circle,
                            size = 19.dp,
                            tint = if (picked) colors.danger else colors.ink3,
                        )
                        BotAvatarView(
                            avatar = item.bot.avatar,
                            name = item.bot.name,
                            size = 36.dp,
                            botId = item.bot.id,
                            host = item.host,
                            isPrivate = item.bot.isPrivate,
                        )
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = item.bot.name,
                                style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = "${item.hostState.name} · $lastActive",
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }

            Text(
                text = KettuStrings.t("Deleting removes the Bot and its Space files while keeping historical work sessions."),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )

            val deleteCount = selectedKeys.size
            val deleteLabel = if (deleteCount == 1) {
                KettuStrings.t("Delete 1 selected Bot")
            } else {
                KettuStrings.tf("Delete %d selected Bots", deleteCount)
            }
            val deleteInteractive = deleteCount > 0 && !working
            Surface(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(enabled = deleteInteractive) {
                        val targets = items.filter { it.key in selectedKeys }
                        if (targets.isEmpty()) return@clickable
                        working = true
                        scope.launch {
                            try {
                                for (target in targets) {
                                    val res = target.host.deleteBot(target.bot.id, keepSessions = true)
                                    if (res.isFailure) {
                                        onToast(res.exceptionOrNull()?.message ?: KettuStrings.t("Couldn’t clean up Bots"))
                                        return@launch
                                    }
                                }
                                onDismiss()
                            } finally {
                                working = false
                            }
                        }
                    },
                shape = RoundedCornerShape(12.dp),
                color = colors.danger.copy(alpha = if (deleteInteractive || working) 1f else 0.42f),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 12.dp),
                    horizontalArrangement = Arrangement.Center,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (working) {
                        DotMatrix(size = 14.dp, color = Color.White, animated = true)
                    } else {
                        Text(
                            text = deleteLabel,
                            style = KettuType.button.copy(fontWeight = FontWeight.SemiBold),
                            color = Color.White,
                        )
                    }
                }
            }

            KettuButton(
                text = KettuStrings.t("Keep all & dismiss reminder"),
                style = KettuButtonStyle.Subtle,
                enabled = !working,
                onClick = {
                    working = true
                    scope.launch {
                        try {
                            val grouped = items.groupBy { it.host.id }
                            grouped.values.forEach { group ->
                                val host = group.firstOrNull()?.host ?: return@forEach
                                host.dismissIdleBots(group.map { it.bot.id })
                            }
                            onDismiss()
                        } finally {
                            working = false
                        }
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
            Spacer(Modifier.height(10.dp))
        }
    }
}

// ============================================================================
// 3. Stable 2-line HomeProjectRow & Edit-order row
// ============================================================================

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomeProjectRowItem(
    item: HomeProject,
    several: Boolean,
    showHostPill: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onOpen: () -> Unit,
    onNewSession: () -> Unit,
    onMarkAllRead: () -> Unit,
    onOpenPanel: (SessionPanelKind) -> Unit,
    onCustomizeIcon: () -> Unit,
    onRemoveProject: () -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val hostState = item.hostState
    val visual = hostState.effectiveLinkVisual(nowMs)
    val online = visual == HostLinkVisual.Online
    val offline = visual == HostLinkVisual.Offline
    val line = item.line
    val waits = line is HomeProject.Line.Waiting
    val runs = line is HomeProject.Line.Running
    val unread = line is HomeProject.Line.Unread

    var contextMenuOpen by remember(item.id) { mutableStateOf(false) }
    var contextMenuEverOpened by remember(item.id) { mutableStateOf(false) }
    val latestOnMarkAllRead by rememberUpdatedState(onMarkAllRead)
    val markAsReadLabel = if (item.hasUnread) KettuStrings.t("Mark as read") else null
    val trailingSwipe = remember(item.hasUnread, markAsReadLabel, colors.control) {
        if (markAsReadLabel != null) {
            listOf(
                SwipeRowAction(
                    icon = KettuIcon.CheckDouble,
                    label = markAsReadLabel,
                    backgroundColor = colors.control,
                    onClick = { latestOnMarkAllRead() },
                ),
            )
        } else {
            emptyList()
        }
    }

    SwipeRevealRow(
        itemKey = "proj_${item.id}",
        openedKey = openedSwipeKey,
        onOpenedKeyChange = onOpenedSwipeKeyChange,
        trailingActions = trailingSwipe,
        contentBackground = colors.app,
        idleBackground = colors.app,
    ) { isRevealed, close ->
        Box {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .combinedClickable(
                        onClick = {
                            if (isRevealed || openedSwipeKey != null) {
                                close()
                                onOpenedSwipeKeyChange(null)
                            } else {
                                onOpen()
                            }
                        },
                        onLongClick = {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            contextMenuEverOpened = true
                            contextMenuOpen = true
                        },
                    )
                    .alpha(if (offline) 0.48f else 1f)
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                // ProjectTile with corner AskDot / TypingDotsCapsule
                Box {
                    ProjectTile(project = item.project, size = 38.dp)
                    if (waits) {
                        Box(
                            modifier = Modifier
                                .align(Alignment.TopEnd)
                                .offset(x = 3.dp, y = (-3).dp)
                                .size(12.dp)
                                .clip(CircleShape)
                                .background(colors.app),
                            contentAlignment = Alignment.Center,
                        ) {
                            AttentionDot(size = 8.dp)
                        }
                    }
                    if (runs) {
                        TypingDotsCapsule(
                            modifier = Modifier
                                .align(Alignment.BottomEnd)
                                .offset(x = 6.dp, y = 4.dp),
                        )
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    // Line 1: Project name + relative time + unread dot
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Text(
                            text = item.displayName,
                            style = KettuType.rowTitle.copy(
                                fontWeight = if (unread || waits) FontWeight.SemiBold else FontWeight.Medium,
                            ),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        if (item.updatedAt > 0.0) {
                            val clockText = if (waits || runs) {
                                formatShortAgo(item.updatedAt, nowMs)
                            } else {
                                formatRelativeClock(item.updatedAt, nowMs)
                            }
                            Text(
                                text = clockText,
                                style = KettuType.facts.tabular,
                                color = colors.ink3,
                            )
                        }
                        if (unread) {
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(colors.control),
                            )
                        }
                    }

                    // 第二行：状态摘要 + 平铺多机时的行尾电脑标识（无 weight 保障完整测量，不被长摘要压扁）
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(modifier = Modifier.weight(1f)) {
                            HomeProjectSecondLine(
                                item = item,
                                line = line,
                                visual = visual,
                                several = several,
                                nowMs = nowMs,
                            )
                        }
                        if (showHostPill) {
                            Row(
                                modifier = Modifier.widthIn(max = 140.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(3.dp),
                            ) {
                                HostSystemIcon(
                                    system = hostState.platform,
                                    size = 11.dp,
                                    tint = colors.ink3,
                                )
                                Text(
                                    text = hostState.name,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    softWrap = false,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }

            // 长按项目行菜单（懒挂载，未长按前零 DropdownMenu 节点开销）
            if (contextMenuEverOpened || contextMenuOpen) {
                DropdownMenu(
                    expanded = contextMenuOpen,
                    onDismissRequest = { contextMenuOpen = false },
                ) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("New session"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 16.dp, tint = colors.ink) },
                    enabled = online && item.project?.missing != true,
                    onClick = {
                        contextMenuOpen = false
                        onNewSession()
                    },
                )
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Mark all as read"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.CheckDouble, size = 16.dp, tint = colors.ink) },
                    enabled = item.hasUnread,
                    onClick = {
                        contextMenuOpen = false
                        onMarkAllRead()
                    },
                )
                if (item.project != null) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    if (item.panelSession != null) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Files"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Folder, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Files)
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Changes"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Changes)
                            },
                        )
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Artifacts"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Artifacts, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Artifacts)
                            },
                        )
                    }
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Customize icon…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Paint, size = 16.dp, tint = colors.ink) },
                        enabled = online,
                        onClick = {
                            contextMenuOpen = false
                            onCustomizeIcon()
                        },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Remove project…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.danger) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.danger) },
                        enabled = online,
                        onClick = {
                            contextMenuOpen = false
                            onRemoveProject()
                        },
                    )
                }
            }
            }
        }
    }
}

@Composable
private fun HomeProjectSecondLine(
    item: HomeProject,
    line: HomeProject.Line,
    visual: HostLinkVisual,
    several: Boolean,
    nowMs: Long,
) {
    val colors = Palette.colors
    when {
        visual == HostLinkVisual.Connecting -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                ConnectionStatusDot(state = visual, size = 7.dp)
                Text(
                    text = KettuStrings.tf("Connecting to %@…", item.hostState.name),
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        several && visual == HostLinkVisual.Offline -> {
            Text(
                text = KettuStrings.tf("%@ is offline", item.hostState.name),
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        else -> when (line) {
            is HomeProject.Line.Waiting -> {
                val count = line.nodes.sumOf { maxOf(1, it.requestsCount) }
                val title = line.nodes.first().waitingTitle
                Text(
                    text = if (count == 1) {
                        KettuStrings.tf("Waiting · %@", title)
                    } else {
                        KettuStrings.tf("%d waiting · %@", count, title)
                    },
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.att,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            is HomeProject.Line.Running -> {
                if (line.nodes.size == 1) {
                    val node = line.nodes.first()
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        if (node.task != null) {
                            WorkflowSegmentedRing(
                                steps = node.task.toSegmentStates(),
                                size = 13.dp,
                                strokeWidth = 2.dp,
                            )
                            val activeStep = node.task.steps.firstOrNull { it.state == StepState.RUNNING }?.name
                            val text = if (!activeStep.isNullOrBlank()) {
                                "${node.title} · $activeStep"
                            } else {
                                node.title
                            }
                            Text(
                                text = text,
                                style = KettuType.facts,
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        } else {
                            val summary = node.runningSession
                            if (summary != null) {
                                AgentMark(agentId = summary.agentId, size = 14.dp)
                                val plan = summary.activeRunPlan()
                                val text = if (plan != null) {
                                    "${summary.displayTitle} · ${plan.number}/${plan.total}"
                                } else {
                                    summary.displayTitle
                                }
                                Text(
                                    text = text,
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                } else {
                    val titles = line.nodes.joinToString(", ") { it.runningSession?.displayTitle ?: it.title }
                    Text(
                        text = KettuStrings.tf("%d running · %@", line.nodes.size, titles),
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            is HomeProject.Line.Stopped -> {
                val summary = line.summary
                val limit = summary.lastTurn?.limit
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 13.dp, tint = colors.danger)
                    val text = if (summary.lastTurn?.reason == LastTurn.Reason.LIMIT) {
                        val label = limit?.label?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Subscription plan")
                        val reset = limit?.resetsAt?.let { formatLimitResetShort(it, nowMs) }
                        if (reset != null) {
                            "${KettuStrings.tf("%@ limit", label)} · $reset"
                        } else {
                            KettuStrings.tf("%@ limit reached", label)
                        }
                    } else {
                        KettuStrings.tf("Failed · %@", summary.displayTitle)
                    }
                    Text(
                        text = text,
                        style = KettuType.facts,
                        color = colors.danger,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            is HomeProject.Line.Unread -> {
                HomeProjectNodeLine(node = line.node, color = colors.ink2)
            }
            is HomeProject.Line.Latest -> {
                HomeProjectNodeLine(node = line.node, color = colors.ink3)
            }
            HomeProject.Line.Empty -> {
                Text(
                    text = KettuStrings.t("No sessions yet"),
                    style = KettuType.facts,
                    color = colors.faint,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun HomeProjectNodeLine(
    node: HomeNode,
    color: Color,
) {
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (node.task != null) {
            WorkflowSegmentedRing(
                steps = node.task.toSegmentStates(),
                size = 13.dp,
                strokeWidth = 2.dp,
            )
        } else if (node.session != null) {
            AgentMark(agentId = node.session.agentId, size = 14.dp)
        }
        Text(
            text = node.title,
            style = KettuType.facts,
            color = color,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// ============================================================================
// 4. 双模式拖拽排序 LazyList 段落（按电脑分组项目 / 电脑顺序 / 平铺跨机项目）
// ============================================================================

/** 按电脑分组态（或单机态）的项目拖拽段落：每台电脑内部独立分组并同步桌面端 `projects.move`。 */
private fun LazyListScope.homeOrderGroupedProjectItems(
    visiblePairs: List<Pair<HostModel, HostUiState>>,
    several: Boolean,
    nowMs: Long,
    reorderState: VerticalDragReorderState,
) {
    for ((host, st) in visiblePairs) {
        val allForHost = HomeProject.rowsForHost(host, st)
        val noProject = allForHost.firstOrNull { it.project == null }
        val baseProjects = allForHost.filter { it.project != null }
        if (noProject == null && baseProjects.isEmpty()) continue

        val online = st.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
        val movable = online && baseProjects.all { it.project?.canMove == true }
        val groupKey = "edit_host_projects:${host.id}"
        val orderedProjects = reorderState.orderedForGroup(groupKey, baseProjects) { "edit_proj:${it.id}" }
        val groupItemKeys = orderedProjects.map { "edit_proj:${it.id}" }

        if (several || !movable) {
            item(key = "edit_hdr:${host.id}", contentType = "home_edit_heading") {
                HomeOrderHeading(
                    hostState = st,
                    online = online,
                    movable = movable,
                    showSyncNote = several,
                )
            }
        }
        if (noProject != null) {
            item(key = "edit_noproj:${noProject.id}", contentType = "home_edit_project_row") {
                HomeProjectGroupedEditRow(
                    item = noProject,
                    itemKey = "edit_noproj:${noProject.id}",
                    groupKey = groupKey,
                    groupItemKeys = emptyList(),
                    movable = false,
                    hint = KettuStrings.t("Always first"),
                    reorderState = reorderState,
                    onCommit = { _, _, _, _ -> },
                )
            }
        }
        items(
            items = orderedProjects,
            key = { "edit_proj:${it.id}" },
            contentType = { "home_edit_project_row" },
        ) { item ->
            val itemKey = "edit_proj:${item.id}"
            val isDragging = reorderState.draggingItemKey == itemKey
            HomeProjectGroupedEditRow(
                item = item,
                itemKey = itemKey,
                groupKey = groupKey,
                groupItemKeys = groupItemKeys,
                movable = movable,
                hint = null,
                reorderState = reorderState,
                onCommit = { fromIdx, toIdx, initialKeys, finalKeys ->
                    val movedKey = initialKeys.getOrNull(fromIdx) ?: return@HomeProjectGroupedEditRow
                    val byKey = baseProjects.associateBy { "edit_proj:${it.id}" }
                    val movedPath = byKey[movedKey]?.project?.path ?: return@HomeProjectGroupedEditRow
                    val nextKey = finalKeys.getOrNull(toIdx + 1)
                    val beforePath = nextKey?.let { byKey[it]?.project?.path }
                    host.moveProject(movedPath, before = beforePath)
                },
                onAccessibilityStep = { delta ->
                    val curIdx = baseProjects.indexOfFirst { it.id == item.id }
                    val targetIdx = curIdx + delta
                    val path = item.project?.path
                    if (curIdx >= 0 && targetIdx in baseProjects.indices && path != null) {
                        val beforePath = if (delta < 0) {
                            baseProjects[targetIdx].project?.path
                        } else {
                            baseProjects.getOrNull(targetIdx + 1)?.project?.path
                        }
                        host.moveProject(path, before = beforePath)
                    }
                },
                modifier = if (isDragging) Modifier else Modifier.animateItem(),
            )
        }
    }
}

/** 按电脑分组态的「电脑顺序」拖拽段落：离线电脑同样可自由拖动并写入本机 `homeHostOrder`。 */
private fun LazyListScope.homeOrderComputersItems(
    visiblePairs: List<Pair<HostModel, HostUiState>>,
    regionSnapshot: sh.kettu.kit.remote.RelayRegionService.Snapshot,
    relayMain: String,
    nowMs: Long,
    reorderState: VerticalDragReorderState,
    onMoveHost: (fromIndex: Int, toIndex: Int) -> Unit,
) {
    val groupKey = "edit_computers"
    val orderedPairs = reorderState.orderedForGroup(groupKey, visiblePairs) { "edit_host:${it.first.id}" }
    val groupItemKeys = orderedPairs.map { "edit_host:${it.first.id}" }

    items(
        items = orderedPairs,
        key = { "edit_host:${it.first.id}" },
        contentType = { "home_edit_computer_row" },
    ) { (host, st) ->
        val itemKey = "edit_host:${host.id}"
        val isDragging = reorderState.draggingItemKey == itemKey
        val projectCount = st.projects.count { it.archivedAt == null }
        HomeOrderComputerRow(
            hostState = st,
            projectCount = projectCount,
            itemKey = itemKey,
            groupKey = groupKey,
            groupItemKeys = groupItemKeys,
            regionSnapshot = regionSnapshot,
            relayMain = relayMain,
            nowMs = nowMs,
            reorderState = reorderState,
            onCommit = { fromIdx, toIdx, _, _ -> onMoveHost(fromIdx, toIdx) },
            onAccessibilityStep = { delta ->
                val curIdx = visiblePairs.indexOfFirst { it.first.id == host.id }
                val targetIdx = curIdx + delta
                if (curIdx >= 0 && targetIdx in visiblePairs.indices) {
                    onMoveHost(curIdx, targetIdx)
                }
            },
            modifier = if (isDragging) Modifier else Modifier.animateItem(),
        )
    }

    item(key = "edit_computers_footer", contentType = "home_edit_footer") {
        val colors = Palette.colors
        Text(
            text = KettuStrings.t(
                "Applies to Home and the computer switcher on this device. Offline computers can still be reordered.",
            ),
            style = KettuType.facts.copy(fontSize = 12.5.sp),
            color = colors.ink3,
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 20.dp, top = 10.dp),
        )
    }
}

/** 多机平铺态的跨电脑自由拖拽段落：含 `No project` 与离线项目在内任意混排，仅保存在本机。 */
private fun LazyListScope.homeOrderFlatProjectItems(
    items: List<HomeProject>,
    nowMs: Long,
    reorderState: VerticalDragReorderState,
    onMoveFlat: (shownIds: List<String>, fromIndex: Int, toIndex: Int) -> Unit,
) {
    val groupKey = "edit_flat_projects"
    val orderedItems = reorderState.orderedForGroup(groupKey, items) { "edit_flat:${it.id}" }
    val groupItemKeys = orderedItems.map { "edit_flat:${it.id}" }

    items(
        items = orderedItems,
        key = { "edit_flat:${it.id}" },
        contentType = { "home_edit_flat_row" },
    ) { item ->
        val itemKey = "edit_flat:${item.id}"
        val isDragging = reorderState.draggingItemKey == itemKey
        HomeProjectFlatEditRow(
            item = item,
            itemKey = itemKey,
            groupKey = groupKey,
            groupItemKeys = groupItemKeys,
            nowMs = nowMs,
            reorderState = reorderState,
            onCommit = { fromIdx, toIdx, initialKeys, _ ->
                val initialIds = initialKeys.map { it.removePrefix("edit_flat:") }
                onMoveFlat(initialIds, fromIdx, toIdx)
            },
            onAccessibilityStep = { delta ->
                val curIdx = items.indexOfFirst { it.id == item.id }
                val targetIdx = curIdx + delta
                if (curIdx >= 0 && targetIdx in items.indices) {
                    onMoveFlat(items.map { it.id }, curIdx, targetIdx)
                }
            },
            modifier = if (isDragging) Modifier else Modifier.animateItem(),
        )
    }

    item(key = "edit_flat_footer", contentType = "home_edit_footer") {
        val colors = Palette.colors
        Text(
            text = KettuStrings.t(
                "Flat order is saved on this device across computers, without changing desktop project order.",
            ),
            style = KettuType.facts.copy(fontSize = 12.5.sp),
            color = colors.ink3,
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 20.dp, top = 10.dp),
        )
    }
}

@Composable
private fun HomeEmptyCard(
    hasHosts: Boolean,
    onNewSession: () -> Unit,
    onAddComputer: () -> Unit,
) {
    val colors = Palette.colors
    KettuCard(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 14.dp),
        padding = PaddingValues(20.dp),
    ) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Sessions, size = 28.dp, tint = colors.ink3)
            Text(
                text = if (hasHosts) KettuStrings.t("Start your first session") else KettuStrings.t("No computers paired yet"),
                style = KettuType.rowTitle,
                color = colors.ink,
                textAlign = TextAlign.Center,
            )
            Text(
                text = if (hasHosts) {
                    KettuStrings.t("Pick a project or start a scratch session to get going.")
                } else {
                    KettuStrings.t("Pair a Mac, Linux, or Windows computer running Kettu to control its sessions here.")
                },
                style = KettuType.facts,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
            Spacer(modifier = Modifier.height(4.dp))
            KettuButton(
                text = if (hasHosts) KettuStrings.t("New session") else KettuStrings.t("Add a computer"),
                icon = KettuIcon.Plus,
                style = KettuButtonStyle.Primary,
                onClick = if (hasHosts) onNewSession else onAddComputer,
            )
        }
    }
}
