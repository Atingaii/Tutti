package cn.sparkon.tutti.ui.home

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.awaitEachGesture
import androidx.compose.foundation.gestures.awaitFirstDown
import androidx.compose.foundation.gestures.scrollBy
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListLayoutInfo
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.Stable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableFloatStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.runtime.withFrameNanos
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.composed
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.CustomAccessibilityAction
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.customActions
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.onClick
import androidx.compose.ui.semantics.onLongClick
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import kotlinx.coroutines.withTimeoutOrNull
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.app.isBotPinned
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuHaptics
import cn.sparkon.tutti.ui.common.LocalSwipeRevealActions
import cn.sparkon.tutti.ui.common.kettuShadow
import cn.sparkon.tutti.ui.common.mergeSwipeAccessibilityActions
import cn.sparkon.tutti.ui.common.quantizedCyclePhase
import cn.sparkon.tutti.ui.common.remember30FpsTimeMsState
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.main.ComputerDot
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.HomePinBotInput
import sh.kettu.kit.model.HomePinNodeInput
import sh.kettu.kit.model.HomePinProjectInput
import sh.kettu.kit.model.HomePinnedSection
import sh.kettu.kit.model.HomeProjectLayout
import sh.kettu.kit.model.HomeProjectSort
import sh.kettu.kit.model.HomeProjectSorter
import sh.kettu.kit.model.HomeProjectStyle
import sh.kettu.kit.model.HomeSequenceOrder
import sh.kettu.kit.model.HostComputerPinnedSection
import sh.kettu.kit.model.computeHomePinPlacement
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService
import kotlin.math.abs

// ============================================================================
// 首页按电脑分组模型、快照计算、H1 分组头、M1 配置菜单与双模式拖拽排序组件
// （1:1 对齐 iOS HomeHostGroups.swift）
// ============================================================================

/** 首页按电脑分组时，单台电脑下整理完毕的展示数据。 */
@Immutable
internal data class HomeHostProjectGroup(
    val host: HostModel,
    val hostState: HostUiState,
    /** 该电脑下「电脑内置顶」的 Bot、项目与会话/需求（多机按电脑分组时位于该电脑最前）。 */
    val computerPinned: HostComputerPinnedSection<HomeBotItem, HomeProject, HomeNode> = HostComputerPinnedSection(),
    /** 当前展示的未置顶项目行（已按排序偏好与空项目开关整理）。 */
    val items: List<HomeProject>,
    /** 因关闭「显示空项目」而被隐藏的空项目数。 */
    val hiddenEmptyCount: Int,
    /** 该电脑下可见非 `No project` 的项目数量（不含已进入顶部置顶区的项目，供组头展示计数）。 */
    val visibleProjectCount: Int,
    /** 该电脑下所有项目累计待审批数量（供折叠态摘要使用）。 */
    val waitingCount: Int,
    /** 该电脑下所有项目累计运行中数量（供折叠态摘要使用）。 */
    val runningCount: Int,
    /** 该电脑下最新活跃时间戳（供按最近活跃排序主机组使用）。 */
    val latestActivity: Double,
) {
    val id: String get() = host.id
}

/** 首页项目区与置顶区的完整计算快照，统一支撑顶部置顶区、按电脑分组、平铺列表与编辑排序。 */
@Immutable
internal data class HomeProjectsSnapshot(
    /** 顶部跨电脑「置顶」分区（空时不显示）。 */
    val pinned: HomePinnedSection<HomeBotItem, HomeProject, HomeNode>,
    /** 未进入置顶区与电脑内置顶区的 Bot（供顶部 Bots 条渲染，计数自动剔除已置顶 Bot）。 */
    val unpinnedBots: List<HomeBotItem>,
    /** 按电脑分组后的列表（多机 + 按电脑分组时渲染）。 */
    val groups: List<HomeHostProjectGroup>,
    /** 平铺或单机视图展示的未置顶项目列表（已应用排序与空项目过滤）。 */
    val flatItems: List<HomeProject>,
    /** 平铺编辑排序时使用的全量跨机未置顶项目列表。 */
    val allFlatEditableItems: List<HomeProject>,
    /** 标题行展示的可见项目数（不含 No project，且剔除已进入置顶区的项目）。 */
    val visibleProjectCount: Int,
    /** 因关闭「显示空项目」而被隐藏的空项目总数。 */
    val hiddenEmptyCount: Int,
    /** 当前视图内所有已展示的项目（含置顶区、电脑内置顶与常规项目，用于展开树状态与活跃计时）。 */
    val allDisplayedItems: List<HomeProject>,
    /** 已提升到置顶区或电脑内置顶区的会话/任务键集合。 */
    val liftedNodeKeys: Set<String> = emptySet(),
) {
    companion object {
        /** 根据当前可见主机与用户展示偏好构建首页完整置顶与项目快照。 */
        fun build(
            hostPairs: List<Pair<HostModel, HostUiState>>,
            several: Boolean,
            layout: HomeProjectLayout,
            sort: HomeProjectSort,
            showEmpty: Boolean,
            flatOrder: List<String>,
            botOrder: List<String> = emptyList(),
            localPinnedBots: Set<String> = emptySet(),
        ): HomeProjectsSnapshot {
            val grouped = several && layout == HomeProjectLayout.COMPUTER

            val rawBotInputs = ArrayList<HomePinBotInput<HomeBotItem>>()
            val rawProjectInputs = ArrayList<HomePinProjectInput<HomeProject>>()
            val rawNodeInputs = ArrayList<HomePinNodeInput<HomeNode>>()
            val pinnedProjectOrderByHost = HashMap<String, List<String>>(hostPairs.size * 2)

            for ((host, state) in hostPairs) {
                pinnedProjectOrderByHost[host.id] = state.noProject?.pinnedProjectOrder.orEmpty()
                for (bot in state.bots) {
                    rawBotInputs.add(
                        HomePinBotInput(
                            hostId = host.id,
                            botId = bot.id,
                            hostPin = state.botPins[bot.id],
                            localPhonePinned = isBotPinned(localPinnedBots, host.id, bot.id),
                            payload = HomeBotItem(host = host, hostState = state, bot = bot),
                        ),
                    )
                }
                for (row in HomeProject.rowsForHost(host, state)) {
                    rawProjectInputs.add(
                        HomePinProjectInput(
                            hostId = host.id,
                            projectKey = row.project?.path ?: ":none",
                            isNoProject = row.project == null,
                            pinnedAt = row.pinnedAt,
                            pinScope = row.pinScope,
                            payload = row,
                        ),
                    )
                }
                for (node in buildHostHomeTree(host, state)) {
                    val session = node.session
                    val task = node.task
                    val pinnedAt = session?.pinnedAt ?: task?.pinnedAt
                    val pinScope = session?.pinScope ?: task?.pinScope
                    rawNodeInputs.add(
                        HomePinNodeInput(
                            hostId = host.id,
                            itemId = node.parentId,
                            isTask = node.isTask,
                            pinnedAt = pinnedAt,
                            pinScope = pinScope,
                            payload = node,
                        ),
                    )
                }
            }

            val placement = computeHomePinPlacement(
                byComputerMulti = grouped,
                bots = rawBotInputs,
                projects = rawProjectInputs,
                nodes = rawNodeInputs,
                pinnedProjectOrderByHost = pinnedProjectOrderByHost,
            )
            val lifted = placement.liftedNodeKeys

            val pinnedClean = HomePinnedSection(
                bots = placement.pinned.bots,
                projects = placement.pinned.projects.map { it.withoutNodes(lifted) },
                nodes = placement.pinned.nodes,
            )

            val orderedUnpinnedBots = HomeBotOrder.ordered(
                items = placement.remainingBots,
                savedOrder = botOrder,
                keyOf = { it.key },
                createdAtOf = { it.bot.createdAt },
            )

            // 1. 组装每台主机的分组模型（电脑内置顶在前，随后未置顶项目按排序偏好整理）
            val rawGroups = ArrayList<HomeHostProjectGroup>(hostPairs.size)
            val allRemainingUnpinnedProjects = ArrayList<HomeProject>()
            for ((host, state) in hostPairs) {
                val rawHostPinned = placement.computerPinnedByHost[host.id] ?: HostComputerPinnedSection()
                val hostPinned = HostComputerPinnedSection(
                    bots = rawHostPinned.bots,
                    projects = rawHostPinned.projects.map { it.withoutNodes(lifted) },
                    nodes = rawHostPinned.nodes,
                )
                val hostUnpinnedRaw = placement.remainingProjectsByHost[host.id].orEmpty()
                    .map { it.withoutNodes(lifted) }
                    // Drop unpinned No project if all of its sessions were lifted into Pinned/computer-pinned.
                    .filterNot { it.project == null && it.nodes.isEmpty() }

                allRemainingUnpinnedProjects.addAll(hostUnpinnedRaw)
                val sortedUnpinned = HomeProjectSorter.sortProjects(
                    items = hostUnpinnedRaw,
                    sort = sort,
                    keepNoProjectFirstInCustom = true,
                    descriptor = { it.sortable },
                )
                val filteredUnpinned = if (showEmpty) sortedUnpinned else sortedUnpinned.filterNot { it.isEmptyProject }
                val hiddenCount = sortedUnpinned.size - filteredUnpinned.size

                val waiting = hostPinned.bots.sumOf { botItem ->
                    val b = botItem.bot
                    if (b.totalWaitingCount > 0 || b.effectiveStatus == BotStatus.NEEDS_YOU) {
                        maxOf(1, b.totalWaitingCount)
                    } else 0
                } +
                    hostPinned.projects.sumOf { it.waitingCount } +
                    hostPinned.nodes.sumOf { if (it.needsYou) maxOf(1, it.requestsCount) else 0 } +
                    hostUnpinnedRaw.sumOf { it.waitingCount }

                val running = hostPinned.bots.count { it.bot.activeCount > 0 || it.bot.effectiveStatus == BotStatus.RUNNING } +
                    hostPinned.projects.sumOf { it.runningCount } +
                    hostPinned.nodes.count { it.group == HomeGroup.Running } +
                    hostUnpinnedRaw.sumOf { it.runningCount }

                val latest = maxOf(
                    hostPinned.projects.maxOfOrNull { it.updatedAt } ?: 0.0,
                    hostPinned.nodes.maxOfOrNull { it.updatedAt } ?: 0.0,
                    hostUnpinnedRaw.maxOfOrNull { it.updatedAt } ?: 0.0,
                )

                val hostVisibleProjects = hostPinned.projects.count { it.project != null } +
                    filteredUnpinned.count { it.project != null }

                rawGroups.add(
                    HomeHostProjectGroup(
                        host = host,
                        hostState = state,
                        computerPinned = hostPinned,
                        items = filteredUnpinned,
                        hiddenEmptyCount = hiddenCount,
                        visibleProjectCount = hostVisibleProjects,
                        waitingCount = waiting,
                        runningCount = running,
                        latestActivity = latest,
                    ),
                )
            }

            val orderedGroups = HomeProjectSorter.sortHosts(
                hosts = rawGroups,
                sort = sort,
                name = { it.hostState.name },
                latestActivity = { it.latestActivity },
            )

            // 2. 组装平铺 / 单机未置顶项目列表（已置顶项目在平铺/单机视角下全部进入顶部置顶区）
            val baseFlatAll = if (several) {
                HomeSequenceOrder.ordered(allRemainingUnpinnedProjects, savedOrder = flatOrder) { it.id }
            } else {
                allRemainingUnpinnedProjects
            }
            val sortedFlatAll = HomeProjectSorter.sortProjects(
                items = baseFlatAll,
                sort = sort,
                keepNoProjectFirstInCustom = true,
                descriptor = { it.sortable },
            )
            val flatVisible = if (showEmpty) sortedFlatAll else sortedFlatAll.filterNot { it.isEmptyProject }
            val hiddenEmpty = sortedFlatAll.size - flatVisible.size

            val displayed = buildList {
                addAll(pinnedClean.projects)
                if (grouped) {
                    orderedGroups.forEach { g ->
                        addAll(g.computerPinned.projects)
                        addAll(g.items)
                    }
                } else {
                    addAll(flatVisible)
                }
            }
            val visibleCount = if (grouped) {
                orderedGroups.sumOf { it.visibleProjectCount }
            } else {
                flatVisible.count { it.project != null }
            }

            return HomeProjectsSnapshot(
                pinned = pinnedClean,
                unpinnedBots = orderedUnpinnedBots,
                groups = orderedGroups,
                flatItems = flatVisible,
                allFlatEditableItems = sortedFlatAll,
                visibleProjectCount = visibleCount,
                hiddenEmptyCount = hiddenEmpty,
                allDisplayedItems = displayed,
                liftedNodeKeys = lifted,
            )
        }
    }
}

/** 主机在 `homeFolds` 中的折叠键，避免与会话/任务 ID 冲突。 */
internal fun homeHostFoldKey(hostId: String): String = "host:$hostId"

/** 首页分组头右侧使用的超简短连接状态文案，防止挤压长电脑名。 */
internal fun HostUiState.compactHeaderConnection(
    regionSnapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
    main: String = Relay.MAIN,
    nowMs: Long = System.currentTimeMillis(),
): String {
    if (needsKettuUpdate) return KettuStrings.t("Update needed")
    if (linkVisual != HostLinkVisual.Online && isActivelyRestartingForUpdate(nowMs)) {
        return KettuStrings.t("Updating…")
    }
    return when (effectiveLinkVisual(nowMs)) {
        HostLinkVisual.Online -> when (val r = reach) {
            is HostReach.Direct -> KettuStrings.t("Local network")
            is HostReach.Relay -> {
                if (RelayDisplay.isOwnRelayRoute(r, this, regionSnapshot, main)) {
                    KettuStrings.t("Your relay")
                } else {
                    val region = RelayDisplay.resolveOfficialRegionNameOrNull(
                        origin = r.origin,
                        snapshot = regionSnapshot,
                        main = main,
                        regionHint = r.region,
                        regionNames = r.regionNames,
                    )
                    if (region != null) {
                        KettuStrings.tf("Official relay · %@", region)
                    } else {
                        KettuStrings.t("Official relay")
                    }
                }
            }
            else -> KettuStrings.t("Online")
        }
        HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
        HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
        HostLinkVisual.Failed -> KettuStrings.t("Can’t connect")
        HostLinkVisual.Offline -> {
            val since = lastOnlineMs ?: disconnectedAtMs
            if (since != null && since > 0L) {
                KettuStrings.tf("Offline · %@", formatShortAgo(since.toDouble(), nowMs))
            } else {
                KettuStrings.t("Offline")
            }
        }
    }
}

// ============================================================================
// 方案 M1：Projects 标题栏与展示配置菜单
// ============================================================================

/** 首页 `Projects` 区域标题栏：项目数、非默认状态轻量胶囊（排序/隐藏空项目）与右侧 M1 配置菜单。 */
@Composable
internal fun HomeProjectsSectionBar(
    count: Int,
    several: Boolean,
    grouped: Boolean,
    style: HomeProjectStyle,
    layout: HomeProjectLayout,
    sort: HomeProjectSort,
    showEmptyProjects: Boolean,
    showBots: Boolean,
    hiddenEmptyCount: Int,
    allCollapsed: Boolean,
    hasCollapsibleSections: Boolean,
    onSelectStyle: (HomeProjectStyle) -> Unit,
    onSelectLayout: (HomeProjectLayout) -> Unit,
    onSelectSort: (HomeProjectSort) -> Unit,
    onToggleShowEmpty: () -> Unit,
    onToggleShowBots: () -> Unit,
    onToggleCollapseAll: () -> Unit,
    onOpenArchived: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(start = 20.dp, end = 12.dp, top = 18.dp, bottom = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .semantics(mergeDescendants = true) { heading() },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = KettuStrings.t("Projects"),
                style = KettuType.section.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink2,
                maxLines = 1,
                softWrap = false,
            )
            Text(
                text = count.toString(),
                style = KettuType.facts.tabular,
                color = colors.faint,
                maxLines = 1,
                softWrap = false,
            )

            if (sort != HomeProjectSort.CUSTOM) {
                HomeDisplayStatusPill(
                    icon = if (sort == HomeProjectSort.RECENT) KettuIcon.Clock else KettuIcon.Sort,
                    text = if (sort == HomeProjectSort.RECENT) KettuStrings.t("Recent") else KettuStrings.t("Name"),
                )
            }
            if (!showEmptyProjects && hiddenEmptyCount > 0) {
                HomeDisplayStatusPill(
                    icon = null,
                    text = KettuStrings.tf("%lld empty hidden", hiddenEmptyCount),
                )
            }
        }

        HomeProjectsDisplayMenu(
            several = several,
            grouped = grouped,
            style = style,
            layout = layout,
            sort = sort,
            showEmptyProjects = showEmptyProjects,
            showBots = showBots,
            allCollapsed = allCollapsed,
            hasCollapsibleSections = hasCollapsibleSections,
            onSelectStyle = onSelectStyle,
            onSelectLayout = onSelectLayout,
            onSelectSort = onSelectSort,
            onToggleShowEmpty = onToggleShowEmpty,
            onToggleShowBots = onToggleShowBots,
            onToggleCollapseAll = onToggleCollapseAll,
            onOpenArchived = onOpenArchived,
        )
    }
}

/** 标题旁展示非默认排序或隐藏空项目提示的紧凑胶囊。 */
@Composable
private fun HomeDisplayStatusPill(
    icon: KettuIcon?,
    text: String,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .clip(CircleShape)
            .background(colors.subtle)
            .padding(horizontal = 7.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (icon != null) {
            KettuIconView(icon = icon, size = 11.dp, tint = colors.ink3)
        }
        Text(
            text = text,
            style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
            color = colors.ink3,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/** 方案 M1 扩展：Projects 标题行右侧的展示配置菜单，承载样式切换、布局分组、排序、空项目显示、批量折叠与编辑顺序。 */
@Composable
internal fun HomeProjectsDisplayMenu(
    several: Boolean,
    grouped: Boolean,
    style: HomeProjectStyle,
    layout: HomeProjectLayout,
    sort: HomeProjectSort,
    showEmptyProjects: Boolean,
    showBots: Boolean,
    allCollapsed: Boolean,
    hasCollapsibleSections: Boolean,
    onSelectStyle: (HomeProjectStyle) -> Unit,
    onSelectLayout: (HomeProjectLayout) -> Unit,
    onSelectSort: (HomeProjectSort) -> Unit,
    onToggleShowEmpty: () -> Unit,
    onToggleShowBots: () -> Unit,
    onToggleCollapseAll: () -> Unit,
    onOpenArchived: () -> Unit,
) {
    val colors = Palette.colors
    var mainMenuOpen by remember { mutableStateOf(false) }
    var mainMenuEverOpened by remember { mutableStateOf(false) }
    var sortMenuOpen by remember { mutableStateOf(false) }
    var sortMenuEverOpened by remember { mutableStateOf(false) }

    val optionsLabel = KettuStrings.t("Project options")
    Box {
        Box(
            modifier = Modifier
                .size(36.dp)
                .clip(CircleShape)
                .semantics { contentDescription = optionsLabel }
                .clickable {
                    mainMenuEverOpened = true
                    mainMenuOpen = true
                },
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.More, size = 17.dp, tint = colors.ink3)
        }

        // 一级展示配置菜单（懒挂载，首次点击前零 DropdownMenu 节点开销）
        if (mainMenuEverOpened || mainMenuOpen) {
            DropdownMenu(
                expanded = mainMenuOpen,
                onDismissRequest = { mainMenuOpen = false },
            ) {
            // 分节 1（单机与多机均常驻）：项目列表 ↔ 展开树样式单选组
            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.t("Project list"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Folder, size = 16.dp, tint = colors.ink) },
                trailingIcon = if (style == HomeProjectStyle.DRILLDOWN) {
                    { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                } else null,
                onClick = {
                    mainMenuOpen = false
                    onSelectStyle(HomeProjectStyle.DRILLDOWN)
                },
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.t("Expandable tree"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.FolderOpen, size = 16.dp, tint = colors.ink) },
                trailingIcon = if (style == HomeProjectStyle.TREE) {
                    { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                } else null,
                onClick = {
                    mainMenuOpen = false
                    onSelectStyle(HomeProjectStyle.TREE)
                },
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            // 分节 2：多台电脑且范围为 All 时提供「按电脑分组 / 平铺列表」
            if (several) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("By computer"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Computer, size = 16.dp, tint = colors.ink) },
                    trailingIcon = if (layout == HomeProjectLayout.COMPUTER) {
                        { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                    } else null,
                    onClick = {
                        mainMenuOpen = false
                        onSelectLayout(HomeProjectLayout.COMPUTER)
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("Flat list"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.List, size = 16.dp, tint = colors.ink) },
                    trailingIcon = if (layout == HomeProjectLayout.FLAT) {
                        { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                    } else null,
                    onClick = {
                        mainMenuOpen = false
                        onSelectLayout(HomeProjectLayout.FLAT)
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            }

            // 分节 3：排序方式、显示空项目、批量折叠/展开
            DropdownMenuItem(
                text = {
                    Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(
                            text = KettuStrings.t("Sort by"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = sortLabel(sort),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Sort, size = 16.dp, tint = colors.ink) },
                trailingIcon = { KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint) },
                onClick = {
                    mainMenuOpen = false
                    sortMenuEverOpened = true
                    sortMenuOpen = true
                },
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.t("Show empty projects"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Eye, size = 16.dp, tint = colors.ink) },
                trailingIcon = if (showEmptyProjects) {
                    { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                } else null,
                onClick = {
                    mainMenuOpen = false
                    onToggleShowEmpty()
                },
            )
            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.t("Show Bots"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Bot, size = 16.dp, tint = colors.ink) },
                trailingIcon = if (showBots) {
                    { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                } else null,
                onClick = {
                    mainMenuOpen = false
                    onToggleShowBots()
                },
            )
            if (hasCollapsibleSections) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = if (allCollapsed) KettuStrings.t("Expand all") else KettuStrings.t("Collapse all"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = {
                        KettuIconView(
                            icon = if (allCollapsed) KettuIcon.Expand else KettuIcon.Shrink,
                            size = 16.dp,
                            tint = colors.ink,
                        )
                    },
                    onClick = {
                        mainMenuOpen = false
                        onToggleCollapseAll()
                    },
                )
            }

            HorizontalDivider(thickness = 0.5.dp, color = colors.line)

            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.t("Archived sessions"),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                onClick = {
                    mainMenuOpen = false
                    onOpenArchived()
                },
            )
            }
        }

        // 二级「排序方式」选择菜单（懒挂载）
        if (sortMenuEverOpened || sortMenuOpen) {
            DropdownMenu(
                expanded = sortMenuOpen,
                onDismissRequest = { sortMenuOpen = false },
            ) {
                listOf(
                    HomeProjectSort.CUSTOM to KettuStrings.t("Custom"),
                    HomeProjectSort.RECENT to KettuStrings.t("Recent activity"),
                    HomeProjectSort.NAME to KettuStrings.t("Name"),
                ).forEach { (option, label) ->
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = label,
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        trailingIcon = if (sort == option) {
                            { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                        } else null,
                        onClick = {
                            sortMenuOpen = false
                            onSelectSort(option)
                        },
                    )
                }
            }
        }
    }
}

private fun sortLabel(sort: HomeProjectSort): String = when (sort) {
    HomeProjectSort.CUSTOM -> KettuStrings.t("Custom")
    HomeProjectSort.RECENT -> KettuStrings.t("Recent activity")
    HomeProjectSort.NAME -> KettuStrings.t("Name")
}

// ============================================================================
// 方案 H1：桌面同款轻主机分组头与组内空态提示
// ============================================================================

internal enum class HomeHostSectionTail {
    COLLAPSED,
    EMPTY_OR_OFFLINE_HINT,
    DRILLDOWN_PROJECT,
}

@Immutable
internal data class HomeHostHeaderSpacingMetrics(
    val outerTopGap: Dp,
    val minRowHeight: Dp,
    val contentTopPadding: Dp,
    val contentBottomPadding: Dp,
)

/**
 * Shared spacing contract for grouped computer sections on Home.
 *
 * Keeping the inter-computer gap outside the header's `heightIn(min = 36.dp)` row prevents the
 * minimum height constraint from absorbing asymmetric top padding on subsequent headers, so
 * visual spacing between computers stays uniform across first/subsequent, collapsed, populated,
 * empty, and offline sections at every font scale.
 */
internal object HomeHostSectionSpacing {
    val SECTION_TOP_GAP: Dp = 10.dp
    val HEADER_MIN_HEIGHT: Dp = 36.dp
    val HEADER_VERTICAL_PADDING: Dp = 9.dp
    val NOTE_TOP_PADDING: Dp = 4.dp
    val NOTE_BOTTOM_PADDING: Dp = 9.dp
    val DRILLDOWN_ROW_VERTICAL_PADDING: Dp = 10.dp

    fun headerMetrics(isFirst: Boolean): HomeHostHeaderSpacingMetrics = HomeHostHeaderSpacingMetrics(
        outerTopGap = if (isFirst) 0.dp else SECTION_TOP_GAP,
        minRowHeight = HEADER_MIN_HEIGHT,
        contentTopPadding = HEADER_VERTICAL_PADDING,
        contentBottomPadding = HEADER_VERTICAL_PADDING,
    )

    fun measureVisualGapDp(
        precedingIsFirst: Boolean,
        precedingTail: HomeHostSectionTail,
        headerTextHeightDp: Float,
    ): Float {
        fun visualVerticalInsets(metrics: HomeHostHeaderSpacingMetrics): Pair<Float, Float> {
            val paddedContentHeight =
                headerTextHeightDp + metrics.contentTopPadding.value + metrics.contentBottomPadding.value
            val rowHeight = maxOf(metrics.minRowHeight.value, paddedContentHeight)
            val extraSlack = ((rowHeight - paddedContentHeight) / 2f).coerceAtLeast(0f)
            return (metrics.contentTopPadding.value + extraSlack) to
                (metrics.contentBottomPadding.value + extraSlack)
        }

        val precedingMetrics = headerMetrics(isFirst = precedingIsFirst)
        val nextMetrics = headerMetrics(isFirst = false)
        val (_, precedingHeaderBottom) = visualVerticalInsets(precedingMetrics)
        val (nextHeaderTop, _) = visualVerticalInsets(nextMetrics)

        val precedingTailBottom = when (precedingTail) {
            HomeHostSectionTail.COLLAPSED -> precedingHeaderBottom
            HomeHostSectionTail.EMPTY_OR_OFFLINE_HINT -> NOTE_BOTTOM_PADDING.value
            HomeHostSectionTail.DRILLDOWN_PROJECT -> DRILLDOWN_ROW_VERTICAL_PADDING.value
        }
        return precedingTailBottom + nextMetrics.outerTopGap.value + nextHeaderTop
    }
}

/** 方案 H1：36dp 紧凑无分隔线主机分组头（系统图标 + 电脑名 + 项目数 + 紧跟名字的折叠箭头 + 右侧状态）。 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun HomeHostSectionHeader(
    group: HomeHostProjectGroup,
    isFirst: Boolean,
    collapsed: Boolean,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String,
    nowMs: Long,
    onToggle: () -> Unit,
    onShowOnlyHost: () -> Unit,
    onOpenSettings: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val kettuHaptics = rememberKettuHaptics()
    val hostState = group.hostState
    val visual = hostState.effectiveLinkVisual(nowMs)
    val offline = visual == HostLinkVisual.Offline
    val online = visual == HostLinkVisual.Online
    var menuOpen by remember(group.id) { mutableStateOf(false) }
    var menuEverOpened by remember(group.id) { mutableStateOf(false) }

    val foldHint = if (collapsed) {
        KettuStrings.t("Double-tap to expand")
    } else {
        KettuStrings.t("Double-tap to collapse")
    }

    val spacing = HomeHostSectionSpacing.headerMetrics(isFirst = isFirst)

    Box(
        modifier = modifier
            .fillMaxWidth()
            .padding(top = spacing.outerTopGap),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = spacing.minRowHeight)
                .combinedClickable(
                    onClick = {
                        kettuHaptics.segmentTick()
                        onToggle()
                    },
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        menuEverOpened = true
                        menuOpen = true
                    },
                )
                .padding(
                    start = 20.dp,
                    end = 20.dp,
                    top = spacing.contentTopPadding,
                    bottom = spacing.contentBottomPadding,
                )
                .semantics(mergeDescendants = true) {
                    stateDescription = foldHint
                },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            // 左侧：OS 图标 + 电脑名 + 项目数 + 紧跟电脑名的折叠箭头
            Row(
                modifier = Modifier.weight(1f),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                HostSystemIcon(
                    system = hostState.platform,
                    size = 13.dp,
                    tint = colors.ink2,
                    modifier = Modifier.alpha(if (offline) 0.48f else 1f),
                )
                Text(
                    text = hostState.name,
                    style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier
                        .weight(1f, fill = false)
                        .alpha(if (offline) 0.48f else 1f),
                )
                Text(
                    text = group.visibleProjectCount.toString(),
                    style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                    color = colors.faint,
                    maxLines = 1,
                    softWrap = false,
                )
                KettuIconView(
                    icon = if (collapsed) KettuIcon.ChevronRight else KettuIcon.ChevronDown,
                    size = 12.dp,
                    tint = colors.faint,
                )
            }

            // 右侧状态摘要：折叠且有待审批优先狐狸橙，其次运行中，其余显示简洁连接态
            when {
                collapsed && group.waitingCount > 0 -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        Box(
                            modifier = Modifier
                                .size(6.5.dp)
                                .clip(CircleShape)
                                .background(colors.att),
                        )
                        Text(
                            text = KettuStrings.tf("%lld waiting", group.waitingCount),
                            style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium).tabular,
                            color = colors.att,
                            maxLines = 1,
                            softWrap = false,
                        )
                    }
                }

                collapsed && group.runningCount > 0 -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        InlineRunDots(live = online, dotSize = 2.8.dp)
                        Text(
                            text = KettuStrings.tf("%d running", group.runningCount),
                            style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium).tabular,
                            color = colors.ink2,
                            maxLines = 1,
                            softWrap = false,
                        )
                    }
                }

                else -> {
                    Row(
                        modifier = Modifier.widthIn(max = 160.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        ComputerDot(hostState = hostState, size = 6.5.dp)
                        Text(
                            text = hostState.compactHeaderConnection(regionSnapshot, relayMain, nowMs),
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = if (hostState.needsKettuUpdate) colors.warning else colors.ink3,
                            maxLines = 1,
                            softWrap = false,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }

        // 长按分组头快捷菜单（懒挂载，未长按前零 DropdownMenu 节点开销）
        if (menuEverOpened || menuOpen) {
            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
            ) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = if (collapsed) {
                                KettuStrings.tf("Expand %@", hostState.name)
                            } else {
                                KettuStrings.tf("Collapse %@", hostState.name)
                            },
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = {
                        KettuIconView(
                            icon = if (collapsed) KettuIcon.Expand else KettuIcon.Shrink,
                            size = 16.dp,
                            tint = colors.ink,
                        )
                    },
                    onClick = {
                        menuOpen = false
                        onToggle()
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.tf("Show only %@", hostState.name),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Filter, size = 16.dp, tint = colors.ink) },
                    onClick = {
                        menuOpen = false
                        onShowOnlyHost()
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("Computer settings"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Settings, size = 16.dp, tint = colors.ink) },
                    onClick = {
                        menuOpen = false
                        onOpenSettings()
                    },
                )
            }
        }
    }
}

/** 折叠态主机分组头内联三点运行指示器（30 fps 纯 Canvas 重绘，对齐 iOS `RunDots`）。 */
@Composable
internal fun InlineRunDots(
    live: Boolean,
    dotSize: Dp = 2.8.dp,
) {
    val colors = Palette.colors
    val timeMsState = remember30FpsTimeMsState(active = live)
    val gap = 2.dp
    val totalWidth = dotSize * 3 + gap * 2

    Canvas(modifier = Modifier.size(width = totalWidth, height = dotSize)) {
        val phase = if (live) {
            quantizedCyclePhase(elapsedMs = timeMsState.value, periodMs = 900L, range = 3f)
        } else {
            0f
        }
        val dPx = dotSize.toPx()
        val gapPx = gap.toPx()
        val radius = dPx / 2f
        val cy = size.height / 2f
        for (i in 0 until 3) {
            val alpha = if (!live) {
                0.5f
            } else {
                val dist = abs(phase - i).let { minOf(it, 3f - it) }
                (1f - (dist / 1.1f).coerceIn(0f, 1f)) * 0.75f + 0.25f
            }
            drawCircle(
                color = if (live) colors.fox.copy(alpha = alpha) else colors.faint.copy(alpha = alpha),
                radius = radius,
                center = Offset(radius + i * (dPx + gapPx), cy),
            )
        }
    }
}

/** 关闭「显示空项目」后某台电脑（或平铺列表）下无活跃项目时的轻提示行，支持一键恢复显示。 */
@Composable
internal fun HomeHostEmptyProjectsNote(
    hiddenCount: Int,
    onShowAll: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(
                start = 20.dp,
                end = 20.dp,
                top = HomeHostSectionSpacing.NOTE_TOP_PADDING,
                bottom = HomeHostSectionSpacing.NOTE_BOTTOM_PADDING,
            ),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = KettuStrings.tf("^[%lld project](inflect: true) with no sessions", hiddenCount),
            style = KettuType.facts.copy(fontSize = 13.5.sp),
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = KettuStrings.t("Show"),
            style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
            color = colors.primaryInk,
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(onClick = onShowAll)
                .padding(horizontal = 6.dp, vertical = 2.dp),
        )
    }
}

/** 某台在线/离线电脑下确实没有任何项目（非空项目过滤）时的轻提示行。 */
@Composable
internal fun HomeHostNoProjectsHint(
    hostState: HostUiState,
    nowMs: Long,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val online = hostState.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
    Text(
        text = if (online) {
            KettuStrings.t("No projects yet")
        } else {
            KettuStrings.tf("%@ is offline", hostState.name)
        },
        style = KettuType.facts.copy(fontSize = 13.5.sp),
        color = colors.faint,
        maxLines = 1,
        overflow = TextOverflow.Ellipsis,
        modifier = modifier
            .fillMaxWidth()
            .padding(
                start = 20.dp,
                end = 20.dp,
                top = HomeHostSectionSpacing.NOTE_TOP_PADDING,
                bottom = HomeHostSectionSpacing.NOTE_BOTTOM_PADDING,
            ),
    )
}

// ============================================================================
// 双模式真手势垂直拖拽排序控制器与编辑态行组件
// ============================================================================

/** Minimal immutable layout slot for a visible item in a vertical reorderable list. */
internal data class VerticalDragItemSlot(
    val key: String,
    val index: Int,
    val offset: Int,
    val size: Int,
) {
    val bottom: Int get() = offset + size
    val center: Float get() = offset + size / 2f
}

/** Immutable snapshot of the list viewport and visible items used for drag-reorder math. */
internal data class VerticalDragLayoutSnapshot(
    val visibleItems: List<VerticalDragItemSlot>,
    val viewportStartOffset: Int,
    val viewportEndOffset: Int,
)

private fun LazyListLayoutInfo.toVerticalDragLayoutSnapshot(): VerticalDragLayoutSnapshot =
    VerticalDragLayoutSnapshot(
        visibleItems = visibleItemsInfo.mapNotNull { info ->
            val key = info.key as? String ?: return@mapNotNull null
            VerticalDragItemSlot(
                key = key,
                index = info.index,
                offset = info.offset,
                size = info.size,
            )
        },
        viewportStartOffset = viewportStartOffset,
        viewportEndOffset = viewportEndOffset,
    )

/**
 * Group-isolated vertical drag-to-reorder state machine for [LazyColumn]:
 * - Supports live in-place reordering within isolated groups (per-host pinned/unpinned buckets or
 *   flat cross-host project lists) inside a single [LazyColumn].
 * - Maintains a local [workingOrder] during the gesture and commits once on release to avoid
 *   mid-drag RPC churn.
 * - Waits for Compose layout to reflect a swap before evaluating further swaps so downward and
 *   upward drags never reverse themselves against stale pre-recomposition [LazyListLayoutInfo].
 * - Supports edge auto-scroll with visual offset compensation near the top and bottom viewport edges.
 */
@Stable
internal class VerticalDragReorderState internal constructor(
    private val layoutSnapshot: () -> VerticalDragLayoutSnapshot,
    private val pinViewport: () -> Unit,
    private val onStartHaptic: () -> Unit,
    private val onSwapHaptic: () -> Unit,
) {
    constructor(
        listState: LazyListState,
        haptics: KettuHaptics,
    ) : this(
        layoutSnapshot = { listState.layoutInfo.toVerticalDragLayoutSnapshot() },
        pinViewport = {
            listState.requestScrollToItem(
                listState.firstVisibleItemIndex,
                listState.firstVisibleItemScrollOffset,
            )
        },
        onStartHaptic = { haptics.threshold() },
        onSwapHaptic = { haptics.segmentTick() },
    )

    /** Currently dragged group identifier (restricts swaps strictly within the group). */
    var activeGroupKey by mutableStateOf<String?>(null)
        private set

    /** Currently dragged LazyColumn item key. */
    var draggingItemKey by mutableStateOf<String?>(null)
        private set

    /** Live visual key order for the active group during an ongoing drag. */
    var workingOrder by mutableStateOf<List<String>?>(null)
        private set

    /** Current vertical translation offset (px) of the dragged row. */
    var dragOffsetY by mutableFloatStateOf(0f)
        private set

    /** Viewport edge auto-scroll velocity (px/frame; negative scrolls up, positive scrolls down). */
    var overscrollVelocity by mutableFloatStateOf(0f)
        private set

    private var initialOrder: List<String> = emptyList()
    private var commitCallback: ((fromIndex: Int, toIndex: Int, initial: List<String>, final: List<String>) -> Unit)? = null
    private var awaitingLayoutSync: Boolean = false
    private var pendingLayoutOffsetShift: Float = 0f

    /** Reorders [items] according to [workingOrder] when [groupKey] is active; returns [items] otherwise. */
    fun <T> orderedForGroup(
        groupKey: String,
        items: List<T>,
        itemKeyOf: (T) -> String,
    ): List<T> {
        if (activeGroupKey != groupKey) return items
        val live = workingOrder ?: return items
        val map = items.associateBy(itemKeyOf)
        val reordered = ArrayList<T>(items.size)
        for (key in live) {
            map[key]?.let { reordered.add(it) }
        }
        // Fallback: append any items that arrived mid-drag so nothing disappears.
        if (reordered.size < items.size) {
            val present = live.toHashSet()
            for (item in items) {
                if (itemKeyOf(item) !in present) reordered.add(item)
            }
        }
        return reordered
    }

    /** Starts a vertical drag-to-reorder gesture for [itemKey] within [groupKey]. */
    fun startDrag(
        groupKey: String,
        itemKey: String,
        groupItemKeys: List<String>,
        onCommit: (fromIndex: Int, toIndex: Int, initial: List<String>, final: List<String>) -> Unit,
    ) {
        if (groupItemKeys.size <= 1 || itemKey !in groupItemKeys) return
        activeGroupKey = groupKey
        draggingItemKey = itemKey
        initialOrder = groupItemKeys
        workingOrder = groupItemKeys
        dragOffsetY = 0f
        overscrollVelocity = 0f
        awaitingLayoutSync = false
        pendingLayoutOffsetShift = 0f
        commitCallback = onCommit
        onStartHaptic()
    }

    /** Applies a pointer vertical drag delta and checks for neighbor midpoint crossing. */
    fun onDragDelta(deltaY: Float, edgeThresholdPx: Float) {
        if (draggingItemKey == null) return
        dragOffsetY += deltaY
        checkSwapAndOverscroll(edgeThresholdPx)
    }

    /** Compensates visual offset after edge auto-scroll consumes [consumedY] px and re-checks swaps. */
    fun onAutoScrolled(consumedY: Float, edgeThresholdPx: Float) {
        if (draggingItemKey == null || consumedY == 0f) return
        dragOffsetY += consumedY
        checkSwapAndOverscroll(edgeThresholdPx)
    }

    /** Re-evaluates pending swaps after Compose finishes laying out a prior swap. */
    fun onFrame(edgeThresholdPx: Float) {
        if (draggingItemKey == null || !awaitingLayoutSync) return
        checkSwapAndOverscroll(edgeThresholdPx)
    }

    /** Ends the active drag session and invokes the commit callback when the item moved. */
    fun endDrag(cancelled: Boolean = false) {
        val draggedKey = draggingItemKey
        val finalList = workingOrder
        val startList = initialOrder
        val commit = commitCallback

        activeGroupKey = null
        draggingItemKey = null
        workingOrder = null
        dragOffsetY = 0f
        overscrollVelocity = 0f
        awaitingLayoutSync = false
        pendingLayoutOffsetShift = 0f
        initialOrder = emptyList()
        commitCallback = null

        if (!cancelled && draggedKey != null && finalList != null && commit != null) {
            val fromIndex = startList.indexOf(draggedKey)
            val toIndex = finalList.indexOf(draggedKey)
            if (fromIndex >= 0 && toIndex >= 0 && fromIndex != toIndex) {
                commit(fromIndex, toIndex, startList, finalList)
            }
        }
    }

    private fun checkSwapAndOverscroll(edgeThresholdPx: Float) {
        val draggedKey = draggingItemKey ?: return
        val order = workingOrder ?: return
        val snapshot = layoutSnapshot()
        val visible = snapshot.visibleItems
        val currentInfo = visible.firstOrNull { it.key == draggedKey }
        if (currentInfo == null) {
            overscrollVelocity = 0f
            return
        }
        val currentIdx = order.indexOf(draggedKey)
        if (currentIdx < 0) return

        val layoutSynced = isLayoutSyncedWithOrder(visible, order)
        if (awaitingLayoutSync) {
            if (!layoutSynced) {
                // Layout still reflects pre-swap slot offsets; keep edge overscroll accurate with
                // the projected post-swap top and wait for Compose to finish laying out the swap.
                val projectedTop = currentInfo.offset + pendingLayoutOffsetShift + dragOffsetY
                updateOverscrollVelocity(
                    draggedTop = projectedTop,
                    draggedBottom = projectedTop + currentInfo.size,
                    viewportStart = snapshot.viewportStartOffset.toFloat(),
                    viewportEnd = snapshot.viewportEndOffset.toFloat(),
                    edgeThresholdPx = edgeThresholdPx,
                )
                return
            }
            awaitingLayoutSync = false
            pendingLayoutOffsetShift = 0f
        } else if (!layoutSynced) {
            return
        }

        val draggedTop = currentInfo.offset + dragOffsetY
        val draggedBottom = draggedTop + currentInfo.size
        val draggedCenter = draggedTop + currentInfo.size / 2f

        // Evaluate at most one swap direction against the current layout pass; checking the
        // opposite direction immediately against stale pre-recomposition offsets would undo a
        // downward swap on the spot.
        val swappedDown = if (currentIdx < order.lastIndex) {
            val nextKey = order[currentIdx + 1]
            val nextInfo = visible.firstOrNull { it.key == nextKey }
            if (nextInfo != null && nextInfo.index > currentInfo.index && draggedCenter > nextInfo.center) {
                val layoutShift = (nextInfo.bottom - currentInfo.bottom).toFloat()
                swapInWorkingOrder(
                    from = currentIdx,
                    to = currentIdx + 1,
                    layoutShift = layoutShift,
                )
                true
            } else {
                false
            }
        } else {
            false
        }

        if (!swappedDown && currentIdx > 0) {
            val prevKey = order[currentIdx - 1]
            val prevInfo = visible.firstOrNull { it.key == prevKey }
            if (prevInfo != null && prevInfo.index < currentInfo.index && draggedCenter < prevInfo.center) {
                val layoutShift = -(currentInfo.offset - prevInfo.offset).toFloat()
                swapInWorkingOrder(
                    from = currentIdx,
                    to = currentIdx - 1,
                    layoutShift = layoutShift,
                )
            }
        }

        updateOverscrollVelocity(
            draggedTop = draggedTop,
            draggedBottom = draggedBottom,
            viewportStart = snapshot.viewportStartOffset.toFloat(),
            viewportEnd = snapshot.viewportEndOffset.toFloat(),
            edgeThresholdPx = edgeThresholdPx,
        )
    }

    private fun isLayoutSyncedWithOrder(
        visible: List<VerticalDragItemSlot>,
        order: List<String>,
    ): Boolean {
        val rankByKey = HashMap<String, Int>(order.size * 2)
        order.forEachIndexed { idx, key -> rankByKey[key] = idx }
        val orderedVisible = if (isSortedByIndex(visible)) visible else visible.sortedBy { it.index }
        var previousRank = -1
        for (slot in orderedVisible) {
            val rank = rankByKey[slot.key] ?: continue
            if (rank <= previousRank) return false
            previousRank = rank
        }
        return true
    }

    private fun isSortedByIndex(slots: List<VerticalDragItemSlot>): Boolean {
        for (i in 1 until slots.size) {
            if (slots[i].index < slots[i - 1].index) return false
        }
        return true
    }

    private fun updateOverscrollVelocity(
        draggedTop: Float,
        draggedBottom: Float,
        viewportStart: Float,
        viewportEnd: Float,
        edgeThresholdPx: Float,
    ) {
        if (edgeThresholdPx <= 0f) {
            overscrollVelocity = 0f
            return
        }
        overscrollVelocity = when {
            draggedTop < viewportStart + edgeThresholdPx -> {
                val ratio = ((viewportStart + edgeThresholdPx - draggedTop) / edgeThresholdPx).coerceIn(0f, 1f)
                -ratio * 18f
            }
            draggedBottom > viewportEnd - edgeThresholdPx -> {
                val ratio = ((draggedBottom - (viewportEnd - edgeThresholdPx)) / edgeThresholdPx).coerceIn(0f, 1f)
                ratio * 18f
            }
            else -> 0f
        }
    }

    private fun swapInWorkingOrder(from: Int, to: Int, layoutShift: Float) {
        val current = workingOrder ?: return
        if (from !in current.indices || to !in current.indices || from == to) return
        val next = current.toMutableList()
        val moved = next.removeAt(from)
        next.add(to, moved)
        workingOrder = next
        dragOffsetY -= layoutShift
        awaitingLayoutSync = true
        pendingLayoutOffsetShift = layoutShift
        // Pin first visible item anchor so swapping row 0 does not jump LazyColumn's scroll position.
        pinViewport()
        onSwapHaptic()
    }
}

/** Creates and drives [VerticalDragReorderState]'s per-frame layout sync and edge auto-scroll loop. */
@Composable
internal fun rememberVerticalDragReorderState(
    listState: LazyListState,
): VerticalDragReorderState {
    val haptics = rememberKettuHaptics()
    val density = LocalDensity.current
    val edgeThresholdPx = remember(density) { with(density) { 68.dp.toPx() } }
    val state = remember(listState, haptics) { VerticalDragReorderState(listState, haptics) }

    LaunchedEffect(state.draggingItemKey) {
        if (state.draggingItemKey == null) return@LaunchedEffect
        while (state.draggingItemKey != null) {
            withFrameNanos { }
            state.onFrame(edgeThresholdPx)
            val speed = state.overscrollVelocity
            if (speed != 0f) {
                val consumed = listState.scrollBy(speed)
                if (consumed != 0f) {
                    state.onAutoScrolled(consumed, edgeThresholdPx)
                }
            }
        }
    }
    return state
}

/**
 * Visual lift & direct in-place hold-and-drag reorder container for Home project rows.
 *
 * - Tap opens/toggles the row.
 * - Moving before the long-press timeout yields to `LazyColumn` scrolling and `SwipeRevealRow`.
 * - Holding without moving past drag threshold opens [onLongPressMenu].
 * - Holding and dragging vertically when [dragEnabled] is true lifts the row and swaps slots live
 *   within [groupKey] via [reorderState], committing on release.
 */
internal fun Modifier.inPlaceHoldDragProject(
    itemKey: String,
    groupKey: String,
    groupItemKeys: List<String>,
    dragEnabled: Boolean,
    reorderState: VerticalDragReorderState,
    onTap: () -> Unit,
    onLongPressMenu: () -> Unit,
    onCommit: (fromIndex: Int, toIndex: Int, initial: List<String>, final: List<String>) -> Unit,
    onAccessibilityStep: ((delta: Int) -> Unit)? = null,
    accessibilityStateDescription: String? = null,
): Modifier = composed {
    val colors = Palette.colors
    val density = LocalDensity.current
    val haptic = LocalHapticFeedback.current
    val edgeThresholdPx = remember(density) { with(density) { 68.dp.toPx() } }
    val latestGroupKey by rememberUpdatedState(groupKey)
    val latestGroupKeys by rememberUpdatedState(groupItemKeys)
    val latestDragEnabled by rememberUpdatedState(dragEnabled)
    val latestOnTap by rememberUpdatedState(onTap)
    val latestOnLongPressMenu by rememberUpdatedState(onLongPressMenu)
    val latestOnCommit by rememberUpdatedState(onCommit)
    val latestOnAccessibilityStep by rememberUpdatedState(onAccessibilityStep)
    val isDragging = reorderState.draggingItemKey == itemKey
    val shape = RoundedCornerShape(12.dp)

    val swipeActions = LocalSwipeRevealActions.current
    val reorderActions = if (dragEnabled && onAccessibilityStep != null && groupItemKeys.size > 1) {
        val currentIdx = groupItemKeys.indexOf(itemKey)
        buildList {
            if (currentIdx > 0) {
                add(
                    CustomAccessibilityAction(KettuStrings.t("Move up")) {
                        latestOnAccessibilityStep?.invoke(-1)
                        true
                    },
                )
            }
            if (currentIdx in 0 until groupItemKeys.lastIndex) {
                add(
                    CustomAccessibilityAction(KettuStrings.t("Move down")) {
                        latestOnAccessibilityStep?.invoke(1)
                        true
                    },
                )
            }
        }
    } else {
        emptyList()
    }
    val mergedActions = mergeSwipeAccessibilityActions(swipeActions, reorderActions)
    val a11yModifier = Modifier.semantics(mergeDescendants = true) {
        if (accessibilityStateDescription != null) {
            stateDescription = accessibilityStateDescription
        }
        onClick {
            latestOnTap()
            true
        }
        onLongClick {
            latestOnLongPressMenu()
            true
        }
        if (mergedActions.isNotEmpty()) {
            customActions = mergedActions
        }
    }

    this
        .zIndex(if (isDragging) 10f else 0f)
        .pointerInput(itemKey) {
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
                            if (!change.isConsumed) {
                                change.consume()
                            }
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
                    latestOnTap()
                    return@awaitEachGesture
                }
                if (movedBeforeLongPress) {
                    return@awaitEachGesture
                }

                // Long-press threshold reached while held stationary.
                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                val canDragNow = latestDragEnabled && latestGroupKeys.size > 1
                if (!canDragNow) {
                    latestOnLongPressMenu()
                    return@awaitEachGesture
                }

                var dragStarted = false
                var accumDy = 0f
                val dragTriggerSlop = touchSlop * 0.7f
                try {
                    while (true) {
                        val event = awaitPointerEvent()
                        val change = event.changes.firstOrNull { it.id == down.id } ?: break
                        if (!change.pressed) {
                            if (dragStarted) {
                                reorderState.endDrag(cancelled = false)
                            } else {
                                latestOnLongPressMenu()
                            }
                            break
                        }
                        val dy = change.position.y - change.previousPosition.y
                        if (!dragStarted) {
                            accumDy += dy
                            if (abs(change.position.y - down.position.y) > dragTriggerSlop) {
                                dragStarted = true
                                change.consume()
                                reorderState.startDrag(
                                    groupKey = latestGroupKey,
                                    itemKey = itemKey,
                                    groupItemKeys = latestGroupKeys,
                                    onCommit = latestOnCommit,
                                )
                                reorderState.onDragDelta(accumDy, edgeThresholdPx)
                            }
                        } else {
                            change.consume()
                            reorderState.onDragDelta(dy, edgeThresholdPx)
                        }
                    }
                } finally {
                    if (dragStarted && reorderState.draggingItemKey == itemKey) {
                        reorderState.endDrag(cancelled = true)
                    }
                }
            }
        }
        .graphicsLayer {
            if (isDragging) {
                translationY = reorderState.dragOffsetY
                scaleX = 1.015f
                scaleY = 1.015f
            }
        }
        .then(
            if (isDragging) {
                Modifier
                    .padding(horizontal = 8.dp)
                    .kettuShadow(
                        elevation = 8.dp,
                        shape = shape,
                        ambientAlphaLight = 0.08f,
                        spotAlphaLight = 0.16f,
                        ambientAlphaDark = 0.30f,
                        spotAlphaDark = 0.50f,
                    )
                    .clip(shape)
                    .background(colors.card)
                    .border(0.5.dp, colors.control.copy(alpha = 0.35f), shape)
            } else {
                Modifier
            },
        )
        .then(a11yModifier)
}
