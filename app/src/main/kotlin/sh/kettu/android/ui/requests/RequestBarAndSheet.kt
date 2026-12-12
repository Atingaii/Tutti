package cn.sparkon.tutti.ui.requests

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateContentSize
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.slideInVertically
import androidx.compose.animation.slideOutVertically
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.pager.HorizontalPager
import androidx.compose.foundation.pager.rememberPagerState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Brush
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedBot
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.WaitingRequestEntry
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.bots.BotAvatarView
import cn.sparkon.tutti.ui.bots.BotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.findBotWorkRequest
import cn.sparkon.tutti.ui.bots.isBotWorkHostRestricted
import cn.sparkon.tutti.ui.bots.resolveBotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.resolveBotWorkMainAnswerSession
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.SegmentStepState
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.hosts.HostBanner
import sh.kettu.kit.client.retryStep
import sh.kettu.kit.client.reviewRound
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadRequest
import kotlin.math.max

/**
 * Observes all paired hosts while the app is active, keeping global [RequestStore] routine lists,
 * pending session requests, and waiting workflow task views fresh.
 */
@Composable
internal fun RequestStoreObserver(
    app: AppModel,
    isMainPhase: Boolean,
    readingRequests: Boolean,
) {
    val appState by app.state.collectAsState()
    val requestSnapshot by app.requests.state.collectAsState()
    val effectiveReadingRequests = readingRequests || (isMainPhase && requestSnapshot.sheetOpen)
    val hosts = appState.hosts
    val hostStates = hosts.associate { it.id to it.state.collectAsState().value }

    val onlineKey = hosts.joinToString(",") { "${it.id}:${hostStates[it.id]?.linkVisual}" }
    LaunchedEffect(onlineKey) {
        app.requests.syncRoutineHosts(hosts)
    }

    val askTargets = remember(effectiveReadingRequests, hosts, hostStates, requestSnapshot.routinesByHost) {
        if (effectiveReadingRequests) app.requests.collectAskTargets(hosts, hostStates, requestSnapshot) else emptyList()
    }
    val taskTargets = remember(effectiveReadingRequests, hosts, hostStates) {
        if (effectiveReadingRequests) app.requests.collectTaskTargets(hosts, hostStates) else emptyList()
    }
    val askKey = askTargets.joinToString("|") { "${it.first.id}/${it.second}@${it.third}" }
    val taskKey = taskTargets.joinToString("|") { "${it.first.id}/${it.second}@${it.third}" }

    LaunchedEffect(effectiveReadingRequests, askKey) {
        if (effectiveReadingRequests && askTargets.isNotEmpty()) {
            app.requests.refreshSessionAsks(askTargets)
        }
    }
    LaunchedEffect(effectiveReadingRequests, taskKey) {
        if (effectiveReadingRequests && taskTargets.isNotEmpty()) {
            app.requests.refreshTaskViews(taskTargets)
        }
    }
}

/** Collects the global live [NeedItem] list across every paired host (ignoring hostFilter). */
@Composable
internal fun rememberGlobalNeedItems(app: AppModel): Pair<List<NeedItem>, Map<String, HostUiState>> {
    val appState by app.state.collectAsState()
    val requestSnapshot by app.requests.state.collectAsState()
    val hosts = appState.hosts
    val hostStates = hosts.associate { it.id to it.state.collectAsState().value }
    val answersByHost = hosts.associate { it.id to it.answers.state.collectAsState().value }
    val items = remember(hosts, hostStates, answersByHost, requestSnapshot) {
        app.requests.collectItems(
            hosts = hosts,
            hostStates = hostStates,
            answersByHost = answersByHost,
            snapshot = requestSnapshot,
        )
    }
    return items to hostStates
}

/** Collects the global live [WaitingRequestEntry] list across every paired host (ignoring hostFilter). */
@Composable
internal fun rememberGlobalWaitingEntries(app: AppModel): Pair<List<WaitingRequestEntry>, Map<String, HostUiState>> {
    val appState by app.state.collectAsState()
    val requestSnapshot by app.requests.state.collectAsState()
    val hosts = appState.hosts
    val hostStates = hosts.associate { it.id to it.state.collectAsState().value }
    val answersByHost = hosts.associate { it.id to it.answers.state.collectAsState().value }
    val entries = remember(hosts, hostStates, answersByHost, requestSnapshot) {
        app.requests.collectEntries(
            hosts = hosts,
            hostStates = hostStates,
            answersByHost = answersByHost,
            snapshot = requestSnapshot,
        )
    }
    return entries to hostStates
}

/** Orders sheet entries according to an optional Inbox order, dropping any entries no longer waiting. */
internal fun orderSheetEntries(
    allEntries: List<WaitingRequestEntry>,
    orderedIds: List<String>?,
): List<WaitingRequestEntry> {
    if (orderedIds == null) return allEntries
    val byId = allEntries.associateBy { it.id }
    return orderedIds.mapNotNull { byId[it] }
}

/**
 * Floating fox-orange-ringed translucent bar mounted directly above the bottom tab bar on every
 * tab root whenever >=1 waiting request awaits input across any paired computer.
 */
@Composable
internal fun FloatingRequestBar(
    app: AppModel,
    visible: Boolean,
    modifier: Modifier = Modifier,
) {
    val appState by app.state.collectAsState()
    val requestSnapshot by app.requests.state.collectAsState()
    val (entries, hostStates) = rememberGlobalWaitingEntries(app)
    val shouldShow = visible && entries.isNotEmpty()
    val density = LocalDensity.current

    DisposableEffect(shouldShow) {
        if (!shouldShow) {
            app.requests.setBarHeightDp(0f)
        }
        onDispose {
            app.requests.setBarHeightDp(0f)
        }
    }

    AnimatedVisibility(
        visible = shouldShow,
        enter = slideInVertically(initialOffsetY = { it / 2 }) + fadeIn(),
        exit = slideOutVertically(targetOffsetY = { it / 2 }) + fadeOut(),
        modifier = modifier,
    ) {
        if (entries.isNotEmpty()) {
            RequestBarPill(
                entries = entries,
                hostStates = hostStates,
                activeHostFilter = appState.hostFilter,
                snapshot = requestSnapshot,
                onClick = { app.requests.openSheet() },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp)
                    .onSizeChanged { size ->
                        val dp = with(density) { size.height.toDp().value }
                        app.requests.setBarHeightDp(dp + 8f)
                    },
            )
        }
    }
}

@Composable
private fun RequestBarPill(
    entries: List<WaitingRequestEntry>,
    hostStates: Map<String, HostUiState>,
    activeHostFilter: String?,
    snapshot: RequestStore.Snapshot,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(30.dp)
    val single = entries.singleOrNull()

    Box(
        modifier = modifier
            .kettuPressScale(pressedScale = 0.97f)
            .kettuGlass(
                shape = shape,
                style = KettuGlassStyle.Tray,
                borderColor = colors.attRing,
                borderWidth = 1.dp,
            )
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 12.dp, end = 16.dp, top = 10.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (single != null) {
                Box {
                    NeedItemMark(item = single.needItem, bot = single.needItem.bot(hostStates), size = 30.dp)
                    AttentionDot(
                        size = 9.dp,
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .offset(x = 3.dp, y = (-3).dp),
                    )
                }
            } else {
                // Up to 3 overlapping source marks (deduplicated by source session/task).
                val shown = entries.distinctBy { it.needItem.id }.take(3)
                Box(modifier = Modifier.width((30 + (shown.size - 1) * 18).dp)) {
                    shown.forEachIndexed { idx, entry ->
                        Box(
                            modifier = Modifier
                                .offset(x = (idx * 18).dp)
                                .border(1.5.dp, colors.card, CircleShape)
                                .clip(CircleShape),
                        ) {
                            NeedItemMark(item = entry.needItem, bot = entry.needItem.bot(hostStates), size = 28.dp)
                        }
                    }
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                Text(
                    text = if (single != null) {
                        single.needItem.name(hostStates)
                    } else {
                        KettuStrings.tf("%d need you", entries.size)
                    },
                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )

                if (single != null) {
                    val otherHost = activeHostFilter != null && activeHostFilter != single.host.id
                    val line = waitingEntrySummaryLine(single, snapshot)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        if (otherHost) {
                            HostSystemIcon(
                                system = single.hostState.platform,
                                size = 11.dp,
                                tint = colors.ink2,
                            )
                            Text(
                                text = "${single.hostState.name} · $line",
                                style = KettuType.facts.copy(fontSize = 13.5.sp),
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        } else {
                            KettuIconView(
                                icon = waitingEntryIcon(single, snapshot),
                                size = 14.dp,
                                tint = colors.attDot,
                            )
                            Text(
                                text = line,
                                style = KettuType.facts.copy(fontSize = 13.5.sp),
                                color = colors.ink2,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                } else {
                    Text(
                        text = entries.map { it.needItem.name(hostStates) }.distinct().joinToString(" · "),
                        style = KettuType.facts.copy(fontSize = 13.5.sp),
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            KettuIconView(
                icon = KettuIcon.ChevronUp,
                size = 15.dp,
                tint = colors.ink3,
            )
        }
    }
}

/**
 * Swipeable modal bottom sheet answering EVERY pending request across all paired computers
 * in-place, auto-advancing on answer and auto-closing when the queue becomes empty.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun RequestSheetHost(
    app: AppModel,
    canStayOpen: Boolean,
    onNavigate: (AppRoute) -> Unit,
) {
    val requestSnapshot by app.requests.state.collectAsState()
    val appState by app.state.collectAsState()
    val (allEntries, hostStates) = rememberGlobalWaitingEntries(app)
    val entries = remember(allEntries, requestSnapshot.sheetOrderIds) {
        orderSheetEntries(allEntries, requestSnapshot.sheetOrderIds)
    }

    LaunchedEffect(canStayOpen) {
        if (!canStayOpen && requestSnapshot.sheetOpen) {
            app.requests.closeSheet()
        }
    }
    LaunchedEffect(entries.isEmpty(), requestSnapshot.sheetOpen) {
        if (requestSnapshot.sheetOpen && entries.isEmpty()) {
            app.requests.closeSheet()
        }
    }

    if (!requestSnapshot.sheetOpen || entries.isEmpty()) return

    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    key(requestSnapshot.sheetOpenNonce) {
        val initialEntryIds = entries.map { it.id }
        val initialIndex = requestSnapshot.sheetTargetEntryId
            ?.let { target -> initialEntryIds.indexOf(target).takeIf { it >= 0 } }
            ?: 0

        var shownId by remember { mutableStateOf<String?>(initialEntryIds.getOrNull(initialIndex)) }
        var place by remember { mutableIntStateOf(initialIndex) }

        val entryIds = entries.map { it.id }
        val resolvedIndex = entryIds.indexOf(shownId).takeIf { it >= 0 }
            ?: place.coerceIn(0, max(0, entries.lastIndex))

        val pagerState = rememberPagerState(
            initialPage = resolvedIndex,
            pageCount = { entries.size },
        )

        // Keep pager synchronized when entries arrive or disappear after being answered.
        LaunchedEffect(entryIds) {
            if (entryIds.isEmpty()) {
                app.requests.closeSheet()
                return@LaunchedEffect
            }
            val currentIdx = entryIds.indexOf(shownId)
            val nextIdx = if (currentIdx >= 0) currentIdx else place.coerceIn(0, entryIds.lastIndex)
            shownId = entryIds[nextIdx]
            place = nextIdx
            if (pagerState.currentPage != nextIdx) {
                pagerState.animateScrollToPage(nextIdx)
            }
        }

        // Update tracked shownId/place when the user swipes horizontally between requests.
        LaunchedEffect(pagerState.currentPage, entryIds) {
            val page = pagerState.currentPage
            if (page in entryIds.indices) {
                shownId = entryIds[page]
                place = page
            }
        }

        ModalBottomSheet(
            onDismissRequest = { app.requests.closeSheet() },
            sheetState = sheetState,
            containerColor = colors.app,
            dragHandle = null,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(bottom = 12.dp),
            ) {
                // Sheet header: "Needs you" + < 1 / N > pager
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 18.dp, vertical = 14.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = KettuStrings.t("Needs you"),
                        style = KettuType.navTitle.copy(fontSize = 18.sp),
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    if (entries.size > 1) {
                        RequestPagerBar(
                            index = pagerState.currentPage.coerceIn(0, entries.lastIndex),
                            count = entries.size,
                            onPrev = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                val target = (pagerState.currentPage - 1 + entries.size) % entries.size
                                scope.launch { pagerState.animateScrollToPage(target) }
                            },
                            onNext = {
                                haptic.performHapticFeedback(HapticFeedbackType.TextHandleMove)
                                val target = (pagerState.currentPage + 1) % entries.size
                                scope.launch { pagerState.animateScrollToPage(target) }
                            },
                        )
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.line)

                HorizontalPager(
                    state = pagerState,
                    key = { page -> entries.getOrNull(page)?.id ?: page },
                    modifier = Modifier.fillMaxWidth(),
                ) { page ->
                    val entry = entries.getOrNull(page) ?: return@HorizontalPager
                    RequestSheetPage(
                        app = app,
                        entry = entry,
                        hostStates = hostStates,
                        activeHostFilter = appState.hostFilter,
                        snapshot = requestSnapshot,
                        onOpen = {
                            app.requests.closeSheet()
                            onNavigate(entry.needItem.openRoute(hostStates))
                        },
                        onOpenRoutine = { routineId ->
                            app.requests.closeSheet()
                            onNavigate(AppRoute.RoutineDetail(entry.host.id, routineId))
                        },
                        onAnswered = {
                            entry.sessionId?.let { app.requests.invalidateSession(entry.host.id, it) }
                            entry.host.scheduleRefresh()
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun RequestSheetPage(
    app: AppModel,
    entry: WaitingRequestEntry,
    hostStates: Map<String, HostUiState>,
    activeHostFilter: String?,
    snapshot: RequestStore.Snapshot,
    onOpen: () -> Unit,
    onOpenRoutine: (String) -> Unit,
    onAnswered: () -> Unit,
) {
    val item = entry.needItem
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostAnswers by item.host.answers.state.collectAsState()
    val sessionAnswers = item.sessionId?.let { hostAnswers[it] } ?: SessionAnswers()
    val bot = item.bot(hostStates)
    val connected = item.hostState.linkVisual == HostLinkVisual.Online
    val elsewhere = activeHostFilter != null && activeHostFilter != item.host.id

    // Load last agent message on demand when showing a permission request.
    val isPermissionRequest = entry.request is ThreadRequest.Permission
    val permissionSessionId = entry.sessionId
    LaunchedEffect(isPermissionRequest, item.host.id, permissionSessionId, entry.askedAt) {
        if (isPermissionRequest && permissionSessionId != null) {
            app.requests.ensureLastAgentText(item.host, permissionSessionId, entry.askedAt)
        }
    }
    val lastAgentText = if (isPermissionRequest && permissionSessionId != null) {
        item.host.cachedLastAgentMessage(permissionSessionId)
            ?: snapshot.lastAgentTextFor(item.host.id, permissionSessionId)
    } else {
        null
    }

    // Periodically tick relative age while the sheet is visible.
    var nowMs by remember { mutableStateOf(System.currentTimeMillis()) }
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000L)
            nowMs = System.currentTimeMillis()
        }
    }

    val maxPageHeight = resolveRequestSheetMaxHeightDp(LocalConfiguration.current.screenHeightDp).dp
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = maxPageHeight)
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        // NeedHead
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 6.dp, vertical = 4.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Box(modifier = Modifier.padding(top = 2.dp)) {
                NeedItemMark(item = item, bot = bot, size = 32.dp)
                AttentionDot(
                    size = 9.dp,
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 3.dp, y = (-3).dp),
                )
            }
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = bot?.name ?: item.title,
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (item.node?.pinnedAt != null) {
                        KettuIconView(icon = KettuIcon.Pin, size = 12.dp, tint = colors.faint)
                    }
                    Text(
                        text = formatRequestMeta(entry, nowMs),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }

                // Facts row (project, parent/bot/routine, host)
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    when (val kind = item.kind) {
                        is NeedItem.Kind.Session -> {
                            if (bot != null) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier.weight(1f, fill = false),
                                ) {
                                    KettuIconView(icon = KettuIcon.Bot, size = 12.dp, tint = colors.ink3)
                                    Text(
                                        text = item.title,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            } else if (item.parentTitle != null) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier.weight(1f, fill = false),
                                ) {
                                    KettuIconView(icon = KettuIcon.Subsession, size = 12.dp, tint = colors.ink3)
                                    Text(
                                        text = item.parentTitle,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            } else if (kind.summary.scratch) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Chat, size = 12.dp, tint = colors.ink3)
                                    Text(
                                        text = KettuStrings.t("No project"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                    )
                                }
                            } else {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    modifier = Modifier.weight(1f, fill = false),
                                ) {
                                    ProjectIconMark(
                                        icon = item.hostState.projectIcon(kind.summary.projectPath),
                                        size = 13.dp,
                                        defaultTint = colors.ink3,
                                    )
                                    Text(
                                        text = item.hostState.projectName(kind.summary.projectPath),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                        }
                        is NeedItem.Kind.Task -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier.weight(1f, fill = false),
                            ) {
                                ProjectIconMark(
                                    icon = item.hostState.projectIcon(kind.task.projectPath),
                                    size = 13.dp,
                                    defaultTint = colors.ink3,
                                )
                                Text(
                                    text = item.hostState.projectName(kind.task.projectPath),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        is NeedItem.Kind.Run -> {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                                modifier = Modifier.weight(1f, fill = false),
                            ) {
                                val path = kind.routine.projectPath
                                if (!path.isNullOrBlank()) {
                                    ProjectIconMark(
                                        icon = item.hostState.projectIcon(path),
                                        size = 13.dp,
                                        defaultTint = colors.ink3,
                                    )
                                    Text(
                                        text = item.hostState.projectName(path),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                } else {
                                    KettuIconView(icon = KettuIcon.Chat, size = 12.dp, tint = colors.ink3)
                                    Text(
                                        text = KettuStrings.t("No project"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 1,
                                    )
                                }
                            }
                        }
                    }

                    Spacer(modifier = Modifier.weight(1f))

                    if (elsewhere || hostStates.size > 1) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                        ) {
                            HostSystemIcon(
                                system = item.hostState.platform,
                                size = 11.dp,
                                tint = colors.ink3,
                            )
                            Text(
                                text = item.hostState.name,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        // Tinted "It just said" context block above permission requests when the session has a last agent message.
        if (!lastAgentText.isNullOrBlank()) {
            LastAgentContextBlock(
                text = lastAgentText,
                modifier = Modifier.fillMaxWidth(),
            )
        }

        // Request body
        Surface(
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (connected) 1f else 0.6f),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                val explicitRequest = entry.request
                val explicitSuggestion = entry.suggestion
                when {
                    explicitSuggestion != null -> {
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Workflow, size = 16.dp, tint = colors.attDot)
                            Text(
                                text = KettuStrings.tf(
                                    "Suggests running %@ as a workflow",
                                    explicitSuggestion.title ?: explicitSuggestion.task,
                                ),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        }
                    }
                    explicitRequest != null && item.sessionId != null -> {
                        val sessionSummary = (item.kind as? NeedItem.Kind.Session)?.summary
                        val isBotWorkSession = sessionSummary?.isBotWork == true
                        val botMainTarget = resolveBotWorkMainAnswerSession(
                            isBotWorkSession = isBotWorkSession,
                            request = explicitRequest,
                            needBot = bot,
                        )
                        val botHomeHost = (bot?.hostId ?: botMainTarget?.first)?.let { app.hostById(it) }
                        val botHomeState = botHomeHost?.state?.collectAsState()?.value
                        val matchingWorkReq = if (isBotWorkSession) {
                            findBotWorkRequest(
                                requests = botHomeState?.botRequests ?: item.hostState.botRequests,
                                workSessionId = item.sessionId!!,
                                explicitRequestId = sessionSummary?.bot?.requestId,
                            )
                        } else {
                            null
                        }
                        var directRestricted by remember(item.id, explicitRequest.id) { mutableStateOf(false) }
                        val route = resolveBotWorkApprovalRoute(
                            isBotWorkSession = isBotWorkSession,
                            request = explicitRequest,
                            workHostId = item.host.id,
                            workSessionId = item.sessionId!!,
                            workRequest = matchingWorkReq,
                            botHomeHostId = bot?.hostId ?: botMainTarget?.first,
                            botHomeHostOnline = botHomeHost?.isOnline == true,
                            botMainSessionId = botMainTarget?.second ?: bot?.bot?.mainSessionId,
                            directRestrictedByHost = directRestricted,
                        )
                        val effectiveFailure = sessionAnswers.failure(explicitRequest)
                        if (route is BotWorkApprovalRoute.FallbackBanner) {
                            // 旧版主机拒绝工作会话直审且无可用自动回落目标时，引导前往 Bot 主对话处理
                            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                                Text(
                                    text = KettuStrings.t("Respond to this request in the Bot's chat."),
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                                KettuButton(
                                    text = KettuStrings.t("Open Bot chat"),
                                    icon = KettuIcon.Chat,
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    onClick = onOpen,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        } else {
                            val directRoute = route as BotWorkApprovalRoute.Direct
                            val targetHost = if (botHomeHost != null && directRoute.targetHostId == botHomeHost.id) {
                                botHomeHost
                            } else {
                                item.host
                            }
                            val fallbackHost = directRoute.fallbackHostId?.let { fhid ->
                                if (fhid == botHomeHost?.id) botHomeHost else app.hostById(fhid)
                            }
                            val targetConnected = if (targetHost.id != item.host.id) {
                                targetHost.isOnline
                            } else {
                                connected
                            }
                            SheetThreadRequestBody(
                                request = explicitRequest,
                                failure = effectiveFailure,
                                hostState = item.hostState,
                                connected = targetConnected,
                                onAnswer = { decision, payload ->
                                    if (!targetConnected) return@SheetThreadRequestBody
                                    item.host.answers.answerWithFallback(
                                        trackingSessionId = item.sessionId!!,
                                        targetSessionId = directRoute.targetSessionId,
                                        targetClient = targetHost.client,
                                        request = explicitRequest,
                                        decision = decision,
                                        payload = payload,
                                        fallbackClient = fallbackHost?.client,
                                        fallbackSessionId = directRoute.fallbackSessionId,
                                        onRestrictedFailure = { directRestricted = true },
                                        onAnswered = {
                                            if (targetHost.id != item.host.id) {
                                                app.requests.invalidateSession(targetHost.id, directRoute.targetSessionId)
                                                targetHost.scheduleRefresh()
                                            }
                                            if (fallbackHost != null && directRoute.fallbackSessionId != null) {
                                                app.requests.invalidateSession(fallbackHost.id, directRoute.fallbackSessionId)
                                                fallbackHost.scheduleRefresh()
                                            }
                                            onAnswered()
                                        },
                                    )
                                },
                                onOpenSession = onOpen,
                                onOpenRoutine = onOpenRoutine,
                            )
                        }
                    }
                    item.kind is NeedItem.Kind.Task -> {
                        val kind = item.kind
                        val view = snapshot.taskViewFor(item.host.id, kind.task.id)
                        val need = item.taskNeed(view)
                        var busy by remember(kind.task.id) { mutableStateOf(false) }
                        var taskError by remember(kind.task.id) { mutableStateOf<String?>(null) }

                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Review, size = 16.dp, tint = colors.attDot)
                            Text(
                                text = taskNeedSummaryLine(need, view, kind.task, connected),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        }

                        when (need) {
                            is TaskNeed.Review -> {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuButton(
                                        text = KettuStrings.t("Approve"),
                                        style = KettuButtonStyle.Primary,
                                        enabled = connected && !busy,
                                        onClick = {
                                            busy = true
                                            taskError = null
                                            scope.launch {
                                                runCatching {
                                                    item.host.client.reviewRound(
                                                        taskId = kind.task.id,
                                                        roundId = need.roundId,
                                                        approve = true,
                                                        note = null,
                                                    )
                                                }.onSuccess {
                                                    item.host.scheduleRefresh()
                                                    onAnswered()
                                                }.onFailure {
                                                    taskError = it.message ?: KettuStrings.t("Could not approve step")
                                                }
                                                busy = false
                                            }
                                        },
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Open task"),
                                        style = KettuButtonStyle.Subtle,
                                        onClick = onOpen,
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                            is TaskNeed.Stuck -> {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    KettuButton(
                                        text = KettuStrings.t("Retry step"),
                                        style = KettuButtonStyle.Primary,
                                        enabled = connected && !busy,
                                        onClick = {
                                            busy = true
                                            taskError = null
                                            scope.launch {
                                                runCatching {
                                                    item.host.client.retryStep(
                                                        taskId = kind.task.id,
                                                        stepId = need.stepId,
                                                        note = null,
                                                    )
                                                }.onSuccess {
                                                    item.host.scheduleRefresh()
                                                    onAnswered()
                                                }.onFailure {
                                                    taskError = it.message ?: KettuStrings.t("Could not retry step")
                                                }
                                                busy = false
                                            }
                                        },
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Open task"),
                                        style = KettuButtonStyle.Subtle,
                                        onClick = onOpen,
                                        modifier = Modifier.weight(1f),
                                    )
                                }
                            }
                            else -> {
                                KettuButton(
                                    text = KettuStrings.t("Open task"),
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Primary,
                                    onClick = onOpen,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }

                        if (taskError != null) {
                            HostBanner(text = taskError!!)
                        }
                    }
                    else -> {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Clock, size = 15.dp, tint = colors.attDot)
                            Text(
                                text = waitingEntrySummaryLine(entry, snapshot),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                    }
                }
            }
        }

        // Footer link ("Open session" / "Open <Bot>" / "Open run") -- tasks already have Open task button
        val footerText = when (item.kind) {
            is NeedItem.Kind.Session -> if (bot != null) {
                KettuStrings.tf("Open %@", bot.name)
            } else {
                KettuStrings.t("Open session")
            }
            is NeedItem.Kind.Run -> KettuStrings.t("Open run")
            is NeedItem.Kind.Task -> null
        }
        if (footerText != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .clickable(onClick = onOpen)
                    .padding(vertical = 12.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = footerText,
                    style = KettuType.button,
                    color = colors.primaryInk,
                )
                Spacer(modifier = Modifier.width(4.dp))
                KettuIconView(
                    icon = KettuIcon.ChevronRight,
                    size = 13.dp,
                    tint = colors.primaryInk,
                )
            }
        }
    }
}

/**
 * Tinted "It just said" context block placed above a permission card in the request sheet.
 * Shows three lines with a subtle bottom fade when truncated; tapping toggles full expansion.
 */
@Composable
private fun LastAgentContextBlock(
    text: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    var expanded by remember(text) { mutableStateOf(false) }
    var overflowed by remember(text) { mutableStateOf(false) }
    val bgColor = colors.subtle

    Column(
        modifier = modifier
            .clip(shape)
            .background(bgColor)
            .border(0.5.dp, colors.lineSubtle, shape)
            .clickable { expanded = !expanded }
            .animateContentSize()
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = KettuStrings.t("It just said"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
                modifier = Modifier.weight(1f),
            )
            if (overflowed || expanded) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 13.dp,
                    tint = colors.ink3,
                )
            }
        }
        Box(modifier = Modifier.fillMaxWidth()) {
            Text(
                text = text.trim(),
                style = KettuType.facts.copy(lineHeight = 19.sp),
                color = colors.ink2,
                maxLines = if (expanded) Int.MAX_VALUE else 3,
                overflow = TextOverflow.Clip,
                onTextLayout = { layout ->
                    if (!expanded) {
                        overflowed = layout.hasVisualOverflow
                    }
                },
                modifier = Modifier.fillMaxWidth(),
            )
            if (!expanded && overflowed) {
                Box(
                    modifier = Modifier
                        .align(Alignment.BottomCenter)
                        .fillMaxWidth()
                        .height(24.dp)
                        .background(
                            Brush.verticalGradient(
                                colors = listOf(Color.Transparent, bgColor),
                            ),
                        ),
                )
            }
        }
    }
}

@Composable
private fun SheetThreadRequestBody(
    request: ThreadRequest,
    failure: String?,
    hostState: HostUiState,
    connected: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    onOpenSession: () -> Unit,
    onOpenRoutine: (String) -> Unit,
) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .padding(top = 1.dp)
                .size(22.dp)
                .clip(RoundedCornerShape(6.dp))
                .background(colors.attTint),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = requestIcon(request), size = 13.dp, tint = colors.attDot)
        }
        Text(
            text = formatRequestHeaderHeadline(requestHeadline(request, hostState.name)),
            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
            color = colors.ink,
            maxLines = REQUEST_HEADER_MAX_LINES,
            overflow = TextOverflow.Ellipsis,
            softWrap = true,
            modifier = Modifier.weight(1f),
        )
    }

    RequestInteractiveContent(
        request = request,
        compact = false,
        onAnswer = { decision, payload ->
            if (connected) onAnswer(decision, payload)
        },
        onOpenSession = onOpenSession,
        hostState = hostState,
        onOpenRoutine = onOpenRoutine,
    )

    if (failure != null) {
        HostBanner(text = failure)
    }
}

/** Source mark for a pending request: Bot avatar, agent bubble, or segmented task ring. */
@Composable
internal fun NeedItemMark(
    item: NeedItem,
    bot: NeedBot?,
    size: Dp = 30.dp,
) {
    val colors = Palette.colors
    if (bot != null && bot.bot != null) {
        BotAvatarView(
            avatar = bot.bot.avatar,
            name = bot.name,
            size = size,
            host = item.host,
            botId = bot.botId,
        )
    } else {
        when (val kind = item.kind) {
            is NeedItem.Kind.Session -> {
                Box(
                    modifier = Modifier
                        .size(size)
                        .clip(CircleShape)
                        .background(colors.subtle),
                    contentAlignment = Alignment.Center,
                ) {
                    AgentMark(agentId = kind.summary.agentId, size = size * 0.56f)
                }
            }
            is NeedItem.Kind.Task -> {
                WorkflowSegmentedRing(
                    steps = kind.task.steps.map { step ->
                        when (step.state) {
                            StepState.DONE -> SegmentStepState.Done
                            StepState.RUNNING -> SegmentStepState.Running
                            StepState.NEEDS_YOU -> SegmentStepState.Waiting
                            StepState.ERROR -> SegmentStepState.Failed
                            else -> SegmentStepState.Pending
                        }
                    },
                    size = size,
                )
            }
            is NeedItem.Kind.Run -> {
                Box(
                    modifier = Modifier
                        .size(size)
                        .clip(CircleShape)
                        .background(colors.subtle),
                    contentAlignment = Alignment.Center,
                ) {
                    AgentMark(agentId = kind.routine.agentId, size = size * 0.56f)
                }
            }
        }
    }
}

/** Single-line summary of what a [WaitingRequestEntry] is asking for. */
internal fun waitingEntrySummaryLine(entry: WaitingRequestEntry, snapshot: RequestStore.Snapshot): String {
    entry.suggestion?.let { s ->
        return KettuStrings.tf("Suggests a workflow: %@", s.title ?: s.task)
    }
    entry.request?.let { req ->
        return requestHeadline(req, entry.hostState.name)
    }
    return needItemSummaryLine(entry.needItem, snapshot)
}

internal fun waitingEntryIcon(entry: WaitingRequestEntry, snapshot: RequestStore.Snapshot): KettuIcon {
    if (entry.suggestion != null) return KettuIcon.Workflow
    entry.request?.let { return requestIcon(it) }
    return needItemIcon(entry.needItem, snapshot)
}

/** Single-line summary of what a [NeedItem] is asking for. */
internal fun needItemSummaryLine(item: NeedItem, snapshot: RequestStore.Snapshot): String {
    val connected = item.hostState.linkVisual == HostLinkVisual.Online
    when (val kind = item.kind) {
        is NeedItem.Kind.Task -> {
            val view = snapshot.taskViewFor(item.host.id, kind.task.id)
            return taskNeedSummaryLine(item.taskNeed(view), view, kind.task, connected)
        }
        is NeedItem.Kind.Session -> {
            snapshot.suggestionFor(item.host.id, kind.summary.id)?.let { s ->
                return KettuStrings.tf("Suggests a workflow: %@", s.title ?: s.task)
            }
            val ask = snapshot.waitingRequestsFor(item.host.id, kind.summary.id).firstOrNull()
            if (ask != null) return requestHeadline(ask, item.hostState.name)
            return if (connected) KettuStrings.t("Reading the request…") else KettuStrings.t("Waiting for you (board)")
        }
        is NeedItem.Kind.Run -> {
            val ask = snapshot.waitingRequestsFor(item.host.id, kind.sessionId).firstOrNull()
            if (ask != null) return requestHeadline(ask, item.hostState.name)
            return if (connected) KettuStrings.t("Reading the request…") else KettuStrings.t("Waiting for you (board)")
        }
    }
}

internal fun needItemIcon(item: NeedItem, snapshot: RequestStore.Snapshot): KettuIcon {
    if (item.kind is NeedItem.Kind.Task) return KettuIcon.Review
    val sid = item.sessionId ?: return KettuIcon.Clock
    if (snapshot.suggestionFor(item.host.id, sid) != null) return KettuIcon.Workflow
    return snapshot.waitingRequestsFor(item.host.id, sid).firstOrNull()?.let { requestIcon(it) }
        ?: KettuIcon.Clock
}

internal fun taskNeedSummaryLine(
    need: TaskNeed?,
    view: TaskView?,
    task: TaskSummary,
    connected: Boolean,
): String {
    fun stepName(stepId: String): String =
        task.steps.firstOrNull { it.id == stepId }?.name
            ?: view?.workflow?.steps?.firstOrNull { it.id == stepId }?.name
            ?: stepId

    return when (need) {
        is TaskNeed.Review -> KettuStrings.tf("%@ is waiting for your review", stepName(need.stepId))
        is TaskNeed.Person -> KettuStrings.tf("Your turn: %@", stepName(need.stepId))
        is TaskNeed.Stuck -> KettuStrings.tf("%@ is stuck", stepName(need.stepId))
        is TaskNeed.Blocked -> KettuStrings.tf("%@ can’t start", stepName(need.stepId))
        is TaskNeed.EndMerge -> KettuStrings.t("The task’s branch didn’t merge at the end")
        else -> if (connected) KettuStrings.t("Reading what it waits for…") else KettuStrings.t("Waiting for you (board)")
    }
}

private fun formatRequestMeta(entry: WaitingRequestEntry, nowMs: Long): String {
    val ago = formatCompactRelativeMs(entry.askedAt.toLong(), nowMs)
    val item = entry.needItem
    if (item.kind is NeedItem.Kind.Task) {
        val total = item.kind.task.steps.size
        val done = item.kind.task.steps.count { it.state == StepState.DONE }
        if (total > 0) return "$done/$total · $ago"
    }
    return ago
}

internal fun formatCompactRelativeMs(epochMs: Long, nowMs: Long = System.currentTimeMillis()): String {
    if (epochMs <= 0L) return ""
    val diffSec = max(0L, (nowMs - epochMs) / 1000L)
    return when {
        diffSec < 60L -> KettuStrings.t("Now")
        diffSec < 3600L -> KettuStrings.tf("%dm", (diffSec / 60L).toInt())
        diffSec < 86400L -> KettuStrings.tf("%dh", (diffSec / 3600L).toInt())
        diffSec < 7 * 86400L -> KettuStrings.tf("%dd", (diffSec / 86400L).toInt())
        else -> KettuStrings.tf("%dw", (diffSec / (7 * 86400L)).toInt())
    }
}
