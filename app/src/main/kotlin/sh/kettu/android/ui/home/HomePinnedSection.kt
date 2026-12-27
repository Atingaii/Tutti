package cn.sparkon.tutti.ui.home

import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotAvatarView
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.PinMenuDropdownEntry
import cn.sparkon.tutti.ui.common.PinPlacesDropdownMenu
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.common.TypingDotsCapsule
import cn.sparkon.tutti.ui.common.WorkflowSegmentedRing
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.subagents.SubagentCountBadge
import cn.sparkon.tutti.ui.swarm.SwarmSidebarMemberRows
import cn.sparkon.tutti.ui.swarm.SwarmUiCoordinator
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepState
import sh.kettu.kit.model.TaskSummary
import sh.kettu.kit.model.buildPinMenuSpec
import sh.kettu.kit.model.deriveSwarmSidebarMembers

// ============================================================================
// Home Pinned section header & pinned Bot / Session / Task rows
// ============================================================================

/** Stable LazyColumn item keys shared across Pinned, computer-pinned, and Projects for smooth item moves. */
internal fun homePinnedBotItemKey(hostId: String, botId: String): String = "home_bot_${hostId}_${botId}"
internal fun homePinnedNodeItemKey(node: HomeNode): String = "home_node_${node.stableListKey}"
internal fun homeProjectItemKey(item: HomeProject, isTreeStyle: Boolean): String =
    if (isTreeStyle) "tree_hdr_${item.id}" else item.id

/** Collapsible **Pinned** section heading matching Home's Bots and Projects headings. */
@Composable
internal fun HomePinnedSectionHeader(
    count: Int,
    collapsed: Boolean,
    waitingCount: Int,
    runningCount: Int,
    anyOnlineRunning: Boolean,
    onToggleCollapse: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val kettuHaptics = rememberKettuHaptics()
    val foldStateDesc = if (collapsed) {
        KettuStrings.t("Double-tap to expand")
    } else {
        KettuStrings.t("Double-tap to collapse")
    }

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(start = 16.dp, end = 14.dp, top = 12.dp, bottom = 4.dp),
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
            KettuIconView(icon = KettuIcon.Pin, size = 14.dp, tint = colors.ink2)
            Text(
                text = KettuStrings.t("Pinned (section)"),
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
            KettuIconView(
                icon = if (collapsed) KettuIcon.ChevronRight else KettuIcon.ChevronDown,
                size = 12.dp,
                tint = colors.faint,
            )
        }

        if (collapsed && waitingCount > 0) {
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
                    text = KettuStrings.tf("%lld waiting", waitingCount),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium).tabular,
                    color = colors.att,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        } else if (collapsed && runningCount > 0) {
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
                InlineRunDots(live = anyOnlineRunning, dotSize = 2.8.dp)
                Text(
                    text = KettuStrings.tf("%d running", runningCount),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium).tabular,
                    color = colors.ink2,
                    maxLines = 1,
                    softWrap = false,
                )
            }
        }
    }
}

/**
 * Compact Bot row rendered inside Home's **Pinned** section (or under a computer's computer-pinned
 * area in By-computer mode). Shows faint computer name on the second line when [showHostName] is true.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun HomePinnedBotRow(
    item: HomeBotItem,
    isTreeStyle: Boolean,
    showHostName: Boolean,
    nowMs: Long,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onOpenBot: () -> Unit,
    onPeekBot: () -> Unit,
    onSwipePinBot: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    val bot = item.bot
    val hostState = item.hostState
    val visual = hostState.effectiveLinkVisual(nowMs)
    val online = visual == HostLinkVisual.Online
    val offline = visual == HostLinkVisual.Offline

    val asks = bot.totalWaitingCount > 0 ||
        bot.effectiveStatus == BotStatus.NEEDS_YOU ||
        hostState.waitingBotWorkCount(bot.id) > 0
    val runs = bot.activeCount > 0 || bot.effectiveStatus == BotStatus.RUNNING
    val botUnread = bot.unread ||
        bot.allChats.any { chat ->
            chat.unread == true ||
                chat.sessionId?.let { sid ->
                    hostState.session(sid)?.attention == SessionAttention.UNREAD
                } == true
        } ||
        bot.mainSessionId?.let { mid ->
            hostState.session(mid)?.attention == SessionAttention.UNREAD
        } == true

    val latestOnSwipePin by rememberUpdatedState(onSwipePinBot)
    val pinSwipeLabel = KettuStrings.t("Pin")
    val leadingActions = remember(online, hostState.supportsSidebarPins, pinSwipeLabel, colors.usageOrange) {
        if (online || !hostState.supportsSidebarPins) {
            listOf(
                SwipeRowAction(
                    icon = KettuIcon.Pin,
                    label = pinSwipeLabel,
                    backgroundColor = colors.usageOrange,
                    onClick = { latestOnSwipePin() },
                ),
            )
        } else {
            emptyList()
        }
    }

    val statusText: String = when {
        asks -> {
            val count = maxOf(1, bot.totalWaitingCount, hostState.waitingBotWorkCount(bot.id))
            if (count > 1) KettuStrings.tf("%lld waiting", count) else KettuStrings.t("Needs your answer")
        }
        runs -> {
            val active = maxOf(1, bot.activeCount)
            KettuStrings.tf("%d running", active)
        }
        bot.paused -> KettuStrings.t("Paused")
        offline -> if (showHostName) KettuStrings.t("Offline") else KettuStrings.tf("%@ is offline", hostState.name)
        bot.description.isNotBlank() -> bot.description
        else -> KettuStrings.t("Nothing to do right now")
    }
    val statusColor = when {
        asks -> colors.att
        runs -> colors.ink2
        else -> colors.ink3
    }

    SwipeRevealRow(
        itemKey = "pbot_${item.key}",
        openedKey = openedSwipeKey,
        onOpenedKeyChange = onOpenedSwipeKeyChange,
        leadingActions = leadingActions,
        contentBackground = colors.app,
        idleBackground = Color.Transparent,
        modifier = modifier,
    ) { isRevealed, close ->
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .swipeRevealSemantics()
                .combinedClickable(
                    onClick = {
                        if (isRevealed || openedSwipeKey != null) {
                            close()
                            onOpenedSwipeKeyChange(null)
                        } else {
                            onOpenBot()
                        }
                    },
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        onPeekBot()
                    },
                )
                .alpha(if (offline || bot.paused) 0.5f else 1f)
                .padding(
                    horizontal = if (isTreeStyle) 20.dp else 16.dp,
                    vertical = if (isTreeStyle) 7.dp else 10.dp,
                ),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(if (isTreeStyle) 10.dp else 12.dp),
        ) {
            Box {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = if (isTreeStyle) 28.dp else 36.dp,
                    botId = bot.id,
                    host = item.host,
                    status = bot.effectiveStatus,
                    unread = botUnread,
                    isPrivate = bot.isPrivate,
                    offline = offline,
                    ground = colors.app,
                )
                if (asks) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .offset(x = 3.dp, y = (-3).dp)
                            .size(11.dp)
                            .clip(CircleShape)
                            .background(colors.app),
                        contentAlignment = Alignment.Center,
                    ) {
                        AttentionDot(size = 7.dp)
                    }
                } else if (runs && !isTreeStyle) {
                    TypingDotsCapsule(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .offset(x = 5.dp, y = 4.dp),
                    )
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
                        text = bot.name,
                        style = KettuType.rowTitle.copy(
                            fontSize = if (isTreeStyle) 15.sp else 15.5.sp,
                            fontWeight = if (asks || botUnread) FontWeight.SemiBold else FontWeight.Medium,
                        ),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    when {
                        runs && isTreeStyle -> {
                            DotMatrix(
                                size = 12.dp,
                                color = if (online) colors.fox else colors.faint,
                                animated = online,
                            )
                        }
                        bot.sortTimestamp > 0.0 -> {
                            Text(
                                text = formatRelativeClock(bot.sortTimestamp, nowMs),
                                style = KettuType.facts.copy(fontSize = 12.5.sp).tabular,
                                color = colors.faint,
                                maxLines = 1,
                                softWrap = false,
                            )
                        }
                    }
                    if (botUnread && !asks && !runs) {
                        Box(
                            modifier = Modifier
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(colors.control),
                        )
                    }
                }

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = statusText,
                        style = KettuType.facts.copy(
                            fontSize = if (isTreeStyle) 12.5.sp else 13.sp,
                            fontWeight = if (asks) FontWeight.Medium else FontWeight.Normal,
                        ),
                        color = statusColor,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    if (showHostName) {
                        FaintHostSecondLineTag(hostState = hostState)
                    }
                }
            }
        }
    }
}

/**
 * Top-level pinned Session or Task row rendered inside Home's **Pinned** section (or under a
 * computer's computer-pinned area in By-computer mode).
 *
 * Supports both Drilldown and Tree styles, faint computer name on line 2 when [showHostName],
 * swipe-to-pin (always opening places) / read / archive / delete, RowDust, and full context menu.
 */
@OptIn(ExperimentalFoundationApi::class)
@Composable
internal fun HomePinnedNodeRow(
    app: AppModel,
    node: HomeNode,
    foldedParents: Set<String> = emptySet(),
    isTreeStyle: Boolean,
    showHostName: Boolean,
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
    val hostState = node.hostState
    val visual = hostState.effectiveLinkVisual(nowMs)
    val online = visual == HostLinkVisual.Online
    val offline = visual == HostLinkVisual.Offline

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
        task?.pinnedAt,
        task?.pinScope,
        showComputerPlace,
        hostState.supportsSidebarPins,
    ) {
        when {
            session != null -> buildPinMenuSpec(
                kind = if (session.scratch) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
                isPinned = session.isPinned,
                rawScope = session.pinScope,
                showComputerPlace = showComputerPlace,
                hostSupportsSidebarPins = hostState.supportsSidebarPins,
            )
            task != null -> buildPinMenuSpec(
                kind = PinTargetKind.TASK,
                isPinned = task.isPinned,
                rawScope = task.pinScope,
                showComputerPlace = showComputerPlace,
                hostSupportsSidebarPins = hostState.supportsSidebarPins,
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
    val leadingActions = remember(session, task, online, pinLabel, readLabel, colors.usageOrange, colors.control) {
        if (!online) {
            emptyList()
        } else if (session != null) {
            listOf(
                SwipeRowAction(
                    icon = KettuIcon.Pin,
                    label = pinLabel,
                    backgroundColor = colors.usageOrange,
                    onClick = { latestOnOpenPinSessionSheet(session) },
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
    val trailingActions = remember(session, task, online, archiveLabel, deleteLabel, colors.info, colors.danger) {
        if (!online) {
            emptyList()
        } else {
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
            itemKey = "pnode_${node.id}",
            openedKey = openedSwipeKey,
            onOpenedKeyChange = onOpenedSwipeKeyChange,
            leadingActions = leadingActions,
            trailingActions = trailingActions,
            contentBackground = colors.app,
            idleBackground = Color.Transparent,
            modifier = Modifier.dustAnchor(key = dustKey, part = DustPart.Primary, background = colors.app),
        ) { isRevealed, close ->
            Box(modifier = Modifier.fillMaxWidth()) {
                val onRowTap: () -> Unit = {
                    if (isRevealed || openedSwipeKey != null) {
                        close()
                        onOpenedSwipeKeyChange(null)
                    } else if (session != null) {
                        onOpenSession(session.id)
                    } else if (task != null) {
                        onOpenTask(task.id)
                    }
                }
                val onRowLongClick: () -> Unit = {
                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                    menuEverOpened = true
                    menuOpen = true
                }

                if (isTreeStyle) {
                    HomePinnedTreeNodeContent(
                        app = app,
                        node = node,
                        session = session,
                        task = task,
                        expanded = expanded,
                        onToggleExpand = { app.toggleFoldParent(node.id) },
                        isWorktree = isWorktree,
                        isMuted = isMuted,
                        showHostName = showHostName,
                        online = online,
                        offline = offline,
                        nowMs = nowMs,
                        onClick = onRowTap,
                        onLongClick = onRowLongClick,
                        onNavigate = onNavigate,
                    )
                } else {
                    HomePinnedDrilldownNodeContent(
                        app = app,
                        node = node,
                        session = session,
                        task = task,
                        expanded = expanded,
                        onToggleExpand = { app.toggleFoldParent(node.id) },
                        isWorktree = isWorktree,
                        isMuted = isMuted,
                        showHostName = showHostName,
                        offline = offline,
                        nowMs = nowMs,
                        onClick = onRowTap,
                        onLongClick = onRowLongClick,
                        onNavigate = onNavigate,
                    )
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
                        hostName = hostState.name,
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
                indentStart = if (isTreeStyle) 50.dp else 56.dp,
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
                indentStart = if (isTreeStyle) 42.dp else 46.dp,
                indentEnd = if (isTreeStyle) 20.dp else 16.dp,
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

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomePinnedTreeNodeContent(
    app: AppModel,
    node: HomeNode,
    session: SessionSummary?,
    task: TaskSummary?,
    expanded: Boolean,
    onToggleExpand: () -> Unit,
    isWorktree: Boolean,
    isMuted: Boolean,
    showHostName: Boolean,
    online: Boolean,
    offline: Boolean,
    nowMs: Long,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val showUnread = node.showsUnreadIndicator(expanded = expanded)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 42.dp)
            .swipeRevealSemantics()
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
            .alpha(if (offline) 0.5f else 1f)
            .padding(horizontal = 20.dp, vertical = 5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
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

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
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

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    if (isMuted) {
                        KettuIconView(icon = KettuIcon.BellOff, size = 12.dp, tint = colors.faint)
                    }
                    if (node.children.isNotEmpty()) {
                        HomeNodeExpandPill(
                            count = node.children.size,
                            expanded = expanded,
                            isTask = node.isTask,
                            compact = true,
                            onToggle = onToggleExpand,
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

            if (showHostName) {
                val projectLabel = if (node.scratch) {
                    KettuStrings.t("No project")
                } else {
                    node.hostState.projectDisplayName(node.projectPath)
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = projectLabel,
                        style = KettuType.facts.copy(fontSize = 12.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    Text(
                        text = "·",
                        style = KettuType.facts.copy(fontSize = 12.sp),
                        color = colors.faint,
                    )
                    FaintHostSecondLineTag(hostState = node.hostState, compact = true)
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomePinnedDrilldownNodeContent(
    app: AppModel,
    node: HomeNode,
    session: SessionSummary?,
    task: TaskSummary?,
    expanded: Boolean,
    onToggleExpand: () -> Unit,
    isWorktree: Boolean,
    isMuted: Boolean,
    showHostName: Boolean,
    offline: Boolean,
    nowMs: Long,
    onClick: () -> Unit,
    onLongClick: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val showUnread = node.showsUnreadIndicator(expanded = expanded)
    val projectLabel = if (node.scratch) {
        KettuStrings.t("No project")
    } else {
        node.hostState.projectDisplayName(node.projectPath)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .swipeRevealSemantics()
            .combinedClickable(onClick = onClick, onLongClick = onLongClick)
            .alpha(if (offline) 0.48f else 1f)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box {
            if (task != null) {
                WorkflowSegmentedRing(
                    steps = task.toSegmentStates(),
                    size = 32.dp,
                    strokeWidth = 3.dp,
                )
            } else if (session != null) {
                SessionAgentBubble(session.agentId)
            }
            if (node.needsYou) {
                Box(
                    modifier = Modifier
                        .align(Alignment.TopEnd)
                        .offset(x = 3.dp, y = (-3).dp)
                        .size(11.dp)
                        .clip(CircleShape)
                        .background(colors.app),
                    contentAlignment = Alignment.Center,
                ) {
                    AttentionDot(size = 8.dp)
                }
            } else if (node.running) {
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
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = node.title,
                    style = KettuType.rowTitle.copy(
                        fontWeight = if (showUnread || node.needsYou) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (isWorktree) {
                    KettuIconView(icon = KettuIcon.GitFork, size = 12.dp, tint = colors.faint)
                }
                if (isMuted) {
                    KettuIconView(icon = KettuIcon.BellOff, size = 12.dp, tint = colors.faint)
                }
                if (node.updatedAt > 0.0) {
                    val clockText = if (node.needsYou || node.running) {
                        formatShortAgo(node.updatedAt, nowMs)
                    } else {
                        formatRelativeClock(node.updatedAt, nowMs)
                    }
                    Text(
                        text = clockText,
                        style = KettuType.facts.tabular,
                        color = colors.ink3,
                    )
                }
                if (showUnread) {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(colors.control),
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val (subText, subColor, subBold) = when {
                    node.needsYou -> Triple(KettuStrings.t("Waiting"), colors.att, true)
                    node.running -> {
                        val plan = session?.activeRunPlan()
                        val txt = when {
                            plan != null -> KettuStrings.tf("Running · Step %d/%d", plan.number, plan.total)
                            task != null -> {
                                val stepName = task.steps.firstOrNull { it.state == StepState.RUNNING }?.name
                                if (!stepName.isNullOrBlank()) stepName else KettuStrings.t("Running")
                            }
                            else -> KettuStrings.t("Running")
                        }
                        Triple(txt, colors.ink2, false)
                    }
                    session != null && node.waitsOnBackground ->
                        Triple(BackgroundWords.of(session).orEmpty().ifBlank { projectLabel }, colors.ink3, false)
                    node.stoppedReason == LastTurn.Reason.LIMIT ->
                        Triple(KettuStrings.t("Limit"), colors.danger, false)
                    node.stoppedReason == LastTurn.Reason.FAILED ->
                        Triple(KettuStrings.t("Failed"), colors.danger, false)
                    node.isInterrupted ->
                        Triple(KettuStrings.t("Interrupted"), colors.warning, true)
                    else -> Triple(projectLabel, colors.ink3, false)
                }
                Text(
                    text = subText,
                    style = KettuType.facts.copy(
                        fontWeight = if (subBold) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = subColor,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (session != null) {
                    SubagentCountBadge(app = app, host = node.host, sessionId = session.id, onNavigate = onNavigate)
                }
                if (node.children.isNotEmpty()) {
                    HomeNodeExpandPill(
                        count = node.children.size,
                        expanded = expanded,
                        isTask = node.isTask,
                        compact = false,
                        onToggle = onToggleExpand,
                    )
                }
                if (showHostName) {
                    FaintHostSecondLineTag(hostState = node.hostState)
                }
            }
        }
    }
}

/** Faint computer icon + name used in the second line of rows inside Pinned when several computers are shown. */
@Composable
internal fun FaintHostSecondLineTag(
    hostState: cn.sparkon.tutti.app.HostUiState,
    compact: Boolean = false,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.widthIn(max = 136.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        HostSystemIcon(
            system = hostState.platform,
            size = if (compact) 10.dp else 11.dp,
            tint = colors.ink3,
        )
        Text(
            text = hostState.name,
            style = if (compact) KettuType.facts.copy(fontSize = 12.sp) else KettuType.facts,
            color = colors.ink3,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
