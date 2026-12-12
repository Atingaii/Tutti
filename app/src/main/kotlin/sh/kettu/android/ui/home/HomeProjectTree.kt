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
import androidx.compose.ui.graphics.graphicsLayer
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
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
import cn.sparkon.tutti.ui.common.DashedFolderMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.PlanProgressRing
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import sh.kettu.kit.model.HOME_TREE_ROWS_SHOWN
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.ProjectSessionOrder
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.TaskSummary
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
 * 将一组展开树项目拆平输出到外层 [LazyColumn]，使项目头、单条子会话与底部脚标各自成为独立可复用槽位，
 * 避免整棵展开项目滚入视口时在单帧内同步构建全部子行，同时保持原有 `2.dp` 区块底距与 `animateItem` 平滑过渡。
 */
internal fun LazyListScope.homeTreeProjectItems(
    items: List<HomeProject>,
    treeExpandedMap: Map<String, Boolean>,
    foldKeyOf: (HomeProject) -> String,
    showHostPill: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onToggleExpand: (HomeProject, Boolean) -> Unit,
    onOpenProject: (HomeProject) -> Unit,
    onNewSession: (HomeProject) -> Unit,
    onMarkAllRead: (HomeProject) -> Unit,
    onOpenPanel: (HomeProject, SessionPanelKind) -> Unit,
    onCustomizeIcon: (HomeProject) -> Unit,
    onRemoveProject: (HomeProject) -> Unit,
    onOpenSession: (HomeProject, String) -> Unit,
    onOpenTask: (HomeProject, String) -> Unit,
    onPinSession: (HomeProject, SessionSummary) -> Unit,
    onMarkSessionReadToggle: (HomeProject, SessionSummary) -> Unit,
    onRenameSession: (HomeProject, SessionSummary) -> Unit,
    onArchiveSession: (HomeProject, SessionSummary) -> Unit,
    onDeleteSession: (HomeProject, SessionSummary) -> Unit,
    onPinTask: (HomeProject, TaskSummary) -> Unit,
    onArchiveTask: (HomeProject, TaskSummary) -> Unit,
    onDeleteTask: (HomeProject, TaskSummary) -> Unit,
) {
    for (item in items) {
        val projectFoldKey = foldKeyOf(item)
        val expanded = treeExpandedMap[projectFoldKey] == true
        val orderedNodes = item.orderedTreeNodes
        val hasSessions = orderedNodes.isNotEmpty()
        val isShowingChildren = expanded && hasSessions
        val visual = item.hostState.effectiveLinkVisual(nowMs)
        val online = visual == HostLinkVisual.Online
        val offline = visual == HostLinkVisual.Offline

        item(
            key = "tree_hdr_${item.id}",
            contentType = "home_tree_project_header",
        ) {
            HomeTreeProjectRow(
                item = item,
                hasSessions = hasSessions,
                expanded = isShowingChildren,
                showHostPill = showHostPill,
                online = online,
                offline = offline,
                openedSwipeKey = openedSwipeKey,
                onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
                onToggleExpand = { onToggleExpand(item, expanded) },
                onOpenProject = { onOpenProject(item) },
                onNewSession = { onNewSession(item) },
                onMarkAllRead = { onMarkAllRead(item) },
                onOpenPanel = { kind -> onOpenPanel(item, kind) },
                onCustomizeIcon = { onCustomizeIcon(item) },
                onRemoveProject = { onRemoveProject(item) },
                modifier = if (isShowingChildren) Modifier else Modifier.padding(bottom = 2.dp),
            )
        }

        if (isShowingChildren) {
            val visibleNodes = item.visibleTreeNodes
            items(
                items = visibleNodes,
                key = { node -> "tree_node_${item.id}_${node.id}" },
                contentType = { node -> if (node.isTask) "home_tree_task_row" else "home_tree_session_row" },
            ) { node ->
                HomeTreeSessionRow(
                    node = node,
                    online = online,
                    offline = offline,
                    nowMs = nowMs,
                    openedSwipeKey = openedSwipeKey,
                    onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
                    onOpenSession = { sid -> onOpenSession(item, sid) },
                    onOpenTask = { tid -> onOpenTask(item, tid) },
                    onPinSession = { s -> onPinSession(item, s) },
                    onMarkSessionReadToggle = { s -> onMarkSessionReadToggle(item, s) },
                    onRenameSession = { s -> onRenameSession(item, s) },
                    onArchiveSession = { s -> onArchiveSession(item, s) },
                    onDeleteSession = { s -> onDeleteSession(item, s) },
                    onPinTask = { t -> onPinTask(item, t) },
                    onArchiveTask = { t -> onArchiveTask(item, t) },
                    onDeleteTask = { t -> onDeleteTask(item, t) },
                    modifier = Modifier.animateItem(),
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
                    modifier = Modifier
                        .animateItem()
                        .padding(bottom = 2.dp),
                )
            }
        }
    }
}

/**
 * 展开树单个项目块：紧凑单行项目头 + 平滑展开的子会话行（最多 5 条 + waiting/running 保活）+ B2 底部内联脚标行。
 */
@Composable
internal fun HomeTreeProjectBlock(
    item: HomeProject,
    expanded: Boolean,
    showHostPill: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onToggleExpand: () -> Unit,
    onOpenProject: () -> Unit,
    onNewSession: () -> Unit,
    onMarkAllRead: () -> Unit,
    onOpenPanel: (SessionPanelKind) -> Unit,
    onCustomizeIcon: () -> Unit,
    onRemoveProject: () -> Unit,
    onOpenSession: (String) -> Unit,
    onOpenTask: (String) -> Unit,
    onPinSession: (SessionSummary) -> Unit,
    onMarkSessionReadToggle: (SessionSummary) -> Unit,
    onRenameSession: (SessionSummary) -> Unit,
    onArchiveSession: (SessionSummary) -> Unit,
    onDeleteSession: (SessionSummary) -> Unit,
    onPinTask: (TaskSummary) -> Unit,
    onArchiveTask: (TaskSummary) -> Unit,
    onDeleteTask: (TaskSummary) -> Unit,
    modifier: Modifier = Modifier,
) {
    val orderedNodes = item.orderedTreeNodes
    val visibleNodes = item.visibleTreeNodes
    val hasSessions = orderedNodes.isNotEmpty()
    val visual = item.hostState.effectiveLinkVisual(nowMs)
    val online = visual == HostLinkVisual.Online
    val offline = visual == HostLinkVisual.Offline

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(bottom = 2.dp),
    ) {
        HomeTreeProjectRow(
            item = item,
            hasSessions = hasSessions,
            expanded = expanded && hasSessions,
            showHostPill = showHostPill,
            online = online,
            offline = offline,
            openedSwipeKey = openedSwipeKey,
            onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
            onToggleExpand = onToggleExpand,
            onOpenProject = onOpenProject,
            onNewSession = onNewSession,
            onMarkAllRead = onMarkAllRead,
            onOpenPanel = onOpenPanel,
            onCustomizeIcon = onCustomizeIcon,
            onRemoveProject = onRemoveProject,
        )

        AnimatedVisibility(
            visible = expanded && hasSessions,
            enter = expandVertically(animationSpec = tween(durationMillis = 180)) +
                fadeIn(animationSpec = tween(durationMillis = 150)),
            exit = shrinkVertically(animationSpec = tween(durationMillis = 160)) +
                fadeOut(animationSpec = tween(durationMillis = 120)),
        ) {
            Column(modifier = Modifier.fillMaxWidth()) {
                visibleNodes.forEach { node ->
                    HomeTreeSessionRow(
                        node = node,
                        online = online,
                        offline = offline,
                        nowMs = nowMs,
                        openedSwipeKey = openedSwipeKey,
                        onOpenedSwipeKeyChange = onOpenedSwipeKeyChange,
                        onOpenSession = onOpenSession,
                        onOpenTask = onOpenTask,
                        onPinSession = onPinSession,
                        onMarkSessionReadToggle = onMarkSessionReadToggle,
                        onRenameSession = onRenameSession,
                        onArchiveSession = onArchiveSession,
                        onDeleteSession = onDeleteSession,
                        onPinTask = onPinTask,
                        onArchiveTask = onArchiveTask,
                        onDeleteTask = onDeleteTask,
                    )
                }

                // B2 展开区底部内联脚标行（非空项目展开后必显）：左侧 New session，右侧 All N › 或 Open project ›
                HomeTreeProjectFooterRow(
                    totalCount = orderedNodes.size,
                    canNewSession = online && item.project?.missing != true,
                    offline = offline,
                    onNewSession = onNewSession,
                    onOpenProject = onOpenProject,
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
    hasSessions: Boolean,
    expanded: Boolean,
    showHostPill: Boolean,
    online: Boolean,
    offline: Boolean,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onToggleExpand: () -> Unit,
    onOpenProject: () -> Unit,
    onNewSession: () -> Unit,
    onMarkAllRead: () -> Unit,
    onOpenPanel: (SessionPanelKind) -> Unit,
    onCustomizeIcon: () -> Unit,
    onRemoveProject: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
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
        idleBackground = colors.app,
        modifier = modifier,
    ) { isRevealed, close ->
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 42.dp)
                    .combinedClickable(
                        onClick = {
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
                        onLongClick = {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            contextMenuEverOpened = true
                            contextMenuOpen = true
                        },
                    )
                    .alpha(if (offline) 0.5f else 1f)
                    .padding(horizontal = 20.dp)
                    .semantics(mergeDescendants = true) {
                        if (foldStateDesc != null) {
                            stateDescription = foldStateDesc
                        }
                    },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // 左侧：20.dp 真实项目图标（去掉白底瓷砖框）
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

                // 中间：项目名（16.sp Medium，折叠且有未读时 SemiBold）+ 非空项目紧跟轻量折叠箭头
                Row(
                    modifier = Modifier.weight(1f),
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

                // 行尾（B2 极致纯净）：
                // - 空项目：淡灰显示 Empty（平铺态后接机器胶囊）；
                // - 展开态：分组/单机彻底留白（0 按钮），平铺态仅显示机器胶囊；
                // - 折叠态：优先待审批橙点+数 / 运行中九点+数 / 未读蓝点+总数 / 淡灰总数（平铺态后接机器胶囊）。
                val hasTrailing = !hasSessions || !expanded || showHostPill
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

                        if (showHostPill) {
                            HomeTreeHostPill(hostState = item.hostState)
                        }
                    }
                }
            }

            // 长按项目行原生菜单（懒挂载，未长按前零 DropdownMenu 节点开销）
            if (contextMenuEverOpened || contextMenuOpen) {
                DropdownMenu(
                    expanded = contextMenuOpen,
                    onDismissRequest = { contextMenuOpen = false },
                ) {
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("Open project"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.FolderOpen, size = 16.dp, tint = colors.ink) },
                    onClick = {
                        contextMenuOpen = false
                        onOpenProject()
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("New session"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
                    leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 16.dp, tint = colors.ink) },
                    enabled = online && item.project?.missing != true,
                    onClick = {
                        contextMenuOpen = false
                        onNewSession()
                    },
                )
                DropdownMenuItem(
                    text = {
                        Text(
                            text = KettuStrings.t("Mark all as read"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                    },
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
                            text = {
                                Text(
                                    text = KettuStrings.t("Files"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Folder, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Files)
                            },
                        )
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = KettuStrings.t("Changes"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Changes)
                            },
                        )
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = KettuStrings.t("Artifacts"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Artifacts, size = 16.dp, tint = colors.ink) },
                            enabled = online,
                            onClick = {
                                contextMenuOpen = false
                                onOpenPanel(SessionPanelKind.Artifacts)
                            },
                        )
                    }
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = KettuStrings.t("Customize icon…"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Paint, size = 16.dp, tint = colors.ink) },
                        enabled = online,
                        onClick = {
                            contextMenuOpen = false
                            onCustomizeIcon()
                        },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = KettuStrings.t("Remove project…"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.danger,
                            )
                        },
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
    node: HomeNode,
    online: Boolean,
    offline: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onOpenSession: (String) -> Unit,
    onOpenTask: (String) -> Unit,
    onPinSession: (SessionSummary) -> Unit,
    onMarkSessionReadToggle: (SessionSummary) -> Unit,
    onRenameSession: (SessionSummary) -> Unit,
    onArchiveSession: (SessionSummary) -> Unit,
    onDeleteSession: (SessionSummary) -> Unit,
    onPinTask: (TaskSummary) -> Unit,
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

    val dustKey = when {
        session != null -> DustKey.session(node.host.id, session.id)
        task != null -> DustKey.task(node.host.id, task.id)
        else -> node.id
    }

    val latestOnPinSession by rememberUpdatedState(onPinSession)
    val latestOnMarkSessionReadToggle by rememberUpdatedState(onMarkSessionReadToggle)
    val latestOnArchiveSession by rememberUpdatedState(onArchiveSession)
    val latestOnDeleteSession by rememberUpdatedState(onDeleteSession)
    val latestOnPinTask by rememberUpdatedState(onPinTask)
    val latestOnArchiveTask by rememberUpdatedState(onArchiveTask)
    val latestOnDeleteTask by rememberUpdatedState(onDeleteTask)

    val pinLabel = when {
        session != null -> if (session.isPinned) KettuStrings.t("Unpin") else KettuStrings.t("Pin")
        task != null -> if (task.pinnedAt != null) KettuStrings.t("Unpin") else KettuStrings.t("Pin")
        else -> ""
    }
    val readLabel = if (session != null) {
        if (session.isUnread) KettuStrings.t("Read (mark read)") else KettuStrings.t("Unread")
    } else {
        ""
    }
    val leadingActions = remember(session, task, pinLabel, readLabel, colors.usageOrange, colors.control) {
        if (session != null) {
            listOf(
                SwipeRowAction(
                    icon = if (session.isPinned) KettuIcon.Unpin else KettuIcon.Pin,
                    label = pinLabel,
                    backgroundColor = colors.usageOrange,
                    onClick = { latestOnPinSession(session) },
                ),
                SwipeRowAction(
                    icon = KettuIcon.CheckDouble,
                    label = readLabel,
                    backgroundColor = colors.control,
                    onClick = { latestOnMarkSessionReadToggle(session) },
                ),
            )
        } else if (task != null) {
            listOf(
                SwipeRowAction(
                    icon = if (task.pinnedAt != null) KettuIcon.Unpin else KettuIcon.Pin,
                    label = pinLabel,
                    backgroundColor = colors.usageOrange,
                    onClick = { latestOnPinTask(task) },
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
                    if (session != null) latestOnArchiveSession(session)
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

    SwipeRevealRow(
        itemKey = "tsess_${node.id}",
        openedKey = openedSwipeKey,
        onOpenedKeyChange = onOpenedSwipeKeyChange,
        leadingActions = leadingActions,
        trailingActions = trailingActions,
        contentBackground = colors.app,
        idleBackground = colors.app,
        modifier = modifier.dustAnchor(key = dustKey, part = DustPart.Primary, background = colors.app),
    ) { isRevealed, close ->
        Box(modifier = Modifier.fillMaxWidth()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 40.dp)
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
                        AgentMark(agentId = session.agentId, size = 18.dp)
                    }
                }

                // 单行标题（15.sp，未读加粗）
                Text(
                    text = node.title,
                    style = KettuType.rowTitle.copy(
                        fontSize = 15.sp,
                        fontWeight = if (node.isUnread) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )

                // 行尾紧凑状态
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (node.pinnedAt != null) {
                        KettuIconView(icon = KettuIcon.Pin, size = 11.dp, tint = colors.faint)
                    }

                    // 有子会话/步骤时仅以轻量胶囊提示，不做三层缩进
                    if (node.children.isNotEmpty()) {
                        Row(
                            modifier = Modifier
                                .height(18.dp)
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.subtle)
                                .padding(horizontal = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.5.dp),
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Subsession,
                                size = 11.dp,
                                tint = colors.faint,
                            )
                            Text(
                                text = node.children.size.toString(),
                                style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium).tabular,
                                color = colors.ink3,
                                maxLines = 1,
                                softWrap = false,
                            )
                        }
                    }

                    HomeTreeSessionTrailingStatus(
                        node = node,
                        online = online,
                        nowMs = nowMs,
                    )
                }
            }

            // 长按原生会话/任务操作菜单（懒挂载，未长按前零 DropdownMenu 节点开销）
            if (menuEverOpened || menuOpen) {
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                if (session != null) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = if (session.isPinned) KettuStrings.t("Unpin") else KettuStrings.t("Pin"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = {
                            KettuIconView(
                                icon = if (session.isPinned) KettuIcon.Unpin else KettuIcon.Pin,
                                size = 16.dp,
                                tint = colors.ink,
                            )
                        },
                        onClick = {
                            menuOpen = false
                            onPinSession(session)
                        },
                    )
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = KettuStrings.t("Rename…"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            menuOpen = false
                            onRenameSession(session)
                        },
                    )
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = if (session.isUnread) {
                                    KettuStrings.t("Mark as read")
                                } else {
                                    KettuStrings.t("Mark as unread")
                                },
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = { KettuIconView(icon = KettuIcon.CheckDouble, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            menuOpen = false
                            onMarkSessionReadToggle(session)
                        },
                    )
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = KettuStrings.t("Archive"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            menuOpen = false
                            onArchiveSession(session)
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
                        onClick = {
                            menuOpen = false
                            onDeleteSession(session)
                        },
                    )
                } else if (task != null) {
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = if (task.pinnedAt != null) KettuStrings.t("Unpin") else KettuStrings.t("Pin"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = {
                            KettuIconView(
                                icon = if (task.pinnedAt != null) KettuIcon.Unpin else KettuIcon.Pin,
                                size = 16.dp,
                                tint = colors.ink,
                            )
                        },
                        onClick = {
                            menuOpen = false
                            onPinTask(task)
                        },
                    )
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = KettuStrings.t("Archive"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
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
                        onClick = {
                            menuOpen = false
                            onDeleteTask(task)
                        },
                    )
                }
            }
            }
        }
    }
}

/** 展开树子会话行尾主状态：Waiting > Running（可选 Plan 迷你环 + 九点阵）> Limit/Failed 红标 > Unread 蓝点 + 时间 > 相对时间。 */
@Composable
private fun HomeTreeSessionTrailingStatus(
    node: HomeNode,
    online: Boolean,
    nowMs: Long,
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

        node.isUnread -> {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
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
