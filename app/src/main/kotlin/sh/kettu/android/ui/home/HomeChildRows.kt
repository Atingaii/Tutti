package cn.sparkon.tutti.ui.home

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.semantics.stateDescription
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.ChildRowMenuKind
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.SessionIdCopyActions
import cn.sparkon.tutti.ui.common.copyResumeCommandToClipboard
import cn.sparkon.tutti.ui.common.copySessionIdToClipboard
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import sh.kettu.kit.model.SessionSummary

/**
 * Shared clickable pill that toggles expanding/collapsing child rows (started steps, "Started here",
 * and nested sub-sessions) under a workflow task or parent session across Home tree, Pinned, and
 * Project pages.
 */
@Composable
internal fun HomeNodeExpandPill(
    count: Int,
    expanded: Boolean,
    isTask: Boolean,
    onToggle: () -> Unit,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val kettuHaptics = rememberKettuHaptics()
    val toggleLabel = if (isTask) {
        if (expanded) KettuStrings.t("Collapse steps") else KettuStrings.t("Expand steps")
    } else {
        if (expanded) KettuStrings.t("Double-tap to collapse") else KettuStrings.t("Double-tap to expand")
    }
    Row(
        modifier = modifier
            .heightIn(min = if (compact) 24.dp else 26.dp)
            .clip(RoundedCornerShape(if (compact) 7.dp else 999.dp))
            .background(if (expanded) colors.lineSubtle else colors.subtle)
            .clickable {
                kettuHaptics.segmentTick()
                onToggle()
            }
            .semantics(mergeDescendants = true) {
                role = Role.Button
                contentDescription = toggleLabel
                stateDescription = if (expanded) {
                    KettuStrings.t("Double-tap to collapse")
                } else {
                    KettuStrings.t("Double-tap to expand")
                }
            }
            .padding(horizontal = if (compact) 6.dp else 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        if (compact) {
            KettuIconView(
                icon = KettuIcon.Subsession,
                size = 11.dp,
                tint = colors.faint,
            )
        }
        Text(
            text = count.toString(),
            style = KettuType.tag.copy(
                fontSize = if (compact) 11.sp else 11.5.sp,
                fontWeight = FontWeight.Medium,
            ).tabular,
            color = colors.ink2,
            maxLines = 1,
            softWrap = false,
        )
        KettuIconView(
            icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
            size = 10.dp,
            tint = colors.ink3,
        )
    }
}

/**
 * Loads missing workflow step session summaries (`tasks.sessions`) whenever an expanded workflow
 * task row is online, mirroring desktop `useTaskSessions`.
 */
@Composable
internal fun EnsureExpandedTaskSessionsLoaded(
    node: HomeNode,
    expanded: Boolean,
    online: Boolean,
) {
    val task = node.task ?: return
    val missingKey = remember(node.children) {
        node.children
            .filter { it.step != null && it.hostId.isNullOrBlank() && it.session == null && !it.sessionId.isNullOrBlank() }
            .joinToString(",") { it.sessionId.orEmpty() }
    }
    LaunchedEffect(task.id, expanded, online, missingKey) {
        if (expanded && online && missingKey.isNotEmpty()) {
            node.host.ensureTaskSessionsLoaded(task.id, missingKey)
        }
    }
}

/**
 * Renders the expandable child rows ("Started here", workflow step sessions, and nested
 * sub-sessions) beneath a parent [HomeNode].
 */
@Composable
internal fun HomeExpandableChildRows(
    app: AppModel,
    node: HomeNode,
    expanded: Boolean,
    showComputerPlace: Boolean,
    online: Boolean,
    dustKey: String,
    indentStart: Dp,
    indentEnd: Dp = 16.dp,
    onNavigate: (AppRoute) -> Unit,
    onOpenSession: (hostId: String, sessionId: String) -> Unit,
    onOpenTask: (taskId: String) -> Unit,
    onMarkSessionReadToggle: (SessionSummary) -> Unit,
    onRenameSession: (SessionSummary) -> Unit,
    onArchiveSessionAll: (SessionSummary) -> Unit,
    onArchiveSessionOnly: (SessionSummary) -> Unit,
    onDeleteSession: (SessionSummary) -> Unit,
) {
    val colors = Palette.colors
    EnsureExpandedTaskSessionsLoaded(node = node, expanded = expanded, online = online)

    AnimatedVisibility(visible = expanded && node.children.isNotEmpty()) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .dustAnchor(key = dustKey, part = DustPart.Children, background = colors.app)
                .padding(start = indentStart, end = indentEnd, bottom = 6.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            node.children.forEach { child ->
                HomeExpandableChildRow(
                    app = app,
                    host = node.host,
                    taskId = node.task?.id,
                    child = child,
                    showComputerPlace = showComputerPlace,
                    online = online,
                    onNavigate = onNavigate,
                    onOpenSession = onOpenSession,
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
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun HomeExpandableChildRow(
    app: AppModel,
    host: HostModel,
    taskId: String?,
    child: HomeChild,
    showComputerPlace: Boolean,
    online: Boolean,
    onNavigate: (AppRoute) -> Unit,
    onOpenSession: (hostId: String, sessionId: String) -> Unit,
    onOpenTask: (taskId: String) -> Unit,
    onMarkSessionReadToggle: (SessionSummary) -> Unit,
    onRenameSession: (SessionSummary) -> Unit,
    onArchiveSessionAll: (SessionSummary) -> Unit,
    onArchiveSessionOnly: (SessionSummary) -> Unit,
    onDeleteSession: (SessionSummary) -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val targetSessionId = child.sessionId
    val targetHostId = remember(child.hostId, host.id) {
        val remoteId = child.hostId?.takeIf { it.isNotBlank() }
        if (remoteId != null && app.hostById(remoteId) != null) remoteId else host.id
    }
    val canOpenSession = targetSessionId != null &&
        (child.hostId.isNullOrBlank() || app.hostById(child.hostId) != null)
    val canOpenTask = !canOpenSession && child.step != null && !taskId.isNullOrBlank()
    val showUnread = child.showsUnreadDot
    val menuState = remember(targetSessionId, child.session, child.step != null) {
        SessionIdCopyActions.resolveChildRowContextMenu(
            stepSessionId = targetSessionId,
            session = child.session,
            isStepRow = child.step != null,
        )
    }
    var menuOpen by remember(child.id) { mutableStateOf(false) }
    var menuEverOpened by remember(child.id) { mutableStateOf(false) }

    val rowTitle = remember(child.startedHere, child.step?.name, child.roundNumber, child.session?.title) {
        when {
            child.startedHere -> KettuStrings.t("Started here")
            child.step != null -> {
                val base = child.step.name.ifBlank { child.session?.displayTitle.orEmpty() }
                val rn = child.roundNumber
                if (rn != null) KettuStrings.tf("%@ · Round %lld", base, rn) else base
            }
            else -> child.session?.displayTitle.orEmpty()
        }
    }

    Box(modifier = Modifier.fillMaxWidth()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = ((child.level - 1).coerceAtLeast(0) * 12).dp)
                .clip(RoundedCornerShape(10.dp))
                .combinedClickable(
                    enabled = canOpenSession || canOpenTask || menuState.hasContextMenu,
                    onClick = {
                        when {
                            canOpenSession -> onOpenSession(targetHostId, targetSessionId)
                            canOpenTask -> onOpenTask(taskId)
                        }
                    },
                    onLongClick = if (menuState.hasContextMenu) {
                        {
                            haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                            menuEverOpened = true
                            menuOpen = true
                        }
                    } else {
                        null
                    },
                )
                .padding(horizontal = 8.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (child.startedHere) {
                KettuIconView(icon = KettuIcon.Chat, size = 14.dp, tint = colors.faint)
            } else {
                KettuIconView(icon = KettuIcon.Subsession, size = 13.dp, tint = colors.faint)
                val aid = child.agentId
                if (!aid.isNullOrBlank()) {
                    AgentMark(agentId = aid, size = 14.dp)
                } else if (child.step != null) {
                    KettuIconView(icon = KettuIcon.User, size = 14.dp, tint = colors.ink3)
                }
            }

            Text(
                text = rowTitle,
                style = KettuType.facts.copy(
                    fontSize = 13.5.sp,
                    fontWeight = if (showUnread || child.waits || child.failed) FontWeight.SemiBold else FontWeight.Normal,
                ),
                color = when {
                    child.waits -> colors.att
                    child.failed -> colors.dangerStrong
                    child.interrupted -> colors.warning
                    showUnread -> colors.ink
                    else -> colors.ink2
                },
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )

            when {
                child.waits -> AttentionDot(size = 7.dp)
                child.failed -> KettuIconView(icon = KettuIcon.AlertCircle, size = 13.dp, tint = colors.dangerStrong)
                child.interrupted -> KettuIconView(icon = KettuIcon.AlertCircle, size = 13.dp, tint = colors.warning)
                child.running -> DotMatrix(size = 11.dp, color = colors.fox)
                child.waitsOnBackground -> BackgroundTasksMark(session = child.session, size = 11.dp)
                showUnread -> Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.control),
                )
            }
        }

        if (menuState.hasContextMenu && (menuEverOpened || menuOpen)) {
            DropdownMenu(
                expanded = menuOpen,
                onDismissRequest = { menuOpen = false },
            ) {
                when (menuState.kind) {
                    ChildRowMenuKind.FULL_SESSION -> {
                        val childSession = child.session
                        if (childSession != null) {
                            HomeSessionContextMenuItems(
                                app = app,
                                host = host,
                                session = childSession,
                                showComputerPlace = showComputerPlace,
                                hasKids = false,
                                online = online,
                                onDismiss = { menuOpen = false },
                                onNavigate = onNavigate,
                                onOpenPinPlaces = {},
                                onPinDirect = {},
                                onMarkReadToggle = { onMarkSessionReadToggle(childSession) },
                                onRename = { onRenameSession(childSession) },
                                onArchiveAll = { onArchiveSessionAll(childSession) },
                                onArchiveOnlyThis = { onArchiveSessionOnly(childSession) },
                                onDelete = { onDeleteSession(childSession) },
                            )
                        }
                    }

                    ChildRowMenuKind.STEP_COPY_ONLY -> {
                        if (menuState.hasCopyResumeCommand) {
                            val resumeCmd = menuState.resumeCommand!!
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = KettuStrings.t("Copy resume command"),
                                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                        color = colors.ink,
                                    )
                                },
                                leadingIcon = { KettuIconView(icon = KettuIcon.Terminal, size = 16.dp, tint = colors.ink) },
                                onClick = {
                                    menuOpen = false
                                    copyResumeCommandToClipboard(context = context, app = app, resumeCommand = resumeCmd)
                                },
                            )
                        }
                        if (menuState.hasCopySessionId) {
                            val copySessionId = menuState.sessionId!!
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = KettuStrings.t("Copy session ID"),
                                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                        color = colors.ink,
                                    )
                                },
                                leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.ink) },
                                onClick = {
                                    menuOpen = false
                                    copySessionIdToClipboard(context = context, app = app, sessionId = copySessionId)
                                },
                            )
                        }
                    }

                    ChildRowMenuKind.NONE -> Unit
                }
            }
        }
    }
}

/** Resolves whether [node] is expanded in tree/list views given persisted [foldedParents]. */
internal fun isHomeNodeExpanded(node: HomeNode, foldedParents: Set<String>): Boolean {
    val toggled = node.id in foldedParents
    return if (node.defaultOpen) !toggled else toggled
}

/** Shared navigation target for opening a child session (falling back to the node's host). */
internal fun openChildSessionRoute(hostId: String, sessionId: String): AppRoute =
    AppRoute.Session(SessionRef(hostId, sessionId))
