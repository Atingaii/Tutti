package cn.sparkon.tutti.ui.home

import androidx.activity.compose.ReportDrawnWhen
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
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
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlin.math.abs
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeoutOrNull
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
import cn.sparkon.tutti.app.isBotPinned
import cn.sparkon.tutti.app.resolveTaskQuestionSessionTarget
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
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
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.LocalTopBarOverlayPadding
import cn.sparkon.tutti.ui.common.LocalTopBarScrollReporter
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PinActionRunner
import cn.sparkon.tutti.ui.common.PinPlacesBottomSheet
import cn.sparkon.tutti.ui.common.PinSheetRequest
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.isSystemAnimationEnabled
import cn.sparkon.tutti.ui.common.rememberClosedBottomSafeClearanceDp
import cn.sparkon.tutti.ui.common.kettuRaised
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.rememberLazyListScrolledState
import cn.sparkon.tutti.ui.common.showComputerPinPlace
import cn.sparkon.tutti.ui.hosts.DamagedPairingsCard
import cn.sparkon.tutti.ui.hosts.PendingPairingBanner
import cn.sparkon.tutti.ui.main.ComputerDot
import cn.sparkon.tutti.ui.main.pickerConnection
import cn.sparkon.tutti.ui.overview.computeOverviewReadyCountForNodes
import cn.sparkon.tutti.ui.overview.nextOverviewReadyExpiryMs
import cn.sparkon.tutti.ui.projects.EditProjectSheet
import cn.sparkon.tutti.ui.projects.ImportSessionsSheet
import cn.sparkon.tutti.ui.projects.ProjectRemovalDialog
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import cn.sparkon.tutti.ui.requests.rememberGlobalNeedItems
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.requests.taskNeedSummaryLine
import sh.kettu.kit.account.AccountStatus
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.HOME_BOTS_FOLD_KEY
import sh.kettu.kit.model.HOME_PINNED_FOLD_KEY
import sh.kettu.kit.model.HomeProjectLayout
import sh.kettu.kit.model.HomeProjectSort
import sh.kettu.kit.model.HomeProjectStyle
import sh.kettu.kit.model.HomeTreeProjectMeta
import sh.kettu.kit.model.KettuThemeBackgroundRegion
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.PinPlaceOption
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.buildPinMenuSpec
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
    val foldedParents: Set<String>,
    val pinnedBots: Set<String>,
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
            foldedParents = state.foldedParents,
            pinnedBots = state.pinnedBots,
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
    hideGreeting: Boolean = false,
    transparentBackground: Boolean = false,
    topHeaderContent: (@Composable () -> Unit)? = null,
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
    val requestSnapshot by app.requests.state.collectAsState()
    val routinesByHost = requestSnapshot.routinesByHost

    val allHosts = appState.hosts
    val allHostStates = allHosts.associate { it.id to it.state.collectAsState().value }
    val answersByHost = allHosts.associate { it.id to it.answers.state.collectAsState().value }
    val hostsById = remember(allHosts) { allHosts.associateBy { it.id } }
    val filteredHost = appState.hostFilter?.let { id -> allHosts.firstOrNull { it.id == id } }
    val filteredState = filteredHost?.let { allHostStates[it.id] }
    val visibleHosts = remember(allHosts, filteredHost) {
        if (filteredHost != null) listOf(filteredHost) else allHosts
    }
    val visibleOutputsByHost = visibleHosts.associate { it.id to it.sessionOutputs.collectAsState().value }
    val visiblePairs = visibleHosts.mapNotNull { h -> allHostStates[h.id]?.let { h to it } }
    val several = allHosts.size > 1 && filteredHost == null
    val isGrouped = several && appState.homeProjectLayout == HomeProjectLayout.COMPUTER
    val showComputerPlace = showComputerPinPlace(
        hostCount = allHosts.size,
        hostFilter = appState.hostFilter,
        layout = appState.homeProjectLayout,
    )
    val isTreeStyle = appState.homeProjectStyle == HomeProjectStyle.TREE
    val animationsEnabled = remember(context) { isSystemAnimationEnabled(context) }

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
        appState.homeBotOrder,
        appState.pinnedBots,
    ) {
        HomeProjectsSnapshot.build(
            hostPairs = visiblePairs,
            several = several,
            layout = appState.homeProjectLayout,
            sort = appState.homeProjectSort,
            showEmpty = appState.homeShowEmptyProjects,
            flatOrder = appState.homeFlatProjectOrder,
            botOrder = appState.homeBotOrder,
            localPinnedBots = appState.pinnedBots,
        )
    }

    val visibleBots = snapshot.unpinnedBots

    // Refresh relative timestamps every 30s while any visible project or Needs you item is active.
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }

    val homeNeedsYouList = remember(visiblePairs, routinesByHost, requestSnapshot, answersByHost, nowMs) {
        val hostInputs = visiblePairs.map { (h, st) ->
            HomeNeedsYouHostData(
                hostId = h.id,
                hostName = st.name,
                sessions = st.sessions,
                tasks = st.tasks,
                bots = st.bots,
                routines = routinesByHost[h.id].orEmpty(),
                archivedSessionIds = st.archivedSessions.mapTo(HashSet()) { it.id },
                isOnline = st.effectiveLinkVisual(nowMs) == HostLinkVisual.Online,
            )
        }
        HomeNeedsYouAggregator.aggregate(
            hosts = hostInputs,
            summaryResolver = { hostId, sessionId ->
                val hostState = allHostStates[hostId]
                val hostName = hostState?.name
                val suggestion = requestSnapshot.suggestionFor(hostId, sessionId)
                if (suggestion != null) {
                    KettuStrings.tf("Suggests a workflow: %@", suggestion.title ?: suggestion.task)
                } else {
                    val ans = answersByHost[hostId]?.get(sessionId) ?: cn.sparkon.tutti.app.SessionAnswers()
                    val liveBotReqs = hostState?.botRequests.orEmpty()
                    val ask = requestSnapshot.waitingRequestsFor(hostId, sessionId, ans, liveBotReqs).firstOrNull()
                    if (ask != null && hostName != null) {
                        requestHeadline(ask, hostName)
                    } else {
                        null
                    }
                }
            },
            askedAtResolver = { hostId, sessionId ->
                requestSnapshot.askedAtFor(hostId, sessionId)
            },
            isAnsweredResolver = { hostId, sessionId ->
                val ans = answersByHost[hostId]?.get(sessionId)
                if (ans == null) {
                    false
                } else {
                    val liveBotReqs = allHostStates[hostId]?.botRequests.orEmpty()
                    requestSnapshot.allAnsweredHere(hostId, sessionId, ans, liveBotReqs)
                }
            },
            taskSummaryResolver = { hostId, task ->
                val view = requestSnapshot.taskViewFor(hostId, task.id)
                val need = view?.needs?.lastOrNull { it.isOwnTaskNeed }
                val connected = allHostStates[hostId]?.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
                taskNeedSummaryLine(need, view, task, connected)
            },
            taskDestinationResolver = { hostId, task ->
                val view = requestSnapshot.taskViewFor(hostId, task.id)
                resolveTaskQuestionSessionTarget(hostId, task, view, hostsById.keys)
                    ?.let { AppRoute.Session(it) }
                    ?: AppRoute.Task(TaskRef(hostId, task.id))
            },
            waitingResolver = { hostId, sessionId ->
                requestSnapshot.waitingRequestsFor(
                    hostId,
                    sessionId,
                    botRequests = allHostStates[hostId]?.botRequests.orEmpty(),
                )
            },
            requestSummary = { hostId, request -> requestHeadline(request, allHostStates[hostId]?.name.orEmpty()) },
        )
    }

    val isEmpty = remember(allHosts, allHostStates) {
        val anyLoaded = allHosts.isEmpty() || allHostStates.values.any { it.loaded }
        val nothingAnywhere = allHosts.all { h ->
            val st = allHostStates[h.id] ?: return@all true
            buildHostHomeTree(h, st).isEmpty() &&
                st.bots.isEmpty() &&
                st.waitingBotWorkSessions.isEmpty() &&
                st.waitingBotMainSessions.isEmpty() &&
                st.projects.none { it.archivedAt == null }
        }
        anyLoaded && nothingAnywhere
    }

    ReportDrawnWhen { allHosts.isEmpty() || allHostStates.values.any { it.loaded } }

    var archivedPickerOpen by remember { mutableStateOf(false) }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var idleCleanupOpen by remember { mutableStateOf(false) }
    var editingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var importingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var archivingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var removingProject by remember { mutableStateOf<Pair<HostModel, Project>?>(null) }
    var archiveSessionAsk by remember { mutableStateOf<ArchiveSessionAsk?>(null) }
    var peekingBot by remember { mutableStateOf<HomeBotItem?>(null) }
    var pinSheetRequest by remember { mutableStateOf<PinSheetRequest?>(null) }
    var renamingSession by remember { mutableStateOf<Pair<HostModel, SessionSummary>?>(null) }
    var renameText by remember { mutableStateOf("") }
    var pendingDeleteSession by remember { mutableStateOf<Pair<HostModel, SessionSummary>?>(null) }
    var pendingDeleteTask by remember { mutableStateOf<Pair<HostModel, TaskSummary>?>(null) }

    LaunchedEffect(appState.hostFilter, appState.homeProjectLayout, appState.homeProjectStyle) {
        openedSwipeKey = null
    }

    val anyLiveActivity = remember(snapshot.allDisplayedItems, homeNeedsYouList) {
        homeNeedsYouList.isNotEmpty() || snapshot.allDisplayedItems.any { p ->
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

    val onlineHosts = remember(visiblePairs, nowMs) {
        visiblePairs.filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
    }

    val showBotsInMenu = resolveHomeShowBots(
        preference = appState.homeShowBots,
        hasBots = visibleBots.isNotEmpty(),
    )
    val showBotsSection = shouldShowHomeBotsSection(
        preference = appState.homeShowBots,
        hasBots = visibleBots.isNotEmpty(),
        hasOnlineHost = onlineHosts.isNotEmpty(),
    )
    val pinnedOpen = appState.isHomeFoldOpen(HOME_PINNED_FOLD_KEY, defaultOpen = true)
    val botsOpen = appState.isHomeFoldOpen(HOME_BOTS_FOLD_KEY, defaultOpen = true)

    // Compute default/persisted expansion state map for Expandable Tree mode.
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

    val foldKeyOf: (HomeProject) -> String = remember {
        { item: HomeProject -> homeProjectFoldKey(item.host.id, item.project?.path) }
    }

    // Unified Collapse all / Expand all covers Pinned, Bots, computer groups (when grouped), and
    // non-empty project trees (when in expandable tree style).
    val collapsibleKeys = remember(
        snapshot.pinned.isEmpty,
        showBotsSection,
        isGrouped,
        visibleHosts,
        isTreeStyle,
        nonEmptyDisplayedProjects,
    ) {
        buildList {
            if (!snapshot.pinned.isEmpty) add(HOME_PINNED_FOLD_KEY)
            if (showBotsSection) add(HOME_BOTS_FOLD_KEY)
            if (isGrouped) {
                visibleHosts.forEach { add(homeHostFoldKey(it.id)) }
            }
            if (isTreeStyle) {
                nonEmptyDisplayedProjects.forEach { add(foldKeyOf(it)) }
            }
        }
    }

    val allSectionsCollapsed = remember(collapsibleKeys, appState.homeFolds, isTreeStyle, treeExpandedMap) {
        collapsibleKeys.isNotEmpty() && collapsibleKeys.all { key ->
            if (isTreeStyle && treeExpandedMap.containsKey(key)) {
                treeExpandedMap[key] != true
            } else {
                !appState.isHomeFoldOpen(key, defaultOpen = true)
            }
        }
    }

    val toggleCollapseAll: () -> Unit = {
        val nextOpen = allSectionsCollapsed
        app.setHomeFolds(collapsibleKeys.associateWith { nextOpen })
    }

    val scopedHostIds = remember(visibleHosts) { visibleHosts.map { it.id }.toSet() }
    val runningNodes = remember(visibleNodes) { visibleNodes.filter { it.group == HomeGroup.Running } }
    val runningAgents = remember(runningNodes) { runningNodes.flatMap { it.runningAgents } }
    val nextReadyExpiryMs = remember(visibleNodes, visibleOutputsByHost, nowMs) {
        nextOverviewReadyExpiryMs(visibleNodes, visibleOutputsByHost, nowMs)
    }
    LaunchedEffect(visibleNodes) {
        val current = System.currentTimeMillis()
        if (abs(current - nowMs) >= 1_000L) {
            nowMs = current
        }
    }
    LaunchedEffect(nextReadyExpiryMs) {
        val expiry = nextReadyExpiryMs ?: return@LaunchedEffect
        while (true) {
            val remaining = expiry - System.currentTimeMillis()
            if (remaining <= 0L) {
                nowMs = System.currentTimeMillis()
                break
            }
            delay(minOf(remaining, 30_000L))
            val current = System.currentTimeMillis()
            if (current >= expiry) {
                nowMs = current
                break
            }
        }
    }
    val readyCount = remember(visibleNodes, visibleOutputsByHost, nowMs) {
        computeOverviewReadyCountForNodes(
            nodes = visibleNodes,
            outputsByHost = visibleOutputsByHost,
            nowMs = nowMs,
        )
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
    val topBarOverlayPad = LocalTopBarOverlayPadding.current
    val reportTopBarScrolled = LocalTopBarScrollReporter.current
    val topBarScrolled by rememberLazyListScrolledState(listState)
    LaunchedEffect(topBarScrolled, reportTopBarScrolled) {
        reportTopBarScrolled?.invoke(topBarScrolled)
    }
    val closedBottomSafe = rememberClosedBottomSafeClearanceDp(minBottomWhenNoNavBar = 10.dp)
    val bottomPad = 86.dp + closedBottomSafe + requestBarHeightDp.dp + 12.dp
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
            } else if (item.project != null && (kind == SessionPanelKind.Files || kind == SessionPanelKind.Changes)) {
                onNavigate(AppRoute.ProjectPanel(item.host.id, item.project.path, kind))
            } else if (item.project != null) {
                onNavigate(AppRoute.Project(item.host.id, item.project.path))
            }
        }
    }
    val onPinProject: (HomeProject, PinPlace?) -> Unit = { item, place ->
        PinActionRunner.pinProject(
            app = app,
            host = item.host,
            projectPath = item.project?.path,
            place = place,
            showComputerPlace = showComputerPlace,
            scope = scope,
            listState = listState,
            targetItemKey = homeProjectItemKey(item, isTreeStyle),
        )
    }
    val onPinSession: (HostModel, SessionSummary, PinPlace?) -> Unit = { host, s, place ->
        PinActionRunner.pinSession(
            app = app,
            host = host,
            sessionId = s.id,
            place = place,
            showComputerPlace = showComputerPlace,
            scope = scope,
            listState = listState,
            targetItemKey = "home_node_${host.id}/session/${s.id}",
        )
    }
    val onPinTask: (HostModel, TaskSummary, PinPlace?) -> Unit = { host, t, place ->
        PinActionRunner.pinTask(
            app = app,
            host = host,
            taskId = t.id,
            place = place,
            showComputerPlace = showComputerPlace,
            scope = scope,
            listState = listState,
            targetItemKey = "home_node_${host.id}/task/${t.id}",
        )
    }
    val onPinBot: (HomeBotItem, PinPlace?) -> Unit = { item, place ->
        PinActionRunner.pinBot(
            app = app,
            host = item.host,
            botId = item.bot.id,
            place = place,
            showComputerPlace = showComputerPlace,
            scope = scope,
            listState = listState,
            targetItemKey = homePinnedBotItemKey(item.host.id, item.bot.id),
        )
    }
    val openPinSessionSheet: (HostModel, SessionSummary) -> Unit = { host, s ->
        val hostState = host.state.value
        val spec = buildPinMenuSpec(
            kind = if (s.scratch) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
            isPinned = s.isPinned,
            rawScope = s.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = hostState.supportsSidebarPins,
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
            title = s.displayTitle,
            hostName = hostState.name,
            spec = placesSpec,
            onPickPlace = { place -> onPinSession(host, s, place) },
            onUnpin = { onPinSession(host, s, null) },
        )
    }
    val openPinTaskSheet: (HostModel, TaskSummary) -> Unit = { host, t ->
        val hostState = host.state.value
        val spec = buildPinMenuSpec(
            kind = PinTargetKind.TASK,
            isPinned = t.isPinned,
            rawScope = t.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = hostState.supportsSidebarPins,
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
            title = t.title.ifBlank { t.workflowName },
            hostName = hostState.name,
            spec = placesSpec,
            onPickPlace = { place -> onPinTask(host, t, place) },
            onUnpin = { onPinTask(host, t, null) },
        )
    }
    val openPinBotSheet: (HomeBotItem) -> Unit = { item ->
        val hostPin = item.hostState.botPins[item.bot.id]
        val localPin = isBotPinned(appState.pinnedBots, item.host.id, item.bot.id)
        val isPinned = hostPin != null || localPin
        val spec = buildPinMenuSpec(
            kind = PinTargetKind.BOT,
            isPinned = isPinned,
            rawScope = hostPin?.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = item.hostState.supportsSidebarPins,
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
            title = item.bot.name,
            hostName = item.hostState.name,
            spec = placesSpec,
            onPickPlace = { place -> onPinBot(item, place) },
            onUnpin = { onPinBot(item, null) },
        )
    }
    val onChangeProjectSessionSort: (HomeProject, SessionSort) -> Unit = remember(scope) {
        { item: HomeProject, sort: SessionSort ->
            scope.launch {
                ProjectRpcActions.setProjectSessionSort(item.host, item.project?.path, sort)
                    .onFailure { item.host.reportActionError(it.message) }
            }
        }
    }
    val onEditProjectItem: (HomeProject) -> Unit = { item ->
        item.project?.let { editingProject = item.host to it }
    }
    val onWorktreeSettingsItem: (HomeProject) -> Unit = remember(onNavigate) {
        { item: HomeProject ->
            item.project?.let { onNavigate(AppRoute.ProjectWorktreeSettings(item.host.id, it.path)) }
        }
    }
    val onImportSessionsItem: (HomeProject) -> Unit = { item ->
        item.project?.let { importingProject = item.host to it }
    }
    val onShowArchivedItem: (HomeProject) -> Unit = remember(onNavigate) {
        { item: HomeProject ->
            onNavigate(
                AppRoute.ArchivedSessions(
                    hostId = item.host.id,
                    projectPath = item.project?.path,
                    noProject = item.project == null,
                ),
            )
        }
    }
    val onOpenTerminalItem: (HomeProject) -> Unit = { item ->
        onOpenProjectPanel(item, SessionPanelKind.Terminal)
    }
    val onArchiveProjectItem: (HomeProject) -> Unit = { item ->
        item.project?.let { archivingProject = item.host to it }
    }
    val onRemoveProjectItem: (HomeProject) -> Unit = { item ->
        item.project?.let { removingProject = item.host to it }
    }

    fun commitProjectReorder(
        host: HostModel?,
        isFlatMulti: Boolean,
        isPinnedBucket: Boolean,
        fromIdx: Int,
        toIdx: Int,
        initialIds: List<String>,
        finalIds: List<String>,
    ) {
        if (isFlatMulti) {
            app.moveFlatProject(initialIds, fromIdx, toIdx)
            return
        }
        val targetHost = host ?: return
        val prefix = "${targetHost.id}/"
        if (isPinnedBucket) {
            val nextPaths = finalIds.map { it.removePrefix(prefix) }
                .filter { it.isNotEmpty() && it != "__none__" }
            if (nextPaths.isNotEmpty()) {
                scope.launch {
                    ProjectRpcActions.setPinnedProjectOrder(targetHost, nextPaths)
                        .onFailure { targetHost.reportActionError(it.message) }
                }
            }
        } else {
            val movedPath = initialIds.getOrNull(fromIdx)
                ?.removePrefix(prefix)
                ?.takeIf { it.isNotEmpty() && it != "__none__" }
                ?: return
            val beforePath = finalIds.getOrNull(toIdx + 1)
                ?.removePrefix(prefix)
                ?.takeIf { it.isNotEmpty() && it != "__none__" }
            targetHost.moveProject(movedPath, before = beforePath)
        }
    }

    val allowProjectDrag = appState.homeProjectSort == HomeProjectSort.CUSTOM

    Box(
        modifier = Modifier
            .fillMaxSize()
            .then(if (transparentBackground) Modifier else Modifier.background(colors.app)),
    ) {
        if (!transparentBackground) {
            ThemeBackgroundLayer(region = KettuThemeBackgroundRegion.WINDOW)
        }
        LazyColumn(
            state = listState,
            userScrollEnabled = reorderState.draggingItemKey == null,
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(top = topBarOverlayPad + 6.dp, bottom = bottomPad),
        ) {
        if (topHeaderContent != null) {
            item(key = "home_sidebar_sections", contentType = "home_sidebar_sections") {
                topHeaderContent()
            }
        }

        item(key = "home_damaged_pairings", contentType = "home_damaged_pairings") {
            DamagedPairingsCard(app.knownHostStore, Modifier.padding(horizontal = 16.dp, vertical = 6.dp))
        }

        item(key = "home_pairing_banner", contentType = "home_pairing_banner") {
            HomePairingBannerSlot(app = app)
        }

        // 1. Greeting header + live status line (hidden inside the docked/drawer tablet sidebar)
        if (!hideGreeting) {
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

        // 1.25 Cross-computer Pinned section (first section of the list; hidden when empty)
        if (!snapshot.pinned.isEmpty) {
            val pinnedWaiting = snapshot.pinned.bots.sumOf { item ->
                val b = item.bot
                if (b.totalWaitingCount > 0 || b.effectiveStatus == BotStatus.NEEDS_YOU) {
                    maxOf(1, b.totalWaitingCount)
                } else 0
            } +
                snapshot.pinned.projects.sumOf { it.waitingCount } +
                snapshot.pinned.nodes.sumOf { if (it.needsYou) maxOf(1, it.requestsCount) else 0 }

            val pinnedRunning = snapshot.pinned.bots.count {
                it.bot.activeCount > 0 || it.bot.effectiveStatus == BotStatus.RUNNING
            } +
                snapshot.pinned.projects.sumOf { it.runningCount } +
                snapshot.pinned.nodes.count { it.group == HomeGroup.Running }

            val pinnedAnyOnlineRunning = snapshot.pinned.bots.any {
                (it.bot.activeCount > 0 || it.bot.effectiveStatus == BotStatus.RUNNING) &&
                    it.hostState.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
            } ||
                snapshot.pinned.projects.any {
                    it.runningCount > 0 && it.hostState.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
                } ||
                snapshot.pinned.nodes.any {
                    it.group == HomeGroup.Running && it.hostState.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
                }

            item(key = "home_pinned_header", contentType = "home_pinned_header") {
                HomePinnedSectionHeader(
                    count = snapshot.pinned.totalCount,
                    collapsed = !pinnedOpen,
                    waitingCount = pinnedWaiting,
                    runningCount = pinnedRunning,
                    anyOnlineRunning = pinnedAnyOnlineRunning,
                    onToggleCollapse = { app.setHomeFold(HOME_PINNED_FOLD_KEY, !pinnedOpen) },
                )
            }

            if (pinnedOpen) {
                val pinnedBotsList = LazyListKeyUtils.deduplicateByKey(snapshot.pinned.bots) { it.key }
                items(
                    items = pinnedBotsList,
                    key = { item -> homePinnedBotItemKey(item.host.id, item.bot.id) },
                    contentType = { "home_pinned_bot_row" },
                ) { botItem ->
                    HomePinnedBotRow(
                        item = botItem,
                        isTreeStyle = isTreeStyle,
                        showHostName = several,
                        nowMs = nowMs,
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = { openedSwipeKey = it },
                        onOpenBot = { onNavigate(AppRoute.BotPage(botItem.host.id, botItem.bot.id)) },
                        onPeekBot = { peekingBot = botItem },
                        onSwipePinBot = { openPinBotSheet(botItem) },
                        modifier = if (animationsEnabled) Modifier.animateItem() else Modifier,
                    )
                }

                if (pinnedBotsList.isNotEmpty() &&
                    (snapshot.pinned.projects.isNotEmpty() || snapshot.pinned.nodes.isNotEmpty())
                ) {
                    item(key = "home_pinned_gap_bots", contentType = "home_pinned_gap") {
                        Spacer(Modifier.height(6.dp))
                    }
                }

                if (snapshot.pinned.projects.isNotEmpty()) {
                    if (isTreeStyle) {
                        homeTreeProjectItems(
                            app = app,
                            items = snapshot.pinned.projects,
                            treeExpandedMap = treeExpandedMap,
                            foldedParents = appState.foldedParents,
                            foldKeyOf = foldKeyOf,
                            showHostPill = false,
                            showHostSecondLine = several,
                            preserveInputOrder = true,
                            showComputerPlace = showComputerPlace,
                            animationsEnabled = animationsEnabled,
                            nowMs = nowMs,
                            dragScopePrefix = "tree_pinned",
                            allowDragReorder = false,
                            allowOfflineDrag = false,
                            reorderState = reorderState,
                            onCommitReorder = { _, _, _, _, _ -> },
                            openedSwipeKey = openedSwipeKey,
                            onOpenedSwipeKeyChange = { openedSwipeKey = it },
                            onToggleExpand = { item, wasExpanded ->
                                app.setHomeFold(foldKeyOf(item), !wasExpanded)
                            },
                            onOpenProject = onOpenProjectItem,
                            onNewSession = onNewSessionForProject,
                            onMarkAllRead = onMarkProjectRead,
                            onPinProject = onPinProject,
                            onChangeProjectSessionSort = onChangeProjectSessionSort,
                            onEditProject = onEditProjectItem,
                            onWorktreeSettings = onWorktreeSettingsItem,
                            onImportSessions = onImportSessionsItem,
                            onShowArchived = onShowArchivedItem,
                            onOpenPanel = onOpenProjectPanel,
                            onOpenTerminal = onOpenTerminalItem,
                            onArchiveProject = onArchiveProjectItem,
                            onRemoveProject = onRemoveProjectItem,
                            onNavigate = onNavigate,
                            onOpenSession = { item, sid ->
                                onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                            },
                            onOpenTask = { item, tid ->
                                onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                            },
                            onPinSession = { item, s, place -> onPinSession(item.host, s, place) },
                            onOpenPinSessionSheet = { item, s -> openPinSessionSheet(item.host, s) },
                            onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                            onRenameSession = { item, s ->
                                renamingSession = item.host to s
                                renameText = s.title.orEmpty()
                            },
                            onArchiveSessionAll = { item, s ->
                                handleArchiveSessionRequest(app, item.host, s) { ask ->
                                    archiveSessionAsk = ask
                                }
                            },
                            onArchiveSessionOnly = { item, s ->
                                archiveSessionWithUndo(app, item.host, s, cascadeChildren = false)
                            },
                            onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                            onPinTask = { item, t, place -> onPinTask(item.host, t, place) },
                            onOpenPinTaskSheet = { item, t -> openPinTaskSheet(item.host, t) },
                            onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                            onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                        )
                    } else {
                        homeDrilldownProjectItems(
                            items = snapshot.pinned.projects,
                            several = several,
                            showHostPill = several,
                            preserveInputOrder = true,
                            showComputerPlace = showComputerPlace,
                            animationsEnabled = animationsEnabled,
                            nowMs = nowMs,
                            dragScopePrefix = "list_pinned",
                            allowDragReorder = false,
                            allowOfflineDrag = false,
                            reorderState = reorderState,
                            onCommitReorder = { _, _, _, _, _ -> },
                            openedSwipeKey = openedSwipeKey,
                            onOpenedSwipeKeyChange = { openedSwipeKey = it },
                            onOpenProject = onOpenProjectItem,
                            onNewSession = onNewSessionForProject,
                            onMarkAllRead = onMarkProjectRead,
                            onPinProject = onPinProject,
                            onChangeProjectSessionSort = onChangeProjectSessionSort,
                            onEditProject = onEditProjectItem,
                            onWorktreeSettings = onWorktreeSettingsItem,
                            onImportSessions = onImportSessionsItem,
                            onShowArchived = onShowArchivedItem,
                            onOpenPanel = onOpenProjectPanel,
                            onOpenTerminal = onOpenTerminalItem,
                            onArchiveProject = onArchiveProjectItem,
                            onRemoveProject = onRemoveProjectItem,
                        )
                    }
                }

                if (snapshot.pinned.projects.isNotEmpty() && snapshot.pinned.nodes.isNotEmpty()) {
                    item(key = "home_pinned_gap_projects", contentType = "home_pinned_gap") {
                        Spacer(Modifier.height(6.dp))
                    }
                }

                val pinnedNodesList = LazyListKeyUtils.deduplicateByKey(snapshot.pinned.nodes) { it.stableListKey }
                items(
                    items = pinnedNodesList,
                    key = { node -> homePinnedNodeItemKey(node) },
                    contentType = { node -> if (node.isTask) "home_pinned_task_row" else "home_pinned_session_row" },
                ) { node ->
                    HomePinnedNodeRow(
                        app = app,
                        node = node,
                        foldedParents = appState.foldedParents,
                        isTreeStyle = isTreeStyle,
                        showHostName = several,
                        showComputerPlace = showComputerPlace,
                        nowMs = nowMs,
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = { openedSwipeKey = it },
                        onNavigate = onNavigate,
                        onOpenSession = { sid -> onNavigate(AppRoute.Session(SessionRef(node.host.id, sid))) },
                        onOpenTask = { tid -> onNavigate(AppRoute.Task(TaskRef(node.host.id, tid))) },
                        onPinSession = { s, place -> onPinSession(node.host, s, place) },
                        onOpenPinSessionSheet = { s -> openPinSessionSheet(node.host, s) },
                        onMarkSessionReadToggle = { s -> node.host.markSessionUnread(s.id, !s.isUnread) },
                        onRenameSession = { s ->
                            renamingSession = node.host to s
                            renameText = s.title.orEmpty()
                        },
                        onArchiveSessionAll = { s ->
                            handleArchiveSessionRequest(app, node.host, s) { ask ->
                                archiveSessionAsk = ask
                            }
                        },
                        onArchiveSessionOnly = { s ->
                            archiveSessionWithUndo(app, node.host, s, cascadeChildren = false)
                        },
                        onDeleteSession = { s -> pendingDeleteSession = node.host to s },
                        onPinTask = { t, place -> onPinTask(node.host, t, place) },
                        onOpenPinTaskSheet = { t -> openPinTaskSheet(node.host, t) },
                        onArchiveTask = { t -> node.host.archiveTask(t.id, true) },
                        onDeleteTask = { t -> pendingDeleteTask = node.host to t },
                        modifier = if (animationsEnabled) Modifier.animateItem() else Modifier,
                    )
                }
            }
        }

        // 1.5 Aggregated "Needs you" section (regular waiting sessions + waiting Bot main sessions)
        if (homeNeedsYouList.isNotEmpty()) {
            homeNeedsYouItems(
                items = homeNeedsYouList,
                hostsById = hostsById,
                several = several,
                nowMs = nowMs,
                onOpen = onNavigate,
            )
        }

        // 2. Collapsible cross-computer Bots strip with direct hold-and-drag reorder in place
        if (showBotsSection) {
            item(key = "home_bots_strip", contentType = "home_bots_strip") {
                HomeBotsStrip(
                    bots = visibleBots,
                    idleBots = idleBots,
                    onlineHosts = onlineHosts,
                    several = several,
                    collapsed = !botsOpen,
                    onToggleCollapse = { app.setHomeFold(HOME_BOTS_FOLD_KEY, !botsOpen) },
                    onOpenBot = { hostId, botId -> onNavigate(AppRoute.BotPage(hostId, botId)) },
                    onPeekBot = { item -> peekingBot = item },
                    onNewBot = { host -> onNavigate(AppRoute.NewBot(hostId = host.id)) },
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
            // 3. Projects header & display configuration menu
            item(key = "home_projects_header", contentType = "home_projects_header") {
                HomeProjectsSectionBar(
                    count = snapshot.visibleProjectCount,
                    several = several,
                    grouped = isGrouped,
                    style = appState.homeProjectStyle,
                    layout = appState.homeProjectLayout,
                    sort = appState.homeProjectSort,
                    showEmptyProjects = appState.homeShowEmptyProjects,
                    showBots = showBotsInMenu,
                    hiddenEmptyCount = snapshot.hiddenEmptyCount,
                    allCollapsed = allSectionsCollapsed,
                    hasCollapsibleSections = collapsibleKeys.isNotEmpty(),
                    onSelectStyle = { app.setHomeProjectStyle(it) },
                    onSelectLayout = { app.setHomeProjectLayout(it) },
                    onSelectSort = { app.setHomeProjectSort(it) },
                    onToggleShowEmpty = { app.setHomeShowEmptyProjects(!appState.homeShowEmptyProjects) },
                    onToggleShowBots = { app.setHomeShowBots(!showBotsInMenu) },
                    onToggleCollapseAll = toggleCollapseAll,
                    onOpenArchived = {
                        if (visibleHosts.size == 1) {
                            onNavigate(AppRoute.ArchivedSessions(visibleHosts.first().id))
                        } else if (visibleHosts.size > 1) {
                            archivedPickerOpen = true
                        }
                    },
                )
            }

            if (snapshot.flatItems.isEmpty() &&
                snapshot.hiddenEmptyCount == 0 &&
                filteredState != null &&
                filteredState.projects.none { it.archivedAt == null }
            ) {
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
            } else if (isGrouped) {
                // Grouped by computer: computer-pinned items first under each computer, then its projects
                snapshot.groups.forEachIndexed { index, group ->
                    val foldKey = homeHostFoldKey(group.id)
                    val isOpen = appState.isHomeFoldOpen(foldKey, defaultOpen = true)
                    val hostHasActiveProjects = group.hostState.projects.any { it.archivedAt == null }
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
                            onOpenSettings = { onNavigate(AppRoute.Host(group.id)) },
                        )
                    }
                    if (isOpen) {
                        // Computer-pinned Bots, projects, and sessions/tasks stand first under this computer
                        val hostPinnedBots = LazyListKeyUtils.deduplicateByKey(group.computerPinned.bots) { it.key }
                        items(
                            items = hostPinnedBots,
                            key = { botItem -> homePinnedBotItemKey(botItem.host.id, botItem.bot.id) },
                            contentType = { "home_computer_pinned_bot_row" },
                        ) { botItem ->
                            HomePinnedBotRow(
                                item = botItem,
                                isTreeStyle = isTreeStyle,
                                showHostName = false,
                                nowMs = nowMs,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onOpenBot = { onNavigate(AppRoute.BotPage(botItem.host.id, botItem.bot.id)) },
                                onPeekBot = { peekingBot = botItem },
                                onSwipePinBot = { openPinBotSheet(botItem) },
                                modifier = if (animationsEnabled) Modifier.animateItem() else Modifier,
                            )
                        }

                        if (group.computerPinned.projects.isNotEmpty()) {
                            if (isTreeStyle) {
                                homeTreeProjectItems(
                                    app = app,
                                    items = group.computerPinned.projects,
                                    treeExpandedMap = treeExpandedMap,
                                    foldedParents = appState.foldedParents,
                                    foldKeyOf = foldKeyOf,
                                    showHostPill = false,
                                    showComputerPlace = showComputerPlace,
                                    animationsEnabled = animationsEnabled,
                                    nowMs = nowMs,
                                    dragScopePrefix = "tree_host_${group.id}_cpin",
                                    allowDragReorder = allowProjectDrag,
                                    allowOfflineDrag = false,
                                    reorderState = reorderState,
                                    onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                                        commitProjectReorder(
                                            host = group.host,
                                            isFlatMulti = false,
                                            isPinnedBucket = isPinnedBucket,
                                            fromIdx = fromIdx,
                                            toIdx = toIdx,
                                            initialIds = initialIds,
                                            finalIds = finalIds,
                                        )
                                    },
                                    openedSwipeKey = openedSwipeKey,
                                    onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                    onToggleExpand = { item, wasExpanded ->
                                        app.setHomeFold(foldKeyOf(item), !wasExpanded)
                                    },
                                    onOpenProject = onOpenProjectItem,
                                    onNewSession = onNewSessionForProject,
                                    onMarkAllRead = onMarkProjectRead,
                                    onPinProject = onPinProject,
                                    onChangeProjectSessionSort = onChangeProjectSessionSort,
                                    onEditProject = onEditProjectItem,
                                    onWorktreeSettings = onWorktreeSettingsItem,
                                    onImportSessions = onImportSessionsItem,
                                    onShowArchived = onShowArchivedItem,
                                    onOpenPanel = onOpenProjectPanel,
                                    onOpenTerminal = onOpenTerminalItem,
                                    onArchiveProject = onArchiveProjectItem,
                                    onRemoveProject = onRemoveProjectItem,
                                    onNavigate = onNavigate,
                                    onOpenSession = { item, sid ->
                                        onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                                    },
                                    onOpenTask = { item, tid ->
                                        onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                                    },
                                    onPinSession = { item, s, place -> onPinSession(item.host, s, place) },
                                    onOpenPinSessionSheet = { item, s -> openPinSessionSheet(item.host, s) },
                                    onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                                    onRenameSession = { item, s ->
                                        renamingSession = item.host to s
                                        renameText = s.title.orEmpty()
                                    },
                                    onArchiveSessionAll = { item, s ->
                                        handleArchiveSessionRequest(app, item.host, s) { ask ->
                                            archiveSessionAsk = ask
                                        }
                                    },
                                    onArchiveSessionOnly = { item, s ->
                                        archiveSessionWithUndo(app, item.host, s, cascadeChildren = false)
                                    },
                                    onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                                    onPinTask = { item, t, place -> onPinTask(item.host, t, place) },
                                    onOpenPinTaskSheet = { item, t -> openPinTaskSheet(item.host, t) },
                                    onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                                    onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                                )
                            } else {
                                homeDrilldownProjectItems(
                                    items = group.computerPinned.projects,
                                    several = several,
                                    showHostPill = false,
                                    showComputerPlace = showComputerPlace,
                                    animationsEnabled = animationsEnabled,
                                    nowMs = nowMs,
                                    dragScopePrefix = "list_host_${group.id}_cpin",
                                    allowDragReorder = allowProjectDrag,
                                    allowOfflineDrag = false,
                                    reorderState = reorderState,
                                    onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                                        commitProjectReorder(
                                            host = group.host,
                                            isFlatMulti = false,
                                            isPinnedBucket = isPinnedBucket,
                                            fromIdx = fromIdx,
                                            toIdx = toIdx,
                                            initialIds = initialIds,
                                            finalIds = finalIds,
                                        )
                                    },
                                    openedSwipeKey = openedSwipeKey,
                                    onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                    onOpenProject = onOpenProjectItem,
                                    onNewSession = onNewSessionForProject,
                                    onMarkAllRead = onMarkProjectRead,
                                    onPinProject = onPinProject,
                                    onChangeProjectSessionSort = onChangeProjectSessionSort,
                                    onEditProject = onEditProjectItem,
                                    onWorktreeSettings = onWorktreeSettingsItem,
                                    onImportSessions = onImportSessionsItem,
                                    onShowArchived = onShowArchivedItem,
                                    onOpenPanel = onOpenProjectPanel,
                                    onOpenTerminal = onOpenTerminalItem,
                                    onArchiveProject = onArchiveProjectItem,
                                    onRemoveProject = onRemoveProjectItem,
                                )
                            }
                        }

                        val hostPinnedNodes = LazyListKeyUtils.deduplicateByKey(group.computerPinned.nodes) { it.stableListKey }
                        items(
                            items = hostPinnedNodes,
                            key = { node -> homePinnedNodeItemKey(node) },
                            contentType = { node ->
                                if (node.isTask) "home_computer_pinned_task_row" else "home_computer_pinned_session_row"
                            },
                        ) { node ->
                            HomePinnedNodeRow(
                                app = app,
                                node = node,
                                foldedParents = appState.foldedParents,
                                isTreeStyle = isTreeStyle,
                                showHostName = false,
                                showComputerPlace = showComputerPlace,
                                nowMs = nowMs,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onNavigate = onNavigate,
                                onOpenSession = { sid -> onNavigate(AppRoute.Session(SessionRef(node.host.id, sid))) },
                                onOpenTask = { tid -> onNavigate(AppRoute.Task(TaskRef(node.host.id, tid))) },
                                onPinSession = { s, place -> onPinSession(node.host, s, place) },
                                onOpenPinSessionSheet = { s -> openPinSessionSheet(node.host, s) },
                                onMarkSessionReadToggle = { s -> node.host.markSessionUnread(s.id, !s.isUnread) },
                                onRenameSession = { s ->
                                    renamingSession = node.host to s
                                    renameText = s.title.orEmpty()
                                },
                                onArchiveSessionAll = { s ->
                                    handleArchiveSessionRequest(app, node.host, s) { ask ->
                                        archiveSessionAsk = ask
                                    }
                                },
                                onArchiveSessionOnly = { s ->
                                    archiveSessionWithUndo(app, node.host, s, cascadeChildren = false)
                                },
                                onDeleteSession = { s -> pendingDeleteSession = node.host to s },
                                onPinTask = { t, place -> onPinTask(node.host, t, place) },
                                onOpenPinTaskSheet = { t -> openPinTaskSheet(node.host, t) },
                                onArchiveTask = { t -> node.host.archiveTask(t.id, true) },
                                onDeleteTask = { t -> pendingDeleteTask = node.host to t },
                                modifier = if (animationsEnabled) Modifier.animateItem() else Modifier,
                            )
                        }

                        if (!group.computerPinned.isEmpty && group.items.isNotEmpty()) {
                            item(key = "host_cpin_gap_${group.id}", contentType = "home_pinned_gap") {
                                Spacer(Modifier.height(6.dp))
                            }
                        }

                        if (group.items.isEmpty() && group.hiddenEmptyCount > 0) {
                            item(key = "host_empty_${group.id}", contentType = "home_projects_empty_note") {
                                HomeHostEmptyProjectsNote(
                                    hiddenCount = group.hiddenEmptyCount,
                                    onShowAll = { app.setHomeShowEmptyProjects(true) },
                                )
                            }
                        } else if (group.items.isEmpty() && group.computerPinned.isEmpty && !hostHasActiveProjects) {
                            item(key = "host_noproj_${group.id}", contentType = "home_projects_empty_note") {
                                HomeHostNoProjectsHint(hostState = group.hostState, nowMs = nowMs)
                            }
                        } else if (group.items.isNotEmpty() && isTreeStyle) {
                            homeTreeProjectItems(
                                app = app,
                                items = group.items,
                                treeExpandedMap = treeExpandedMap,
                                foldedParents = appState.foldedParents,
                                foldKeyOf = foldKeyOf,
                                showHostPill = false,
                                showComputerPlace = showComputerPlace,
                                animationsEnabled = animationsEnabled,
                                nowMs = nowMs,
                                dragScopePrefix = "tree_host_${group.id}",
                                allowDragReorder = allowProjectDrag,
                                allowOfflineDrag = false,
                                reorderState = reorderState,
                                onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                                    commitProjectReorder(
                                        host = group.host,
                                        isFlatMulti = false,
                                        isPinnedBucket = isPinnedBucket,
                                        fromIdx = fromIdx,
                                        toIdx = toIdx,
                                        initialIds = initialIds,
                                        finalIds = finalIds,
                                    )
                                },
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onToggleExpand = { item, wasExpanded ->
                                    app.setHomeFold(foldKeyOf(item), !wasExpanded)
                                },
                                onOpenProject = onOpenProjectItem,
                                onNewSession = onNewSessionForProject,
                                onMarkAllRead = onMarkProjectRead,
                                onPinProject = onPinProject,
                                onChangeProjectSessionSort = onChangeProjectSessionSort,
                                onEditProject = onEditProjectItem,
                                onWorktreeSettings = onWorktreeSettingsItem,
                                onImportSessions = onImportSessionsItem,
                                onShowArchived = onShowArchivedItem,
                                onOpenPanel = onOpenProjectPanel,
                                onOpenTerminal = onOpenTerminalItem,
                                onArchiveProject = onArchiveProjectItem,
                                onRemoveProject = onRemoveProjectItem,
                                onNavigate = onNavigate,
                                onOpenSession = { item, sid ->
                                    onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                                },
                                onOpenTask = { item, tid ->
                                    onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                                },
                                onPinSession = { item, s, place -> onPinSession(item.host, s, place) },
                                onOpenPinSessionSheet = { item, s -> openPinSessionSheet(item.host, s) },
                                onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                                onRenameSession = { item, s ->
                                    renamingSession = item.host to s
                                    renameText = s.title.orEmpty()
                                },
                                onArchiveSessionAll = { item, s ->
                                    handleArchiveSessionRequest(app, item.host, s) { ask ->
                                        archiveSessionAsk = ask
                                    }
                                },
                                onArchiveSessionOnly = { item, s ->
                                    archiveSessionWithUndo(app, item.host, s, cascadeChildren = false)
                                },
                                onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                                onPinTask = { item, t, place -> onPinTask(item.host, t, place) },
                                onOpenPinTaskSheet = { item, t -> openPinTaskSheet(item.host, t) },
                                onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                                onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                            )
                        } else if (group.items.isNotEmpty()) {
                            homeDrilldownProjectItems(
                                items = group.items,
                                several = several,
                                showHostPill = false,
                                showComputerPlace = showComputerPlace,
                                animationsEnabled = animationsEnabled,
                                nowMs = nowMs,
                                dragScopePrefix = "list_host_${group.id}",
                                allowDragReorder = allowProjectDrag,
                                allowOfflineDrag = false,
                                reorderState = reorderState,
                                onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                                    commitProjectReorder(
                                        host = group.host,
                                        isFlatMulti = false,
                                        isPinnedBucket = isPinnedBucket,
                                        fromIdx = fromIdx,
                                        toIdx = toIdx,
                                        initialIds = initialIds,
                                        finalIds = finalIds,
                                    )
                                },
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onOpenProject = onOpenProjectItem,
                                onNewSession = onNewSessionForProject,
                                onMarkAllRead = onMarkProjectRead,
                                onPinProject = onPinProject,
                                onChangeProjectSessionSort = onChangeProjectSessionSort,
                                onEditProject = onEditProjectItem,
                                onWorktreeSettings = onWorktreeSettingsItem,
                                onImportSessions = onImportSessionsItem,
                                onShowArchived = onShowArchivedItem,
                                onOpenPanel = onOpenProjectPanel,
                                onOpenTerminal = onOpenTerminalItem,
                                onArchiveProject = onArchiveProjectItem,
                                onRemoveProject = onRemoveProjectItem,
                            )
                        }
                    }
                }
            } else {
                // Flat multi-computer list OR single-computer view
                val singleHost = if (!several) visibleHosts.firstOrNull() else null
                if (snapshot.flatItems.isEmpty() && snapshot.hiddenEmptyCount > 0) {
                    item(key = "flat_empty_note", contentType = "home_projects_empty_note") {
                        HomeHostEmptyProjectsNote(
                            hiddenCount = snapshot.hiddenEmptyCount,
                            onShowAll = { app.setHomeShowEmptyProjects(true) },
                        )
                    }
                } else if (isTreeStyle) {
                    homeTreeProjectItems(
                        app = app,
                        items = snapshot.flatItems,
                        treeExpandedMap = treeExpandedMap,
                        foldedParents = appState.foldedParents,
                        foldKeyOf = foldKeyOf,
                        showHostPill = several,
                        showComputerPlace = showComputerPlace,
                        animationsEnabled = animationsEnabled,
                        nowMs = nowMs,
                        dragScopePrefix = if (several) "tree_flat" else "tree_single_${singleHost?.id.orEmpty()}",
                        allowDragReorder = allowProjectDrag,
                        allowOfflineDrag = several,
                        reorderState = reorderState,
                        onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                            commitProjectReorder(
                                host = singleHost,
                                isFlatMulti = several,
                                isPinnedBucket = isPinnedBucket,
                                fromIdx = fromIdx,
                                toIdx = toIdx,
                                initialIds = initialIds,
                                finalIds = finalIds,
                            )
                        },
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = { openedSwipeKey = it },
                        onToggleExpand = { item, wasExpanded ->
                            app.setHomeFold(foldKeyOf(item), !wasExpanded)
                        },
                        onOpenProject = onOpenProjectItem,
                        onNewSession = onNewSessionForProject,
                        onMarkAllRead = onMarkProjectRead,
                        onPinProject = onPinProject,
                        onChangeProjectSessionSort = onChangeProjectSessionSort,
                        onEditProject = onEditProjectItem,
                        onWorktreeSettings = onWorktreeSettingsItem,
                        onImportSessions = onImportSessionsItem,
                        onShowArchived = onShowArchivedItem,
                        onOpenPanel = onOpenProjectPanel,
                        onOpenTerminal = onOpenTerminalItem,
                        onArchiveProject = onArchiveProjectItem,
                        onRemoveProject = onRemoveProjectItem,
                        onNavigate = onNavigate,
                        onOpenSession = { item, sid ->
                            onNavigate(AppRoute.Session(SessionRef(item.host.id, sid)))
                        },
                        onOpenTask = { item, tid ->
                            onNavigate(AppRoute.Task(TaskRef(item.host.id, tid)))
                        },
                        onPinSession = { item, s, place -> onPinSession(item.host, s, place) },
                        onOpenPinSessionSheet = { item, s -> openPinSessionSheet(item.host, s) },
                        onMarkSessionReadToggle = { item, s -> item.host.markSessionUnread(s.id, !s.isUnread) },
                        onRenameSession = { item, s ->
                            renamingSession = item.host to s
                            renameText = s.title.orEmpty()
                        },
                        onArchiveSessionAll = { item, s ->
                            handleArchiveSessionRequest(app, item.host, s) { ask ->
                                archiveSessionAsk = ask
                            }
                        },
                        onArchiveSessionOnly = { item, s ->
                            archiveSessionWithUndo(app, item.host, s, cascadeChildren = false)
                        },
                        onDeleteSession = { item, s -> pendingDeleteSession = item.host to s },
                        onPinTask = { item, t, place -> onPinTask(item.host, t, place) },
                        onOpenPinTaskSheet = { item, t -> openPinTaskSheet(item.host, t) },
                        onArchiveTask = { item, t -> item.host.archiveTask(t.id, true) },
                        onDeleteTask = { item, t -> pendingDeleteTask = item.host to t },
                    )
                } else {
                    homeDrilldownProjectItems(
                        items = snapshot.flatItems,
                        several = several,
                        showHostPill = several,
                        showComputerPlace = showComputerPlace,
                        animationsEnabled = animationsEnabled,
                        nowMs = nowMs,
                        dragScopePrefix = if (several) "list_flat" else "list_single_${singleHost?.id.orEmpty()}",
                        allowDragReorder = allowProjectDrag,
                        allowOfflineDrag = several,
                        reorderState = reorderState,
                        onCommitReorder = { isPinnedBucket, fromIdx, toIdx, initialIds, finalIds ->
                            commitProjectReorder(
                                host = singleHost,
                                isFlatMulti = several,
                                isPinnedBucket = isPinnedBucket,
                                fromIdx = fromIdx,
                                toIdx = toIdx,
                                initialIds = initialIds,
                                finalIds = finalIds,
                            )
                        },
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = { openedSwipeKey = it },
                        onOpenProject = onOpenProjectItem,
                        onNewSession = onNewSessionForProject,
                        onMarkAllRead = onMarkProjectRead,
                        onPinProject = onPinProject,
                        onChangeProjectSessionSort = onChangeProjectSessionSort,
                        onEditProject = onEditProjectItem,
                        onWorktreeSettings = onWorktreeSettingsItem,
                        onImportSessions = onImportSessionsItem,
                        onShowArchived = onShowArchivedItem,
                        onOpenPanel = onOpenProjectPanel,
                        onOpenTerminal = onOpenTerminalItem,
                        onArchiveProject = onArchiveProjectItem,
                        onRemoveProject = onRemoveProjectItem,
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

    // Edit project sheet (name, icon, multi-repo management, folder browser with New Folder)
    editingProject?.let { (host, project) ->
        EditProjectSheet(
            host = host,
            project = project,
            onDismiss = { editingProject = null },
        )
    }

    // Import sessions sheet launched from project long-press menu
    importingProject?.let { (host, project) ->
        ImportSessionsSheet(
            host = host,
            project = project,
            onDismiss = { importingProject = null },
            onImported = { count ->
                app.showToast(KettuStrings.tf("Imported %d sessions", count))
            },
        )
    }

    // Archive project confirmation dialog with Undo toast
    archivingProject?.let { (host, project) ->
        ArchiveProjectConfirmDialog(
            app = app,
            host = host,
            project = project,
            onDismiss = { archivingProject = null },
        )
    }

    // Archive session with running sub-sessions confirmation sheet
    archiveSessionAsk?.let { ask ->
        ArchiveSessionConfirmSheet(
            ask = ask,
            app = app,
            onDismiss = { archiveSessionAsk = null },
        )
    }

    // Bot long-press peek & context actions sheet
    peekingBot?.let { item ->
        val liveHostState = allHostStates[item.host.id] ?: item.hostState
        val hostPin = liveHostState.botPins[item.bot.id]
        val localPin = isBotPinned(appState.pinnedBots, item.host.id, item.bot.id)
        val botPinSpec = buildPinMenuSpec(
            kind = PinTargetKind.BOT,
            isPinned = hostPin != null || localPin,
            rawScope = hostPin?.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = liveHostState.supportsSidebarPins,
        )
        BotPeekContextSheet(
            item = item.copy(hostState = liveHostState),
            pinSpec = botPinSpec,
            onDismiss = { peekingBot = null },
            onOpenBot = { onNavigate(AppRoute.BotPage(item.host.id, item.bot.id)) },
            onNewChat = {
                scope.launch {
                    val result = item.host.newBotChat(item.bot.id).getOrNull()
                    if (result != null) {
                        onNavigate(AppRoute.BotChat(item.host.id, item.bot.id, chatId = result.chatId))
                    } else {
                        onNavigate(AppRoute.BotPage(item.host.id, item.bot.id))
                    }
                }
            },
            onOpenPinPlaces = { openPinBotSheet(item.copy(hostState = liveHostState)) },
            onPinDirect = { place -> onPinBot(item.copy(hostState = liveHostState), place) },
            onOpenTasks = {
                onNavigate(AppRoute.BotPanel(item.host.id, item.bot.id, BotPanelSection.Tasks))
            },
            onTogglePause = { item.host.setBotPaused(item.bot.id, !item.bot.paused) },
            onOpenSettings = {
                onNavigate(AppRoute.BotSettings(item.host.id, item.bot.id, BotSettingsTab.Brain))
            },
        )
    }

    // Shared Pin places picker sheet opened from swipes or sheet menus
    pinSheetRequest?.let { request ->
        PinPlacesBottomSheet(
            request = request,
            onDismiss = { pinSheetRequest = null },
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
// 2. Collapsible cross-computer Bots strip with in-place hold-and-drag reorder
// ============================================================================

@Composable
private fun HomeBotsStrip(
    bots: List<HomeBotItem>,
    idleBots: List<HomeBotItem>,
    onlineHosts: List<Pair<HostModel, HostUiState>>,
    several: Boolean,
    collapsed: Boolean,
    onToggleCollapse: () -> Unit,
    onOpenBot: (hostId: String, botId: String) -> Unit,
    onPeekBot: (HomeBotItem) -> Unit,
    onNewBot: (HostModel) -> Unit,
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

    val latestBots by rememberUpdatedState(bots)
    val latestOnMoveBot by rememberUpdatedState(onMoveBot)
    val latestOnOpenBot by rememberUpdatedState(onOpenBot)
    val latestOnPeekBot by rememberUpdatedState(onPeekBot)

    // Each Bot tile is 70dp wide + 4dp gap = 74dp slot pitch.
    val slotStepPx = remember(density) { with(density) { 74.dp.toPx() } }
    val tileWidthPx = remember(density) { with(density) { 70.dp.toPx() } }
    val rowPadPx = remember(density) { with(density) { 14.dp.toPx() } }
    val autoScrollEdgePx = remember(density) { with(density) { 44.dp.toPx() } }

    val waitingBotsCount = remember(bots) {
        bots.count { item ->
            item.bot.totalWaitingCount > 0 ||
                item.bot.effectiveStatus == BotStatus.NEEDS_YOU ||
                item.hostState.waitingBotWorkCount(item.bot.id) > 0
        }
    }

    // Auto-scroll horizontally when dragging a Bot tile near the left or right viewport edge.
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

    val foldStateDesc = if (collapsed) {
        KettuStrings.t("Double-tap to expand")
    } else {
        KettuStrings.t("Double-tap to collapse")
    }

    Column(modifier = Modifier.fillMaxWidth()) {
        // Collapsible Bots header (matches computer group chevron + collapsed orange waiting summary)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 14.dp, top = 10.dp, bottom = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(8.dp))
                    .clickable {
                        kettuHaptics.segmentTick()
                        onToggleCollapse()
                    }
                    .semantics(mergeDescendants = true) {
                        heading()
                        stateDescription = foldStateDesc
                    }
                    .padding(horizontal = 4.dp, vertical = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = KettuStrings.t("Bots"),
                    style = KettuType.section.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink2,
                )
                if (bots.isNotEmpty()) {
                    Text(
                        text = bots.size.toString(),
                        style = KettuType.facts.tabular,
                        color = colors.ink3,
                    )
                }
                KettuIconView(
                    icon = if (collapsed) KettuIcon.ChevronRight else KettuIcon.ChevronDown,
                    size = 12.dp,
                    tint = colors.faint,
                )
            }

            if (collapsed && waitingBotsCount > 0) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                    modifier = Modifier
                        .clip(CircleShape)
                        .clickable {
                            kettuHaptics.segmentTick()
                            onToggleCollapse()
                        }
                        .padding(horizontal = 6.dp, vertical = 3.dp),
                ) {
                    AttentionDot(size = 7.dp)
                    Text(
                        text = KettuStrings.tf("%lld waiting", waitingBotsCount),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium).tabular,
                        color = colors.att,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
            }

            if (bots.isNotEmpty() && onlineHosts.isNotEmpty()) {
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

        AnimatedVisibility(
            visible = !collapsed,
            enter = expandVertically(tween(180)) + fadeIn(tween(160)),
            exit = shrinkVertically(tween(160)) + fadeOut(tween(120)),
        ) {
            Column(modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(scrollState, enabled = draggingBotKey == null)
                        .padding(
                            start = 14.dp,
                            end = 14.dp,
                            top = 8.dp,
                            bottom = 2.dp,
                        ),
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                    verticalAlignment = Alignment.Top,
                ) {
                    bots.forEachIndexed { idx, item ->
                        val bot = item.bot
                        val hostState = item.hostState
                        val offline = hostState.effectiveLinkVisual() == HostLinkVisual.Offline
                        val online = hostState.effectiveLinkVisual() == HostLinkVisual.Online
                        val asks = bot.totalWaitingCount > 0 ||
                            bot.effectiveStatus == BotStatus.NEEDS_YOU ||
                            hostState.waitingBotWorkCount(bot.id) > 0
                        val runs = bot.activeCount > 0 || bot.effectiveStatus == BotStatus.RUNNING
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
                        val latestItem by rememberUpdatedState(item)
                        val canDragBot = bots.size > 1
                        val a11yActions = if (canDragBot) {
                            buildList {
                                if (idx > 0) {
                                    add(CustomAccessibilityAction(KettuStrings.t("Move left")) {
                                        latestOnMoveBot(item.key, bots[idx - 1].key)
                                        true
                                    })
                                }
                                if (idx < bots.lastIndex) {
                                    add(CustomAccessibilityAction(KettuStrings.t("Move right")) {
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
                                    // Direct hold-and-drag reorder in place; tap opens Bot;
                                    // hold & release without dragging opens Bot peek context sheet.
                                    .pointerInput(item.key) {
                                        awaitEachGesture {
                                            val down = awaitFirstDown(requireUnconsumed = false)
                                            val touchSlop = viewConfiguration.touchSlop
                                            var releasedBeforeLongPress = false
                                            var movedBeforeLongPress = false

                                            withTimeoutOrNull(viewConfiguration.longPressTimeoutMillis) {
                                                while (true) {
                                                    val event = awaitPointerEvent()
                                                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                                    if (!change.pressed) {
                                                        releasedBeforeLongPress = true
                                                        if (!change.isConsumed) change.consume()
                                                        break
                                                    }
                                                    val dx = abs(change.position.x - down.position.x)
                                                    val dy = abs(change.position.y - down.position.y)
                                                    if (dx > touchSlop || dy > touchSlop) {
                                                        movedBeforeLongPress = true
                                                        break
                                                    }
                                                }
                                            }

                                            if (releasedBeforeLongPress) {
                                                val current = latestItem
                                                latestOnOpenBot(current.host.id, current.bot.id)
                                                return@awaitEachGesture
                                            }
                                            if (movedBeforeLongPress) {
                                                return@awaitEachGesture
                                            }

                                            // Long-press threshold reached while held stationary.
                                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                            if (latestBots.size <= 1) {
                                                latestOnPeekBot(latestItem)
                                                return@awaitEachGesture
                                            }

                                            var dragStarted = false
                                            val dragTriggerSlop = touchSlop * 0.7f
                                            try {
                                                while (true) {
                                                    val event = awaitPointerEvent()
                                                    val change = event.changes.firstOrNull { it.id == down.id } ?: break
                                                    if (!change.pressed) {
                                                        if (dragStarted) {
                                                            kettuHaptics.confirm()
                                                        } else {
                                                            latestOnPeekBot(latestItem)
                                                        }
                                                        break
                                                    }
                                                    if (!dragStarted) {
                                                        val totalDx = change.position.x - down.position.x
                                                        if (abs(totalDx) > dragTriggerSlop) {
                                                            dragStarted = true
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
                                                if (dragStarted && draggingBotKey == item.key) {
                                                    draggingBotKey = null
                                                    dragOffsetX = 0f
                                                }
                                            }
                                        }
                                    }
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

                                    // Top-right status indicator (priority: waiting > working > done unseen > offline wait)
                                    when {
                                        asks -> {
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
                                        runs -> {
                                            Box(
                                                modifier = Modifier
                                                    .align(Alignment.TopEnd)
                                                    .offset(x = 5.dp, y = (-5).dp)
                                                    .kettuRaised(
                                                        raise = KettuRaise.Card,
                                                        shape = CircleShape,
                                                        fill = colors.card,
                                                        borderColor = colors.app,
                                                    )
                                                    .border(1.5.dp, colors.app, CircleShape)
                                                    .padding(horizontal = 4.dp, vertical = 4.dp),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                DotMatrix(
                                                    size = 10.dp,
                                                    color = if (online) colors.fox else colors.faint,
                                                    animated = online,
                                                )
                                            }
                                        }
                                        botUnread -> {
                                            Box(
                                                modifier = Modifier
                                                    .align(Alignment.TopEnd)
                                                    .offset(x = 4.dp, y = (-4).dp)
                                                    .size(14.dp)
                                                    .clip(CircleShape)
                                                    .background(colors.app),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .size(10.dp)
                                                        .clip(CircleShape)
                                                        .background(colors.control),
                                                )
                                            }
                                        }
                                        hasWaitingHost -> {
                                            Box(
                                                modifier = Modifier
                                                    .align(Alignment.TopEnd)
                                                    .offset(x = 4.dp, y = (-4).dp)
                                                    .size(14.dp)
                                                    .clip(CircleShape)
                                                    .background(colors.app),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                Box(
                                                    modifier = Modifier
                                                        .size(10.dp)
                                                        .clip(CircleShape)
                                                        .background(colors.faint),
                                                )
                                            }
                                        }
                                    }

                                    // Bottom-right OS corner badge in All-computers view (replaces host name text below)
                                    if (several) {
                                        Box(
                                            modifier = Modifier
                                                .align(Alignment.BottomEnd)
                                                .offset(x = 4.dp, y = 4.dp)
                                                .size(22.dp)
                                                .kettuRaised(
                                                    raise = KettuRaise.Card,
                                                    shape = CircleShape,
                                                    fill = colors.card,
                                                    borderColor = colors.line,
                                                )
                                                .border(1.5.dp, colors.app, CircleShape),
                                            contentAlignment = Alignment.Center,
                                        ) {
                                            HostSystemIcon(
                                                system = hostState.platform,
                                                size = 12.dp,
                                                tint = if (offline) colors.faint else colors.ink2,
                                            )
                                        }
                                    }
                                }

                                // Single-line Bot name only (computer name beneath Bot is removed)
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
                                    modifier = Modifier
                                        .widthIn(max = 68.dp)
                                        .padding(horizontal = 2.dp),
                                )
                            }
                        }
                    }

                    // Dashed "New Bot" placeholder when no Bots exist yet on online hosts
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
                if (idleBots.isNotEmpty()) {
                    val idleLabel = KettuStrings.tf("%d Bots idle for 30+ days", idleBots.size)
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
    val available = remember(items) { items.map { it.key }.toSet() }
    var selectedKeys by remember { mutableStateOf(available) }
    LaunchedEffect(available) { selectedKeys = selectedKeys.intersect(available) }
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

            val deleteCount = items.count { it.key in selectedKeys }
            val deleteLabel = KettuStrings.tf("Delete %d selected Bots", deleteCount)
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
// 3. Stable 2-line HomeProjectRow with direct in-place hold-and-drag reorder
// ============================================================================

/**
 * Emits drilldown project rows into [LazyListScope] split into three non-overlapping buckets:
 * `No project` (fixed first), pinned projects (reorderable among pinned), and unpinned projects
 * (reorderable among unpinned).
 */
private fun LazyListScope.homeDrilldownProjectItems(
    items: List<HomeProject>,
    several: Boolean,
    showHostPill: Boolean,
    preserveInputOrder: Boolean = false,
    showComputerPlace: Boolean,
    animationsEnabled: Boolean = true,
    nowMs: Long,
    dragScopePrefix: String,
    allowDragReorder: Boolean,
    allowOfflineDrag: Boolean,
    reorderState: VerticalDragReorderState,
    onCommitReorder: (isPinnedBucket: Boolean, fromIndex: Int, toIndex: Int, initialIds: List<String>, finalIds: List<String>) -> Unit,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onOpenProject: (HomeProject) -> Unit,
    onNewSession: (HomeProject) -> Unit,
    onMarkAllRead: (HomeProject) -> Unit,
    onPinProject: (HomeProject, PinPlace?) -> Unit,
    onChangeProjectSessionSort: (HomeProject, SessionSort) -> Unit,
    onEditProject: (HomeProject) -> Unit,
    onWorktreeSettings: (HomeProject) -> Unit,
    onImportSessions: (HomeProject) -> Unit,
    onShowArchived: (HomeProject) -> Unit,
    onOpenPanel: (HomeProject, SessionPanelKind) -> Unit,
    onOpenTerminal: (HomeProject) -> Unit,
    onArchiveProject: (HomeProject) -> Unit,
    onRemoveProject: (HomeProject) -> Unit,
) {
    val pinnedGroupKey = "${dragScopePrefix}:pin"
    val unpinnedGroupKey = "${dragScopePrefix}:unpin"
    val pinnedKeys: List<String>
    val unpinnedKeys: List<String>
    val combined: List<HomeProject>

    if (preserveInputOrder) {
        pinnedKeys = emptyList()
        unpinnedKeys = emptyList()
        combined = LazyListKeyUtils.deduplicateByKey(items) { it.id }
    } else {
        val noProjects = items.filter { it.project == null }
        val pinnedBase = items.filter { it.project != null && it.isPinned }
        val unpinnedBase = items.filter { it.project != null && !it.isPinned }
        val orderedPinned = reorderState.orderedForGroup(pinnedGroupKey, pinnedBase) { it.id }
        val orderedUnpinned = reorderState.orderedForGroup(unpinnedGroupKey, unpinnedBase) { it.id }
        pinnedKeys = orderedPinned.map { it.id }
        unpinnedKeys = orderedUnpinned.map { it.id }
        combined = LazyListKeyUtils.deduplicateByKey(noProjects + orderedPinned + orderedUnpinned) { it.id }
    }

    items(
        items = combined,
        key = { it.id },
        contentType = { "home_project_row" },
    ) { item ->
        val visual = item.hostState.effectiveLinkVisual(nowMs)
        val online = visual == HostLinkVisual.Online
        val bucketKey = if (item.isPinned) pinnedGroupKey else unpinnedGroupKey
        val bucketKeys = if (item.isPinned) pinnedKeys else unpinnedKeys
        val canDragRow = allowDragReorder &&
            !preserveInputOrder &&
            item.project != null &&
            bucketKeys.size > 1 &&
            (allowOfflineDrag || (online && item.project.canMove))
        val isDragging = reorderState.draggingItemKey == item.id

        HomeProjectRowItem(
            item = item,
            itemKey = item.id,
            groupKey = bucketKey,
            groupItemKeys = bucketKeys,
            dragEnabled = canDragRow,
            reorderState = reorderState,
            onCommitReorder = { fromIdx, toIdx, initialIds, finalIds ->
                onCommitReorder(item.isPinned, fromIdx, toIdx, initialIds, finalIds)
            },
            several = several,
            showHostPill = showHostPill,
            showComputerPlace = showComputerPlace,
            nowMs = nowMs,
            openedSwipeKey = openedSwipeKey,
            onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
            onOpen = { onOpenProject(item) },
            onNewSession = { onNewSession(item) },
            onMarkAllRead = { onMarkAllRead(item) },
            onPinProject = { place -> onPinProject(item, place) },
            onChangeProjectSessionSort = { sort -> onChangeProjectSessionSort(item, sort) },
            onEditProject = { onEditProject(item) },
            onWorktreeSettings = { onWorktreeSettings(item) },
            onImportSessions = { onImportSessions(item) },
            onShowArchived = { onShowArchived(item) },
            onOpenPanel = { kind -> onOpenPanel(item, kind) },
            onOpenTerminal = { onOpenTerminal(item) },
            onArchiveProject = { onArchiveProject(item) },
            onRemoveProject = { onRemoveProject(item) },
            modifier = Modifier
                .zIndex(if (isDragging) 10f else 0f)
                .then(if (!isDragging && animationsEnabled) Modifier.animateItem() else Modifier),
        )
    }
}

@Composable
private fun HomeProjectRowItem(
    item: HomeProject,
    itemKey: String,
    groupKey: String,
    groupItemKeys: List<String>,
    dragEnabled: Boolean,
    reorderState: VerticalDragReorderState,
    onCommitReorder: (fromIndex: Int, toIndex: Int, initial: List<String>, final: List<String>) -> Unit,
    several: Boolean,
    showHostPill: Boolean,
    showComputerPlace: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onOpen: () -> Unit,
    onNewSession: () -> Unit,
    onMarkAllRead: () -> Unit,
    onPinProject: (PinPlace?) -> Unit,
    onChangeProjectSessionSort: (SessionSort) -> Unit,
    onEditProject: () -> Unit,
    onWorktreeSettings: () -> Unit,
    onImportSessions: () -> Unit,
    onShowArchived: () -> Unit,
    onOpenPanel: (SessionPanelKind) -> Unit,
    onOpenTerminal: () -> Unit,
    onArchiveProject: () -> Unit,
    onRemoveProject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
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
        idleBackground = Color.Transparent,
        modifier = modifier,
    ) { isRevealed, close ->
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .inPlaceHoldDragProject(
                    itemKey = itemKey,
                    groupKey = groupKey,
                    groupItemKeys = groupItemKeys,
                    dragEnabled = dragEnabled,
                    reorderState = reorderState,
                    onTap = {
                        if (isRevealed || openedSwipeKey != null) {
                            close()
                            onOpenedSwipeKeyChange(null)
                        } else {
                            onOpen()
                        }
                    },
                    onLongPressMenu = {
                        contextMenuEverOpened = true
                        contextMenuOpen = true
                    },
                    onCommit = onCommitReorder,
                    onAccessibilityStep = { delta ->
                        val cur = groupItemKeys.indexOf(itemKey)
                        val target = cur + delta
                        if (cur >= 0 && target in groupItemKeys.indices) {
                            val next = groupItemKeys.toMutableList()
                            val moved = next.removeAt(cur)
                            next.add(target, moved)
                            onCommitReorder(cur, target, groupItemKeys, next)
                        }
                    },
                ),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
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
                    // Line 1: Project name + pin badge + relative time + unread dot
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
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

                    // Line 2: Status summary + optional flat-mode trailing host badge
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
                                showHostPill = showHostPill,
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

            // Full iOS-parity project context menu (lazy-mounted on first long press)
            if (contextMenuEverOpened || contextMenuOpen) {
                HomeProjectContextMenu(
                    item = item,
                    expanded = contextMenuOpen,
                    showOpenProject = false,
                    online = online,
                    showComputerPlace = showComputerPlace,
                    onDismiss = { contextMenuOpen = false },
                    onOpenProject = onOpen,
                    onNewSession = onNewSession,
                    onMarkAllRead = onMarkAllRead,
                    onPinPlace = onPinProject,
                    onChangeSessionSort = onChangeProjectSessionSort,
                    onEditProject = onEditProject,
                    onWorktreeSettings = onWorktreeSettings,
                    onImportSessions = onImportSessions,
                    onShowArchived = onShowArchived,
                    onOpenPanel = onOpenPanel,
                    onOpenTerminal = onOpenTerminal,
                    onArchiveProject = onArchiveProject,
                    onRemoveProject = onRemoveProject,
                )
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
    showHostPill: Boolean,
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
                text = if (showHostPill) {
                    KettuStrings.t("Offline")
                } else {
                    KettuStrings.tf("%@ is offline", item.hostState.name)
                },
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
