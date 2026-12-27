package cn.sparkon.tutti.ui.overview

import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.IntrinsicSize
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.AppSection
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NewSessionTarget
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotAvatarView
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.ConcentricLimitRings
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.home.formatElapsedSince
import cn.sparkon.tutti.ui.home.formatShortAgo
import cn.sparkon.tutti.ui.usage.planPoolSubject
import cn.sparkon.tutti.ui.usage.planUsedUpText
import sh.kettu.kit.client.artifacts
import sh.kettu.kit.client.cancelRun
import sh.kettu.kit.client.cancelTask
import sh.kettu.kit.client.resumeInterrupted
import sh.kettu.kit.client.runNow
import sh.kettu.kit.model.ArtifactKind
import sh.kettu.kit.model.ArtifactSummary
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.HostPlanSnapshot
import sh.kettu.kit.model.OverviewDecisionCounts
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.PlanPool
import sh.kettu.kit.model.pickFullestPlanLimit
import kotlin.math.roundToInt

/**
 * View 2 · Panorama (2×2 pulse grid on phone; centered 1040dp single column with 4-column pulse grid on wide):
 * 1. Top 4 Pulse Tiles (Needs review, Running in parallel, Computers/Host live load, Plan quota ring)
 * 2. Live Work flat list with type filters & live 1s elapsed timer (collapses to quiet row when idle)
 * 3. Recent Deliveries (last 24h read-only PRs/tasks/Bot deliveries + horizontal Artifact cards)
 * 4. Bot Status & Upcoming Routines (with one-click Run now; auto-hidden when unconfigured)
 */
@Composable
internal fun OverviewPanoramaView(
    isWide: Boolean,
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    effectiveHostFilter: String?,
    reviewCounts: OverviewDecisionCounts,
    liveJobs: List<OverviewLiveJob>,
    routinesByHost: Map<String, List<Routine>>,
    refreshNonce: Int,
    nowMs: Long,
    onGoToReview: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onSwitchSection: (AppSection) -> Unit,
    onShowToast: (String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val listState = rememberLazyListState()

    var jobFilter by remember { mutableStateOf<OverviewLiveJobKind?>(null) }
    var busyJobId by remember { mutableStateOf<String?>(null) }
    var workflowCancelState by remember { mutableStateOf(PanoramaWorkflowCancelState()) }
    var runningRoutineId by remember { mutableStateOf<String?>(null) }
    var pendingPrUrl by remember { mutableStateOf<String?>(null) }
    var recentArtifacts by remember { mutableStateOf<List<Pair<String, ArtifactSummary>>>(emptyList()) }

    val latestLiveJobs by rememberUpdatedState(liveJobs)
    val latestScopedHosts by rememberUpdatedState(scopedHosts)
    val latestOnShowToast by rememberUpdatedState(onShowToast)
    val latestBusyJobId by rememberUpdatedState(busyJobId)
    val liveJobCancelCandidates = remember(liveJobs) {
        liveJobs.map { it.toWorkflowCancelCandidate() }
    }
    val latestCancelCandidates by rememberUpdatedState(liveJobCancelCandidates)

    val workflowCancelCoordinator = remember {
        PanoramaWorkflowCancelCoordinator(
            cancelTask = { hostId, taskId ->
                val host = latestLiveJobs.firstOrNull {
                    it.kind == OverviewLiveJobKind.Workflow &&
                        it.host.id == hostId &&
                        (it.taskId ?: it.targetId) == taskId
                }?.host ?: latestScopedHosts.firstOrNull { it.first.id == hostId }?.first
                    ?: throw IllegalStateException(KettuStrings.t("Failed to cancel"))
                host.client.cancelTask(taskId)
                host.scheduleRefresh()
            },
            onCancelled = { target ->
                val label = target.title.ifBlank { KettuStrings.t("Workflow") }
                latestOnShowToast(KettuStrings.tf("Cancelled \"%@\"", label))
            },
            onError = { err ->
                latestOnShowToast(err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to cancel"))
            },
            isBusyExternally = { latestBusyJobId != null },
            onStateChanged = { next -> workflowCancelState = next },
        )
    }

    LaunchedEffect(liveJobCancelCandidates) {
        workflowCancelCoordinator.reconcile(liveJobCancelCandidates)
    }

    val activeBusyJobId = busyJobId ?: workflowCancelState.inFlightJobId

    // Tick every second only when there are actively running/waiting jobs.
    var tickNowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    val hasActiveJobs = remember(liveJobs) {
        liveJobs.any { it.state == OverviewLiveJobState.Running || it.state == OverviewLiveJobState.NeedsYou }
    }
    LaunchedEffect(hasActiveJobs) {
        if (!hasActiveJobs) return@LaunchedEffect
        while (true) {
            delay(1_000L)
            tickNowMs = System.currentTimeMillis()
        }
    }

    // Subscribe to live host load (`watchLoad`) for online visible hosts while Panorama is mounted.
    val onlineHostIdsKey = scopedHosts
        .filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
        .joinToString(",") { it.first.id }
    DisposableEffect(onlineHostIdsKey) {
        val watched = scopedHosts
            .filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
            .map { it.first }
        watched.forEach { it.startWatchingLoad() }
        onDispose {
            watched.forEach { it.stopWatchingLoad() }
        }
    }

    // Fetch last-24h artifacts across online scoped hosts.
    LaunchedEffect(onlineHostIdsKey, refreshNonce) {
        val onlineHosts = scopedHosts
            .filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
            .map { it.first }
        if (onlineHosts.isEmpty()) {
            recentArtifacts = emptyList()
            return@LaunchedEffect
        }
        val cutoff = (System.currentTimeMillis() - OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS).toDouble()
        val loaded = coroutineScope {
            onlineHosts.map { host ->
                async {
                    runCatching { host.client.artifacts(deleted = false) }
                        .getOrDefault(emptyList())
                        .filter { it.deletedAt == null && it.updatedAt >= cutoff }
                        .map { host.id to it }
                }
            }.awaitAll().flatten()
        }
        recentArtifacts = loaded.sortedByDescending { it.second.updatedAt }.take(8)
    }

    // Host load & online metrics
    val totalVisibleHosts = scopedHosts.size
    val onlineHosts = scopedHosts.filter { it.second.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
    val onlineCount = onlineHosts.size
    val offlineCount = (totalVisibleHosts - onlineCount).coerceAtLeast(0)
    val multiHost = totalVisibleHosts > 1 && effectiveHostFilter == null
    var peakCpu: Int? = null
    var peakMem: Int? = null
    for ((_, st) in onlineHosts) {
        val load = st.load ?: continue
        val cpu = load.cpu.percent.roundToInt().coerceIn(0, 100)
        val mem = if (load.memory.total > 0.0) {
            ((load.memory.used / load.memory.total) * 100.0).roundToInt().coerceIn(0, 100)
        } else {
            0
        }
        if (peakCpu == null || cpu > peakCpu) peakCpu = cpu
        if (peakMem == null || mem > peakMem) peakMem = mem
    }

    // Tightest plan quota across scoped hosts
    val fullestQuota = remember(scopedHosts, nowMs) {
        pickFullestPlanLimit(
            hosts = scopedHosts.map { (h, st) -> HostPlanSnapshot(hostId = h.id, agents = st.agents) },
            nowMs = nowMs.toDouble(),
        )
    }

    val recentDeliveries = remember(scopedHosts, nowMs) {
        buildRecentDeliveries24h(scopedHosts, nowMs)
    }

    // Enabled Bots (auto-hidden when none)
    val enabledBots: List<Triple<HostModel, HostUiState, BotView>> = remember(scopedHosts) {
        scopedHosts.flatMap { (host, st) ->
            st.bots.filter { !it.paused }.map { bot -> Triple(host, st, bot) }
        }.sortedWith(
            compareByDescending<Triple<HostModel, HostUiState, BotView>> { it.third.lastActivityAt ?: 0.0 }
                .thenBy { it.third.name },
        ).take(6)
    }

    // Upcoming routines (auto-hidden when none)
    val upcomingRoutines: List<Pair<HostModel, Routine>> = remember(scopedHosts, routinesByHost, nowMs) {
        scopedHosts.flatMap { (host, st) ->
            routinesByHost[host.id].orEmpty()
                .filter { rt ->
                    val nextAt = rt.nextRunAt?.let(st::phoneTime)
                    rt.enabled && rt.state is Routine.State.On &&
                        nextAt != null && nextAt > nowMs.toDouble()
                }
                .map { host to it }
        }.sortedBy { it.second.nextRunAt ?: Double.MAX_VALUE }
            .take(3)
    }

    val filteredLiveJobs = remember(liveJobs, jobFilter) {
        if (jobFilter == null) liveJobs else liveJobs.filter { it.kind == jobFilter }
    }

    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxSize()
                .widthIn(max = 1040.dp),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            // 1. Pulse Grid (2×2 on phone, 4-column single row on wide)
            item(key = "pulse_grid") {
                val reviewTile: @Composable (Modifier) -> Unit = { m ->
                    PulseReviewCard(
                        reviewCounts = reviewCounts,
                        onClick = onGoToReview,
                        modifier = m,
                    )
                }
                val liveTile: @Composable (Modifier) -> Unit = { m ->
                    PulseLiveCard(
                        liveJobs = remember(liveJobs) { runningLiveJobs(liveJobs) },
                        onClick = { scope.launch { listState.animateScrollToItem(1) } },
                        modifier = m,
                    )
                }
                val loadTile: @Composable (Modifier) -> Unit = { m ->
                    PulseHostsLoadCard(
                        multiHost = multiHost,
                        onlineCount = onlineCount,
                        totalHosts = totalVisibleHosts,
                        offlineCount = offlineCount,
                        peakCpu = peakCpu,
                        peakMem = peakMem,
                        modifier = m,
                    )
                }
                val quotaTile: @Composable (Modifier) -> Unit = { m ->
                    PulseQuotaCard(
                        fullest = fullestQuota,
                        nowMs = nowMs,
                        onClick = { onNavigate(AppRoute.Usage(effectiveHostFilter)) },
                        modifier = m,
                    )
                }

                // The plan card can have a line more than its neighbours; the cards of a row end together.
                if (isWide) {
                    Row(
                        modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        reviewTile(Modifier.weight(1f).fillMaxHeight())
                        liveTile(Modifier.weight(1f).fillMaxHeight())
                        loadTile(Modifier.weight(1f).fillMaxHeight())
                        quotaTile(Modifier.weight(1f).fillMaxHeight())
                    }
                } else {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        Row(
                            modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            reviewTile(Modifier.weight(1f).fillMaxHeight())
                            liveTile(Modifier.weight(1f).fillMaxHeight())
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth().height(IntrinsicSize.Max),
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            loadTile(Modifier.weight(1f).fillMaxHeight())
                            quotaTile(Modifier.weight(1f).fillMaxHeight())
                        }
                    }
                }
            }

            // 2. Live Work section
            item(key = "live_work_section") {
                PanoramaLiveWorkSection(
                    allJobs = liveJobs,
                    filteredJobs = filteredLiveJobs,
                    selectedFilter = jobFilter,
                    busyJobId = activeBusyJobId,
                    tickNowMs = tickNowMs,
                    showHost = scopedHosts.size > 1 && effectiveHostFilter == null,
                    onSelectFilter = { jobFilter = it },
                    onNewSession = { onNavigate(AppRoute.NewSession(NewSessionTarget(hostId = effectiveHostFilter))) },
                    onOpenJob = { job ->
                        when (job.kind) {
                            OverviewLiveJobKind.Workflow -> job.taskId?.let { onNavigate(AppRoute.Task(TaskRef(job.host.id, it))) }
                            OverviewLiveJobKind.Routine -> {
                                if (job.sessionId != null) {
                                    onNavigate(AppRoute.Session(SessionRef(job.host.id, job.sessionId)))
                                } else {
                                    onNavigate(AppRoute.RoutineDetail(job.host.id, job.targetId))
                                }
                            }
                            OverviewLiveJobKind.Bot -> {
                                if (job.sessionId != null) {
                                    onNavigate(AppRoute.Session(SessionRef(job.host.id, job.sessionId)))
                                } else if (job.botId != null) {
                                    onNavigate(AppRoute.BotPage(job.host.id, job.botId))
                                }
                            }
                            OverviewLiveJobKind.Session -> job.sessionId?.let {
                                onNavigate(AppRoute.Session(SessionRef(job.host.id, it)))
                            }
                        }
                    },
                    onCancelWorkflow = { job ->
                        workflowCancelCoordinator.requestCancel(job.toWorkflowCancelCandidate())
                    },
                    onStopJob = { job ->
                        if (job.kind == OverviewLiveJobKind.Workflow) {
                            workflowCancelCoordinator.requestCancel(job.toWorkflowCancelCandidate())
                            return@PanoramaLiveWorkSection
                        }
                        if (activeBusyJobId != null) return@PanoramaLiveWorkSection
                        busyJobId = job.id
                        scope.launch {
                            try {
                                when (job.kind) {
                                    OverviewLiveJobKind.Workflow -> return@launch
                                    OverviewLiveJobKind.Routine -> {
                                        val runId = job.runId ?: return@launch
                                        job.host.client.cancelRun(runId)
                                    }
                                    OverviewLiveJobKind.Bot, OverviewLiveJobKind.Session -> {
                                        val sid = job.sessionId ?: return@launch
                                        job.host.client.cancel(sid)
                                    }
                                }
                                job.host.scheduleRefresh()
                                onShowToast(KettuStrings.tf("Stopped \"%@\"", job.title))
                            } catch (ce: CancellationException) {
                                throw ce
                            } catch (err: Throwable) {
                                onShowToast(err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed to cancel"))
                            } finally {
                                busyJobId = null
                            }
                        }
                    },
                    onResumeJob = { job ->
                        val sid = job.sessionId ?: return@PanoramaLiveWorkSection
                        if (activeBusyJobId != null) return@PanoramaLiveWorkSection
                        busyJobId = job.id
                        scope.launch {
                            try {
                                job.host.client.resumeInterrupted(sid)
                                job.host.scheduleRefresh()
                            } catch (ce: CancellationException) {
                                throw ce
                            } catch (err: Throwable) {
                                err.message?.takeIf { it.isNotBlank() }?.let(onShowToast)
                            } finally {
                                busyJobId = null
                            }
                        }
                    },
                )
            }

            // 3. Recent Deliveries (last 24h read-only: PRs/tasks/Bots + horizontal Artifacts)
            item(key = "recent_deliveries_section") {
                PanoramaDeliveriesSection(
                    deliveries = recentDeliveries,
                    artifacts = recentArtifacts,
                    onOpenDelivery = { row ->
                        when {
                            !row.url.isNullOrBlank() -> pendingPrUrl = row.url
                            row.taskId != null -> onNavigate(AppRoute.Task(TaskRef(row.hostId, row.taskId)))
                            row.sessionId != null -> onNavigate(AppRoute.Session(SessionRef(row.hostId, row.sessionId)))
                            row.botId != null -> onNavigate(AppRoute.BotPage(row.hostId, row.botId))
                        }
                    },
                    onOpenArtifact = { hostId, artId ->
                        onNavigate(AppRoute.Artifact(hostId, artId))
                    },
                    onViewAllArtifacts = { onSwitchSection(AppSection.Artifacts) },
                )
            }

            // 4. Bot Status & Upcoming Routines (auto-hidden when unconfigured)
            if (enabledBots.isNotEmpty() || upcomingRoutines.isNotEmpty()) {
                item(key = "bots_and_routines") {
                    if (isWide && enabledBots.isNotEmpty() && upcomingRoutines.isNotEmpty()) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            PanoramaBotsSection(
                                bots = enabledBots,
                                nowMs = nowMs,
                                onOpenBot = { hostId, botId -> onNavigate(AppRoute.BotPage(hostId, botId)) },
                                modifier = Modifier.weight(1f),
                            )
                            PanoramaUpcomingRoutinesSection(
                                routines = upcomingRoutines,
                                runningRoutineId = runningRoutineId,
                                nowMs = nowMs,
                                onManage = { onNavigate(AppRoute.Routines(effectiveHostFilter)) },
                                onOpenRoutine = { hostId, rid -> onNavigate(AppRoute.RoutineDetail(hostId, rid)) },
                                onRunNow = { host, routine ->
                                    if (runningRoutineId != null) return@PanoramaUpcomingRoutinesSection
                                    runningRoutineId = routine.id
                                    scope.launch {
                                        runCatching { host.client.runNow(routine.id) }
                                            .onSuccess {
                                                onShowToast(KettuStrings.tf("Started \"%@\"", routine.name))
                                            }
                                            .onFailure { err -> err.message?.let(onShowToast) }
                                        runningRoutineId = null
                                    }
                                },
                                modifier = Modifier.weight(1f),
                            )
                        }
                    } else {
                        Column(verticalArrangement = Arrangement.spacedBy(16.dp)) {
                            if (enabledBots.isNotEmpty()) {
                                PanoramaBotsSection(
                                    bots = enabledBots,
                                    nowMs = nowMs,
                                    onOpenBot = { hostId, botId -> onNavigate(AppRoute.BotPage(hostId, botId)) },
                                )
                            }
                            if (upcomingRoutines.isNotEmpty()) {
                                PanoramaUpcomingRoutinesSection(
                                    routines = upcomingRoutines,
                                    runningRoutineId = runningRoutineId,
                                    nowMs = nowMs,
                                    onManage = { onNavigate(AppRoute.Routines(effectiveHostFilter)) },
                                    onOpenRoutine = { hostId, rid -> onNavigate(AppRoute.RoutineDetail(hostId, rid)) },
                                    onRunNow = { host, routine ->
                                        if (runningRoutineId != null) return@PanoramaUpcomingRoutinesSection
                                        runningRoutineId = routine.id
                                        scope.launch {
                                            runCatching { host.client.runNow(routine.id) }
                                                .onSuccess {
                                                    onShowToast(KettuStrings.tf("Started \"%@\"", routine.name))
                                                }
                                                .onFailure { err -> err.message?.let(onShowToast) }
                                            runningRoutineId = null
                                        }
                                    },
                                )
                            }
                        }
                    }
                }
            }

            item(key = "panorama_bottom_spacer") {
                Spacer(Modifier.height(24.dp))
            }
        }
    }

    workflowCancelState.pending?.let { pending ->
        PanoramaCancelWorkflowDialog(
            pending = pending,
            onDismiss = { workflowCancelCoordinator.dismiss() },
            onConfirm = {
                scope.launch(start = CoroutineStart.UNDISPATCHED) {
                    workflowCancelCoordinator.confirm(latestCancelCandidates)
                }
            },
        )
    }

    pendingPrUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingPrUrl = null
                runCatching {
                    CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
                }
            },
            onDismiss = { pendingPrUrl = null },
        )
    }
}

@Composable
private fun PanoramaCancelWorkflowDialog(
    pending: PendingWorkflowCancel,
    onDismiss: () -> Unit,
    onConfirm: () -> Unit,
) {
    val colors = Palette.colors
    val keepRunningFocusRequester = remember { FocusRequester() }
    val displayTitle = pending.title.ifBlank { KettuStrings.t("Workflow") }

    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.card,
        title = {
            Text(
                text = KettuStrings.tf("Cancel “%@”?", displayTitle),
                style = KettuType.navTitle,
                color = colors.ink,
            )
        },
        text = {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = KettuStrings.t("Cancelling permanently ends this workflow task and can't be resumed."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
                Text(
                    text = if (pending.hasBranch) {
                        KettuStrings.t("The steps at work stop. Their sessions, the task's worktree and its branch stay.")
                    } else {
                        KettuStrings.t("The steps at work stop. Their sessions stay, so you can read what was done.")
                    },
                    style = KettuType.body,
                    color = colors.ink3,
                )
            }
        },
        confirmButton = {
            TextButton(onClick = onConfirm) {
                Text(
                    text = KettuStrings.t("Cancel task"),
                    color = colors.dangerStrong,
                )
            }
        },
        dismissButton = {
            LaunchedEffect(pending.jobId) {
                withFrameNanos { }
                runCatching { keepRunningFocusRequester.requestFocus() }
            }
            TextButton(
                onClick = onDismiss,
                modifier = Modifier.focusRequester(keepRunningFocusRequester),
            ) {
                Text(
                    text = KettuStrings.t("Keep running"),
                    color = colors.ink,
                )
            }
        },
    )
}

// ============================================================================
// Pulse Cards (4 compact hairline tiles)
// ============================================================================

@Composable
private fun PulseCardSurface(
    onClick: (() -> Unit)?,
    modifier: Modifier = Modifier,
    content: @Composable () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Column(
        modifier = modifier
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape)
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        content()
    }
}

@Composable
private fun PulseReviewCard(
    reviewCounts: OverviewDecisionCounts,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    PulseCardSurface(onClick = onClick, modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = KettuStrings.t("Needs review (overview)"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(if (reviewCounts.blocking > 0) colors.attDot else colors.ok),
            )
        }
        Row(
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = "${reviewCounts.total}",
                style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold).tabular,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("to decide"),
                style = KettuType.tag,
                color = colors.ink3,
                modifier = Modifier.padding(bottom = 2.dp),
            )
        }
        Text(
            text = if (reviewCounts.total == 0) {
                KettuStrings.t("All clear and quiet")
            } else {
                KettuStrings.tf(
                    "%lld blocking · %lld review · %lld failed",
                    reviewCounts.blocking.toLong(),
                    reviewCounts.delivery.toLong(),
                    reviewCounts.failure.toLong(),
                )
            },
            style = KettuType.tag.copy(fontSize = 11.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun PulseLiveCard(
    liveJobs: List<OverviewLiveJob>,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val breakdown = remember(liveJobs) {
        if (liveJobs.isEmpty()) {
            KettuStrings.t("All agents are idle")
        } else {
            val wf = liveJobs.count { it.kind == OverviewLiveJobKind.Workflow }
            val bot = liveJobs.count { it.kind == OverviewLiveJobKind.Bot }
            val sess = liveJobs.count { it.kind == OverviewLiveJobKind.Session }
            val rt = liveJobs.count { it.kind == OverviewLiveJobKind.Routine }
            buildList {
                if (wf > 0) add(KettuStrings.tf("%lld workflow", wf.toLong()))
                if (bot > 0) add(KettuStrings.tf("%lld Bot", bot.toLong()))
                if (sess > 0) add(KettuStrings.tf("%lld session", sess.toLong()))
                if (rt > 0) add(KettuStrings.tf("%lld routine", rt.toLong()))
            }.joinToString(" · ")
        }
    }

    PulseCardSurface(onClick = onClick, modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = KettuStrings.t("Running (overview)"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
                maxLines = 1,
            )
            if (liveJobs.isNotEmpty()) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.ok),
                )
            }
        }
        Row(
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = "${liveJobs.size}",
                style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold).tabular,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t(if (liveJobs.size == 1) "job (overview)" else "jobs (overview)"),
                style = KettuType.tag,
                color = colors.ink3,
                modifier = Modifier.padding(bottom = 2.dp),
            )
        }
        Text(
            text = breakdown,
            style = KettuType.tag.copy(fontSize = 11.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun PulseHostsLoadCard(
    multiHost: Boolean,
    onlineCount: Int,
    totalHosts: Int,
    offlineCount: Int,
    peakCpu: Int?,
    peakMem: Int?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    PulseCardSurface(onClick = null, modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = if (multiHost) KettuStrings.t("Computers (overview)") else KettuStrings.t("Host load"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Box(
                modifier = Modifier
                    .size(7.dp)
                    .clip(CircleShape)
                    .background(if (offlineCount > 0) colors.warning else colors.ok),
            )
        }
        Row(
            verticalAlignment = Alignment.Bottom,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            when {
                multiHost -> {
                    Text(
                        text = "$onlineCount/$totalHosts",
                        style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold).tabular,
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.t("online (overview)"),
                        style = KettuType.tag,
                        color = colors.ink3,
                        modifier = Modifier.padding(bottom = 2.dp),
                    )
                }
                peakCpu != null -> {
                    Text(
                        text = "$peakCpu%",
                        style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold).tabular,
                        color = colors.ink,
                    )
                    Text(
                        text = "CPU",
                        style = KettuType.tag,
                        color = colors.ink3,
                        modifier = Modifier.padding(bottom = 2.dp),
                    )
                }
                else -> {
                    Text(
                        text = "—",
                        style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                    )
                }
            }
        }
        if (peakCpu != null && peakMem != null) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = KettuStrings.tf("CPU %lld%%", peakCpu.toLong()),
                    style = KettuType.tag.copy(fontSize = 10.5.sp).tabular,
                    color = colors.ink3,
                )
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .height(4.dp)
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.subtle),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(fraction = (peakCpu / 100f).coerceIn(0f, 1f))
                            .height(4.dp)
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (peakCpu >= 85) colors.warning else colors.ink2),
                    )
                }
                Text(
                    text = KettuStrings.tf("Mem %lld%%", peakMem.toLong()),
                    style = KettuType.tag.copy(fontSize = 10.5.sp).tabular,
                    color = colors.ink3,
                )
            }
        } else {
            Text(
                text = if (offlineCount > 0) {
                    KettuStrings.tf("%lld offline", offlineCount.toLong())
                } else {
                    KettuStrings.t("Reading live load…")
                },
                style = KettuType.tag.copy(fontSize = 11.sp),
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
private fun PulseQuotaCard(
    fullest: sh.kettu.kit.model.FullestPlanLimit?,
    nowMs: Long,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val pools = fullest?.summary?.pools.orEmpty()
    val lead = pools.firstOrNull()

    PulseCardSurface(onClick = onClick, modifier = modifier) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = KettuStrings.t("Plan quota"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink3,
                maxLines = 1,
            )
            if (pools.size == 1) PlanPoolRing(pools.single())
        }
        when {
            fullest == null || lead == null -> Text(
                text = "—",
                style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
            )
            pools.size == 1 -> Row(
                verticalAlignment = Alignment.Bottom,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = "${lead.usedPercent}%",
                    style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold).tabular,
                    color = if (lead.window.reached) colors.danger else colors.ink,
                )
                Text(
                    text = planPoolSubject(fullest.label, lead),
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.padding(bottom = 2.dp),
                )
            }
            else -> Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                pools.forEach { pool ->
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        PlanPoolRing(pool)
                        Text(
                            text = pool.name.orEmpty(),
                            style = KettuType.tag,
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = "${pool.usedPercent}%",
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                            color = if (pool.window.reached) colors.danger else colors.ink,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        val resetText = lead?.window?.limit?.resetsAt
            ?.let { formatOverviewCountdown(it - nowMs.toDouble()) }
            ?.takeIf { it.isNotEmpty() }
        val subText = when {
            fullest == null || lead == null -> KettuStrings.t("No active plan windows")
            fullest.summary.usedUp -> KettuStrings.t("Limit reached")
            // The rows name the pools, so this line says whose they are.
            pools.size > 1 -> fullest.label
            lead.window.reached -> planUsedUpText(fullest)
            resetText != null -> KettuStrings.tf("Resets in %@", resetText)
            else -> KettuStrings.t("View usage")
        }
        Text(
            text = subText,
            style = KettuType.tag.copy(fontSize = 11.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

private val PlanPool.usedPercent: Int
    get() = if (window.reached) 100 else window.percent.coerceIn(0, 100)

@Composable
private fun PlanPoolRing(pool: PlanPool) {
    ConcentricLimitRings(ratios = listOf(pool.usedPercent / 100f), size = 16.dp, strokeWidth = 2.4.dp)
}

// ============================================================================
// Live Work Section
// ============================================================================

@Composable
private fun PanoramaLiveWorkSection(
    allJobs: List<OverviewLiveJob>,
    filteredJobs: List<OverviewLiveJob>,
    selectedFilter: OverviewLiveJobKind?,
    busyJobId: String?,
    tickNowMs: Long,
    showHost: Boolean,
    onSelectFilter: (OverviewLiveJobKind?) -> Unit,
    onNewSession: () -> Unit,
    onOpenJob: (OverviewLiveJob) -> Unit,
    onCancelWorkflow: (OverviewLiveJob) -> Unit,
    onStopJob: (OverviewLiveJob) -> Unit,
    onResumeJob: (OverviewLiveJob) -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = KettuStrings.t("Live work"),
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                if (allJobs.isNotEmpty()) {
                    Text(
                        text = "${allJobs.size}",
                        style = KettuType.tag.tabular,
                        color = colors.ink3,
                    )
                }
            }
            if (allJobs.isEmpty()) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.line, RoundedCornerShape(7.dp))
                        .clickable(onClick = onNewSession)
                        .padding(horizontal = 9.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Plus, size = 12.dp, tint = colors.ink)
                    Text(
                        text = KettuStrings.t("New session"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                    )
                }
            }
        }

        if (allJobs.isEmpty()) {
            // Quiet single-line idle card
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.faint),
                )
                Text(
                    text = KettuStrings.t("No jobs running right now"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
            return
        }

        val distinctKinds = remember(allJobs) { allJobs.map { it.kind }.distinct() }
        if (distinctKinds.size > 1) {
            val chips = buildList<Pair<OverviewLiveJobKind?, String>> {
                add(null to KettuStrings.t("All"))
                if (OverviewLiveJobKind.Workflow in distinctKinds) add(OverviewLiveJobKind.Workflow to KettuStrings.t("Workflows"))
                if (OverviewLiveJobKind.Bot in distinctKinds) add(OverviewLiveJobKind.Bot to KettuStrings.t("Bots"))
                if (OverviewLiveJobKind.Session in distinctKinds) add(OverviewLiveJobKind.Session to KettuStrings.t("Sessions"))
                if (OverviewLiveJobKind.Routine in distinctKinds) add(OverviewLiveJobKind.Routine to KettuStrings.t("Routines"))
            }
            LazyRow(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                items(chips, key = { it.first?.name ?: "all" }) { (kind, label) ->
                    val active = selectedFilter == kind
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(if (active) colors.inkFill else colors.card)
                            .border(0.5.dp, if (active) colors.inkFill else colors.line, RoundedCornerShape(999.dp))
                            .clickable { onSelectFilter(kind) }
                            .padding(horizontal = 10.dp, vertical = 5.dp),
                    ) {
                        Text(
                            text = label,
                            style = KettuType.tag.copy(fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium),
                            color = if (active) colors.onFill else colors.ink2,
                        )
                    }
                }
            }
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
        ) {
            if (filteredJobs.isEmpty()) {
                Text(
                    text = KettuStrings.t("No running jobs in this category"),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(14.dp),
                )
            } else {
                filteredJobs.forEachIndexed { idx, job ->
                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    PanoramaLiveJobRow(
                        job = job,
                        busy = busyJobId == job.id,
                        anyBusy = busyJobId != null,
                        tickNowMs = tickNowMs,
                        showHost = showHost,
                        onOpen = { onOpenJob(job) },
                        onCancelWorkflow = { onCancelWorkflow(job) },
                        onStop = { onStopJob(job) },
                        onResume = { onResumeJob(job) },
                    )
                }
            }
        }
    }
}

@Composable
private fun PanoramaLiveJobRow(
    job: OverviewLiveJob,
    busy: Boolean,
    anyBusy: Boolean,
    tickNowMs: Long,
    showHost: Boolean,
    onOpen: () -> Unit,
    onCancelWorkflow: () -> Unit,
    onStop: () -> Unit,
    onResume: () -> Unit,
) {
    val colors = Palette.colors
    val dotColor = when (job.state) {
        OverviewLiveJobState.NeedsYou -> colors.attDot
        OverviewLiveJobState.Running -> colors.ok
        OverviewLiveJobState.Background, OverviewLiveJobState.Paused -> colors.faint
    }
    val elapsed = if (job.startedAtMs > 0L) formatElapsedSince(job.startedAtMs.toDouble()) else ""

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        val bot = job.botId?.let { job.hostState.bot(it) }
        when {
            bot != null -> BotAvatarView(
                avatar = bot.avatar,
                name = bot.name,
                size = 24.dp,
                botId = bot.id,
                host = job.host,
            )
            !job.agentId.isNullOrBlank() -> AgentMark(agentId = job.agentId, size = 20.dp)
            job.kind == OverviewLiveJobKind.Workflow -> KettuIconView(icon = KettuIcon.Workflow, size = 18.dp, tint = colors.ink2)
            else -> KettuIconView(icon = KettuIcon.Routines, size = 18.dp, tint = colors.ink2)
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = job.title,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(5.dp))
                        .background(colors.subtle)
                        .padding(horizontal = 5.dp, vertical = 1.5.dp),
                ) {
                    Text(
                        text = job.stepBadge,
                        style = KettuType.tag.copy(fontSize = 10.5.sp),
                        color = colors.ink3,
                        maxLines = 1,
                    )
                }
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(6.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                val sub = buildList {
                    add(job.statusLine)
                    if (job.projectLabel.isNotBlank()) add(job.projectLabel)
                    if (showHost) add(job.hostState.name)
                    if (elapsed.isNotBlank()) add(elapsed)
                }.joinToString(" · ")
                Text(
                    text = sub,
                    style = KettuType.facts.copy(fontSize = 12.sp).tabular,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        when (resolvePanoramaLiveJobRowAction(job)) {
            PanoramaLiveJobRowAction.Resume -> {
                KettuButton(
                    text = KettuStrings.t("Resume"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = !anyBusy || busy,
                    loading = busy,
                    onClick = onResume,
                )
            }
            PanoramaLiveJobRowAction.CancelWorkflow -> {
                val label = job.title.ifBlank { KettuStrings.t("Workflow") }
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = !anyBusy || busy,
                    loading = busy,
                    onClick = onCancelWorkflow,
                    modifier = Modifier.semantics {
                        contentDescription = KettuStrings.tf("Cancel %@", label)
                    },
                )
            }
            PanoramaLiveJobRowAction.Stop -> {
                KettuButton(
                    text = KettuStrings.t("Stop"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = !anyBusy || busy,
                    loading = busy,
                    onClick = onStop,
                )
            }
            PanoramaLiveJobRowAction.None -> Unit
        }
    }
}

// ============================================================================
// Recent Deliveries (last 24h read-only)
// ============================================================================

@Composable
private fun PanoramaDeliveriesSection(
    deliveries: List<OverviewDeliveryRow>,
    artifacts: List<Pair<String, ArtifactSummary>>,
    onOpenDelivery: (OverviewDeliveryRow) -> Unit,
    onOpenArtifact: (hostId: String, artifactId: String) -> Unit,
    onViewAllArtifacts: () -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                Text(
                    text = KettuStrings.t("Recent deliveries (overview)"),
                    style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                Text(
                    text = KettuStrings.t("Last 24 hours · read-only timeline"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            if (artifacts.isNotEmpty()) {
                Text(
                    text = KettuStrings.t("All artifacts"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .clickable(onClick = onViewAllArtifacts)
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
        }

        if (deliveries.isEmpty() && artifacts.isEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                    .padding(horizontal = 14.dp, vertical = 12.dp),
            ) {
                Text(
                    text = KettuStrings.t("No pull requests, completed tasks, or artifacts in the last 24 hours"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
            return
        }

        if (deliveries.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
            ) {
                deliveries.forEachIndexed { idx, row ->
                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    val (icon, tint, stateLabel) = when (row.state) {
                        OverviewDeliveryRow.State.MERGED -> Triple(KettuIcon.Merge, colors.ghMerged, KettuStrings.t("Merged"))
                        OverviewDeliveryRow.State.OPEN -> Triple(KettuIcon.Pr, colors.ghOpen, KettuStrings.t("Open (pr)"))
                        OverviewDeliveryRow.State.DRAFT -> Triple(KettuIcon.PrDraft, colors.ghDraft, KettuStrings.t("Draft"))
                        OverviewDeliveryRow.State.DONE -> Triple(KettuIcon.CheckCircle, colors.success, KettuStrings.t("Done"))
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onOpenDelivery(row) }
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = icon, size = 16.dp, tint = tint)
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = row.title,
                                style = KettuType.rowTitle.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val meta = buildList {
                                add(stateLabel)
                                if (row.repoLabel.isNotBlank()) add(row.repoLabel)
                                if (!row.numberLabel.isNullOrBlank()) add(row.numberLabel)
                                if (!row.statsLabel.isNullOrBlank()) add(row.statsLabel)
                                if (row.ciFailing) add(KettuStrings.t("Checks failing"))
                            }.joinToString(" · ")
                            Text(
                                text = meta,
                                style = KettuType.tag.tabular,
                                color = if (row.ciFailing) colors.danger else colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        Text(
                            text = formatShortAgo(row.atMs.toDouble()),
                            style = KettuType.tag.tabular,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }

        if (artifacts.isNotEmpty()) {
            LazyRow(
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(artifacts, key = { "${it.first}/${it.second.id}" }) { (hostId, art) ->
                    val (kindIcon, kindLabel) = when (art.kind) {
                        ArtifactKind.DOCUMENT -> KettuIcon.Doc to KettuStrings.t("Doc")
                        ArtifactKind.SLIDES -> KettuIcon.Slides to KettuStrings.t("Slides")
                        ArtifactKind.SHEET -> KettuIcon.Table to KettuStrings.t("Sheet")
                        ArtifactKind.DIAGRAM -> KettuIcon.Flowchart to KettuStrings.t("Diagram")
                        ArtifactKind.CANVAS -> KettuIcon.Paint to KettuStrings.t("Canvas")
                        ArtifactKind.WEB -> KettuIcon.Globe to KettuStrings.t("Web")
                        ArtifactKind.UNKNOWN -> KettuIcon.Artifacts to KettuStrings.t("Artifact")
                    }
                    Column(
                        modifier = Modifier
                            .width(156.dp)
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.card)
                            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                            .clickable { onOpenArtifact(hostId, art.id) }
                            .padding(11.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            KettuIconView(icon = kindIcon, size = 13.dp, tint = colors.ink2)
                            Text(
                                text = kindLabel,
                                style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink3,
                            )
                        }
                        Text(
                            text = art.title.ifBlank { KettuStrings.t("Artifact") },
                            style = KettuType.rowTitle.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = formatShortAgo(art.updatedAt),
                            style = KettuType.tag.copy(fontSize = 10.5.sp).tabular,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// Bot Status & Upcoming Routines (auto-hidden when empty)
// ============================================================================

@Composable
private fun PanoramaBotsSection(
    bots: List<Triple<HostModel, HostUiState, BotView>>,
    nowMs: Long,
    onOpenBot: (hostId: String, botId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val dayStartMs = nowMs - OVERVIEW_RECENTLY_ACTIVE_WINDOW_MS
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = KettuStrings.t("Bot status"),
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Text(
                text = KettuStrings.tf("%lld active (overview)", bots.size.toLong()),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
        ) {
            bots.forEachIndexed { idx, (host, state, bot) ->
                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                val activeJobs = state.botRequests.count {
                    it.botId == bot.id && it.archivedAt == null &&
                        (it.status == BotRequestStatus.Running || it.status == BotRequestStatus.Queued)
                }
                val doneToday = state.botRequests.count {
                    it.botId == bot.id && it.status == BotRequestStatus.Delivered &&
                        (it.endedAt ?: it.updatedAt) >= dayStartMs.toDouble()
                }
                val needsYou = state.waitingBotWorkCount(bot.id) > 0
                val (statusLabel, statusDot) = when {
                    needsYou -> KettuStrings.t("Needs you") to colors.attDot
                    activeJobs > 0 -> KettuStrings.t("Busy") to colors.ok
                    else -> KettuStrings.t("Idle") to colors.faint
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenBot(host.id, bot.id) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    BotAvatarView(
                        avatar = bot.avatar,
                        name = bot.name,
                        size = 26.dp,
                        botId = bot.id,
                        host = host,
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = bot.name,
                            style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val detail = when {
                            activeJobs > 0 -> KettuStrings.tf("%lld active jobs", activeJobs.toLong())
                            doneToday > 0 -> KettuStrings.tf("%lld done today", doneToday.toLong())
                            else -> KettuStrings.t("Standing by")
                        }
                        Text(
                            text = detail,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                        )
                    }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(6.dp)
                                .clip(CircleShape)
                                .background(statusDot),
                        )
                        Text(
                            text = statusLabel,
                            style = KettuType.tag,
                            color = colors.ink2,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun PanoramaUpcomingRoutinesSection(
    routines: List<Pair<HostModel, Routine>>,
    runningRoutineId: String?,
    nowMs: Long,
    onManage: () -> Unit,
    onOpenRoutine: (hostId: String, routineId: String) -> Unit,
    onRunNow: (HostModel, Routine) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(modifier = modifier, verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = KettuStrings.t("Upcoming routines"),
                style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("Manage"),
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink2,
                modifier = Modifier
                    .clip(RoundedCornerShape(7.dp))
                    .clickable(onClick = onManage)
                    .padding(horizontal = 8.dp, vertical = 4.dp),
            )
        }
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
        ) {
            routines.forEachIndexed { idx, (host, routine) ->
                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                val nextAt = routine.nextRunAt?.let(host.state.value::phoneTime)
                val cd = nextAt?.let { formatOverviewCountdown(it - nowMs.toDouble()) }?.takeIf { it.isNotEmpty() }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onOpenRoutine(host.id, routine.id) }
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Clock, size = 16.dp, tint = colors.ink2)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = routine.name.ifBlank { KettuStrings.t("Routine") },
                            style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (cd != null) {
                            Text(
                                text = KettuStrings.tf("in %@ (overview)", cd),
                                style = KettuType.tag.tabular,
                                color = colors.ink3,
                            )
                        }
                    }
                    KettuButton(
                        text = KettuStrings.t("Run now"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = runningRoutineId == null,
                        loading = runningRoutineId == routine.id,
                        onClick = { onRunNow(host, routine) },
                    )
                }
            }
        }
    }
}
