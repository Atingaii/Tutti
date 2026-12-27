package cn.sparkon.tutti.ui.home

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.compose.ui.zIndex
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.DashedFolderMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.PinMenuDropdownEntry
import cn.sparkon.tutti.ui.common.PinPlacesDropdownMenu
import cn.sparkon.tutti.ui.common.PlanProgressRing
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.subagents.SubagentCountBadge
import cn.sparkon.tutti.ui.swarm.SwarmSidebarMemberRows
import cn.sparkon.tutti.ui.swarm.SwarmUiCoordinator
import sh.kettu.kit.model.HOME_TREE_ROWS_SHOWN
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.ProjectSessionOrder
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.buildPinMenuSpec
import sh.kettu.kit.model.deriveSwarmSidebarMembers
import sh.kettu.kit.model.limitHomeTreeRows

// ============================================================================
// 首页桌面同款展开树组件（B2 方案：纯净单行项目头 + 5 条截断保活子会话 + 底部内联脚标）
// 1:1 严格还原高保真 art_01M95QQKDDQKYJTYXZR0CYSQ77 v2
// ============================================================================

/**
 * 按桌面端 `ProjectSessionOrder` 对单个项目的根会话/任务进行排序（置顶项始终排在最前，其余遵循项目自身排序偏好）。
 */
internal fun orderedHomeTreeNodes(item: HomeProject): List<HomeNode> = item.orderedTreeNodes

/**
 * Flattens expandable-tree projects into independent [LazyColumn] slots with in-place hold-and-drag
 * project reordering (pinned among pinned, unpinned among unpinned, `No project` fixed first).
 */
internal fun LazyListScope.homeTreeProjectItems(
    app: AppModel,
    items: List<HomeProject>,
    treeExpandedMap: Map<String, Boolean>,
    foldedParents: Set<String> = emptySet(),
    foldKeyOf: (HomeProject) -> String,
    showHostPill: Boolean,
    showHostSecondLine: Boolean = false,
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
    onToggleExpand: (HomeProject, Boolean) -> Unit,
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
    onNavigate: (AppRoute) -> Unit,
    onOpenSession: (HomeProject, String) -> Unit,
    onOpenTask: (HomeProject, String) -> Unit,
    onPinSession: (HomeProject, SessionSummary, PinPlace?) -> Unit,
    onOpenPinSessionSheet: (HomeProject, SessionSummary) -> Unit,
    onMarkSessionReadToggle: (HomeProject, SessionSummary) -> Unit,
    onRenameSession: (HomeProject, SessionSummary) -> Unit,
    onArchiveSessionAll: (HomeProject, SessionSummary) -> Unit,
    onArchiveSessionOnly: (HomeProject, SessionSummary) -> Unit,
    onDeleteSession: (HomeProject, SessionSummary) -> Unit,
    onPinTask: (HomeProject, TaskSummary, PinPlace?) -> Unit,
    onOpenPinTaskSheet: (HomeProject, TaskSummary) -> Unit,
    onArchiveTask: (HomeProject, TaskSummary) -> Unit,
    onDeleteTask: (HomeProject, TaskSummary) -> Unit,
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
        val orderedPinned = reorderState.orderedForGroup(pinnedGroupKey, pinnedBase) { "tree_hdr_${it.id}" }
        val orderedUnpinned = reorderState.orderedForGroup(unpinnedGroupKey, unpinnedBase) { "tree_hdr_${it.id}" }
        pinnedKeys = orderedPinned.map { "tree_hdr_${it.id}" }
        unpinnedKeys = orderedUnpinned.map { "tree_hdr_${it.id}" }
        combined = LazyListKeyUtils.deduplicateByKey(noProjects + orderedPinned + orderedUnpinned) { it.id }
    }

    for (item in combined) {
        val projectFoldKey = foldKeyOf(item)
        val expanded = treeExpandedMap[projectFoldKey] == true
        val orderedNodes = item.orderedTreeNodes
        val hasSessions = orderedNodes.isNotEmpty()
        val isShowingChildren = expanded && hasSessions && reorderState.draggingItemKey == null
        val visual = item.hostState.effectiveLinkVisual(nowMs)
        val online = visual == HostLinkVisual.Online
        val offline = visual == HostLinkVisual.Offline
        val headerKey = "tree_hdr_${item.id}"
        val bucketKey = if (item.isPinned) pinnedGroupKey else unpinnedGroupKey
        val bucketKeys = if (item.isPinned) pinnedKeys else unpinnedKeys
        val canDragRow = allowDragReorder &&
            !preserveInputOrder &&
            item.project != null &&
            bucketKeys.size > 1 &&
            (allowOfflineDrag || (online && item.project.canMove))

        item(
            key = headerKey,
            contentType = "home_tree_project_header",
        ) {
            val isDragging = reorderState.draggingItemKey == headerKey
            HomeTreeProjectRow(
                item = item,
                itemKey = headerKey,
                groupKey = bucketKey,
                groupItemKeys = bucketKeys,
                dragEnabled = canDragRow,
                reorderState = reorderState,
                onCommitReorder = { fromIdx, toIdx, initialKeys, finalKeys ->
                    onCommitReorder(
                        item.isPinned,
                        fromIdx,
                        toIdx,
                        initialKeys.map { it.removePrefix("tree_hdr_") },
                        finalKeys.map { it.removePrefix("tree_hdr_") },
                    )
                },
                hasSessions = hasSessions,
                expanded = isShowingChildren,
                showHostPill = showHostPill,
                showHostSecondLine = showHostSecondLine,
                showComputerPlace = showComputerPlace,
                online = online,
                offline = offline,
                openedSwipeKey = openedSwipeKey,
                onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
                onToggleExpand = { onToggleExpand(item, expanded) },
                onOpenProject = { onOpenProject(item) },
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
                    .then(if (animationsEnabled && !isDragging) Modifier.animateItem() else Modifier)
                    .then(if (isShowingChildren) Modifier else Modifier.padding(bottom = 2.dp)),
            )
        }

        if (isShowingChildren) {
            val visibleNodes = LazyListKeyUtils.deduplicateByKey(item.visibleTreeNodes) { it.stableListKey }
            items(
                items = visibleNodes,
                key = { node -> homePinnedNodeItemKey(node) },
                contentType = { node -> if (node.isTask) "home_tree_task_row" else "home_tree_session_row" },
            ) { node ->
                HomeTreeSessionRow(
                    app = app,
                    node = node,
                    foldedParents = foldedParents,
                    online = online,
                    offline = offline,
                    showComputerPlace = showComputerPlace,
                    nowMs = nowMs,
                    openedSwipeKey = openedSwipeKey,
                    onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
                    onNavigate = onNavigate,
                    onOpenSession = { sid -> onOpenSession(item, sid) },
                    onOpenTask = { tid -> onOpenTask(item, tid) },
                    onPinSession = { s, place -> onPinSession(item, s, place) },
                    onOpenPinSessionSheet = { s -> onOpenPinSessionSheet(item, s) },
                    onMarkSessionReadToggle = { s -> onMarkSessionReadToggle(item, s) },
                    onRenameSession = { s -> onRenameSession(item, s) },
                    onArchiveSessionAll = { s -> onArchiveSessionAll(item, s) },
                    onArchiveSessionOnly = { s -> onArchiveSessionOnly(item, s) },
                    onDeleteSession = { s -> onDeleteSession(item, s) },
                    onPinTask = { t, place -> onPinTask(item, t, place) },
                    onOpenPinTaskSheet = { t -> onOpenPinTaskSheet(item, t) },
                    onArchiveTask = { t -> onArchiveTask(item, t) },
                    onDeleteTask = { t -> onDeleteTask(item, t) },
                    modifier = if (animationsEnabled) Modifier.animateItem() else Modifier,
                )
            }

            item(
                key = "tree_ftr_${item.id}",
                contentType = "home_tree_project_footer",
            ) {
                HomeTreeProjectFooterRow(
                    totalCount = orderedNodes.size,
                    canNewSession = online && item.project?.missing != true,
                    offline = offline,
                    onNewSession = { onNewSession(item) },
                    onOpenProject = { onOpenProject(item) },
                    modifier = (if (animationsEnabled) Modifier.animateItem() else Modifier)
                        .padding(bottom = 2.dp),
                )
            }
        }
    }
}

/**
 * 展开树单行项目头（minHeight 42.dp，水平 padding 20.dp，无白底瓷砖框）：
 * - 非空项目点击切换折叠态；展开态分组/单机行尾彻底留白，折叠态显示状态聚合，平铺态附带轻量机器胶囊；
 * - 空项目不画箭头、行尾淡灰显示 `Empty`，点击直接进入 `ProjectPage`；
 * - 长按弹出完整项目菜单（首项新增 `Open project`）。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun HomeTreeProjectRow(
    item: HomeProject,
    itemKey: String,
    groupKey: String,
    groupItemKeys: List<String>,
    dragEnabled: Boolean,
    reorderState: VerticalDragReorderState,
    onCommitReorder: (fromIndex: Int, toIndex: Int, initial: List<String>, final: List<String>) -> Unit,
    hasSessions: Boolean,
    expanded: Boolean,
    showHostPill: Boolean,
    showHostSecondLine: Boolean = false,
    showComputerPlace: Boolean,
    online: Boolean,
    offline: Boolean,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onToggleExpand: () -> Unit,
    onOpenProject: () -> Unit,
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
    val kettuHaptics = rememberKettuHaptics()
    var contextMenuOpen by remember(item.id) { mutableStateOf(false) }
    var contextMenuEverOpened by remember(item.id) { mutableStateOf(false) }

    val chevronRotation by animateFloatAsState(
        targetValue = if (expanded) 0f else -90f,
        animationSpec = tween(durationMillis = 180),
        label = "home_tree_chevron",
    )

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

    val foldStateDesc = when {
        !hasSessions -> null
        expanded -> KettuStrings.t("Double-tap to collapse")
        else -> KettuStrings.t("Double-tap to expand")
    }

    SwipeRevealRow(
        itemKey = "tproj_${item.id}",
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
                        } else if (!hasSessions) {
                            onOpenProject()
                        } else {
                            kettuHaptics.segmentTick()
                            onToggleExpand()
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
                    accessibilityStateDescription = foldStateDesc,
                ),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 42.dp)
                    .alpha(if (offline) 0.5f else 1f)
                    .padding(horizontal = 20.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier.size(20.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (item.project != null) {
                        ProjectIconMark(
                            icon = item.project.icon,
                            size = 20.dp,
                            isRepository = item.project.isRepository,
                        )
                    } else {
                        DashedFolderMark(size = 19.dp, color = colors.ink3)
                    }
                }

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = item.displayName,
                            style = KettuType.rowTitle.copy(
                                fontSize = 16.sp,
                                fontWeight = if (!expanded && hasSessions && item.hasUnread) {
                                    FontWeight.SemiBold
                                } else {
                                    FontWeight.Medium
                                },
                            ),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        if (hasSessions) {
                            KettuIconView(
                                icon = KettuIcon.ChevronDown,
                                size = 13.dp,
                                tint = colors.faint,
                                modifier = Modifier.graphicsLayer { rotationZ = chevronRotation },
                            )
                        }
                    }
                    if (showHostSecondLine) {
                        FaintHostSecondLineTag(hostState = item.hostState, compact = true)
                    }
                }

                val hasTrailing = !hasSessions || !expanded || (showHostPill && !showHostSecondLine)
                if (hasTrailing) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        if (!hasSessions) {
                            Text(
                                text = KettuStrings.t("Empty"),
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.faint,
                                maxLines = 1,
                                softWrap = false,
                            )
                        } else if (!expanded) {
                            HomeTreeCollapsedMeta(
                                item = item,
                                online = online,
                            )
                        }

                        if (showHostPill && !showHostSecondLine) {
                            HomeTreeHostPill(hostState = item.hostState)
                        }
                    }
                }
            }

            if (contextMenuEverOpened || contextMenuOpen) {
                HomeProjectContextMenu(
                    item = item,
                    expanded = contextMenuOpen,
                    showOpenProject = true,
                    online = online,
                    showComputerPlace = showComputerPlace,
                    onDismiss = { contextMenuOpen = false },
                    onOpenProject = onOpenProject,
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

/** 折叠态项目行尾的紧凑状态聚合：待审批橙点 + 数 > 运行中 3×3 九点 + 数 > 未读蓝点 + 会话数 > 淡灰总数。 */
@Composable
private fun HomeTreeCollapsedMeta(
    item: HomeProject,
    online: Boolean,
) {
    val colors = Palette.colors
    when {
        item.waitingCount > 0 -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.attDot),
                )
                Text(
                    text = item.waitingCount.toString(),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium).tabular,
                    color = colors.att,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        item.runningCount > 0 -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                DotMatrix(
                    size = 11.dp,
                    color = if (online) colors.fox else colors.faint,
                    animated = online,
                )
                Text(
                    text = item.runningCount.toString(),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium).tabular,
                    color = if (online) colors.ink2 else colors.faint,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        item.hasUnread -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.control),
                )
                Text(
                    text = item.nodes.size.toString(),
                    style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                    color = colors.faint,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        else -> {
            Text(
                text = item.nodes.size.toString(),
                style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                color = colors.faint,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

/** 多机平铺展开树项目行尾的轻量机器胶囊（OS 图标 + 电脑名）。 */
@Composable
private fun HomeTreeHostPill(
    hostState: HostUiState,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .widthIn(max = 108.dp)
            .clip(RoundedCornerShape(6.dp))
            .background(colors.subtle)
            .padding(horizontal = 6.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        HostSystemIcon(
            system = hostState.platform,
            size = 10.dp,
            tint = colors.ink3,
        )
        Text(
            text = hostState.name,
            style = KettuType.tag.copy(fontSize = 11.sp),
            color = colors.ink3,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * 展开树单行子会话/任务（minHeight 40.dp，左侧缩进 50.dp 精准对齐项目名首字母）：
 * - 左侧 `20.dp` 槽内放 `18.dp` Agent 彩色图标或 Workflow 分段进度环（无白圆壳）+ `10.dp` 间距 + 单行标题（`15.sp`，未读加粗）；
 * - 行尾紧凑状态：置顶标记 / 子会话胶囊 `↳ N`（不做三层缩进）+ Waiting / Running(可选 Plan 环 + 九点阵) / Limit / Failed / Unread / 相对时间；
 * - 支持左滑归档/删除、右滑置顶/标未读、长按完整原生会话菜单及 RowDust 消散锚点。
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun HomeTreeSessionRow(
    app: AppModel,
    node: HomeNode,
    foldedParents: Set<String> = emptySet(),
    online: Boolean,
    offline: Boolean,
    showComputerPlace: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenSession: (String) -> Unit,
    onOpenTask: (String) -> Unit,
    onPinSession: (SessionSummary, PinPlace?) -> Unit,
    onOpenPinSessionSheet: (SessionSummary) -> Unit,
    onMarkSessionReadToggle: (SessionSummary) -> Unit,
    onRenameSession: (SessionSummary) -> Unit,
    onArchiveSessionAll: (SessionSummary) -> Unit,
    onArchiveSessionOnly: (SessionSummary) -> Unit,
    onDeleteSession: (SessionSummary) -> Unit,
    onPinTask: (TaskSummary, PinPlace?) -> Unit,
    onOpenPinTaskSheet: (TaskSummary) -> Unit,
    onArchiveTask: (TaskSummary) -> Unit,
    onDeleteTask: (TaskSummary) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val session = node.session
    val task = node.task
    var menuOpen by remember(node.id) { mutableStateOf(false) }
    var menuEverOpened by remember(node.id) { mutableStateOf(false) }
    var pinSubmenuOpen by remember(node.id) { mutableStateOf(false) }
    val isWorktree = session?.worktree?.isLive == true
    val isMuted = session != null && session.id in node.host.cachedNotificationChoices.muted
    val expanded = remember(node.id, node.defaultOpen, foldedParents) {
        isHomeNodeExpanded(node, foldedParents)
    }

    val dustKey = when {
        session != null -> DustKey.session(node.host.id, session.id)
        task != null -> DustKey.task(node.host.id, task.id)
        else -> node.id
    }

    val pinSpec = remember(
        session?.pinnedAt,
        session?.pinScope,
        session?.scratch,
        session?.parentId,
        session?.isBotWork,
        session?.isBotMain,
        task?.pinnedAt,
        task?.pinScope,
        showComputerPlace,
        node.hostState.supportsSidebarPins,
    ) {
        when {
            session != null && session.parentId == null && !session.isBotWork && !session.isBotMain -> buildPinMenuSpec(
                kind = if (session.scratch) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
                isPinned = session.isPinned,
                rawScope = session.pinScope,
                showComputerPlace = showComputerPlace,
                hostSupportsSidebarPins = node.hostState.supportsSidebarPins,
            )
            task != null -> buildPinMenuSpec(
                kind = PinTargetKind.TASK,
                isPinned = task.isPinned,
                rawScope = task.pinScope,
                showComputerPlace = showComputerPlace,
                hostSupportsSidebarPins = node.hostState.supportsSidebarPins,
            )
            else -> null
        }
    }

    val latestOnOpenPinSessionSheet by rememberUpdatedState(onOpenPinSessionSheet)
    val latestOnMarkSessionReadToggle by rememberUpdatedState(onMarkSessionReadToggle)
    val latestOnArchiveSessionAll by rememberUpdatedState(onArchiveSessionAll)
    val latestOnDeleteSession by rememberUpdatedState(onDeleteSession)
    val latestOnOpenPinTaskSheet by rememberUpdatedState(onOpenPinTaskSheet)
    val latestOnArchiveTask by rememberUpdatedState(onArchiveTask)
    val latestOnDeleteTask by rememberUpdatedState(onDeleteTask)

    val pinLabel = KettuStrings.t("Pin")
    val readLabel = if (session != null) {
        if (session.isUnread) KettuStrings.t("Read (mark read)") else KettuStrings.t("Unread")
    } else {
        ""
    }
    val leadingActions = remember(session, task, pinSpec, online, pinLabel, readLabel, colors.usageOrange, colors.control) {
        if (!online) {
            emptyList()
        } else if (session != null) {
            buildList {
                if (pinSpec != null) {
                    add(
                        SwipeRowAction(
                            icon = KettuIcon.Pin,
                            label = pinLabel,
                            backgroundColor = colors.usageOrange,
                            onClick = { latestOnOpenPinSessionSheet(session) },
                        ),
                    )
                }
                add(
                    SwipeRowAction(
                        icon = KettuIcon.CheckDouble,
                        label = readLabel,
                        backgroundColor = colors.control,
                        onClick = { latestOnMarkSessionReadToggle(session) },
                    ),
                )
            }
        } else if (task != null) {
            listOf(
                SwipeRowAction(
                    icon = KettuIcon.Pin,
                    label = pinLabel,
                    backgroundColor = colors.usageOrange,
                    onClick = { latestOnOpenPinTaskSheet(task) },
                ),
            )
        } else {
            emptyList()
        }
    }

    val archiveLabel = KettuStrings.t("Archive")
    val deleteLabel = KettuStrings.t("Delete")
    val trailingActions = remember(session, task, archiveLabel, deleteLabel, colors.info, colors.danger) {
        listOf(
            SwipeRowAction(
                icon = KettuIcon.Archive,
                label = archiveLabel,
                backgroundColor = colors.info,
                onClick = {
                    if (session != null) latestOnArchiveSessionAll(session)
                    else if (task != null) latestOnArchiveTask(task)
                },
            ),
            SwipeRowAction(
                icon = KettuIcon.Trash,
                label = deleteLabel,
                backgroundColor = colors.danger,
                onClick = {
                    if (session != null) latestOnDeleteSession(session)
                    else if (task != null) latestOnDeleteTask(task)
                },
            ),
        )
    }

    val cachedSwarmSnapshot = session?.let { SwarmUiCoordinator.cachedSnapshot(node.host.id, it.id) }
    val swarmMembers = remember(session, cachedSwarmSnapshot, node.subagents) {
        if (session == null) {
            emptyList()
        } else {
            val hasSwarm = session.swarm != null || cachedSwarmSnapshot != null
            deriveSwarmSidebarMembers(
                hasSwarm = hasSwarm,
                snapshot = cachedSwarmSnapshot,
                subagents = node.subagents,
            )
        }
    }

    Column(modifier = modifier.fillMaxWidth()) {
    SwipeRevealRow(
        itemKey = "tsess_${node.id}",
        openedKey = openedSwipeKey,
        onOpenedKeyChange = onOpenedSwipeKeyChange,
        leadingActions = leadingActions,
        trailingActions = trailingActions,
        contentBackground = colors.app,
        idleBackground = Color.Transparent,
        modifier = Modifier.dustAnchor(key = dustKey, part = DustPart.Primary, background = colors.app),
    ) { isRevealed, close ->
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 40.dp)
                    .swipeRevealSemantics()
                    .combinedClickable(
                        onClick = {
                            if (isRevealed || openedSwipeKey != null) {
                                close()
                                onOpenedSwipeKeyChange(null)
                            } else if (session != null) {
                                onOpenSession(session.id)
                            } else if (task != null) {
                                onOpenTask(task.id)
                            }
                        },
                        onLongClick = {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            menuEverOpened = true
                            menuOpen = true
                        },
                    )
                    .alpha(if (offline) 0.5f else 1f)
                    .padding(start = 50.dp, end = 20.dp, top = 4.dp, bottom = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 左侧 20.dp 图标槽：18.dp 彩色 Agent 图标或 Workflow 分段环（无白圆壳）
                Box(
                    modifier = Modifier.size(20.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (task != null) {
                        WorkflowSegmentedRing(
                            steps = task.toSegmentStates(),
                            size = 18.dp,
                            strokeWidth = 2.2.dp,
                        )
                    } else if (session != null) {
                        AgentMark(
                            agentId = session.agentId,
                            size = 18.dp,
                            color = node.hostState.agentColor(session.agentId),
                            dotRingColor = colors.app,
                        )
                    }
                }

                // Title + worktree mark
                val showUnread = node.showsUnreadIndicator(expanded = expanded)
                Row(
                    modifier = Modifier.weight(1f),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = node.title,
                        style = KettuType.rowTitle.copy(
                            fontSize = 15.sp,
                            fontWeight = if (showUnread) FontWeight.SemiBold else FontWeight.Normal,
                        ),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (isWorktree) {
                        KettuIconView(icon = KettuIcon.GitFork, size = 12.dp, tint = colors.faint)
                    }
                }

                // Trailing status: muted + pin + sub-session count + live status
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (isMuted) {
                        KettuIconView(icon = KettuIcon.BellOff, size = 12.dp, tint = colors.faint)
                    }
                    if (node.pinnedAt != null) {
                        KettuIconView(icon = KettuIcon.Pin, size = 11.dp, tint = colors.faint)
                    }

                    if (node.children.isNotEmpty()) {
                        HomeNodeExpandPill(
                            count = node.children.size,
                            expanded = expanded,
                            isTask = node.isTask,
                            compact = true,
                            onToggle = { app.toggleFoldParent(node.id) },
                        )
                    }

                    if (session != null) {
                        SubagentCountBadge(app = app, host = node.host, sessionId = session.id, onNavigate = onNavigate)
                    }

                    HomeTreeSessionTrailingStatus(
                        node = node,
                        online = online,
                        nowMs = nowMs,
                        expanded = expanded,
                    )
                }
            }

            if (menuEverOpened || menuOpen) {
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    if (session != null) {
                        HomeSessionContextMenuItems(
                            app = app,
                            host = node.host,
                            session = session,
                            hasKids = node.children.isNotEmpty(),
                            online = online,
                            showComputerPlace = showComputerPlace,
                            onDismiss = { menuOpen = false },
                            onNavigate = onNavigate,
                            onOpenPinPlaces = { pinSubmenuOpen = true },
                            onPinDirect = { place -> onPinSession(session, place) },
                            onMarkReadToggle = { onMarkSessionReadToggle(session) },
                            onRename = { onRenameSession(session) },
                            onArchiveAll = { onArchiveSessionAll(session) },
                            onArchiveOnlyThis = { onArchiveSessionOnly(session) },
                            onDelete = { onDeleteSession(session) },
                        )
                    } else if (task != null) {
                        if (pinSpec != null) {
                            PinMenuDropdownEntry(
                                spec = pinSpec,
                                enabled = online,
                                onDismissParent = { menuOpen = false },
                                onOpenPlaces = { pinSubmenuOpen = true },
                                onPickPlace = { place -> onPinTask(task, place) },
                                onUnpin = { onPinTask(task, null) },
                            )
                        }
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = KettuStrings.t("Archive"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                menuOpen = false
                                onArchiveTask(task)
                            },
                        )
                        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = KettuStrings.t("Delete…"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.danger,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.danger) },
                            enabled = online,
                            onClick = {
                                menuOpen = false
                                onDeleteTask(task)
                            },
                        )
                    }
                }
            }

            if (pinSubmenuOpen && pinSpec is PinMenuSpec.Places) {
                PinPlacesDropdownMenu(
                    expanded = pinSubmenuOpen,
                    spec = pinSpec,
                    hostName = node.hostState.name,
                    onDismiss = { pinSubmenuOpen = false },
                    onPickPlace = { place ->
                        if (session != null) onPinSession(session, place)
                        else if (task != null) onPinTask(task, place)
                    },
                    onUnpin = {
                        if (session != null) onPinSession(session, null)
                        else if (task != null) onPinTask(task, null)
                    },
                )
            }
        }
    }
    if (swarmMembers.isNotEmpty() && session != null) {
        SwarmSidebarMemberRows(
            members = swarmMembers,
            indentStart = 66.dp,
            onSelectMember = { member ->
                val targetSid = member.sessionId
                if (targetSid != null) {
                    onOpenSession(targetSid)
                } else {
                    SwarmUiCoordinator.setFocus(cachedSwarmSnapshot?.id ?: session.id, member.name)
                    onOpenSession(session.id)
                }
            },
        )
    }
    if (node.children.isNotEmpty()) {
        HomeExpandableChildRows(
            app = app,
            node = node,
            expanded = expanded,
            showComputerPlace = showComputerPlace,
            online = online,
            dustKey = dustKey,
            indentStart = 62.dp,
            indentEnd = 20.dp,
            onNavigate = onNavigate,
            onOpenSession = { targetHostId, sid ->
                if (targetHostId == node.host.id) {
                    onOpenSession(sid)
                } else {
                    onNavigate(openChildSessionRoute(targetHostId, sid))
                }
            },
            onOpenTask = onOpenTask,
            onMarkSessionReadToggle = onMarkSessionReadToggle,
            onRenameSession = onRenameSession,
            onArchiveSessionAll = onArchiveSessionAll,
            onArchiveSessionOnly = onArchiveSessionOnly,
            onDeleteSession = onDeleteSession,
        )
    }
    }
}

/** 展开树子会话行尾主状态：Waiting > Running（可选 Plan 迷你环 + 九点阵）> Limit/Failed/Interrupted > Unread 蓝点 + 时间 > 相对时间。 */
@Composable
internal fun HomeTreeSessionTrailingStatus(
    node: HomeNode,
    online: Boolean,
    nowMs: Long,
    expanded: Boolean = false,
) {
    val colors = Palette.colors
    when {
        node.needsYou -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.attDot),
                )
                Text(
                    text = KettuStrings.t("Waiting"),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.att,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        node.running -> {
            val plan = node.runningSession?.activeRunPlan()
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (plan != null) {
                    PlanProgressRing(
                        completed = plan.done,
                        total = plan.total,
                        size = 13.dp,
                        showLabel = true,
                    )
                }
                DotMatrix(
                    size = 13.dp,
                    color = if (online) colors.fox else colors.faint,
                    animated = online,
                )
            }
        }

        node.stoppedReason == LastTurn.Reason.LIMIT -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.Alert, size = 12.dp, tint = colors.danger)
                Text(
                    text = KettuStrings.t("Limit"),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.danger,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        node.stoppedReason == LastTurn.Reason.FAILED -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.Alert, size = 12.dp, tint = colors.danger)
                Text(
                    text = KettuStrings.t("Failed"),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.danger,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        node.isInterrupted -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(icon = KettuIcon.AlertCircle, size = 12.dp, tint = colors.warning)
                Text(
                    text = KettuStrings.t("Interrupted"),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.warning,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }

        node.waitsOnBackground || node.showsUnreadIndicator(expanded = expanded) -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (node.waitsOnBackground) BackgroundTasksMark(session = node.session, size = 13.dp)
                if (node.showsUnreadIndicator(expanded = expanded)) Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.control),
                )
                if (node.updatedAt > 0.0) {
                    Text(
                        text = formatRelativeClock(node.updatedAt, nowMs),
                        style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                        color = colors.faint,
                        maxLines = 1,
                        softWrap = false,
                    )
                }
            }
        }

        node.updatedAt > 0.0 -> {
            Text(
                text = formatRelativeClock(node.updatedAt, nowMs),
                style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                color = colors.faint,
                maxLines = 1,
                softWrap = false,
            )
        }
    }
}

/**
 * B2 展开区底部内联脚标行（minHeight 34.dp，非空项目展开后必显）：
 * - 左侧从 `50.dp` 起放 `20.dp` 槽内的 `15.dp` `+` 图标 + `10.dp` 间距 + `New session`，与上方子会话图标与标题严格竖线对齐；
 * - 右侧总根会话数 `> 5` 时显示 `All N ›`，`<= 5` 时显示 `Open project ›`，点击进入项目页。
 */
@Composable
internal fun HomeTreeProjectFooterRow(
    totalCount: Int,
    canNewSession: Boolean,
    offline: Boolean,
    onNewSession: () -> Unit,
    onOpenProject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val trailingLabel = if (totalCount > HOME_TREE_ROWS_SHOWN) {
        KettuStrings.tf("All %lld", totalCount)
    } else {
        KettuStrings.t("Open project")
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 34.dp)
            .alpha(if (offline) 0.5f else 1f)
            .padding(start = 50.dp, end = 20.dp, bottom = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(enabled = canNewSession, onClick = onNewSession)
                .alpha(if (canNewSession) 1f else 0.45f)
                .padding(vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier.size(20.dp),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Plus,
                    size = 15.dp,
                    tint = colors.faint,
                )
            }
            Text(
                text = KettuStrings.t("New session"),
                style = KettuType.facts.copy(fontSize = 13.5.sp),
                color = colors.ink3,
                maxLines = 1,
                softWrap = false,
            )
        }

        Spacer(modifier = Modifier.weight(1f))

        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(6.dp))
                .clickable(onClick = onOpenProject)
                .padding(start = 6.dp, top = 4.dp, bottom = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Text(
                text = trailingLabel,
                style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium).tabular,
                color = colors.ink3,
                maxLines = 1,
                softWrap = false,
            )
            KettuIconView(
                icon = KettuIcon.ChevronRight,
                size = 13.dp,
                tint = colors.faint,
            )
        }
    }
}
