package cn.sparkon.tutti.ui.routines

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
import androidx.compose.foundation.layout.statusBarsPadding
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
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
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
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.serialization.json.decodeFromJsonElement
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RoutineRunRef
import cn.sparkon.tutti.app.SessionRef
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
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LocalTopBarOverlayPadding
import cn.sparkon.tutti.ui.common.LocalTopBarScrollReporter
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.quantizedPingPongPhase
import cn.sparkon.tutti.ui.common.remember30FpsTimeMsState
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
import sh.kettu.kit.model.ScheduledRun
import sh.kettu.kit.model.menuAgents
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
private data class HostRoutinesSnapshot(
    val list: RoutineList = RoutineList(),
    val loading: Boolean = false,
    val loaded: Boolean = false,
    val error: String? = null,
)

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
    var refreshing by remember { mutableStateOf(false) }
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

    suspend fun loadHost(host: HostModel) {
        if (!host.isOnline) {
            val prev = snapshots[host.id]
            snapshots[host.id] = (prev ?: HostRoutinesSnapshot()).copy(loading = false)
            return
        }
        snapshots[host.id] = (snapshots[host.id] ?: HostRoutinesSnapshot()).copy(loading = true, error = null)
        runCatching { host.client.routines() }
            .onSuccess { list ->
                snapshots[host.id] = HostRoutinesSnapshot(list = list, loading = false, loaded = true, error = null)
            }
            .onFailure { err ->
                snapshots[host.id] = (snapshots[host.id] ?: HostRoutinesSnapshot()).copy(
                    loading = false,
                    loaded = true,
                    error = err.message ?: tr(isZh, "Failed to load routines", "加载定时任务失败"),
                )
            }
    }

    suspend fun reloadAll(hostsToLoad: List<HostModel>) {
        refreshing = true
        coroutineScope {
            hostsToLoad.map { h -> async { loadHost(h) } }.awaitAll()
        }
        refreshing = false
    }

    // 目标主机列表或在线状态变化时拉取数据
    val onlineKey = targetHosts.joinToString(",") { "${it.id}:${it.isOnline}" }
    LaunchedEffect(onlineKey) {
        reloadAll(targetHosts)
    }

    // 订阅每台目标主机的实时 Routine 推送事件（routine.changed / routine.removed / routine.run）
    targetHosts.forEach { host ->
        LaunchedEffect(host.id) {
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

    // 汇总状态判断
    val totalRoutines = targetHosts.sumOf { snapshots[it.id]?.list?.routines?.size ?: 0 }
    val anyOnline = targetHosts.any { it.isOnline }
    val anyLoadingInitial = targetHosts.any {
        val snap = snapshots[it.id]
        it.isOnline && (snap == null || (snap.loading && !snap.loaded))
    }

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

    val headerBlock: @Composable () -> Unit = {
        Column(modifier = Modifier.fillMaxWidth()) {
            // Top page header row
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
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
                        val hName = allHosts.firstOrNull { it.id == effectiveHostId }?.state?.collectAsState()?.value?.name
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

                // Create button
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
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            if (hostIdFilter == null && allHosts.size > 1) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(colors.app)
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    FilterChipPill(
                        label = tr(isZh, "All computers", "全部电脑"),
                        selected = appState.hostFilter == null,
                        onClick = { app.setHostFilter(null) },
                    )
                    allHosts.forEach { host ->
                        val hState by host.state.collectAsState()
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
            .background(colors.desk)
            .then(if (onBack != null) Modifier.statusBarsPadding() else Modifier),
    ) {
        if (onBack != null || !showingList) {
            if (topBarOverlayPad > 0.dp && !showingEmpty) {
                Spacer(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(topBarOverlayPad)
                        .background(colors.app),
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
                                    .height(topBarOverlayPad)
                                    .background(colors.app),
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
                            val preferredHost = targetHosts.firstOrNull { it.isOnline } ?: targetHosts.firstOrNull()
                            val defaultAgent = preferredHost?.state?.value?.agents?.menuAgents()?.firstOrNull()?.id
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
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(
                        top = if (onBack == null) topBarOverlayPad else 12.dp,
                        bottom = 112.dp,
                    ),
                    verticalArrangement = Arrangement.spacedBy(14.dp),
                ) {
                    if (onBack == null) {
                        item(key = "routines_tab_header", contentType = "routines_tab_header") {
                            headerBlock()
                        }
                    }
                    // 按电脑分组展示所有定时任务（每台电脑内将启用的任务置顶、停用/已完成排在后面）
                    targetHosts.forEach { host ->
                        val snap = snapshots[host.id]
                        val list = snap?.list?.routines.orEmpty()
                        val ordered = Routine.on(list) + Routine.off(list)
                        val showGroup = ordered.isNotEmpty() || snap?.error != null || snap?.list?.problem != null || !host.isOnline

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

                            if (!host.isOnline && ordered.isEmpty()) {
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
                                items = ordered,
                                key = { r -> "${host.id}:${r.id}" },
                                contentType = { "routine_row_card" },
                            ) { routine ->
                                RoutineRowCard(
                                    host = host,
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
                    enabled = host.isOnline,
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
                    enabled = host.isOnline,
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
                    enabled = host.isOnline,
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

    // 删除确认弹窗
    val delPair = deleteTarget
    if (delPair != null) {
        val (host, routine) = delPair
        val hostName by host.state.collectSliceAsState { it.name }
        AlertDialog(
            onDismissRequest = { deleteTarget = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = tr(isZh, "Delete routine?", "删除定时任务？"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = tr(
                        isZh,
                        "\"${routine.name}\" will stop running and be removed from $hostName. Past sessions remain intact.",
                        "「${routine.name}」将停止运行并从 $hostName 移除，历史已生成的会话不会被删除。",
                    ),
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
                    Text(tr(isZh, "Delete", "删除"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { deleteTarget = null }) {
                    Text(tr(isZh, "Cancel", "取消"), color = colors.ink2)
                }
            },
        )
    }
}

/** 单条定时任务卡片行。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun RoutineRowCard(
    host: HostModel,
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
    val hState by host.state.collectAsState()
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
                        connected = host.isOnline,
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
                enabled = host.isOnline && !switchBusy,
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
            val elapsed = st.since?.let { formatDurationMs(max(0.0, nowMs - it), isZh) }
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
    val scope = rememberCoroutineScope()

    var routine by remember { mutableStateOf<Routine?>(null) }
    var loading by remember { mutableStateOf(true) }
    var loadError by remember { mutableStateOf<String?>(null) }

    // 分页运行记录状态
    var runs by remember { mutableStateOf<List<RoutineRun>>(emptyList()) }
    var olderCursor by remember { mutableStateOf<Double?>(null) }
    var loadingRuns by remember { mutableStateOf(false) }
    var loadingMoreRuns by remember { mutableStateOf(false) }

    // 原地编辑表单状态
    var editName by remember { mutableStateOf("") }
    var editPrompt by remember { mutableStateOf("") }
    var editEnabled by remember { mutableStateOf(true) }
    var editSchedule by remember { mutableStateOf<Schedule>(Schedule.STANDARD) }
    var editProjectPath by remember { mutableStateOf<String?>(null) }
    var editAgentId by remember { mutableStateOf("claude-code") }
    var editOptions by remember { mutableStateOf<List<RoutineOption>>(emptyList()) }
    var editScope by remember { mutableStateOf(PermissionScope.STANDARD) }
    var editTimeLimit by remember { mutableIntStateOf(60) }
    var formInitialized by remember { mutableStateOf(false) }

    // 按钮执行状态与弹窗控制
    var runningNow by remember { mutableStateOf(false) }
    var saving by remember { mutableStateOf(false) }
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

    fun syncFormFromRoutine(r: Routine) {
        editName = r.name
        editPrompt = r.prompt
        editEnabled = r.enabled
        editSchedule = r.schedule
        editProjectPath = r.projectPath
        editAgentId = r.agentId
        editOptions = r.options
        editScope = r.scope
        editTimeLimit = r.timeLimitMinutes
        formInitialized = true
    }

    // 检查是否存在未保存修改
    val currentRoutine = routine
    val hasEdits = currentRoutine != null && formInitialized && (
        editName.trim() != currentRoutine.name ||
            editPrompt.trim() != currentRoutine.prompt ||
            editEnabled != currentRoutine.enabled ||
            editSchedule != currentRoutine.schedule ||
            editProjectPath != currentRoutine.projectPath ||
            editAgentId != currentRoutine.agentId ||
            editOptions != currentRoutine.options ||
            editScope != currentRoutine.scope ||
            editTimeLimit != currentRoutine.timeLimitMinutes
        )

    // 首次进入：清未读 + 拉取任务详情 + 拉取运行历史首屏
    LaunchedEffect(host.id, routineId) {
        loading = true
        loadError = null
        // 立刻调用 markSeen 消除未读点
        launch { runCatching { host.client.markSeen(routineId) } }

        val listResult = runCatching { host.client.routines() }
        listResult.onSuccess { list ->
            val found = list.routines.firstOrNull { it.id == routineId }
            if (found != null) {
                routine = found
                syncFormFromRoutine(found)
            } else {
                loadError = tr(isZh, "Routine no longer exists", "该定时任务已不存在")
            }
        }.onFailure { err ->
            loadError = err.message ?: tr(isZh, "Failed to load routine", "加载定时任务失败")
        }
        loading = false

        loadingRuns = true
        runCatching { host.client.runs(routineId) }
            .onSuccess { page ->
                runs = page.runs
                olderCursor = page.older
            }
        loadingRuns = false
    }

    // 实时事件同步详情与运行记录
    LaunchedEffect(host.id, routineId) {
        host.channel.events.collect { ev ->
            when (ev.name) {
                "routine.changed" -> {
                    val updated = ev.payload.obj("routine")?.let {
                        runCatching { KettuJson.decodeFromJsonElement<Routine>(it) }.getOrNull()
                    } ?: return@collect
                    if (updated.id == routineId) {
                        val dirty = hasEdits
                        routine = updated
                        if (!dirty) syncFormFromRoutine(updated)
                    }
                }
                "routine.removed" -> {
                    if (ev.payload.str("routineId") == routineId) {
                        app.showToast(tr(isZh, "Routine was deleted", "定时任务已被删除"))
                        onBack()
                    }
                }
                "routine.run" -> {
                    val run = ev.payload.obj("run")?.let {
                        runCatching { KettuJson.decodeFromJsonElement<RoutineRun>(it) }.getOrNull()
                    } ?: return@collect
                    if (run.routineId == routineId) {
                        // 更新运行历史列表
                        val next = runs.toMutableList()
                        val idx = next.indexOfFirst { it.id == run.id }
                        if (idx >= 0) next[idx] = run else next.add(0, run)
                        runs = next
                        // 同步 routine 上的活跃/上次状态
                        routine = routine?.let { r ->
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

    val scheduleProblem = remember(editSchedule, nowMs) { editSchedule.problem(nowMs) }
    val canSave = hasEdits &&
        host.isOnline &&
        !saving &&
        editName.trim().isNotEmpty() &&
        editPrompt.trim().isNotEmpty() &&
        scheduleProblem == null

    fun saveChanges() {
        val base = routine ?: return
        if (!canSave) return
        val changes = mutableListOf<RoutineChange>()
        if (editName.trim() != base.name) changes.add(RoutineChange.Name(editName.trim()))
        if (editPrompt.trim() != base.prompt) changes.add(RoutineChange.Prompt(editPrompt.trim()))
        if (editEnabled != base.enabled) changes.add(RoutineChange.Enabled(editEnabled))
        if (editSchedule != base.schedule) changes.add(RoutineChange.ScheduleChange(editSchedule))
        if (editProjectPath != base.projectPath) changes.add(RoutineChange.ProjectPath(editProjectPath))
        if (editAgentId != base.agentId) {
            changes.add(RoutineChange.Agent(editAgentId, editOptions))
        } else if (editOptions != base.options) {
            changes.add(RoutineChange.Options(editOptions))
        }
        if (editScope != base.scope) changes.add(RoutineChange.Scope(editScope))
        if (editTimeLimit != base.timeLimitMinutes) changes.add(RoutineChange.TimeLimitMinutes(editTimeLimit))

        if (changes.isEmpty()) return
        saving = true
        scope.launch {
            runCatching { host.client.updateRoutine(routineId, changes) }
                .onSuccess { updated ->
                    routine = updated
                    syncFormFromRoutine(updated)
                    app.showToast(tr(isZh, "Saved changes", "已保存修改"))
                }
                .onFailure { err ->
                    app.showToast(err.message ?: tr(isZh, "Failed to save routine", "保存修改失败"))
                }
            saving = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .statusBarsPadding(),
    ) {
        // 顶部栏：返回 + 名称 + Run now + 删除按钮
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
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
                    text = routine?.name?.ifBlank { tr(isZh, "Routine", "定时任务") }
                        ?: tr(isZh, "Routine", "定时任务"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = hState.name,
                    style = KettuType.facts,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            // Run now 快捷按钮
            KettuButton(
                text = if (runningNow) tr(isZh, "Starting…", "启动中…") else tr(isZh, "Run now", "立即运行"),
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
                                routine = routine?.copy(activeRun = newRun)
                                app.showToast(tr(isZh, "Run started", "已触发运行"))
                            }
                            .onFailure { err ->
                                app.showToast(err.message ?: tr(isZh, "Could not start run", "启动运行失败"))
                            }
                        runningNow = false
                    }
                },
            )

            // 删除按钮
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

        when {
            loading -> {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator(color = colors.control, strokeWidth = 2.5.dp)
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
                                                text = formatDurationMs(max(0.0, nowMs - start), isZh),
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

                    // 2. 保存改动悬浮提示条
                    if (hasEdits) {
                        item(key = "save_bar") {
                            KettuCard(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp),
                                backgroundColor = colors.primaryBg,
                                borderColor = colors.control.copy(alpha = 0.28f),
                            ) {
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                                ) {
                                    Text(
                                        text = tr(isZh, "Unsaved changes", "有未保存的修改"),
                                        style = KettuType.buttonSmall,
                                        color = colors.primaryInk,
                                        modifier = Modifier.weight(1f),
                                    )
                                    KettuButton(
                                        text = tr(isZh, "Reset", "还原"),
                                        style = KettuButtonStyle.Ghost,
                                        compact = true,
                                        onClick = { routine?.let { syncFormFromRoutine(it) } },
                                    )
                                    KettuButton(
                                        text = if (saving) tr(isZh, "Saving…", "保存中…") else tr(isZh, "Save", "保存"),
                                        style = KettuButtonStyle.InkFill,
                                        compact = true,
                                        enabled = canSave,
                                        onClick = { saveChanges() },
                                    )
                                }
                            }
                        }
                    }

                    // 3. 原地编辑表单：基本信息与开关
                    item(key = "edit_basics") {
                        KettuSectionHeader(title = tr(isZh, "Configuration", "任务配置"))
                        KettuCard(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                        ) {
                            Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                                // 启用开关
                                Row(
                                    modifier = Modifier.fillMaxWidth(),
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
                                        onCheckedChange = { editEnabled = it },
                                        enabled = host.isOnline,
                                    )
                                }

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // 名称
                                LabeledTextField(
                                    label = tr(isZh, "Name", "任务名称"),
                                    value = editName,
                                    onValueChange = { editName = it },
                                    placeholder = tr(isZh, "e.g. Morning triage", "例如：晨间巡检"),
                                    singleLine = true,
                                )

                                // Prompt 正文
                                LabeledTextField(
                                    label = tr(isZh, "Prompt", "任务指令 (Prompt)"),
                                    value = editPrompt,
                                    onValueChange = { editPrompt = it },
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

                    // 4. 定时频率编辑器
                    item(key = "edit_schedule") {
                        KettuSectionHeader(title = tr(isZh, "Schedule", "定时计划"))
                        ScheduleEditorCard(
                            schedule = editSchedule,
                            onChange = { editSchedule = it },
                            nowMs = nowMs,
                            isZh = isZh,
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
                                                    label = choice.name,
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
                                                        editOptions = filtered + RoutineOption(agentConfig.id, ConfigValue.Text(choice.value))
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
                                                        editOptions = editOptions.filterNot { it.id in thoughtIds } +
                                                            RoutineOption(effortConfig.id, ConfigValue.Text(choice.value))
                                                    },
                                                )
                                            }
                                        }
                                    }
                                }

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // 权限范围选择
                                PermissionScopeSelector(
                                    scope = editScope,
                                    onChange = { editScope = it },
                                    isZh = isZh,
                                )

                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                                // 超时上限
                                TimeLimitSelector(
                                    minutes = editTimeLimit,
                                    onChange = { editTimeLimit = it },
                                    isZh = isZh,
                                )
                            }
                        }
                    }

                    // 若有未保存改动，底部再放一个主保存按钮便于滚动到底部直接点
                    if (hasEdits) {
                        item(key = "bottom_save_btn") {
                            Box(modifier = Modifier.padding(horizontal = 16.dp)) {
                                KettuButton(
                                    text = if (saving) tr(isZh, "Saving…", "保存中…") else tr(isZh, "Save changes", "保存修改"),
                                    icon = KettuIcon.Check,
                                    style = KettuButtonStyle.InkFill,
                                    enabled = canSave,
                                    onClick = { saveChanges() },
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            }
                        }
                    }

                    // 6. 分页运行记录列表
                    item(key = "runs_header") {
                        KettuSectionHeader(
                            title = tr(isZh, "Run history", "运行记录"),
                            count = runs.size,
                            trailing = {
                                Text(
                                    text = tr(isZh, "Refresh", "刷新"),
                                    style = KettuType.facts,
                                    color = colors.control,
                                    modifier = Modifier.clickable(enabled = !loadingRuns && host.isOnline) {
                                        scope.launch {
                                            loadingRuns = true
                                            runCatching { host.client.runs(routineId) }
                                                .onSuccess { page ->
                                                    runs = page.runs
                                                    olderCursor = page.older
                                                }
                                            loadingRuns = false
                                        }
                                    },
                                )
                            },
                        )
                    }

                    if (loadingRuns && runs.isEmpty()) {
                        item(key = "runs_loading") {
                            Box(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 20.dp),
                                contentAlignment = Alignment.Center,
                            ) {
                                CircularProgressIndicator(
                                    modifier = Modifier.size(20.dp),
                                    strokeWidth = 2.dp,
                                    color = colors.control,
                                )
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
                        items(runs, key = { it.id }) { run ->
                            RoutineRunRowCard(
                                run = run,
                                nowMs = nowMs,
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

                        // 分页加载更早记录
                        val cursor = olderCursor
                        if (cursor != null) {
                            item(key = "load_older") {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 16.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    KettuButton(
                                        text = if (loadingMoreRuns) {
                                            tr(isZh, "Loading…", "加载中…")
                                        } else {
                                            tr(isZh, "Load earlier runs", "加载更早记录")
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
                                                        runs = runs + page.runs.filterNot { it.id in existingIds }
                                                        olderCursor = page.older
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

    // 项目选择 Sheet
    if (showProjectPicker) {
        ProjectPickerSheet(
            projects = hState.projects,
            selectedPath = editProjectPath,
            isZh = isZh,
            onSelect = {
                editProjectPath = it
                showProjectPicker = false
            },
            onDismiss = { showProjectPicker = false },
        )
    }

    // Agent 选择 Sheet
    if (showAgentPicker) {
        AgentPickerSheet(
            agents = hState.agents,
            selectedAgentId = editAgentId,
            isZh = isZh,
            onSelect = { picked ->
                if (picked != editAgentId) {
                    editAgentId = picked
                    editOptions = emptyList()
                }
                showAgentPicker = false
            },
            onDismiss = { showAgentPicker = false },
        )
    }

    // 删除确认弹窗
    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = tr(isZh, "Delete routine?", "删除此定时任务？"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = tr(
                        isZh,
                        "This routine will be permanently deleted. Previously created sessions are kept.",
                        "该定时任务将被移除且不再自动执行，已产生的历史会话仍会保留。",
                    ),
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
                                    app.showToast(tr(isZh, "Routine deleted", "已删除定时任务"))
                                    onBack()
                                }
                                .onFailure { err ->
                                    app.showToast(err.message ?: tr(isZh, "Failed to delete routine", "删除失败"))
                                }
                        }
                    },
                ) {
                    Text(tr(isZh, "Delete", "删除"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(tr(isZh, "Cancel", "取消"), color = colors.ink2)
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
        run.status.isActive && run.startedAt != null -> max(0.0, nowMs - run.startedAt!!)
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
                    text = tr(isZh, "${run.changedFiles.size} files", "${run.changedFiles.size} 个文件改动"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }

        // 输出摘要或错误信息
        val errMsg = run.error?.message ?: run.reason?.takeIf { run.status.isFailed || run.status == RunStatus.Skipped }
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
    val hState = selectedHost?.state?.collectAsState()?.value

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

    val scheduleProblem = remember(schedule, nowMs) { schedule.problem(nowMs) }
    val canSubmit = selectedHost != null &&
        selectedHost.isOnline &&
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
            .background(colors.desk)
            .statusBarsPadding(),
    ) {
        // 顶部栏
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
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
                    if (selectedHost != null && !selectedHost.isOnline) {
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
                                        label = c.name,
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

            // 3. 完整 5 档定时选择器 + Next 3 runs 实时预览
            KettuSectionHeader(title = tr(isZh, "Schedule", "定时计划"))
            ScheduleEditorCard(
                schedule = schedule,
                onChange = { schedule = it },
                nowMs = nowMs,
                isZh = isZh,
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
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val zoneId = remember { ZoneId.systemDefault() }

    // 根据传入的 Schedule 反推初始模式（支持 Daily 作为 Weekly(0..6) 的独立模式展示）
    fun inferMode(s: Schedule): ScheduleMode = when (s) {
        is Schedule.Once -> ScheduleMode.ONCE
        is Schedule.Every -> ScheduleMode.INTERVAL
        is Schedule.Weekly -> if (s.days.distinct().size == 7) ScheduleMode.DAILY else ScheduleMode.WEEKLY
        is Schedule.CronExpr -> ScheduleMode.CRON
        is Schedule.Unknown -> ScheduleMode.CRON
    }

    var mode by remember { mutableStateOf(inferMode(schedule)) }

    // 同步外部切换（例如重置表单时）
    LaunchedEffect(schedule) {
        val inferred = inferMode(schedule)
        if (!(mode == ScheduleMode.WEEKLY && inferred == ScheduleMode.DAILY)) {
            if (inferred != mode) {
                mode = inferred
            }
        }
    }

    // 拆分出编辑子状态（保留上次编辑值方便在不同 Tab 间切换不丢输入）
    val defaultTomorrow = remember {
        LocalDateTime.now().plusDays(1).withHour(9).withMinute(0)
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
    var intervalUseHours by remember {
        mutableStateOf(((schedule as? Schedule.Every)?.minutes ?: 60).let { it >= 60 && it % 60 == 0 })
    }
    var cronText by remember {
        mutableStateOf((schedule as? Schedule.CronExpr)?.expression ?: "0 9 * * 1-5")
    }

    fun formatHHmm(h: Int, m: Int): String = "%02d:%02d".format(Locale.US, h.coerceIn(0, 23), m.coerceIn(0, 59))

    fun emitForMode(targetMode: ScheduleMode) {
        val hhmm = formatHHmm(clockHour, clockMinute)
        val next: Schedule = when (targetMode) {
            ScheduleMode.ONCE -> Schedule.Once("${onceDateText.trim()}T$hhmm")
            ScheduleMode.DAILY -> Schedule.Weekly(days = listOf(0, 1, 2, 3, 4, 5, 6), time = hhmm)
            ScheduleMode.WEEKLY -> Schedule.Weekly(days = weeklyDays.sorted(), time = hhmm)
            ScheduleMode.INTERVAL -> Schedule.Every(
                minutes = intervalMinutes.coerceIn(Schedule.EVERY_RANGE.first, Schedule.EVERY_RANGE.last),
                from = (schedule as? Schedule.Every)?.from ?: nowMs,
            )
            ScheduleMode.CRON -> Schedule.CronExpr(cronText)
        }
        onChange(next)
    }

    val problem = remember(schedule, nowMs) { schedule.problem(nowMs, zoneId) }
    val nextThree = remember(schedule, nowMs) { schedule.nextThreeRuns(nowMs, zoneId) }

    KettuCard(modifier = modifier.fillMaxWidth()) {
        Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
            // 5 档模式胶囊条
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                val modeLabels = listOf(
                    ScheduleMode.ONCE to tr(isZh, "Once", "一次性"),
                    ScheduleMode.DAILY to tr(isZh, "Daily", "每天"),
                    ScheduleMode.WEEKLY to tr(isZh, "Weekly", "每周"),
                    ScheduleMode.INTERVAL to tr(isZh, "Interval", "间隔"),
                    ScheduleMode.CRON to "Cron",
                )
                modeLabels.forEach { (m, label) ->
                    FilterChipPill(
                        label = label,
                        selected = mode == m,
                        onClick = {
                            mode = m
                            emitForMode(m)
                        },
                    )
                }
            }

            // 按模式渲染对应的精细编辑器
            when (mode) {
                ScheduleMode.ONCE -> {
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        // 日期输入 + 快捷（今天 / 明天 / 后天）
                        LabeledTextField(
                            label = tr(isZh, "Date (YYYY-MM-DD)", "运行日期 (YYYY-MM-DD)"),
                            value = onceDateText,
                            onValueChange = {
                                onceDateText = it
                                emitForMode(ScheduleMode.ONCE)
                            },
                            placeholder = "2026-11-26",
                            singleLine = true,
                            monospace = true,
                        )
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            val today = LocalDate.now(zoneId)
                            listOf(
                                0L to tr(isZh, "Today", "今天"),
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
                        // 快捷星期组合
                        Row(horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                            val presets = listOf(
                                setOf(1, 2, 3, 4, 5) to tr(isZh, "Weekdays", "工作日"),
                                setOf(0, 6) to tr(isZh, "Weekends", "周末"),
                                setOf(0, 1, 2, 3, 4, 5, 6) to tr(isZh, "Every day", "每天"),
                            )
                            presets.forEach { (days, label) ->
                                FilterChipPill(
                                    label = label,
                                    selected = weeklyDays == days,
                                    onClick = {
                                        weeklyDays = days
                                        emitForMode(ScheduleMode.WEEKLY)
                                    },
                                )
                            }
                        }

                        // 星期日到星期六 7 天圆形多选胶囊
                        val dayNames = if (isZh) {
                            listOf(1 to "一", 2 to "二", 3 to "三", 4 to "四", 5 to "五", 6 to "六", 0 to "日")
                        } else {
                            listOf(1 to "M", 2 to "T", 3 to "W", 4 to "T", 5 to "F", 6 to "S", 0 to "S")
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            dayNames.forEach { (dayIdx, label) ->
                                val picked = dayIdx in weeklyDays
                                Box(
                                    modifier = Modifier
                                        .size(38.dp)
                                        .clip(CircleShape)
                                        .background(if (picked) colors.control else colors.subtle)
                                        .clickable {
                                            weeklyDays = if (picked) weeklyDays - dayIdx else weeklyDays + dayIdx
                                            emitForMode(ScheduleMode.WEEKLY)
                                        },
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Text(
                                        text = label,
                                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                                        color = if (picked) Color.White else colors.ink2,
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
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        // 分钟 / 小时单位切换
                        KettuSegmentedControl(
                            options = listOf(
                                false to tr(isZh, "Minutes", "按分钟"),
                                true to tr(isZh, "Hours", "按小时"),
                            ),
                            selected = intervalUseHours,
                            onSelect = { useHours ->
                                intervalUseHours = useHours
                                intervalMinutes = if (useHours) {
                                    max(1, (intervalMinutes + 30) / 60).coerceAtMost(12) * 60
                                } else {
                                    intervalMinutes.coerceIn(5, 720)
                                }
                                emitForMode(ScheduleMode.INTERVAL)
                            },
                        )

                        // 步进调节行
                        val displayVal = if (intervalUseHours) (intervalMinutes / 60).coerceIn(1, 12) else intervalMinutes
                        val unitLabel = if (intervalUseHours) tr(isZh, "hours", "小时") else tr(isZh, "minutes", "分钟")
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = tr(isZh, "Every $displayVal $unitLabel", "每隔 $displayVal $unitLabel"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                StepperIconButton(
                                    label = "−",
                                    enabled = if (intervalUseHours) displayVal > 1 else intervalMinutes > 5,
                                    onClick = {
                                        intervalMinutes = if (intervalUseHours) {
                                            ((displayVal - 1).coerceAtLeast(1)) * 60
                                        } else {
                                            (intervalMinutes - 5).coerceAtLeast(5)
                                        }
                                        emitForMode(ScheduleMode.INTERVAL)
                                    },
                                )
                                StepperIconButton(
                                    label = "+",
                                    enabled = if (intervalUseHours) displayVal < 12 else intervalMinutes < 720,
                                    onClick = {
                                        intervalMinutes = if (intervalUseHours) {
                                            ((displayVal + 1).coerceAtMost(12)) * 60
                                        } else {
                                            (intervalMinutes + 5).coerceAtMost(720)
                                        }
                                        emitForMode(ScheduleMode.INTERVAL)
                                    },
                                )
                            }
                        }

                        // 常用步长快捷
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            val quickMinutes = if (intervalUseHours) {
                                listOf(60, 120, 180, 240, 360, 720).map { mins ->
                                    val hrs = mins / 60
                                    mins to if (isZh) "${hrs} 小时" else "${hrs}h"
                                }
                            } else {
                                listOf(5, 15, 30, 45, 60, 90).map { mins ->
                                    mins to if (isZh) "${mins} 分钟" else "${mins}m"
                                }
                            }
                            quickMinutes.forEach { (mins, label) ->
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
                    }
                }

                ScheduleMode.CRON -> {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        LabeledTextField(
                            label = tr(isZh, "Cron expression (5 fields or macro)", "Cron 表达式（五段式或宏）"),
                            value = cronText,
                            onValueChange = {
                                cronText = it
                                emitForMode(ScheduleMode.CRON)
                            },
                            placeholder = "0 9 * * 1-5",
                            singleLine = true,
                            monospace = true,
                        )
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            listOf("0 9 * * 1-5", "*/30 * * * *", "@hourly", "@daily", "@weekly").forEach { expr ->
                                FilterChipPill(
                                    label = expr,
                                    selected = cronText.trim() == expr,
                                    onClick = {
                                        cronText = expr
                                        emitForMode(ScheduleMode.CRON)
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // 校验错误反馈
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

            // 实时「Next 3 runs」接下来三次运行时间预览
            Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(KettuIcon.Calendar, size = 14.dp, tint = colors.control)
                    Text(
                        text = tr(isZh, "Next 3 runs", "接下来 3 次运行预览"),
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
                                text = formatFullDateTime(item.at, isZh),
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
}

/** 时刻选择器（小时/分钟微调 + 常用时刻快捷胶囊）。 */
@Composable
private fun TimeOfDayPicker(
    hour: Int,
    minute: Int,
    isZh: Boolean,
    onChange: (Int, Int) -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.SpaceBetween,
        ) {
            Text(
                text = tr(isZh, "Time", "运行时刻"),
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
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            listOf(8 to 0, 9 to 0, 12 to 0, 17 to 0, 22 to 0, 2 to 0).forEach { (h, m) ->
                val label = "%02d:%02d".format(Locale.US, h, m)
                FilterChipPill(
                    label = label,
                    selected = hour == h && minute == m,
                    onClick = { onChange(h, m) },
                )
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
            modifier = Modifier.fillMaxWidth(),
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
            hosts.forEach { host ->
                val hState by host.state.collectAsState()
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

private fun formatFullDateTime(atMs: Double, isZh: Boolean): String {
    val zone = ZoneId.systemDefault()
    val target = Instant.ofEpochMilli(atMs.toLong()).atZone(zone)
    val pattern = if (isZh) "M月d日 E HH:mm" else "EEE, MMM d · HH:mm"
    return target.format(DateTimeFormatter.ofPattern(pattern, if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH))
}
