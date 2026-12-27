package cn.sparkon.tutti.ui.routines
import cn.sparkon.tutti.app.CountForms
import cn.sparkon.tutti.ui.common.topSafeInsetPadding
import androidx.compose.animation.AnimatedVisibility

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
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
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshots.SnapshotStateMap
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.launch
import kotlinx.serialization.json.decodeFromJsonElement
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RoutineRunRef
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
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
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LocalTopBarOverlayPadding
import cn.sparkon.tutti.ui.common.LocalTopBarScrollReporter
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import cn.sparkon.tutti.ui.common.collectKeyedStates
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.quantizedPingPongPhase
import cn.sparkon.tutti.ui.common.remember30FpsTimeMsState
import cn.sparkon.tutti.ui.common.rememberClosedBottomSafeClearanceDp
import cn.sparkon.tutti.ui.common.rememberLazyListScrolledState
import cn.sparkon.tutti.ui.common.collectSliceAsState
import sh.kettu.kit.client.cancelRun
import sh.kettu.kit.client.createRoutine
import sh.kettu.kit.client.deleteRoutine
import sh.kettu.kit.client.markSeen
import sh.kettu.kit.client.routines
import sh.kettu.kit.client.runNow
import sh.kettu.kit.client.runs
import sh.kettu.kit.client.updateRoutine
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ResolvedScheduleZone
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.RoutineChange
import sh.kettu.kit.model.RoutineDraft
import sh.kettu.kit.model.RoutineList
import sh.kettu.kit.model.RoutineOption
import sh.kettu.kit.model.RoutineRun
import sh.kettu.kit.model.RunStatus
import sh.kettu.kit.model.RunTrigger
import sh.kettu.kit.model.Schedule
import sh.kettu.kit.model.ScheduleProblem
import sh.kettu.kit.model.ScheduleZoneSource
import sh.kettu.kit.model.ScheduledRun
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.model.resolveScheduleEvaluationZone
import java.time.Instant
import java.time.LocalDate
import java.time.LocalDateTime
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.Locale
import kotlin.math.abs
import kotlin.math.max
import kotlin.math.roundToLong

// ============================================================================
// 跨页面草稿暂存（用于空态模板套用与任务复制跳转新建页）
// ============================================================================

private object RoutineDraftTransfer {
    var pendingDraft: RoutineDraft? = null
    var pendingHostId: String? = null

    fun stage(draft: RoutineDraft, hostId: String? = null) {
        pendingDraft = draft
        pendingHostId = hostId
    }

    fun consume(): Pair<RoutineDraft?, String?> {
        val result = pendingDraft to pendingHostId
        pendingDraft = null
        pendingHostId = null
        return result
    }
}

/** 定时规则五档编辑模式（对应 Once / Daily / Weekly / Interval / Cron）。 */
private enum class ScheduleMode {
    ONCE,
    DAILY,
    WEEKLY,
    INTERVAL,
    CRON,
}

/** 单台主机的定时任务加载快照。 */
internal data class HostRoutinesSnapshot(
    val list: RoutineList = RoutineList(),
    val loading: Boolean = false,
    val loaded: Boolean = false,
    val error: String? = null,
)

internal fun HostUiState.isRoutineHostOnline(): Boolean =
    linkVisual == HostLinkVisual.Online

internal data class RoutinesHostSummary(
    val onlineKey: String,
    val totalRoutines: Int,
    val anyOnline: Boolean,
    val anyLoadingInitial: Boolean,
)

internal fun <H> computeRoutinesHostSummary(
    targetHostStates: List<Pair<H, HostUiState>>,
    hostIdOf: (H) -> String,
    snapshots: Map<String, HostRoutinesSnapshot>,
): RoutinesHostSummary {
    val onlineKey = targetHostStates.joinToString(",") { (host, state) ->
        "${hostIdOf(host)}:${state.isRoutineHostOnline()}"
    }
    var totalRoutines = 0
    var anyOnline = false
    var anyLoadingInitial = false
    for ((host, state) in targetHostStates) {
        val snap = snapshots[hostIdOf(host)]
        totalRoutines += snap?.list?.routines?.size ?: 0
        if (state.isRoutineHostOnline()) {
            anyOnline = true
            if (snap == null || !snap.loaded) {
                anyLoadingInitial = true
            }
        }
    }
    return RoutinesHostSummary(
        onlineKey = onlineKey,
        totalRoutines = totalRoutines,
        anyOnline = anyOnline,
        anyLoadingInitial = anyLoadingInitial,
    )
}

internal data class RoutinesHostLoadState<H>(
    val targetHostStates: List<Pair<H, HostUiState>>,
    val summary: RoutinesHostSummary,
    val refreshing: Boolean,
    val loadHost: suspend (H) -> Unit,
    val reloadAll: suspend (List<H>) -> Unit,
)

/**
 * Subscribes reactively to each target host's [HostUiState] using keyed per-host `collectAsState`
 * slots, derives online/loading summary state from those live snapshots, and reloads routines
 * automatically whenever target hosts or their online states change.
 */
@Composable
internal fun <H> rememberRoutinesHostLoadState(
    targetHosts: List<H>,
    hostIdOf: (H) -> String,
    stateFlowOf: (H) -> StateFlow<HostUiState>,
    fetchRoutines: suspend (H) -> RoutineList,
    snapshots: SnapshotStateMap<String, HostRoutinesSnapshot>,
    fallbackErrorMessage: () -> String,
): RoutinesHostLoadState<H> {
    val targetHostStates = collectKeyedStates(
        items = targetHosts,
        keyOf = hostIdOf,
        stateFlowOf = stateFlowOf,
    )
    var activeLoads by remember { mutableIntStateOf(0) }
    val loadGeneration = remember { mutableMapOf<String, Long>() }

    suspend fun loadHost(host: H) {
        val id = hostIdOf(host)
        val gen = (loadGeneration[id] ?: 0L) + 1L
        loadGeneration[id] = gen
        if (!stateFlowOf(host).value.isRoutineHostOnline()) {
            val prev = snapshots[id]
            if (prev != null && prev.loading) {
                snapshots[id] = prev.copy(loading = false)
            }
            return
        }
        snapshots[id] = (snapshots[id] ?: HostRoutinesSnapshot()).copy(loading = true, error = null)
        try {
            val list = fetchRoutines(host)
            if (loadGeneration[id] == gen) {
                snapshots[id] = HostRoutinesSnapshot(list = list, loading = false, loaded = true, error = null)
            }
        } catch (e: CancellationException) {
            if (loadGeneration[id] == gen) {
                val prev = snapshots[id]
                if (prev != null && prev.loading) {
                    snapshots[id] = prev.copy(loading = false)
                }
            }
            throw e
        } catch (err: Throwable) {
            if (loadGeneration[id] == gen) {
                snapshots[id] = (snapshots[id] ?: HostRoutinesSnapshot()).copy(
                    loading = false,
                    loaded = true,
                    error = err.message ?: fallbackErrorMessage(),
                )
            }
        }
    }

    suspend fun reloadAll(hostsToLoad: List<H>) {
        if (hostsToLoad.none { stateFlowOf(it).value.isRoutineHostOnline() }) {
            hostsToLoad.forEach { loadHost(it) }
            return
        }
        activeLoads += 1
        try {
            coroutineScope {
                hostsToLoad.map { h -> async { loadHost(h) } }.awaitAll()
            }
        } finally {
            activeLoads = (activeLoads - 1).coerceAtLeast(0)
        }
    }

    val summary = computeRoutinesHostSummary(
        targetHostStates = targetHostStates,
        hostIdOf = hostIdOf,
        snapshots = snapshots,
    )

    LaunchedEffect(targetHosts, summary.onlineKey) {
        reloadAll(targetHosts)
    }

    return RoutinesHostLoadState(
        targetHostStates = targetHostStates,
        summary = summary,
        refreshing = activeLoads > 0,
        loadHost = ::loadHost,
        reloadAll = ::reloadAll,
    )
}

/** 单个模板示例（对照 iOS RoutinesEmpty.swift）。 */
private data class RoutineExampleTemplate(
    val titleEn: String,
    val titleZh: String,
    val scheduleEn: String,
    val scheduleZh: String,
    val promptEn: String,
    val promptZh: String,
    val schedule: Schedule,
    val scope: PermissionScope,
)

private val ROUTINE_EXAMPLES: List<RoutineExampleTemplate> = listOf(
    RoutineExampleTemplate(
        titleEn = "Morning triage",
        titleZh = "晨间巡检",
        scheduleEn = "Weekdays at 09:00",
        scheduleZh = "工作日 09:00",
        promptEn = "Review new issues, open PRs, and failing CI runs since yesterday. Summarize what needs my attention first.",
        promptZh = "检查昨天以来的新 Issue、待审核 PR 和失败的 CI 构建，按优先级总结今天最需要我处理的事项。",
        schedule = Schedule.Weekly(days = listOf(1, 2, 3, 4, 5), time = "09:00"),
        scope = PermissionScope(PermissionScope.Level.READ, web = true),
    ),
    RoutineExampleTemplate(
        titleEn = "Nightly test sweep",
        titleZh = "夜间测试巡查",
        scheduleEn = "Daily at 02:00",
        scheduleZh = "每天 02:00",
        promptEn = "Run the full test suite, inspect any flaky or failing tests, and leave a concise summary of root causes.",
        promptZh = "运行完整测试套件，排查不稳定或失败的用例，并整理一份简明的根因摘要。",
        schedule = Schedule.Weekly(days = listOf(0, 1, 2, 3, 4, 5, 6), time = "02:00"),
        scope = PermissionScope(PermissionScope.Level.COMMANDS, web = false),
    ),
    RoutineExampleTemplate(
        titleEn = "Dependency audit",
        titleZh = "依赖安全审计",
        scheduleEn = "Mondays at 10:00",
        scheduleZh = "每周一 10:00",
        promptEn = "Check outdated dependencies and known security advisories in this project. List safe upgrades and breaking risks.",
        promptZh = "检查项目中过期的依赖包与已知安全公告，列出可安全升级项和存在破坏性变更的风险项。",
        schedule = Schedule.Weekly(days = listOf(1), time = "10:00"),
        scope = PermissionScope(PermissionScope.Level.READ, web = true),
    ),
    RoutineExampleTemplate(
        titleEn = "Weekly review",
        titleZh = "每周进展复盘",
        scheduleEn = "Fridays at 17:00",
        scheduleZh = "每周五 17:00",
        promptEn = "Summarize merged commits, major refactors, and open TODOs from this week into a clean changelog digest.",
        promptZh = "汇总本周已合并提交、重要重构与遗留 TODO，生成一份清晰可读的周报变更摘要。",
        schedule = Schedule.Weekly(days = listOf(5), time = "17:00"),
        scope = PermissionScope(PermissionScope.Level.READ, web = false),
    ),
)

// ============================================================================
// 1. Routines 主列表页（支持 Tab 与按单主机下钻两种入口）
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RoutinesTabScreen(
    app: AppModel,
    hostIdFilter: String? = null,
    onBack: (() -> Unit)? = null,
    onNavigate: (AppRoute) -> Unit,
) {
    // 读取语言版本确保切换语言时当场重组
    val langVersion = LocalLanguageVersion.current
    val isZh = remember(langVersion) { KettuStrings.isChinese() }
    val colors = Palette.colors
    val appState by app.state.collectAsState()
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current

    // 确定目标主机筛选：优先显式 hostIdFilter，否则跟随全局 hostFilter
    val effectiveHostId = hostIdFilter ?: appState.hostFilter
    val allHosts = appState.hosts
    val targetHosts = remember(allHosts, effectiveHostId) {
        if (effectiveHostId == null) allHosts else allHosts.filter { it.id == effectiveHostId }
    }

    // 主机定时任务状态映射
    val snapshots = remember { mutableStateMapOf<String, HostRoutinesSnapshot>() }
    val togglingIds = remember { mutableStateMapOf<String, Boolean>() }
    var nowMs by remember { mutableStateOf(System.currentTimeMillis().toDouble()) }

    // 长按操作菜单与删除确认弹窗状态
    var actionTarget by remember { mutableStateOf<Pair<HostModel, Routine>?>(null) }
    var deleteTarget by remember { mutableStateOf<Pair<HostModel, Routine>?>(null) }

    // 定时刷新相对时间，确保下次运行/已运行时间自然更新
    LaunchedEffect(Unit) {
        while (true) {
            delay(30_000L)
            nowMs = System.currentTimeMillis().toDouble()
        }
    }

    val hostLoadState = rememberRoutinesHostLoadState(
        targetHosts = targetHosts,
        hostIdOf = HostModel::id,
        stateFlowOf = HostModel::state,
        fetchRoutines = { host -> host.client.routines() },
        snapshots = snapshots,
        fallbackErrorMessage = {
            tr(KettuStrings.isChinese(), "Failed to load routines", "加载定时任务失败")
        },
    )
    val targetHostStates = hostLoadState.targetHostStates
    val targetHostStateById = remember(targetHostStates) {
        targetHostStates.associate { (host, state) -> host.id to state }
    }
    val refreshing = hostLoadState.refreshing
    val loadHost = hostLoadState.loadHost
    val reloadAll = hostLoadState.reloadAll

    // 订阅每台目标主机的实时 Routine 推送事件（routine.changed / routine.removed / routine.run）
    targetHosts.forEach { host ->
        key(host.id, host.channel) {
            LaunchedEffect(host.id, host.channel) {
                host.channel.events.collect { ev ->
                    when (ev.name) {
                        "routine.changed" -> {
                            val updated = ev.payload.obj("routine")?.let {
                                runCatching { KettuJson.decodeFromJsonElement<Routine>(it) }.getOrNull()
                            } ?: return@collect
                            val cur = snapshots[host.id] ?: HostRoutinesSnapshot(loaded = true)
                            val nextList = cur.list.routines.toMutableList()
                            val idx = nextList.indexOfFirst { it.id == updated.id }
                            if (idx >= 0) nextList[idx] = updated else nextList.add(0, updated)
                            snapshots[host.id] = cur.copy(list = cur.list.copy(routines = nextList), loaded = true)
                        }
                        "routine.removed" -> {
                            val removedId = ev.payload.str("routineId") ?: return@collect
                            val cur = snapshots[host.id] ?: return@collect
                            snapshots[host.id] = cur.copy(
                                list = cur.list.copy(routines = cur.list.routines.filterNot { it.id == removedId }),
                            )
                        }
                        "routine.run" -> {
                            val run = ev.payload.obj("run")?.let {
                                runCatching { KettuJson.decodeFromJsonElement<RoutineRun>(it) }.getOrNull()
                            } ?: return@collect
                            val cur = snapshots[host.id] ?: return@collect
                            val nextRoutines = cur.list.routines.map { r ->
                                if (r.id != run.routineId) {
                                    r
                                } else if (run.status.isActive) {
                                    r.copy(activeRun = run)
                                } else {
                                    r.copy(
                                        activeRun = if (r.activeRun?.id == run.id) null else r.activeRun,
                                        lastRun = run,
                                    )
                                }
                            }
                            snapshots[host.id] = cur.copy(list = cur.list.copy(routines = nextRoutines))
                        }
                    }
                }
            }
        }
    }

    // 汇总状态判断
    val totalRoutines = hostLoadState.summary.totalRoutines
    val anyOnline = hostLoadState.summary.anyOnline
    val anyLoadingInitial = hostLoadState.summary.anyLoadingInitial

    fun toggleRoutineEnabled(host: HostModel, routine: Routine, nextEnabled: Boolean) {
        val key = "${host.id}:${routine.id}"
        if (togglingIds[key] == true) return
        togglingIds[key] = true
        // 先乐观更新 UI 开关，保证操作跟手
        val prevSnap = snapshots[host.id]
        if (prevSnap != null) {
            snapshots[host.id] = prevSnap.copy(
                list = prevSnap.list.copy(
                    routines = prevSnap.list.routines.map {
                        if (it.id == routine.id) {
                            it.copy(
                                enabled = nextEnabled,
                                state = if (nextEnabled) Routine.State.On else Routine.State.Off,
                            )
                        } else {
                            it
                        }
                    },
                ),
            )
        }
        scope.launch {
            runCatching {
                host.client.updateRoutine(routine.id, listOf(RoutineChange.Enabled(nextEnabled)))
            }.onSuccess { updated ->
                val cur = snapshots[host.id]
                if (cur != null) {
                    snapshots[host.id] = cur.copy(
                        list = cur.list.copy(
                            routines = cur.list.routines.map { if (it.id == updated.id) updated else it },
                        ),
                    )
                }
            }.onFailure { err ->
                // 失败回滚快照并弹窗提示
                if (prevSnap != null) snapshots[host.id] = prevSnap
                app.showToast(err.message ?: tr(isZh, "Could not update routine", "更新定时任务失败"))
            }
            togglingIds.remove(key)
        }
    }

    fun triggerRunNow(host: HostModel, routine: Routine) {
        scope.launch {
            runCatching { host.client.runNow(routine.id) }
                .onSuccess {
                    app.showToast(tr(isZh, "Started \"${routine.name}\"", "已启动「${routine.name}」"))
                    loadHost(host)
                }
                .onFailure { err ->
                    app.showToast(err.message ?: tr(isZh, "Failed to start routine", "立即运行失败"))
                }
        }
    }

    fun confirmDelete(host: HostModel, routine: Routine) {
        scope.launch {
            runCatching { host.client.deleteRoutine(routine.id) }
                .onSuccess {
                    val cur = snapshots[host.id]
                    if (cur != null) {
                        snapshots[host.id] = cur.copy(
                            list = cur.list.copy(routines = cur.list.routines.filterNot { it.id == routine.id }),
                        )
                    }
                    app.showToast(tr(isZh, "Routine deleted", "已删除定时任务"))
                }
                .onFailure { err ->
                    app.showToast(err.message ?: tr(isZh, "Could not delete routine", "删除定时任务失败"))
                }
        }
    }

    val topBarOverlayPad = if (onBack == null) LocalTopBarOverlayPadding.current else 0.dp
    val reportTopBarScrolled = if (onBack == null) LocalTopBarScrollReporter.current else null
    val listState = rememberLazyListState()
    val listScrolled by rememberLazyListScrolledState(listState)
    val emptyScrollState = rememberScrollState()
    val scrollThresholdPx = with(LocalDensity.current) { 4.dp.roundToPx() }
    val emptyScrolled by remember(emptyScrollState, scrollThresholdPx) {
        derivedStateOf { emptyScrollState.value > scrollThresholdPx }
    }
    val showingList = allHosts.isNotEmpty() && !(anyLoadingInitial && totalRoutines == 0) && totalRoutines > 0
    val showingEmpty = allHosts.isNotEmpty() && !(anyLoadingInitial && totalRoutines == 0) && totalRoutines == 0
    val activeScrolled = when {
        showingList -> listScrolled
        showingEmpty -> emptyScrolled
        else -> false
    }
    LaunchedEffect(activeScrolled, reportTopBarScrolled) {
        reportTopBarScrolled?.invoke(activeScrolled)
    }

    val headerBg = if (onBack != null) colors.app else Color.Transparent
    val headerBlock: @Composable () -> Unit = {
        Column(modifier = Modifier.fillMaxWidth()) {
            // Top page header row (transparent on tab root so background matches colors.app seamlessly)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(headerBg)
                    .then(if (onBack != null) Modifier.topSafeInsetPadding() else Modifier)
                    .padding(
                        start = if (onBack != null) 8.dp else 16.dp,
                        end = 16.dp,
                        top = 10.dp,
                        bottom = 10.dp,
                    ),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (onBack != null) {
                    KettuGlassIconButton(
                        icon = KettuIcon.Back,
                        contentDescription = KettuStrings.t("Back"),
                        onClick = onBack,
                        hazeState = null,
                    )
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Routines"),
                        style = if (onBack != null) KettuType.navTitle else KettuType.pageTitle,
                        color = colors.ink,
                    )
                    if (effectiveHostId != null) {
                        val hName = targetHostStateById[effectiveHostId]?.name
                        if (!hName.isNullOrBlank()) {
                            Text(
                                text = hName,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }

                // Refresh button
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(enabled = !refreshing) {
                            scope.launch { reloadAll(targetHosts) }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    if (refreshing) {
                        DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                    } else {
                        KettuIconView(KettuIcon.Refresh, size = 17.dp, tint = colors.ink2)
                    }
                }

                // Create button: only show inline when pushed as a secondary screen;
                // when embedded as a primary tab, PhoneUnifiedTopBar already hosts the '+' action.
                if (onBack != null) {
                    Box(
                        modifier = Modifier
                            .size(34.dp)
                            .clip(CircleShape)
                            .background(if (anyOnline) colors.primaryBg else colors.subtle)
                            .clickable(enabled = allHosts.isNotEmpty()) {
                                onNavigate(AppRoute.NewRoutine(hostId = effectiveHostId))
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            KettuIcon.Plus,
                            size = 18.dp,
                            tint = if (anyOnline) colors.primaryInk else colors.disabled,
                        )
                    }
                }
            }
            if (onBack != null) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            }

            // Host filter chips: only shown on standalone pushed routes; on the primary tab
            // PhoneUnifiedTopBar's Computer Scope capsule already controls the active host filter.
            if (onBack != null && hostIdFilter == null && allHosts.size > 1) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(headerBg)
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    FilterChipPill(
                        label = tr(isZh, "All computers", "全部电脑"),
                        selected = appState.hostFilter == null,
                        onClick = { app.setHostFilter(null) },
                    )
                    collectKeyedHostStates(allHosts).forEach { (host, hState) ->
                        FilterChipPill(
                            label = hState.name,
                            selected = appState.hostFilter == host.id,
                            leading = {
                                ConnectionStatusDot(hState.linkVisual, size = 6.dp)
                            },
                            onClick = { app.setHostFilter(host.id) },
                        )
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        if (onBack != null || !showingList) {
            if (onBack == null && topBarOverlayPad > 0.dp && !showingEmpty) {
                Spacer(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(topBarOverlayPad),
                )
            }
            if (!showingEmpty || onBack != null) {
                headerBlock()
            }
        }

        // Body content
        when {
            allHosts.isEmpty() -> {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(KettuIcon.Routines, size = 32.dp, tint = colors.ink3)
                            Text(
                                text = tr(isZh, "No computers connected", "尚未连接电脑"),
                                style = KettuType.navTitle,
                                color = colors.ink,
                            )
                            Text(
                                text = tr(
                                    isZh,
                                    "Connect a Mac, Linux, or Windows computer to schedule automated agent routines.",
                                    "配对连接你的 Mac、Linux 或 Windows 电脑，即可让 Agent 按计划自动执行任务。",
                                ),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            Spacer(Modifier.height(4.dp))
                            KettuButton(
                                text = tr(isZh, "Add computer", "添加电脑"),
                                icon = KettuIcon.Plus,
                                onClick = { onNavigate(AppRoute.AddComputer) },
                            )
                        }
                    }
                }
            }

            anyLoadingInitial && totalRoutines == 0 -> {
                RoutineSkeletonList()
            }

            totalRoutines == 0 -> {
                Column(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(emptyScrollState),
                ) {
                    if (onBack == null) {
                        if (topBarOverlayPad > 0.dp) {
                            Spacer(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .height(topBarOverlayPad),
                            )
                        }
                        headerBlock()
                    }
                    RoutinesEmptyState(
                        isZh = isZh,
                        canCreate = anyOnline,
                        embeddedInScroll = true,
                        onCreate = { onNavigate(AppRoute.NewRoutine(hostId = effectiveHostId)) },
                        onPickExample = { tpl ->
                            val preferredPair = targetHostStates.firstOrNull { (_, st) -> st.isRoutineHostOnline() }
                                ?: targetHostStates.firstOrNull()
                            val preferredHost = preferredPair?.first
                            val defaultAgent = preferredPair?.second?.agents?.menuAgents()?.firstOrNull()?.id
                                ?: "claude-code"
                            RoutineDraftTransfer.stage(
                                draft = RoutineDraft(
                                    name = if (isZh) tpl.titleZh else tpl.titleEn,
                                    prompt = if (isZh) tpl.promptZh else tpl.promptEn,
                                    agentId = defaultAgent,
                                    schedule = tpl.schedule,
                                    scope = tpl.scope,
                                ),
                                hostId = preferredHost?.id ?: effectiveHostId,
                            )
                            onNavigate(AppRoute.NewRoutine(hostId = preferredHost?.id ?: effectiveHostId))
                        },
                    )
                    Spacer(Modifier.height(104.dp))
                }
            }

            else -> {
                val requestBarHeightDp by app.requests.state.collectSliceAsState { it.barHeightDp }
                val closedBottomSafe = rememberClosedBottomSafeClearanceDp(minBottomWhenNoNavBar = 10.dp)
                val bottomClearance = if (onBack == null) {
                    86.dp + closedBottomSafe + requestBarHeightDp.dp + 12.dp
                } else {
                    28.dp + closedBottomSafe
                }
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        top = if (onBack == null) topBarOverlayPad else 12.dp,
                        bottom = bottomClearance,
                    ),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (onBack == null) {
                        item(key = "routines_tab_header", contentType = "routines_tab_header") {
                            headerBlock()
                        }
                    }
                    // 按电脑分组展示所有定时任务（每台电脑内将启用的任务置顶、停用/已完成排在后面）
                    targetHostStates.forEach { (host, hState) ->
                        val hostOnline = hState.isRoutineHostOnline()
                        val snap = snapshots[host.id]
                        val list = snap?.list?.routines.orEmpty()
                        val ordered = Routine.on(list) + Routine.off(list)
                        val showGroup = ordered.isNotEmpty() || snap?.error != null || snap?.list?.problem != null || !hostOnline

                        if (showGroup) {
                            item(key = "header_${host.id}", contentType = "routine_host_header") {
                                val hState by host.state.collectAsState()
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp, vertical = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    HostSystemIcon(system = hState.platform, size = 16.dp, tint = colors.ink2)
                                    Text(
                                        text = hState.name,
                                        style = KettuType.section.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                        modifier = Modifier.weight(1f),
                                    )
                                    ConnectionStatusDot(state = hState.linkVisual, size = 7.dp)
                                    if (ordered.isNotEmpty()) {
                                        Text(
                                            text = "${ordered.size}",
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                }
                            }

                            // 主机存储问题警告条（例如 routines.json 损坏自动备份）
                            val problem = snap?.list?.problem
                            if (problem != null) {
                                item(key = "problem_${host.id}", contentType = "routine_notice_card") {
                                    KettuCard(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 16.dp),
                                        backgroundColor = colors.warningTint,
                                        borderColor = colors.warning.copy(alpha = 0.25f),
                                    ) {
                                        Row(
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                            verticalAlignment = Alignment.Top,
                                        ) {
                                            KettuIconView(KettuIcon.Alert, size = 16.dp, tint = colors.warning)
                                            SelectionContainer(modifier = Modifier.weight(1f)) {
                                                Text(
                                                    text = problem.reason,
                                                    style = KettuType.facts,
                                                    color = colors.warning,
                                                )
                                            }
                                        }
                                    }
                                }
                            }

                            // 主机拉取错误提示条
                            val errMsg = snap?.error
                            if (errMsg != null) {
                                item(key = "err_${host.id}", contentType = "routine_notice_card") {
                                    KettuCard(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 16.dp),
                                        backgroundColor = colors.dangerTint,
                                        borderColor = colors.dangerBorder,
                                    ) {
                                        Row(
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                                        ) {
                                            KettuIconView(KettuIcon.AlertCircle, size = 16.dp, tint = colors.dangerStrong)
                                            SelectionContainer(modifier = Modifier.weight(1f)) {
                                                Text(
                                                    text = errMsg,
                                                    style = KettuType.facts,
                                                    color = colors.danger,
                                                )
                                            }
                                            Text(
                                                text = tr(isZh, "Retry", "重试"),
                                                style = KettuType.buttonSmall,
                                                color = colors.control,
                                                modifier = Modifier.clickable {
                                                    scope.launch { loadHost(host) }
                                                },
                                            )
                                        }
                                    }
                                }
                            }

                            if (!hostOnline && ordered.isEmpty()) {
                                item(key = "offline_${host.id}", contentType = "routine_notice_card") {
                                    KettuCard(
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .padding(horizontal = 16.dp),
                                        backgroundColor = colors.card,
                                    ) {
                                        Text(
                                            text = tr(
                                                isZh,
                                                "Computer is offline. Connect it to view and run routines.",
                                                "该电脑当前离线，连接后即可查看与运行定时任务。",
                                            ),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                }
                            }

                            items(
                                items = LazyListKeyUtils.deduplicateByKey(ordered) { it.id },
                                key = { r -> "routine:${host.id}:${r.id}" },
                                contentType = { "routine_row_card" },
                            ) { routine ->
                                RoutineRowCard(
                                    hState = hState,
                                    routine = routine,
                                    nowMs = nowMs,
                                    isZh = isZh,
                                    switchBusy = togglingIds["${host.id}:${routine.id}"] == true,
                                    onClick = { onNavigate(AppRoute.RoutineDetail(host.id, routine.id)) },
                                    onLongClick = {
                                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                        actionTarget = host to routine
                                    },
                                    onToggleEnabled = { next -> toggleRoutineEnabled(host, routine, next) },
                                    onOpenActiveSession = { sid ->
                                        onNavigate(
                                            AppRoute.RoutineRun(
                                                RoutineRunRef(
                                                    hostId = host.id,
                                                    routineId = routine.id,
                                                    sessionId = sid,
                                                    routineName = routine.name,
                                                    runTime = routine.activeRun?.time,
                                                    level = routine.scope.level,
                                                ),
                                            ),
                                        )
                                    },
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // 长按操作菜单 Sheet（支持 Run now、开启/关闭、复制、删除）
    val menuPair = actionTarget
    if (menuPair != null) {
        val (host, routine) = menuPair
        val menuHostState = targetHostStateById[host.id]
            ?: key(host.id, host.state) { host.state.collectAsState().value }
        val menuHostOnline = menuHostState.isRoutineHostOnline()
        ModalBottomSheet(
            onDismissRequest = { actionTarget = null },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    AgentMark(routine.agentId, size = 22.dp)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = routine.name.ifBlank { tr(isZh, "Untitled routine", "未命名定时任务") },
                            style = KettuType.navTitle,
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = routine.schedule.describe(if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.line)

                SheetActionRow(
                    icon = KettuIcon.Play,
                    label = tr(isZh, "Run now", "立即运行"),
                    enabled = menuHostOnline,
                    tint = colors.control,
                    onClick = {
                        actionTarget = null
                        triggerRunNow(host, routine)
                    },
                )

                routine.activeRun?.sessionId?.let { activeSid ->
                    SheetActionRow(
                        icon = KettuIcon.Chat,
                        label = tr(isZh, "Open active session", "打开运行中的会话"),
                        onClick = {
                            actionTarget = null
                            onNavigate(
                                AppRoute.RoutineRun(
                                    RoutineRunRef(
                                        hostId = host.id,
                                        routineId = routine.id,
                                        sessionId = activeSid,
                                        routineName = routine.name,
                                        runTime = routine.activeRun?.time,
                                        level = routine.scope.level,
                                    ),
                                ),
                            )
                        },
                    )
                }

                SheetActionRow(
                    icon = KettuIcon.Power,
                    label = if (routine.enabled) tr(isZh, "Turn off", "暂停启用") else tr(isZh, "Turn on", "立即启用"),
                    enabled = menuHostOnline,
                    onClick = {
                        actionTarget = null
                        toggleRoutineEnabled(host, routine, !routine.enabled)
                    },
                )

                SheetActionRow(
                    icon = KettuIcon.Copy,
                    label = tr(isZh, "Duplicate", "复制为新任务"),
                    onClick = {
                        actionTarget = null
                        RoutineDraftTransfer.stage(
                            draft = RoutineDraft(
                                name = "${routine.name} (${tr(isZh, "copy", "副本")})",
                                prompt = routine.prompt,
                                agentId = routine.agentId,
                                projectPath = routine.projectPath,
                                options = routine.options,
                                schedule = routine.schedule,
                                scope = routine.scope,
                                timeLimitMinutes = routine.timeLimitMinutes,
                            ),
                            hostId = host.id,
                        )
                        onNavigate(AppRoute.NewRoutine(hostId = host.id))
                    },
                )

                SheetActionRow(
                    icon = KettuIcon.Trash,
                    label = tr(isZh, "Delete…", "删除…"),
                    enabled = menuHostOnline,
                    tint = colors.dangerStrong,
                    onClick = {
                        actionTarget = null
                        deleteTarget = host to routine
                    },
                )
                Spacer(Modifier.height(10.dp))
            }
        }
    }

    // Delete confirmation dialog matching desktop/iOS (run sessions are deleted with the routine)
    val delPair = deleteTarget
    if (delPair != null) {
        val (host, routine) = delPair
        val hostName by host.state.collectSliceAsState { it.name }
        val deleteMessage = routineDeleteConfirmationMessage(routine.sessions, isZh)
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete %@?", routine.name.ifBlank { KettuStrings.t("Routine") }),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = deleteMessage,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        deleteTarget = null
                        confirmDelete(host, routine)
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

/** 单条定时任务卡片行。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RoutineRowCard(
    hState: HostUiState,
    routine: Routine,
    nowMs: Double,
    isZh: Boolean,
    switchBusy: Boolean,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    onToggleEnabled: (Boolean) -> Unit,
    onOpenActiveSession: (String) -> Unit,
) {
    val colors = Palette.colors
    val hostOnline = hState.isRoutineHostOnline()
    val isActive = routine.activeRun?.status?.isActive == true
    val locale = if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH
    val scheduleText = remember(routine.schedule, isZh) { routine.schedule.describe(locale) }
    val projectName = remember(routine.projectPath, hState.projects) {
        routine.projectPath?.let { path ->
            hState.projects.firstOrNull { it.path == path }?.name
                ?: path.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
        }
    }

    val shape = RoundedCornerShape(14.dp)
    val borderColor = when (routine.rowStatus) {
        is Routine.RowStatus.Waiting -> colors.fox.copy(alpha = 0.45f)
        is Routine.RowStatus.Failed -> colors.dangerBorder
        else -> colors.line
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, borderColor, shape)
            .combinedClickable(
                onClick = onClick,
                onLongClick = onLongClick,
            )
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // 顶行：Agent 图标 + 名称 + 未读点 + 启停开关
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(modifier = Modifier.size(32.dp), contentAlignment = Alignment.Center) {
                AgentMark(agentId = routine.agentId, size = 26.dp)
                if (isActive) {
                    TypingDotsCapsule(
                        connected = hostOnline,
                        compact = true,
                        modifier = Modifier.align(Alignment.BottomEnd),
                    )
                }
            }

            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = routine.name.ifBlank { tr(isZh, "Untitled routine", "未命名定时任务") },
                        style = KettuType.rowTitle,
                        color = if (routine.enabled || isActive) colors.ink else colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    // 未读提示圆点（失败为红点，普通结束未读为狐狸橙点）
                    if (routine.failedUnseen) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(colors.dangerStrong),
                        )
                    } else if (routine.unseen.ended > 0) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(colors.attDot),
                        )
                    }
                }
                if (routine.prompt.isNotBlank()) {
                    Text(
                        text = routine.prompt.trim().replace('\n', ' '),
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            KettuSwitch(
                checked = routine.enabled,
                onCheckedChange = onToggleEnabled,
                enabled = hostOnline && !switchBusy,
                label = routine.name,
            )
        }

        // 定时规则可读摘要 + 项目路径
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                modifier = Modifier.weight(1f, fill = false),
            ) {
                KettuIconView(KettuIcon.Repeat, size = 13.dp, tint = colors.ink3)
                Text(
                    text = scheduleText,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (!projectName.isNullOrBlank()) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    ProjectIconMark(
                        icon = hState.projectIcon(routine.projectPath),
                        size = 13.dp,
                        defaultTint = colors.ink3,
                        iconDefaultTint = colors.ink3,
                    )
                    Text(
                        text = projectName,
                        style = KettuType.facts,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        // 底部状态行：下次运行时间 / 运行中 / 等待审批 / 上次状态徽章
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            RoutineRowStatusBadge(
                routine = routine,
                nowMs = nowMs,
                clockOffsetMs = hState.clockOffsetMs,
                isZh = isZh,
            )

            // 处于等待回答或正在运行时，若有 sessionId 直接给出打开会话快捷按钮
            val activeSid = routine.activeRun?.sessionId
            if (isActive && activeSid != null) {
                Text(
                    text = tr(isZh, "Open run", "查看运行"),
                    style = KettuType.buttonSmall,
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(colors.controlTint)
                        .clickable { onOpenActiveSession(activeSid) }
                        .padding(horizontal = 8.dp, vertical = 3.dp),
                )
            } else {
                // 右侧展示最近一次运行状态简标（若当前显示的是下次运行时间）
                val last = routine.lastRun
                if (last != null && routine.rowStatus is Routine.RowStatus.Next) {
                    RunStatusMiniTag(status = last.status, isZh = isZh)
                }
            }
        }
    }
}

@Composable
private fun RoutineRowStatusBadge(
    routine: Routine,
    nowMs: Double,
    clockOffsetMs: Long,
    isZh: Boolean,
) {
    val colors = Palette.colors
    when (val st = routine.rowStatus) {
        is Routine.RowStatus.Waiting -> {
            KettuTag(
                text = tr(isZh, "Waiting for your reply", "等待你的回复"),
                color = colors.att,
                background = colors.attTint,
                borderColor = colors.attDot.copy(alpha = 0.25f),
            )
        }
        Routine.RowStatus.Starting -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 12.dp, color = colors.fox)
                Text(text = tr(isZh, "Starting…", "正在启动…"), style = KettuType.facts, color = colors.att)
            }
        }
        Routine.RowStatus.Queued -> {
            KettuTag(
                text = tr(isZh, "Queued", "排队等待中"),
                color = colors.info,
                background = colors.infoTint,
            )
        }
        is Routine.RowStatus.Running -> {
            val elapsed = st.since?.let { formatDurationMs(max(0.0, nowMs - clockOffsetMs - it), isZh) }
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                DotMatrix(size = 12.dp, color = colors.fox)
                Text(
                    text = if (elapsed != null) {
                        tr(isZh, "Running · $elapsed", "运行中 · $elapsed")
                    } else {
                        tr(isZh, "Running", "运行中")
                    },
                    style = KettuType.facts,
                    color = colors.att,
                )
            }
        }
        is Routine.RowStatus.Failed -> {
            val whenText = st.at?.let { formatRelativeTime(it, nowMs, isZh) }
            KettuTag(
                text = if (whenText != null) {
                    tr(isZh, "Failed · $whenText", "上次失败 · $whenText")
                } else {
                    tr(isZh, "Last run failed", "上次运行失败")
                },
                color = colors.danger,
                background = colors.dangerTint,
                borderColor = colors.dangerBorder,
            )
        }
        is Routine.RowStatus.Paused -> {
            KettuTag(
                text = if (st.reached) {
                    tr(isZh, "Paused · plan limit reached", "已暂停 · 触发套餐限额")
                } else {
                    tr(isZh, "Paused", "已暂停")
                },
                color = colors.warning,
                background = colors.warningTint,
            )
        }
        is Routine.RowStatus.Next -> {
            Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(5.dp)) {
                KettuIconView(KettuIcon.Clock, size = 13.dp, tint = colors.control)
                Text(
                    text = tr(
                        isZh,
                        "Next · ${formatShortDateTime(st.at, nowMs, isZh)}",
                        "下次 · ${formatShortDateTime(st.at, nowMs, isZh)}",
                    ),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
        }
        is Routine.RowStatus.Last -> {
            val lastAt = st.at
            val label = when {
                routine.state == Routine.State.Done -> tr(isZh, "Completed", "已完成")
                !routine.enabled -> tr(isZh, "Off", "已关闭")
                lastAt != null -> tr(isZh, "Last · ${formatRelativeTime(lastAt, nowMs, isZh)}", "上次 · ${formatRelativeTime(lastAt, nowMs, isZh)}")
                else -> tr(isZh, "Never run", "尚未运行")
            }
            Text(text = label, style = KettuType.facts, color = colors.ink3)
        }
    }
}

@Composable
private fun RunStatusMiniTag(status: RunStatus, isZh: Boolean) {
    val colors = Palette.colors
    val (label, fg, bg) = when (status) {
        RunStatus.Succeeded -> Triple(tr(isZh, "Succeeded", "成功"), colors.success, colors.successTint)
        RunStatus.Failed -> Triple(tr(isZh, "Failed", "失败"), colors.danger, colors.dangerTint)
        RunStatus.TimedOut -> Triple(tr(isZh, "Timed out", "超时"), colors.danger, colors.dangerTint)
        RunStatus.Cancelled -> Triple(tr(isZh, "Cancelled", "已取消"), colors.info, colors.infoTint)
        RunStatus.Interrupted -> Triple(tr(isZh, "Interrupted", "已中断"), colors.warning, colors.warningTint)
        RunStatus.Skipped -> Triple(tr(isZh, "Skipped", "已跳过"), colors.info, colors.infoTint)
        RunStatus.Waiting -> Triple(tr(isZh, "Waiting", "等待中"), colors.att, colors.attTint)
        RunStatus.Running -> Triple(tr(isZh, "Running", "运行中"), colors.att, colors.attTint)
        RunStatus.Starting -> Triple(tr(isZh, "Starting", "启动中"), colors.att, colors.attTint)
        RunStatus.Queued -> Triple(tr(isZh, "Queued", "排队中"), colors.info, colors.infoTint)
        is RunStatus.Other -> Triple(status.value, colors.info, colors.infoTint)
    }
    KettuTag(text = label, color = fg, background = bg)
}

/** 空态页：说明 + 4 个快捷示例模板。 */
@Composable
private fun RoutinesEmptyState(
    isZh: Boolean,
    canCreate: Boolean,
    onCreate: () -> Unit,
    onPickExample: (RoutineExampleTemplate) -> Unit,
    embeddedInScroll: Boolean = false,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .then(if (embeddedInScroll) Modifier else Modifier.fillMaxSize().verticalScroll(rememberScrollState()))
            .padding(horizontal = 16.dp, vertical = 20.dp),
        verticalArrangement = Arrangement.spacedBy(16.dp),
    ) {
        KettuCard(modifier = Modifier.fillMaxWidth()) {
            Column(
                modifier = Modifier.fillMaxWidth(),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(48.dp)
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.primaryBg),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(KettuIcon.Routines, size = 24.dp, tint = colors.primaryInk)
                }
                Text(
                    text = tr(isZh, "Automate recurring agent work", "让 Agent 按计划自动工作"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                Text(
                    text = tr(
                        isZh,
                        "Schedule Claude Code or Codex to triage issues, sweep tests, audit dependencies, or prepare digests while you focus elsewhere.",
                        "设置定时规则，让 Claude Code 或 Codex 自动帮你做晨间巡检、夜间跑测试、依赖安全审计或生成每周进展摘要。",
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                Spacer(Modifier.height(2.dp))
                KettuButton(
                    text = tr(isZh, "New routine", "新建定时任务"),
                    icon = KettuIcon.Plus,
                    enabled = canCreate,
                    onClick = onCreate,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }

        KettuSectionHeader(
            title = tr(isZh, "Start from a template", "从常用模板快速开始"),
            modifier = Modifier.padding(horizontal = 0.dp),
        )

        ROUTINE_EXAMPLES.forEach { tpl ->
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(enabled = canCreate) { onPickExample(tpl) },
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = if (isZh) tpl.titleZh else tpl.titleEn,
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            KettuIconView(KettuIcon.Repeat, size = 12.dp, tint = colors.ink3)
                            Text(
                                text = if (isZh) tpl.scheduleZh else tpl.scheduleEn,
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                        Text(
                            text = if (isZh) tpl.promptZh else tpl.promptEn,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    KettuButton(
                        text = tr(isZh, "Use", "使用"),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = canCreate,
                        onClick = { onPickExample(tpl) },
                    )
                }
            }
        }
        Spacer(Modifier.height(64.dp))
    }
}

/** Initial loading skeleton list animated on the shared 30 fps clock in graphicsLayer. */
@Composable
private fun RoutineSkeletonList() {
    val colors = Palette.colors
    val timeMsState = remember30FpsTimeMsState(active = true)
    val pulseLayer = Modifier.graphicsLayer {
        val raw = quantizedPingPongPhase(elapsedMs = timeMsState.value, halfPeriodMs = 900L)
        alpha = 0.35f + 0.43f * raw
    }
    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        repeat(4) {
            KettuCard(modifier = Modifier.fillMaxWidth()) {
                Row(
                    modifier = pulseLayer,
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle),
                    )
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(0.55f)
                                .height(14.dp)
                                .clip(RoundedCornerShape(4.dp))
                                .background(colors.subtle),
                        )
                        Box(
                            modifier = Modifier
                                .fillMaxWidth(0.85f)
                                .height(11.dp)
                                .clip(RoundedCornerShape(4.dp))
                                .background(colors.subtle),
                        )
                    }
                    Box(
                        modifier = Modifier
                            .size(40.dp, 22.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .background(colors.subtle),
                    )
                }
            }
        }
    }
}

// ============================================================================
// 2. Routine 详情与原地编辑 + 分页运行记录页
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun RoutineDetailScreen(
    app: AppModel,
    host: HostModel,
    routineId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val isZh = remember(langVersion) { KettuStrings.isChinese() }
    val colors = Palette.colors
    val hState by host.state.collectAsState()
    val hostOnline = hState.linkVisual == HostLinkVisual.Online
    val scope = rememberCoroutineScope()
    val autoSave = remember(host.id, routineId) {
        RoutineDetailAutoSaveCoordinator(
            host = host,
            routineId = routineId,
            uiScope = scope,
            fallbackErrorMessage = {
                tr(KettuStrings.isChinese(), "Failed to save routine", "保存修改失败")
            },
        )
    }
    val formState by autoSave.state.collectAsState()
    val routine = formState.routine
    var hostTimeZone by remember(host.id) { mutableStateOf<String?>(null) }
    var loading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }

    // 分页运行记录状态
    var runs by remember { mutableStateOf<List<RoutineRun>>(emptyList()) }
    var olderCursor by remember { mutableStateOf<Double?>(null) }
    var loadingRuns by remember { mutableStateOf(false) }
    var loadingMoreRuns by remember { mutableStateOf(false) }

    // In-place editable form state managed by RoutineDetailAutoSaveCoordinator
    val editName = formState.editName
    val editPrompt = formState.editPrompt
    val editEnabled = formState.editEnabled
    val editSchedule = formState.editSchedule
    val editProjectPath = formState.editProjectPath
    val editAgentId = formState.editAgentId
    val editOptions = formState.editOptions
    val editScope = formState.editScope
    val editTimeLimit = formState.editTimeLimit
    val saving = formState.saving

    // 按钮执行状态与弹窗控制
    var runningNow by remember { mutableStateOf(false) }
    var cancellingRunId by remember { mutableStateOf<String?>(null) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showProjectPicker by remember { mutableStateOf(false) }
    var showAgentPicker by remember { mutableStateOf(false) }
    var nowMs by remember { mutableStateOf(System.currentTimeMillis().toDouble()) }

    LaunchedEffect(Unit) {
        while (true) {
            delay(15_000L)
            nowMs = System.currentTimeMillis().toDouble()
        }
    }

    var reloading by remember { mutableStateOf(false) }

    suspend fun loadRunsPreservingOlder() {
        loadingRuns = true
        runCatching { host.client.runs(routineId) }
            .onSuccess { page ->
                if (runs.isEmpty()) {
                    runs = page.runs
                    olderCursor = page.older
                } else {
                    val freshIds = page.runs.map { it.id }.toSet()
                    val tail = runs.filterNot { it.id in freshIds }
                    runs = page.runs + tail
                    if (tail.isEmpty()) {
                        olderCursor = page.older
                    }
                }
            }
        loadingRuns = false
    }

    suspend fun reloadRoutineAndRuns() {
        if (!host.isOnline) return
        reloading = true
        runCatching { host.client.routines() }
            .onSuccess { list ->
                hostTimeZone = list.timeZone
                val found = list.routines.firstOrNull { it.id == routineId }
                if (found != null) {
                    autoSave.onRoutineSnapshot(found)
                } else {
                    autoSave.markDeleted()
                    loadError = tr(isZh, "Routine no longer exists", "该定时任务已不存在")
                }
            }
            .onFailure { err ->
                if (autoSave.state.value.routine == null) {
                    loadError = err.message ?: tr(isZh, "Failed to load routine", "加载定时任务失败")
                }
            }
        loadRunsPreservingOlder()
        reloading = false
    }

    LaunchedEffect(autoSave, hostOnline) {
        autoSave.onOnlineChanged(hostOnline)
    }

    // Flush any pending text edits on HostModel's persistent scope when leaving the screen
    DisposableEffect(autoSave) {
        onDispose { autoSave.flushOnDispose() }
    }

    // Initial load: clear unread badge, fetch routine metadata and first page of runs
    LaunchedEffect(host.id, routineId) {
        loading = true
        loadError = null
        launch { runCatching { host.client.markSeen(routineId) } }

        val listResult = runCatching { host.client.routines() }
        listResult.onSuccess { list ->
            hostTimeZone = list.timeZone
            val found = list.routines.firstOrNull { it.id == routineId }
            if (found != null) {
                autoSave.onRoutineSnapshot(found, forceSyncForm = true)
            } else {
                autoSave.markDeleted()
                loadError = tr(isZh, "Routine no longer exists", "该定时任务已不存在")
            }
        }.onFailure { err ->
            loadError = err.message ?: tr(isZh, "Failed to load routine", "加载定时任务失败")
        }
        loading = false

        loadRunsPreservingOlder()
    }

    // Live host events sync detail & runs
    LaunchedEffect(host.id, routineId) {
        host.channel.events.collect { ev ->
            when (ev.name) {
                "routine.changed" -> {
                    val updated = ev.payload.obj("routine")?.let {
                        runCatching { KettuJson.decodeFromJsonElement<Routine>(it) }.getOrNull()
                    } ?: return@collect
                    if (updated.id == routineId) {
                        autoSave.onRoutineSnapshot(updated)
                    }
                }
                "routine.removed" -> {
                    if (ev.payload.str("routineId") == routineId) {
                        autoSave.markDeleted()
                        app.showToast(tr(isZh, "Routine was deleted", "定时任务已被删除"))
                        onBack()
                    }
                }
                "routine.run" -> {
                    val run = ev.payload.obj("run")?.let {
                        runCatching { KettuJson.decodeFromJsonElement<RoutineRun>(it) }.getOrNull()
                    } ?: return@collect
                    if (run.routineId == routineId) {
                        val next = runs.toMutableList()
                        val idx = next.indexOfFirst { it.id == run.id }
                        if (idx >= 0) next[idx] = run else next.add(0, run)
                        runs = next
                        autoSave.updateRoutineRunMeta { r ->
                            if (run.status.isActive) {
                                r.copy(activeRun = run)
                            } else {
                                r.copy(
                                    activeRun = if (r.activeRun?.id == run.id) null else r.activeRun,
                                    lastRun = run,
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        // Seamless top bar extending through the status bar
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onBack),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(KettuIcon.Back, size = 18.dp, tint = colors.ink)
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = routine?.name?.ifBlank { KettuStrings.t("Routine") }
                            ?: KettuStrings.t("Routine"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = hState.name,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (saving) {
                            DotMatrix(size = 10.dp, color = colors.control, animated = true)
                        }
                    }
                }

                // Reload routine and runs
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(enabled = host.isOnline && !reloading) {
                            scope.launch { reloadRoutineAndRuns() }
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    if (reloading) {
                        DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                    } else {
                        KettuIconView(KettuIcon.Refresh, size = 16.dp, tint = colors.ink2)
                    }
                }

                // Run now button
                KettuButton(
                    text = if (runningNow) KettuStrings.t("Starting…") else KettuStrings.t("Run now"),
                    icon = KettuIcon.Play,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = host.isOnline && routine != null && !runningNow,
                    onClick = {
                        runningNow = true
                        scope.launch {
                            runCatching { host.client.runNow(routineId) }
                                .onSuccess { newRun ->
                                    val next = runs.toMutableList()
                                    if (next.none { it.id == newRun.id }) next.add(0, newRun)
                                    runs = next
                                    autoSave.updateRoutineRunMeta { it.copy(activeRun = newRun) }
                                    app.showToast(tr(isZh, "Run started", "已触发运行"))
                                }
                                .onFailure { err ->
                                    app.showToast(err.message ?: tr(isZh, "Could not start run", "启动运行失败"))
                                }
                            runningNow = false
                        }
                    },
                )

                // Delete button
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.dangerTint)
                        .clickable(enabled = host.isOnline && routine != null) { showDeleteConfirm = true },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong)
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        }

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    DotMatrix(size = 24.dp, color = colors.fox, animated = true)
                }
            }

            loadError != null && routine == null -> {
                Box(modifier = Modifier.fillMaxSize().padding(24.dp), contentAlignment = Alignment.Center) {
                    KettuCard(modifier = Modifier.fillMaxWidth()) {
                        Column(
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(KettuIcon.AlertCircle, size = 28.dp, tint = colors.dangerStrong)
                            SelectionContainer {
                                Text(text = loadError.orEmpty(), style = KettuType.body, color = colors.ink)
                            }
                            KettuButton(text = tr(isZh, "Go back", "返回"), onClick = onBack)
                        }
                    }
                }
            }

            else -> {
                LazyColumn(
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(top = 12.dp, bottom = 96.dp),
                    verticalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    // 1. 活跃运行或暂停横幅
                    val activeRun = routine?.activeRun?.takeIf { it.status.isActive }
                    if (activeRun != null) {
                        item(key = "active_banner") {
                            KettuCard(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp),
                                backgroundColor = colors.attTint,
                                borderColor = colors.attDot.copy(alpha = 0.30f),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    DotMatrix(size = 16.dp, color = colors.fox)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = when (activeRun.status) {
                                                RunStatus.Waiting -> tr(isZh, "Waiting for your answer", "正在等待你的确认")
                                                RunStatus.Queued -> tr(isZh, "Run queued", "运行排队中")
                                                RunStatus.Starting -> tr(isZh, "Starting agent…", "正在启动 Agent…")
                                                else -> tr(isZh, "Running right now", "正在运行中")
                                            },
                                            style = KettuType.rowTitle,
                                            color = colors.att,
                                        )
                                        activeRun.startedAt?.let { start ->
                                            Text(
                                                text = formatDurationMs(max(0.0, nowMs - hState.phoneTime(start)), isZh),
                                                style = KettuType.facts,
                                                color = colors.ink2,
                                            )
                                        }
                                    }
                                    activeRun.sessionId?.let { sid ->
                                        val currentRoutine = routine
                                        KettuButton(
                                            text = tr(isZh, "Open", "打开"),
                                            style = KettuButtonStyle.Primary,
                                            compact = true,
                                            onClick = {
                                                onNavigate(
                                                    AppRoute.RoutineRun(
                                                        RoutineRunRef(
                                                            hostId = host.id,
                                                            routineId = currentRoutine?.id ?: routineId,
                                                            sessionId = sid,
                                                            routineName = currentRoutine?.name.orEmpty(),
                                                            runTime = activeRun.time,
                                                            level = currentRoutine?.scope?.level ?: PermissionScope.Level.READ,
                                                        ),
                                                    ),
                                                )
                                            },
                                        )
                                    }
                                    KettuButton(
                                        text = tr(isZh, "Stop", "停止"),
                                        style = KettuButtonStyle.Danger,
                                        compact = true,
                                        enabled = host.isOnline && cancellingRunId != activeRun.id,
                                        onClick = {
                                            cancellingRunId = activeRun.id
                                            scope.launch {
                                                runCatching { host.client.cancelRun(activeRun.id) }
                                                    .onSuccess {
                                                        app.showToast(tr(isZh, "Stopping run…", "已发送停止指令"))
                                                    }
                                                    .onFailure { err ->
                                                        app.showToast(err.message ?: tr(isZh, "Failed to stop run", "停止运行失败"))
                                                    }
                                                cancellingRunId = null
                                            }
                                        },
                                    )
                                }
                            }
                        }
                    }

                    // 2. In-place configuration card (auto-saved directly, no bottom Save bar)
                    item(key = "edit_basics") {
                        KettuSectionHeader(title = tr(isZh, "Configuration", "任务配置"))
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                // Enabled switch saves immediately
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .kettuSwitchRow(
                                            checked = editEnabled,
                                            enabled = host.isOnline,
                                            onCheckedChange = { next -> autoSave.updateEnabled(next) },
                                        ),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.SpaceBetween,
                                ) {
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = tr(isZh, "Enabled", "启用定时触发"),
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = if (editEnabled) {
                                                tr(isZh, "Runs automatically on schedule", "将按下方时间表自动运行")
                                            } else {
                                                tr(isZh, "Paused until turned back on", "已停用，仅支持手动立即运行")
                                            },
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    KettuSwitch(
                                        checked = editEnabled,
                                        onCheckedChange = { next ->
                                            autoSave.updateEnabled(next)
                                        },
                                        enabled = host.isOnline,
                                        decorative = true,
                                    )
                                }

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // Name (auto-saves after typing pause)
                                LabeledTextField(
                                    label = KettuStrings.t("Name"),
                                    value = editName,
                                    onValueChange = { autoSave.onNameChanged(it) },
                                    placeholder = tr(isZh, "e.g. Morning triage", "例如：晨间巡检"),
                                    singleLine = true,
                                )

                                // Prompt (auto-saves after typing pause)
                                LabeledTextField(
                                    label = KettuStrings.t("Prompt"),
                                    value = editPrompt,
                                    onValueChange = { autoSave.onPromptChanged(it) },
                                    placeholder = tr(
                                        isZh,
                                        "Describe what the agent should check or do on each run…",
                                        "清晰描述每次运行时 Agent 要检查或执行什么任务…",
                                    ),
                                    singleLine = false,
                                    minHeightDp = 96,
                                )
                            }
                        }
                    }

                    // 3. Schedule editor (auto-saves every valid schedule immediately)
                    item(key = "edit_schedule") {
                        KettuSectionHeader(title = KettuStrings.t("Schedule"))
                        ScheduleEditorCard(
                            schedule = editSchedule,
                            onChange = { nextSchedule ->
                                val nextZone = resolveScheduleEvaluationZone(nextSchedule.timeZone, hostTimeZone)
                                autoSave.updateSchedule(nextSchedule, nowMs, nextZone.zoneId)
                            },
                            nowMs = nowMs,
                            isZh = isZh,
                            hostName = hState.name,
                            hostTimeZone = hostTimeZone,
                            savedSchedule = routine?.schedule,
                            modifier = Modifier.padding(horizontal = 16.dp),
                        )
                    }

                    // 5. 项目、Agent、权限与超时设置
                    item(key = "edit_runtime") {
                        KettuSectionHeader(title = tr(isZh, "Project & Agent", "项目与运行环境"))
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                                // 项目目录行
                                val projDisplay = editProjectPath?.let { path ->
                                    hState.projects.firstOrNull { it.path == path }?.name
                                        ?: path.trimEnd('/', '\\').substringAfterLast('/')
                                } ?: tr(isZh, "No project (general workspace)", "无特定项目（通用工作区）")

                                PickerRow(
                                    label = tr(isZh, "Project", "项目目录"),
                                    value = projDisplay,
                                    leading = {
                                        if (editProjectPath == null) {
                                            KettuIconView(KettuIcon.Globe, size = 18.dp, tint = colors.ink2)
                                        } else {
                                            ProjectIconMark(
                                                icon = hState.projectIcon(editProjectPath),
                                                size = 18.dp,
                                                defaultTint = colors.folder,
                                                iconDefaultTint = colors.iconInk,
                                            )
                                        }
                                    },
                                    onClick = { showProjectPicker = true },
                                )
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // Agent 行
                                val agentObj = hState.agents.firstOrNull { it.id == editAgentId }
                                PickerRow(
                                    label = tr(isZh, "Agent", "执行 Agent"),
                                    value = agentObj?.name ?: editAgentId,
                                    leading = { AgentMark(editAgentId, size = 20.dp) },
                                    onClick = { showAgentPicker = true },
                                )

                                // Model and reasoning-effort options (hiding effort for models in noLevels)
                                val agentEntry = hState.agentOptions.firstOrNull { it.agentId == editAgentId }
                                val agentConfig = agentEntry?.config
                                    ?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
                                val chosenModelVal = agentConfig?.let { cfg ->
                                    (editOptions.firstOrNull { it.id == cfg.id }?.value as? ConfigValue.Text)?.value
                                        ?: (cfg.value as? ConfigValue.Text)?.value
                                }
                                if (agentConfig != null && !agentConfig.choices.isNullOrEmpty()) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(
                                            text = tr(isZh, "Model", "模型"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .horizontalScroll(rememberScrollState()),
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            agentConfig.choices.orEmpty().take(12).forEach { choice ->
                                                FilterChipPill(
                                                    label = hState.formatModelChoiceLabel(editAgentId, choice.value) ?: choice.name,
                                                    selected = choice.value == chosenModelVal,
                                                    onClick = {
                                                        val nextEffort = agentEntry.effortOption(choice.value)
                                                        val thoughtIds = agentEntry.thoughtLevelIds
                                                        val filtered = editOptions.filterNot { opt ->
                                                            opt.id == agentConfig.id || (
                                                                opt.id in thoughtIds &&
                                                                    (nextEffort == null || !nextEffort.takes(opt.value))
                                                                )
                                                        }
                                                        val nextOpts = filtered + RoutineOption(agentConfig.id, ConfigValue.Text(choice.value))
                                                        autoSave.updateOptions(nextOpts)
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }
                                val effortConfig = agentEntry?.effortOption(chosenModelVal)
                                if (effortConfig != null && !effortConfig.choices.isNullOrEmpty()) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                    val chosenEffortVal = (editOptions.firstOrNull { it.id == effortConfig.id }?.value as? ConfigValue.Text)?.value
                                        ?: (effortConfig.value as? ConfigValue.Text)?.value
                                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                        Text(
                                            text = effortConfig.name.ifBlank { tr(isZh, "Effort", "思考强度") },
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .horizontalScroll(rememberScrollState()),
                                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        ) {
                                            effortConfig.choices.orEmpty().forEach { choice ->
                                                FilterChipPill(
                                                    label = choice.name,
                                                    selected = choice.value == chosenEffortVal,
                                                    onClick = {
                                                        val thoughtIds = agentEntry.thoughtLevelIds
                                                        val nextOpts = editOptions.filterNot { it.id in thoughtIds } +
                                                            RoutineOption(effortConfig.id, ConfigValue.Text(choice.value))
                                                        autoSave.updateOptions(nextOpts)
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // Permission scope saves immediately
                                PermissionScopeSelector(
                                    scope = editScope,
                                    onChange = { nextScope ->
                                        autoSave.updateScope(nextScope)
                                    },
                                    isZh = isZh,
                                )

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // Time limit saves immediately
                                TimeLimitSelector(
                                    minutes = editTimeLimit,
                                    onChange = { nextLimit ->
                                        autoSave.updateTimeLimit(nextLimit)
                                    },
                                    isZh = isZh,
                                )
                            }
                        }
                    }

                    // 5. Paginated run history with Reload & Load earlier runs
                    item(key = "runs_header") {
                        KettuSectionHeader(
                            title = tr(isZh, "Run history", "运行记录"),
                            count = runs.size,
                            trailing = {
                                Text(
                                    text = KettuStrings.t("Reload"),
                                    style = KettuType.facts,
                                    color = colors.control,
                                    modifier = Modifier.clickable(enabled = !loadingRuns && !reloading && host.isOnline) {
                                        scope.launch { reloadRoutineAndRuns() }
                                    },
                                )
                            },
                        )
                    }

                    val nextScheduledAt = routine?.takeIf { it.enabled }?.nextRunAt
                    if (nextScheduledAt != null) {
                        item(key = "next_scheduled_run") {
                            KettuCard(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(KettuIcon.Clock, size = 18.dp, tint = colors.control)
                                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        Text(
                                            text = formatFullDateTime(nextScheduledAt, isZh),
                                            style = KettuType.rowTitle,
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = KettuStrings.t("Next · Scheduled"),
                                            style = KettuType.facts,
                                            color = colors.ink3,
                                        )
                                    }
                                    Text(
                                        text = formatRelativeFuture(hState.phoneTime(nextScheduledAt), nowMs, isZh),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }

                    if (loadingRuns && runs.isEmpty()) {
                        item(key = "runs_loading") {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 20.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                DotMatrix(size = 18.dp, color = colors.fox, animated = true)
                            }
                        }
                    } else if (runs.isEmpty()) {
                        item(key = "runs_empty") {
                            KettuCard(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp),
                            ) {
                                Text(
                                    text = tr(
                                        isZh,
                                        "No runs yet. Tap \"Run now\" above to test this routine immediately.",
                                        "暂无运行记录，可点击右上角「立即运行」马上测试执行一次。",
                                    ),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    } else {
                        items(LazyListKeyUtils.deduplicateByKey(runs) { it.id }, key = { "run:${it.id}" }) { run ->
                            RoutineRunRowCard(
                                run = run,
                                nowMs = nowMs,
                                clockOffsetMs = hState.clockOffsetMs,
                                isZh = isZh,
                                stopping = cancellingRunId == run.id,
                                canStop = host.isOnline,
                                onStop = {
                                    cancellingRunId = run.id
                                    scope.launch {
                                        runCatching { host.client.cancelRun(run.id) }
                                            .onSuccess {
                                                app.showToast(tr(isZh, "Stop requested", "已请求停止运行"))
                                            }
                                            .onFailure { err ->
                                                app.showToast(err.message ?: tr(isZh, "Failed to stop run", "停止运行失败"))
                                            }
                                        cancellingRunId = null
                                    }
                                },
                                onOpenSession = { sid ->
                                    val currentRoutine = routine
                                    onNavigate(
                                        AppRoute.RoutineRun(
                                            RoutineRunRef(
                                                hostId = host.id,
                                                routineId = currentRoutine?.id ?: routineId,
                                                sessionId = sid,
                                                routineName = currentRoutine?.name.orEmpty(),
                                                runTime = run.time,
                                                level = currentRoutine?.scope?.level ?: PermissionScope.Level.READ,
                                            ),
                                        ),
                                    )
                                },
                            )
                        }

                        // Load earlier runs pagination button
                        val cursor = olderCursor
                        if (cursor != null) {
                            item(key = "load_older") {
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp),
                                    horizontalArrangement = Arrangement.Center,
                                    verticalAlignment = Alignment.CenterVertically,
                                ) {
                                    if (loadingMoreRuns) {
                                        DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                                        Spacer(Modifier.width(8.dp))
                                    }
                                    KettuButton(
                                        text = if (loadingMoreRuns) {
                                            KettuStrings.t("Loading earlier runs…")
                                        } else {
                                            KettuStrings.t("Load earlier runs")
                                        },
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        enabled = !loadingMoreRuns && host.isOnline,
                                        onClick = {
                                            loadingMoreRuns = true
                                            scope.launch {
                                                runCatching { host.client.runs(routineId, before = cursor) }
                                                    .onSuccess { page ->
                                                        val existingIds = runs.map { it.id }.toSet()
                                                        val more = page.runs.filterNot { it.id in existingIds }
                                                        runs = runs + more
                                                        olderCursor = if (more.isEmpty()) null else page.older
                                                    }
                                                    .onFailure { err ->
                                                        app.showToast(err.message ?: KettuStrings.t("Failed to load"))
                                                    }
                                                loadingMoreRuns = false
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

    // Project picker sheet (auto-saves immediately)
    if (showProjectPicker) {
        ProjectPickerSheet(
            projects = hState.projects,
            selectedPath = editProjectPath,
            isZh = isZh,
            onSelect = { nextPath ->
                showProjectPicker = false
                autoSave.updateProjectPath(nextPath)
            },
            onDismiss = { showProjectPicker = false },
        )
    }

    // Agent picker sheet (auto-saves immediately)
    if (showAgentPicker) {
        AgentPickerSheet(
            agents = hState.agents,
            selectedAgentId = editAgentId,
            isZh = isZh,
            onSelect = { picked ->
                showAgentPicker = false
                autoSave.updateAgent(picked)
            },
            onDismiss = { showAgentPicker = false },
        )
    }

    // Delete confirmation dialog matching desktop/iOS (run sessions are deleted with the routine)
    if (showDeleteConfirm) {
        val current = routine
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete %@?", current?.name?.ifBlank { KettuStrings.t("Routine") } ?: KettuStrings.t("Routine")),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = routineDeleteConfirmationMessage(current?.sessions ?: 0, isZh),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDeleteConfirm = false
                        scope.launch {
                            runCatching { host.client.deleteRoutine(routineId) }
                                .onSuccess {
                                    autoSave.markDeleted()
                                    app.showToast(tr(isZh, "Routine deleted", "已删除定时任务"))
                                    onBack()
                                }
                                .onFailure { err ->
                                    app.showToast(err.message ?: tr(isZh, "Failed to delete routine", "删除失败"))
                                }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }
}

/** 单条运行历史卡片。 */
@Composable
private fun RoutineRunRowCard(
    run: RoutineRun,
    nowMs: Double,
    clockOffsetMs: Long,
    isZh: Boolean,
    stopping: Boolean,
    canStop: Boolean,
    onStop: () -> Unit,
    onOpenSession: (String) -> Unit,
) {
    val colors = Palette.colors
    val startAt = run.startedAt ?: run.scheduledFor
    val durationMs = when {
        run.workingMs > 0.0 -> run.workingMs
        run.startedAt != null && run.endedAt != null -> max(0.0, run.endedAt!! - run.startedAt!!)
        run.status.isActive && run.startedAt != null -> max(0.0, nowMs - clockOffsetMs - run.startedAt!!)
        else -> null
    }
    val triggerLabel = when (val trig = run.trigger) {
        RunTrigger.Manual -> tr(isZh, "Manual", "手动")
        RunTrigger.ScheduleTrigger -> tr(isZh, "Scheduled", "定时")
        RunTrigger.CatchUp -> tr(isZh, "Catch-up", "补跑")
        is RunTrigger.Other -> trig.value
    }

    val shape = RoundedCornerShape(14.dp)
    val clickableMod = if (run.sessionId != null) {
        Modifier.clickable { onOpenSession(run.sessionId!!) }
    } else {
        Modifier
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp)
            .clip(shape)
            .background(colors.card)
            .border(
                0.5.dp,
                if (run.status.isFailed) colors.dangerBorder else colors.line,
                shape,
            )
            .then(clickableMod)
            .padding(14.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            RunStatusMiniTag(status = run.status, isZh = isZh)
            KettuTag(text = triggerLabel, color = colors.ink2, background = colors.subtle)
            Spacer(Modifier.weight(1f))
            if (durationMs != null && durationMs > 0.0) {
                Text(
                    text = formatDurationMs(durationMs, isZh),
                    style = KettuType.code.copy(fontSize = 12.sp),
                    color = colors.ink3,
                )
            }
            if (run.sessionId != null) {
                KettuIconView(KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
            }
        }

        // 开始时间与改动文件/用量摘要
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (startAt != null) {
                Text(
                    text = formatFullDateTime(startAt, isZh),
                    style = KettuType.facts,
                    color = colors.ink2,
                    modifier = Modifier.weight(1f),
                )
            }
            if (run.changedFiles.isNotEmpty()) {
                Text(
                    text = tr(
                        isZh,
                        CountForms.english("%lld {file|files}", run.changedFiles.size),
                        "${run.changedFiles.size} 个文件改动",
                    ),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }

        // Output summary, skipped reason, or error message
        val skippedSummary = if (run.status == RunStatus.Skipped) {
            if (run.reason == "plan_limit") {
                if (run.count > 1) {
                    KettuStrings.tf("Skipped %lld times · Paused near plan limit", run.count)
                } else {
                    KettuStrings.t("Paused near plan limit")
                }
            } else {
                if (run.count > 1) {
                    KettuStrings.tf("Skipped %lld times · The last run was still working", run.count)
                } else {
                    KettuStrings.t("Skipped · The last run was still working")
                }
            }
        } else {
            null
        }
        val errMsg = skippedSummary ?: run.error?.message ?: run.reason?.takeIf { run.status.isFailed }
        if (!errMsg.isNullOrBlank()) {
            SelectionContainer(modifier = Modifier.fillMaxWidth()) {
                Text(
                    text = errMsg,
                    style = KettuType.facts,
                    color = if (run.status.isFailed) colors.danger else colors.ink3,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (run.status.isFailed) colors.dangerTint else colors.subtle)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                )
            }
        } else if (!run.output.isNullOrBlank()) {
            Text(
                text = run.output!!.trim(),
                style = KettuType.facts,
                color = colors.ink2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }

        // 活跃运行底部提供 Stop 与 Open session 按钮
        if (run.status.isActive) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.End,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                run.sessionId?.let { sid ->
                    KettuButton(
                        text = tr(isZh, "Open session", "查看会话"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = { onOpenSession(sid) },
                    )
                    Spacer(Modifier.width(8.dp))
                }
                KettuButton(
                    text = if (stopping) tr(isZh, "Stopping…", "停止中…") else tr(isZh, "Stop", "停止"),
                    icon = KettuIcon.Stop,
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = canStop && !stopping,
                    onClick = onStop,
                )
            }
        }
    }
}

// ============================================================================
// 3. 新建定时任务页（完整 5 档定时选择器 + Next 3 runs 实时预览）
// ============================================================================

@Composable
fun NewRoutineScreen(
    app: AppModel,
    initialHostId: String? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val langVersion = LocalLanguageVersion.current
    val isZh = remember(langVersion) { KettuStrings.isChinese() }
    val colors = Palette.colors
    val appState by app.state.collectAsState()
    val scope = rememberCoroutineScope()

    // 读取可能来自空态示例卡片或复制操作的预填草稿
    val (stagedDraft, stagedHostId) = remember { RoutineDraftTransfer.consume() }
    val hosts = appState.hosts
    val defaultHost = remember(hosts, initialHostId, stagedHostId) {
        val wantedId = stagedHostId ?: initialHostId ?: appState.hostFilter
        hosts.firstOrNull { it.id == wantedId }
            ?: hosts.firstOrNull { it.isOnline }
            ?: hosts.firstOrNull()
    }

    var selectedHostId by remember { mutableStateOf(defaultHost?.id) }
    val selectedHost = hosts.firstOrNull { it.id == selectedHostId } ?: defaultHost
    val hState = selectedHost?.let { host ->
        key(host.id, host.state) { host.state.collectAsState().value }
    }
    val selectedHostOnline = hState?.isRoutineHostOnline() == true

    var name by remember { mutableStateOf(stagedDraft?.name ?: "") }
    var prompt by remember { mutableStateOf(stagedDraft?.prompt ?: "") }
    var projectPath by remember { mutableStateOf(stagedDraft?.projectPath) }
    var agentId by remember {
        mutableStateOf(
            stagedDraft?.agentId
                ?: selectedHost?.state?.value?.agents?.menuAgents()?.firstOrNull()?.id
                ?: "claude-code",
        )
    }
    var options by remember { mutableStateOf(stagedDraft?.options ?: emptyList()) }
    var schedule by remember { mutableStateOf(stagedDraft?.schedule ?: Schedule.STANDARD) }
    var permScope by remember { mutableStateOf(stagedDraft?.scope ?: PermissionScope.STANDARD) }
    var timeLimit by remember { mutableIntStateOf(stagedDraft?.timeLimitMinutes ?: 60) }

    var showHostPicker by remember { mutableStateOf(false) }
    var showProjectPicker by remember { mutableStateOf(false) }
    var showAgentPicker by remember { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    var submitError by remember { mutableStateOf<String?>(null) }
    var nowMs by remember { mutableStateOf(System.currentTimeMillis().toDouble()) }

    LaunchedEffect(Unit) {
        while (true) {
            delay(15_000L)
            nowMs = System.currentTimeMillis().toDouble()
        }
    }

    // 切换主机后若原项目或 Agent 不存在，则平滑校正
    LaunchedEffect(selectedHost?.id, hState?.agents?.size) {
        val agents = hState?.agents?.menuAgents().orEmpty()
        if (agents.isNotEmpty() && agents.none { it.id == agentId }) {
            agentId = agents.first().id
            options = emptyList()
        }
        val projects = hState?.projects.orEmpty()
        if (projectPath != null && projects.none { it.path == projectPath }) {
            projectPath = null
        }
    }

    var hostTimeZone by remember(selectedHost?.id) { mutableStateOf<String?>(null) }

    LaunchedEffect(selectedHost?.id, selectedHostOnline) {
        val target = selectedHost
        if (target == null || !selectedHostOnline) return@LaunchedEffect
        runCatching { target.client.routines().timeZone }
            .onSuccess { hostTimeZone = it }
    }

    val resolvedScheduleZone = remember(schedule.timeZone, hostTimeZone) {
        resolveScheduleEvaluationZone(schedule.timeZone, hostTimeZone)
    }
    val scheduleProblem = remember(schedule, nowMs, resolvedScheduleZone.zoneId) {
        schedule.problem(nowMs, resolvedScheduleZone.zoneId)
    }
    val canSubmit = selectedHost != null &&
        selectedHostOnline &&
        name.trim().isNotEmpty() &&
        prompt.trim().isNotEmpty() &&
        scheduleProblem == null &&
        !creating

    fun createAndOpen() {
        val host = selectedHost ?: return
        if (!canSubmit) return
        creating = true
        submitError = null
        val draft = RoutineDraft(
            name = name.trim(),
            prompt = prompt.trim(),
            agentId = agentId,
            projectPath = projectPath,
            options = options,
            schedule = schedule,
            scope = permScope,
            timeLimitMinutes = timeLimit,
        )
        scope.launch {
            runCatching { host.client.createRoutine(draft) }
                .onSuccess { created ->
                    app.showToast(tr(isZh, "Routine created", "定时任务已创建"))
                    onBack()
                    onNavigate(AppRoute.RoutineDetail(host.id, created.id))
                }
                .onFailure { err ->
                    submitError = err.message ?: tr(isZh, "Failed to create routine", "创建定时任务失败")
                }
            creating = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk),
    ) {
        // Seamless top bar extending under status bar
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onBack),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(KettuIcon.Back, size = 18.dp, tint = colors.ink)
                }
                Text(
                    text = tr(isZh, "New routine", "新建定时任务"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = if (creating) tr(isZh, "Creating…", "创建中…") else tr(isZh, "Create", "创建"),
                    style = KettuButtonStyle.InkFill,
                    compact = true,
                    enabled = canSubmit,
                    onClick = { createAndOpen() },
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        }

        Column(
            modifier = Modifier
                .weight(1f)
                .verticalScroll(rememberScrollState())
                .padding(vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (!submitError.isNullOrBlank()) {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp),
                    backgroundColor = colors.dangerTint,
                    borderColor = colors.dangerBorder,
                ) {
                    SelectionContainer {
                        Text(text = submitError.orEmpty(), style = KettuType.facts, color = colors.danger)
                    }
                }
            }

            // 1. 电脑、项目、Agent
            KettuSectionHeader(title = tr(isZh, "Where to run", "运行环境"))
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                    PickerRow(
                        label = tr(isZh, "Computer", "电脑"),
                        value = hState?.name ?: tr(isZh, "Select a computer", "请选择电脑"),
                        leading = {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                HostSystemIcon(system = hState?.platform, size = 18.dp, tint = colors.ink2)
                                if (hState != null) {
                                    ConnectionStatusDot(hState.linkVisual, size = 6.dp)
                                }
                            }
                        },
                        onClick = { showHostPicker = true },
                    )
                    if (selectedHost != null && !selectedHostOnline) {
                        SelectionContainer {
                            Text(
                                text = tr(isZh, "This computer is offline. Choose an online computer to create a routine.", "当前电脑离线，请切换至在线电脑。"),
                                style = KettuType.facts,
                                color = colors.warning,
                            )
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    val projLabel = projectPath?.let { path ->
                        hState?.projects?.firstOrNull { it.path == path }?.name
                            ?: path.trimEnd('/', '\\').substringAfterLast('/')
                    } ?: tr(isZh, "No project (general workspace)", "无特定项目（通用工作区）")
                    PickerRow(
                        label = tr(isZh, "Project", "项目目录"),
                        value = projLabel,
                        leading = {
                            if (projectPath == null) {
                                KettuIconView(KettuIcon.Globe, size = 18.dp, tint = colors.ink2)
                            } else {
                                ProjectIconMark(
                                    icon = hState?.projectIcon(projectPath),
                                    size = 18.dp,
                                    defaultTint = colors.folder,
                                    iconDefaultTint = colors.iconInk,
                                )
                            }
                        },
                        onClick = { showProjectPicker = true },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    val agentLabel = hState?.agents?.firstOrNull { it.id == agentId }?.name ?: agentId
                    PickerRow(
                        label = tr(isZh, "Agent", "执行 Agent"),
                        value = agentLabel,
                        leading = { AgentMark(agentId, size = 20.dp) },
                        onClick = { showAgentPicker = true },
                    )

                    // Model and reasoning-effort selectors (hiding effort for models in noLevels)
                    val newAgentEntry = hState?.agentOptions?.firstOrNull { it.agentId == agentId }
                    val modelOpt = newAgentEntry?.config
                        ?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
                    val pickedVal = modelOpt?.let { opt ->
                        (options.firstOrNull { it.id == opt.id }?.value as? ConfigValue.Text)?.value
                            ?: (opt.value as? ConfigValue.Text)?.value
                    }
                    if (modelOpt != null && !modelOpt.choices.isNullOrEmpty()) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(text = tr(isZh, "Model", "模型"), style = KettuType.facts, color = colors.ink3)
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                modelOpt.choices.orEmpty().take(12).forEach { c ->
                                    FilterChipPill(
                                        label = hState.formatModelChoiceLabel(agentId, c.value) ?: c.name,
                                        selected = c.value == pickedVal,
                                        onClick = {
                                            val nextEffort = newAgentEntry.effortOption(c.value)
                                            val thoughtIds = newAgentEntry.thoughtLevelIds
                                            options = options.filterNot { opt ->
                                                opt.id == modelOpt.id || (
                                                    opt.id in thoughtIds &&
                                                        (nextEffort == null || !nextEffort.takes(opt.value))
                                                    )
                                            } + RoutineOption(modelOpt.id, ConfigValue.Text(c.value))
                                        },
                                    )
                                }
                            }
                        }
                    }
                    val newEffortOpt = newAgentEntry?.effortOption(pickedVal)
                    if (newEffortOpt != null && !newEffortOpt.choices.isNullOrEmpty()) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        val pickedEffort = (options.firstOrNull { it.id == newEffortOpt.id }?.value as? ConfigValue.Text)?.value
                            ?: (newEffortOpt.value as? ConfigValue.Text)?.value
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            Text(
                                text = newEffortOpt.name.ifBlank { tr(isZh, "Effort", "思考强度") },
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                newEffortOpt.choices.orEmpty().forEach { c ->
                                    FilterChipPill(
                                        label = c.name,
                                        selected = c.value == pickedEffort,
                                        onClick = {
                                            val thoughtIds = newAgentEntry.thoughtLevelIds
                                            options = options.filterNot { it.id in thoughtIds } +
                                                RoutineOption(newEffortOpt.id, ConfigValue.Text(c.value))
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // 2. 名称与 Prompt
            KettuSectionHeader(title = tr(isZh, "Task", "任务内容"))
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    LabeledTextField(
                        label = tr(isZh, "Name", "名称"),
                        value = name,
                        onValueChange = { name = it },
                        placeholder = tr(isZh, "e.g. Morning triage", "例如：晨间巡检"),
                        singleLine = true,
                    )
                    LabeledTextField(
                        label = tr(isZh, "Prompt", "任务指令 (Prompt)"),
                        value = prompt,
                        onValueChange = { prompt = it },
                        placeholder = tr(
                            isZh,
                            "What should the agent do each time this routine runs?",
                            "输入每次定时触发时要交给 Agent 的详细指令…",
                        ),
                        singleLine = false,
                        minHeightDp = 110,
                    )
                }
            }

            // 3. Full 5-kind schedule editor + next runs preview
            KettuSectionHeader(title = KettuStrings.t("Schedule"))
            ScheduleEditorCard(
                schedule = schedule,
                onChange = { schedule = it },
                nowMs = nowMs,
                isZh = isZh,
                hostName = hState?.name,
                hostTimeZone = hostTimeZone,
                modifier = Modifier.padding(horizontal = 16.dp),
            )

            // 4. 权限范围与单次超时上限
            KettuSectionHeader(title = tr(isZh, "Permissions & limits", "权限与运行限制"))
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
            ) {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    PermissionScopeSelector(
                        scope = permScope,
                        onChange = { permScope = it },
                        isZh = isZh,
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    TimeLimitSelector(
                        minutes = timeLimit,
                        onChange = { timeLimit = it },
                        isZh = isZh,
                    )
                }
            }

            // 底部主提交按钮
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 4.dp)
                    .navigationBarsPadding(),
            ) {
                KettuButton(
                    text = if (creating) tr(isZh, "Creating routine…", "正在创建…") else tr(isZh, "Create routine", "创建定时任务"),
                    icon = KettuIcon.Check,
                    style = KettuButtonStyle.InkFill,
                    enabled = canSubmit,
                    onClick = { createAndOpen() },
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }

    if (showHostPicker) {
        HostPickerSheet(
            hosts = hosts,
            selectedHostId = selectedHost?.id,
            isZh = isZh,
            onSelect = { id ->
                selectedHostId = id
                showHostPicker = false
            },
            onDismiss = { showHostPicker = false },
        )
    }

    if (showProjectPicker) {
        ProjectPickerSheet(
            projects = hState?.projects.orEmpty(),
            selectedPath = projectPath,
            isZh = isZh,
            onSelect = { path ->
                projectPath = path
                showProjectPicker = false
            },
            onDismiss = { showProjectPicker = false },
        )
    }

    if (showAgentPicker) {
        AgentPickerSheet(
            agents = hState?.agents.orEmpty(),
            selectedAgentId = agentId,
            isZh = isZh,
            onSelect = { picked ->
                if (picked != agentId) {
                    agentId = picked
                    options = emptyList()
                }
                showAgentPicker = false
            },
            onDismiss = { showAgentPicker = false },
        )
    }
}

// ============================================================================
// 共享表单组件：5 档定时编辑器 + Next 3 runs 预览 + 权限/超时/选择弹窗
// ============================================================================

@Composable
private fun ScheduleEditorCard(
    schedule: Schedule,
    onChange: (Schedule) -> Unit,
    nowMs: Double,
    isZh: Boolean,
    hostName: String? = null,
    hostTimeZone: String? = null,
    savedSchedule: Schedule? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val resolvedZone = remember(schedule.timeZone, hostTimeZone) {
        resolveScheduleEvaluationZone(schedule.timeZone, hostTimeZone)
    }
    val zoneId = resolvedZone.zoneId
    val locale = if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH

    fun inferMode(s: Schedule): ScheduleMode = when (s) {
        is Schedule.Once -> ScheduleMode.ONCE
        is Schedule.Every -> ScheduleMode.INTERVAL
        is Schedule.Weekly -> if (s.days.distinct().size == 7) ScheduleMode.DAILY else ScheduleMode.WEEKLY
        is Schedule.CronExpr -> ScheduleMode.CRON
        is Schedule.Unknown -> ScheduleMode.CRON
    }

    var mode by remember { mutableStateOf(inferMode(schedule)) }

    LaunchedEffect(schedule) {
        val inferred = inferMode(schedule)
        if (!(mode == ScheduleMode.WEEKLY && inferred == ScheduleMode.DAILY)) {
            if (inferred != mode) {
                mode = inferred
            }
        }
    }

    val defaultTomorrow = remember(zoneId) {
        LocalDateTime.now(zoneId).plusDays(1).withHour(9).withMinute(0)
    }
    var onceDateText by remember {
        mutableStateOf(
            (schedule as? Schedule.Once)?.at?.substringBefore('T')
                ?: defaultTomorrow.format(DateTimeFormatter.ISO_LOCAL_DATE),
        )
    }
    var clockHour by remember {
        mutableIntStateOf(
            when (schedule) {
                is Schedule.Weekly -> schedule.time.substringBefore(':').toIntOrNull() ?: 9
                is Schedule.Once -> schedule.at.substringAfter('T', "09:00").substringBefore(':').toIntOrNull() ?: 9
                else -> 9
            },
        )
    }
    var clockMinute by remember {
        mutableIntStateOf(
            when (schedule) {
                is Schedule.Weekly -> schedule.time.substringAfter(':', "00").toIntOrNull() ?: 0
                is Schedule.Once -> schedule.at.substringAfter('T', "09:00").substringAfter(':', "00").toIntOrNull() ?: 0
                else -> 0
            },
        )
    }
    var weeklyDays by remember {
        mutableStateOf(
            (schedule as? Schedule.Weekly)?.days?.toSet()?.takeIf { it.isNotEmpty() }
                ?: setOf(1, 2, 3, 4, 5),
        )
    }
    var intervalMinutes by remember {
        mutableIntStateOf((schedule as? Schedule.Every)?.minutes ?: 60)
    }
    val initialEveryFrom = remember(schedule, zoneId) {
        val fromMs = (schedule as? Schedule.Every)?.from ?: nowMs
        Instant.ofEpochMilli(fromMs.toLong()).atZone(zoneId)
    }
    var everyFromHour by remember { mutableIntStateOf(initialEveryFrom.hour) }
    var everyFromMinute by remember { mutableIntStateOf(initialEveryFrom.minute) }
    var cronText by remember {
        mutableStateOf((schedule as? Schedule.CronExpr)?.expression ?: "0 9 * * 1-5")
    }

    fun formatHHmm(h: Int, m: Int): String = "%02d:%02d".format(Locale.US, h.coerceIn(0, 23), m.coerceIn(0, 59))

    fun everyFromEpochMs(h: Int, m: Int): Double {
        val today = LocalDate.now(zoneId)
        return today.atTime(h.coerceIn(0, 23), m.coerceIn(0, 59))
            .atZone(zoneId)
            .toInstant()
            .toEpochMilli()
            .toDouble()
    }

    fun emitForMode(targetMode: ScheduleMode) {
        val hhmm = formatHHmm(clockHour, clockMinute)
        val explicitTz = schedule.timeZone
        val next: Schedule = when (targetMode) {
            ScheduleMode.ONCE -> Schedule.Once("${onceDateText.trim()}T$hhmm", timeZone = explicitTz)
            ScheduleMode.DAILY -> Schedule.Weekly(days = listOf(0, 1, 2, 3, 4, 5, 6), time = hhmm, timeZone = explicitTz)
            ScheduleMode.WEEKLY -> Schedule.Weekly(days = weeklyDays.sorted(), time = hhmm, timeZone = explicitTz)
            ScheduleMode.INTERVAL -> Schedule.Every(
                minutes = intervalMinutes.coerceIn(Schedule.EVERY_RANGE.first, Schedule.EVERY_RANGE.last),
                from = everyFromEpochMs(everyFromHour, everyFromMinute),
            )
            ScheduleMode.CRON -> Schedule.CronExpr(cronText, timeZone = explicitTz)
        }
        onChange(next)
    }

    val problem = remember(schedule, nowMs, zoneId) { schedule.problem(nowMs, zoneId) }
    val nextThree = remember(schedule, nowMs, zoneId) {
        if (problem == null) schedule.nextThreeRuns(nowMs, zoneId) else emptyList()
    }

    Column(modifier = modifier.fillMaxWidth(), verticalArrangement = Arrangement.spacedBy(8.dp)) {
        KettuCard(modifier = Modifier.fillMaxWidth()) {
            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                // 5-kind segmented control matching iOS ScheduleEditor.Kind
                KettuSegmentedControl(
                    options = listOf(
                        ScheduleMode.ONCE to KettuStrings.t("Once"),
                        ScheduleMode.DAILY to KettuStrings.t("Daily"),
                        ScheduleMode.WEEKLY to KettuStrings.t("Weekly"),
                        ScheduleMode.INTERVAL to KettuStrings.t("Every…"),
                        ScheduleMode.CRON to "Cron",
                    ),
                    selected = mode,
                    onSelect = { m ->
                        mode = m
                        emitForMode(m)
                    },
                    modifier = Modifier.fillMaxWidth(),
                )

                when (mode) {
                    ScheduleMode.ONCE -> {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            LabeledTextField(
                                label = tr(isZh, "Date (YYYY-MM-DD)", "运行日期 (YYYY-MM-DD)"),
                                value = onceDateText,
                                onValueChange = {
                                    onceDateText = it
                                    emitForMode(ScheduleMode.ONCE)
                                },
                                placeholder = "2026-12-15",
                                singleLine = true,
                                monospace = true,
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                                val today = LocalDate.now(zoneId)
                                listOf(
                                    0L to KettuStrings.t("Today"),
                                    1L to tr(isZh, "Tomorrow", "明天"),
                                    7L to tr(isZh, "Next week", "下周今日"),
                                ).forEach { (offset, label) ->
                                    val d = today.plusDays(offset).format(DateTimeFormatter.ISO_LOCAL_DATE)
                                    FilterChipPill(
                                        label = label,
                                        selected = onceDateText == d,
                                        onClick = {
                                            onceDateText = d
                                            emitForMode(ScheduleMode.ONCE)
                                        },
                                    )
                                }
                            }
                            TimeOfDayPicker(
                                hour = clockHour,
                                minute = clockMinute,
                                isZh = isZh,
                                onChange = { h, m ->
                                    clockHour = h
                                    clockMinute = m
                                    emitForMode(ScheduleMode.ONCE)
                                },
                            )
                        }
                    }

                    ScheduleMode.DAILY -> {
                        TimeOfDayPicker(
                            hour = clockHour,
                            minute = clockMinute,
                            isZh = isZh,
                            onChange = { h, m ->
                                clockHour = h
                                clockMinute = m
                                emitForMode(ScheduleMode.DAILY)
                            },
                        )
                    }

                    ScheduleMode.WEEKLY -> {
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            val dayNames = if (isZh) {
                                listOf(1 to "一", 2 to "二", 3 to "三", 4 to "四", 5 to "五", 6 to "六", 0 to "日")
                            } else {
                                listOf(1 to "Mon", 2 to "Tue", 3 to "Wed", 4 to "Thu", 5 to "Fri", 6 to "Sat", 0 to "Sun")
                            }
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                dayNames.forEach { (dayIdx, label) ->
                                    val picked = dayIdx in weeklyDays
                                    val pillShape = RoundedCornerShape(10.dp)
                                    Box(
                                        modifier = Modifier
                                            .weight(1f)
                                            .height(38.dp)
                                            .clip(pillShape)
                                            .background(if (picked) colors.controlTint else colors.subtle)
                                            .then(
                                                if (picked) Modifier.border(1.5.dp, colors.control, pillShape) else Modifier,
                                            )
                                            .clickable {
                                                weeklyDays = if (picked) weeklyDays - dayIdx else weeklyDays + dayIdx
                                                emitForMode(ScheduleMode.WEEKLY)
                                            },
                                        contentAlignment = Alignment.Center,
                                    ) {
                                        Text(
                                            text = label,
                                            style = KettuType.tag.copy(
                                                fontSize = 12.sp,
                                                fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Medium,
                                            ),
                                            color = if (picked) colors.primaryInk else colors.ink3,
                                            maxLines = 1,
                                            softWrap = false,
                                        )
                                    }
                                }
                            }

                            TimeOfDayPicker(
                                hour = clockHour,
                                minute = clockMinute,
                                isZh = isZh,
                                onChange = { h, m ->
                                    clockHour = h
                                    clockMinute = m
                                    emitForMode(ScheduleMode.WEEKLY)
                                },
                            )
                        }
                    }

                    ScheduleMode.INTERVAL -> {
                        // Matches iOS ScheduleEditor.everyChoices + "Counted from" clock row
                        val everyChoices = remember(intervalMinutes) {
                            val standard = listOf(5, 10, 15, 30, 60, 120, 180, 240, 360, 480, 720)
                            if (intervalMinutes in standard) standard else (standard + intervalMinutes).sorted()
                        }
                        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                            Text(
                                text = tr(isZh, "Every", "每隔"),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .horizontalScroll(rememberScrollState()),
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                everyChoices.forEach { mins ->
                                    val label = if (mins >= 60 && mins % 60 == 0) {
                                        val h = mins / 60
                                        if (isZh) "${h}小时" else CountForms.english("%lld {hour|hours}", h)
                                    } else {
                                        if (isZh) "${mins}分钟" else "$mins min"
                                    }
                                    FilterChipPill(
                                        label = label,
                                        selected = intervalMinutes == mins,
                                        onClick = {
                                            intervalMinutes = mins
                                            emitForMode(ScheduleMode.INTERVAL)
                                        },
                                    )
                                }
                            }
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            TimeOfDayPicker(
                                hour = everyFromHour,
                                minute = everyFromMinute,
                                isZh = isZh,
                                label = KettuStrings.t("Counted from"),
                                showPresets = false,
                                onChange = { h, m ->
                                    everyFromHour = h
                                    everyFromMinute = m
                                    emitForMode(ScheduleMode.INTERVAL)
                                },
                            )
                        }
                    }

                    ScheduleMode.CRON -> {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            LabeledTextField(
                                label = KettuStrings.t("Cron expression"),
                                value = cronText,
                                onValueChange = {
                                    cronText = it
                                    emitForMode(ScheduleMode.CRON)
                                },
                                placeholder = "0 9 * * 1-5",
                                singleLine = true,
                                monospace = true,
                            )
                            Text(
                                text = KettuStrings.t("minute hour day month weekday · * any · a-b range · a,b list · */n every n"),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }

                // Validation problem banner
                if (problem != null) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.dangerTint)
                            .border(0.5.dp, colors.dangerBorder, RoundedCornerShape(8.dp))
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(KettuIcon.AlertCircle, size = 15.dp, tint = colors.dangerStrong)
                        SelectionContainer(modifier = Modifier.weight(1f)) {
                            Text(
                                text = describeScheduleProblem(problem, isZh),
                                style = KettuType.facts,
                                color = colors.danger,
                            )
                        }
                    }
                }

                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                // Next three runs (or Runs once) preview
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(KettuIcon.Calendar, size = 14.dp, tint = colors.control)
                        Text(
                            text = if (schedule is Schedule.Once) KettuStrings.t("Runs once") else KettuStrings.t("Next three runs"),
                            style = KettuType.section.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink2,
                        )
                    }
                    if (nextThree.isEmpty()) {
                        Text(
                            text = tr(isZh, "No upcoming runs under this schedule.", "当前计划在未来没有可触发时间。"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    } else {
                        nextThree.forEachIndexed { idx, item ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(colors.subtle)
                                    .padding(horizontal = 10.dp, vertical = 7.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Box(
                                    modifier = Modifier
                                        .size(18.dp)
                                        .clip(CircleShape)
                                        .background(colors.primaryBg),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        text = "${idx + 1}",
                                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.primaryInk,
                                    )
                                }
                                Text(
                                    text = formatFullDateTime(item.at, isZh, zoneId),
                                    style = KettuType.facts,
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = formatRelativeFuture(item.at, nowMs, isZh),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                if (item.shift == ScheduledRun.Shift.GAP) {
                                    KettuTag(text = KettuStrings.t("DST"), color = colors.warning, background = colors.warningTint)
                                }
                            }
                        }
                    }
                }
            }
        }

        // Footnote: timezone note + "Not saved..." note when edited schedule is invalid
        val zoneNote = scheduleZoneFootnote(hostName, resolvedZone)
        val wakeNote = KettuStrings.t("A run missed while the computer sleeps starts when it wakes.")
        Text(
            text = "$zoneNote $wakeNote",
            style = KettuType.facts,
            color = colors.ink3,
            modifier = Modifier.padding(horizontal = 4.dp),
        )
        if (savedSchedule != null && savedSchedule != schedule && problem != null) {
            Text(
                text = KettuStrings.tf(
                    "Not saved. The routine still runs on its last valid schedule: %@",
                    savedSchedule.describe(locale),
                ),
                style = KettuType.facts,
                color = colors.warning,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
    }
}

/** Time-of-day picker with hour/minute steppers and optional quick presets. */
@Composable
private fun TimeOfDayPicker(
    hour: Int,
    minute: Int,
    isZh: Boolean,
    onChange: (Int, Int) -> Unit,
    label: String = KettuStrings.t("Time"),
    showPresets: Boolean = true,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = label,
                style = KettuType.facts,
                color = colors.ink3,
            )
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                StepperIconButton(label = "−", onClick = { onChange((hour + 23) % 24, minute) })
                Text(
                    text = "%02d".format(Locale.US, hour),
                    style = KettuType.mono.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                StepperIconButton(label = "+", onClick = { onChange((hour + 1) % 24, minute) })
                Text(text = ":", style = KettuType.mono, color = colors.ink2)
                StepperIconButton(label = "−", onClick = { onChange(hour, (minute + 55) % 60) })
                Text(
                    text = "%02d".format(Locale.US, minute),
                    style = KettuType.mono.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                StepperIconButton(label = "+", onClick = { onChange(hour, (minute + 5) % 60) })
            }
        }
        if (showPresets) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                listOf(8 to 0, 9 to 0, 12 to 0, 17 to 0, 22 to 0, 2 to 0).forEach { (h, m) ->
                    val presetLabel = "%02d:%02d".format(Locale.US, h, m)
                    FilterChipPill(
                        label = presetLabel,
                        selected = hour == h && minute == m,
                        onClick = { onChange(h, m) },
                    )
                }
            }
        }
    }
}

@Composable
private fun PermissionScopeSelector(
    scope: PermissionScope,
    onChange: (PermissionScope) -> Unit,
    isZh: Boolean,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Text(
            text = tr(isZh, "Permission scope", "运行权限范围"),
            style = KettuType.facts,
            color = colors.ink3,
        )
        KettuSegmentedControl(
            options = listOf(
                PermissionScope.Level.READ to tr(isZh, "Read", "仅读取"),
                PermissionScope.Level.EDIT to tr(isZh, "Edit files", "读写文件"),
                PermissionScope.Level.COMMANDS to tr(isZh, "Commands", "执行命令"),
            ),
            selected = scope.level,
            onSelect = { onChange(scope.copy(level = it)) },
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .kettuSwitchRow(
                    checked = scope.web,
                    onCheckedChange = { onChange(scope.copy(web = it)) },
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = tr(isZh, "Allow web search & fetch", "允许联网检索与抓取"),
                style = KettuType.facts,
                color = colors.ink2,
            )
            KettuSwitch(
                checked = scope.web,
                onCheckedChange = { onChange(scope.copy(web = it)) },
                decorative = true,
            )
        }
    }
}

@Composable
private fun TimeLimitSelector(
    minutes: Int,
    onChange: (Int) -> Unit,
    isZh: Boolean,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(
            text = tr(isZh, "Time limit per run", "单次运行时间上限"),
            style = KettuType.facts,
            color = colors.ink3,
        )
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Routine.TIME_LIMITS.forEach { limit ->
                val label = if (limit >= 60 && limit % 60 == 0) {
                    tr(isZh, "${limit / 60}h", "${limit / 60} 小时")
                } else {
                    tr(isZh, "${limit}m", "$limit 分钟")
                }
                FilterChipPill(
                    label = label,
                    selected = minutes == limit,
                    onClick = { onChange(limit) },
                )
            }
        }
    }
}

// ============================================================================
// 选择弹窗（主机 / 项目 / Agent）与基础 UI 积木
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun HostPickerSheet(
    hosts: List<HostModel>,
    selectedHostId: String?,
    isZh: Boolean,
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = tr(isZh, "Select computer", "选择运行电脑"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
            )
            collectKeyedHostStates(hosts).forEach { (host, hState) ->
                val selected = host.id == selectedHostId
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (selected) colors.selected else Color.Transparent)
                        .clickable { onSelect(host.id) }
                        .padding(horizontal = 10.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HostSystemIcon(system = hState.platform, size = 18.dp, tint = colors.ink2)
                    Text(
                        text = hState.name,
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    ConnectionStatusDot(hState.linkVisual, size = 7.dp)
                    if (selected) {
                        KettuIconView(KettuIcon.Check, size = 16.dp, tint = colors.control)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun ProjectPickerSheet(
    projects: List<Project>,
    selectedPath: String?,
    isZh: Boolean,
    onSelect: (String?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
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
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = tr(isZh, "Select project", "选择项目目录"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
            )
            // 无特定项目选项
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(if (selectedPath == null) colors.selected else Color.Transparent)
                    .clickable { onSelect(null) }
                    .padding(horizontal = 10.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(KettuIcon.Globe, size = 18.dp, tint = colors.ink2)
                Text(
                    text = tr(isZh, "No project (general workspace)", "无特定项目（通用工作区）"),
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                if (selectedPath == null) {
                    KettuIconView(KettuIcon.Check, size = 16.dp, tint = colors.control)
                }
            }
            projects.filterNot { it.missing }.forEach { project ->
                val selected = project.path == selectedPath
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(if (selected) colors.selected else Color.Transparent)
                        .clickable { onSelect(project.path) }
                        .padding(horizontal = 10.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    ProjectIconMark(
                        icon = project.icon,
                        size = 18.dp,
                        defaultTint = colors.folder,
                        iconDefaultTint = colors.iconInk,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(text = project.name, style = KettuType.rowTitle, color = colors.ink)
                        Text(
                            text = project.path,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (selected) {
                        KettuIconView(KettuIcon.Check, size = 16.dp, tint = colors.control)
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun AgentPickerSheet(
    agents: List<AgentStatus>,
    selectedAgentId: String,
    isZh: Boolean,
    onSelect: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val choices = remember(agents) {
        val listed = agents.menuAgents()
        if (listed.isNotEmpty()) listed else agents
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
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = tr(isZh, "Select agent", "选择执行 Agent"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.padding(horizontal = 8.dp, vertical = 6.dp),
            )
            if (choices.isEmpty()) {
                Routine.AGENTS.forEach { fallbackId ->
                    val selected = fallbackId == selectedAgentId
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (selected) colors.selected else Color.Transparent)
                            .clickable { onSelect(fallbackId) }
                            .padding(horizontal = 10.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        AgentMark(fallbackId, size = 22.dp)
                        Text(
                            text = fallbackId,
                            style = KettuType.rowTitle,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        if (selected) KettuIconView(KettuIcon.Check, size = 16.dp, tint = colors.control)
                    }
                }
            } else {
                choices.forEach { agent ->
                    val selected = agent.id == selectedAgentId
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(10.dp))
                            .background(if (selected) colors.selected else Color.Transparent)
                            .clickable { onSelect(agent.id) }
                            .padding(horizontal = 10.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        AgentMark(agent.id, size = 22.dp)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = agent.name, style = KettuType.rowTitle, color = colors.ink)
                            agent.account?.email?.let { email ->
                                Text(text = email, style = KettuType.facts, color = colors.ink3)
                            }
                        }
                        if (selected) {
                            KettuIconView(KettuIcon.Check, size = 16.dp, tint = colors.control)
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}

@Composable
private fun FilterChipPill(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    leading: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(999.dp)
    Row(
        modifier = Modifier
            .clip(shape)
            .background(if (selected) colors.primaryBg else colors.subtle)
            .border(
                0.5.dp,
                if (selected) colors.control.copy(alpha = 0.35f) else colors.line,
                shape,
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        leading?.invoke()
        Text(
            text = label,
            style = KettuType.pill.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium),
            color = if (selected) colors.primaryInk else colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun SheetActionRow(
    icon: KettuIcon,
    label: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
    tint: Color? = null,
) {
    val colors = Palette.colors
    val fg = (tint ?: colors.ink).let { if (enabled) it else it.copy(alpha = 0.42f) }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        KettuIconView(icon, size = 18.dp, tint = fg)
        Text(text = label, style = KettuType.rowTitle, color = fg)
    }
}

@Composable
private fun PickerRow(
    label: String,
    value: String,
    leading: (@Composable () -> Unit)? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(8.dp))
            .clickable(onClick = onClick)
            .padding(vertical = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        leading?.invoke()
        Column(modifier = Modifier.weight(1f)) {
            Text(text = label, style = KettuType.facts, color = colors.ink3)
            Text(
                text = value,
                style = KettuType.rowTitle,
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        KettuIconView(KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
    }
}

@Composable
private fun LabeledTextField(
    label: String,
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    singleLine: Boolean,
    monospace: Boolean = false,
    minHeightDp: Int = 42,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        Text(text = label, style = KettuType.facts, color = colors.ink3)
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = minHeightDp.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(colors.subtle)
                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                .padding(horizontal = 12.dp, vertical = 10.dp),
        ) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    style = if (monospace) KettuType.mono else KettuType.body,
                    color = colors.faint,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = singleLine,
                textStyle = (if (monospace) KettuType.mono else KettuType.body).copy(color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
    }
}

@Composable
private fun StepperIconButton(
    label: String,
    onClick: () -> Unit,
    enabled: Boolean = true,
) {
    val colors = Palette.colors
    Surface(
        modifier = Modifier
            .size(30.dp)
            .clip(RoundedCornerShape(8.dp))
            .clickable(enabled = enabled, onClick = onClick),
        shape = RoundedCornerShape(8.dp),
        color = colors.subtle,
        border = BorderStroke(0.5.dp, colors.line),
    ) {
        Box(contentAlignment = Alignment.Center) {
            Text(
                text = label,
                style = KettuType.button.copy(fontWeight = FontWeight.SemiBold),
                color = if (enabled) colors.ink else colors.disabled,
            )
        }
    }
}

// ============================================================================
// 时间与提示格式化辅助工具
// ============================================================================

private fun tr(isZh: Boolean, en: String, zh: String): String = if (isZh) zh else en

/** Builds the routine deletion confirmation message accurately noting run-session deletion. */
internal fun routineDeleteConfirmationMessage(sessionCount: Int, isZh: Boolean): String = when {
    sessionCount <= 0 -> KettuStrings.t("It has no run sessions.")
    sessionCount == 1 -> if (isZh) "它的 1 个运行的会话会一起删掉。" else "Its 1 run session is deleted with it."
    else -> KettuStrings.tf("Its %lld run sessions are deleted with it.", sessionCount)
}

private fun describeScheduleProblem(problem: ScheduleProblem, isZh: Boolean): String = when (val r = problem.reason) {
    ScheduleProblem.Reason.Past -> tr(isZh, "Choose a date and time in the future.", "请选择未来的日期和时间。")
    ScheduleProblem.Reason.Empty -> tr(isZh, "Pick at least one day of the week.", "请至少选择一周中的一天。")
    ScheduleProblem.Reason.Frequent -> tr(isZh, "Runs must be at least 5 minutes apart.", "两次运行间隔不能短于 5 分钟。")
    ScheduleProblem.Reason.Never -> tr(isZh, "This schedule never triggers.", "该定时规则不会触发任何运行。")
    is ScheduleProblem.Reason.Range -> tr(
        isZh,
        "${r.value} must be between ${r.min} and ${r.max}.",
        "${r.value} 需在 ${r.min} 到 ${r.max} 之间。",
    )
    is ScheduleProblem.Reason.Format -> tr(
        isZh,
        "Invalid schedule (${r.detail}).",
        "定时格式无效（${r.detail}）。",
    )
}

private fun formatDurationMs(ms: Double, isZh: Boolean): String {
    val totalSec = max(0L, (ms / 1000.0).roundToLong())
    val hours = totalSec / 3600L
    val mins = (totalSec % 3600L) / 60L
    val secs = totalSec % 60L
    return when {
        hours > 0L -> if (isZh) "${hours}小时${mins}分" else "${hours}h ${mins}m"
        mins > 0L -> if (isZh) "${mins}分${secs}秒" else "${mins}m ${secs}s"
        else -> if (isZh) "${secs}秒" else "${secs}s"
    }
}

private fun formatRelativeTime(atMs: Double, nowMs: Double, isZh: Boolean): String {
    val diffSec = ((nowMs - atMs) / 1000.0).roundToLong()
    val absSec = abs(diffSec)
    val mins = absSec / 60L
    val hours = absSec / 3600L
    val days = absSec / 86_400L
    return when {
        absSec < 45L -> tr(isZh, "just now", "刚刚")
        mins < 60L -> if (isZh) "${mins}分钟前" else "${mins}m ago"
        hours < 24L -> if (isZh) "${hours}小时前" else "${hours}h ago"
        days < 7L -> if (isZh) "${days}天前" else "${days}d ago"
        else -> formatShortDateTime(atMs, nowMs, isZh)
    }
}

private fun formatRelativeFuture(atMs: Double, nowMs: Double, isZh: Boolean): String {
    val diffSec = max(0L, ((atMs - nowMs) / 1000.0).roundToLong())
    val mins = diffSec / 60L
    val hours = diffSec / 3600L
    val days = diffSec / 86_400L
    return when {
        mins < 1L -> tr(isZh, "in <1m", "即将")
        mins < 60L -> if (isZh) "${mins}分钟后" else "in ${mins}m"
        hours < 24L -> if (isZh) "${hours}小时后" else "in ${hours}h"
        else -> if (isZh) "${days}天后" else "in ${days}d"
    }
}

private fun formatShortDateTime(atMs: Double, nowMs: Double, isZh: Boolean): String {
    val zone = ZoneId.systemDefault()
    val target = Instant.ofEpochMilli(atMs.toLong()).atZone(zone)
    val today = Instant.ofEpochMilli(nowMs.toLong()).atZone(zone).toLocalDate()
    val timeStr = target.format(DateTimeFormatter.ofPattern("HH:mm"))
    return when (target.toLocalDate()) {
        today -> if (isZh) "今天 $timeStr" else "Today $timeStr"
        today.plusDays(1) -> if (isZh) "明天 $timeStr" else "Tomorrow $timeStr"
        else -> {
            val pattern = if (isZh) "M月d日 HH:mm" else "MMM d, HH:mm"
            target.format(DateTimeFormatter.ofPattern(pattern, if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH))
        }
    }
}

internal fun scheduleZoneFootnote(
    hostName: String?,
    resolvedZone: ResolvedScheduleZone,
): String = when (resolvedZone.source) {
    ScheduleZoneSource.SCHEDULE -> KettuStrings.tf("In %@ time zone.", resolvedZone.zoneId.id)
    ScheduleZoneSource.HOST -> if (!hostName.isNullOrBlank()) {
        KettuStrings.tf("In %@’s time zone (%@).", hostName, resolvedZone.zoneId.id)
    } else {
        KettuStrings.tf("In %@ time zone.", resolvedZone.zoneId.id)
    }
    ScheduleZoneSource.PHONE_FALLBACK -> if (!hostName.isNullOrBlank()) {
        KettuStrings.tf(
            "Preview uses this phone's time zone (%@); %@ didn't report its time zone.",
            resolvedZone.zoneId.id,
            hostName,
        )
    } else {
        KettuStrings.tf("Preview uses this phone's time zone (%@).", resolvedZone.zoneId.id)
    }
}

private fun formatFullDateTime(
    atMs: Double,
    isZh: Boolean,
    zone: ZoneId = ZoneId.systemDefault(),
): String {
    val target = Instant.ofEpochMilli(atMs.toLong()).atZone(zone)
    val pattern = if (isZh) "M月d日 E HH:mm" else "EEE, MMM d · HH:mm"
    return target.format(DateTimeFormatter.ofPattern(pattern, if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH))
}
