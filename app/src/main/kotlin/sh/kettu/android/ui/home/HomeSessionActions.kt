package cn.sparkon.tutti.ui.home

import android.net.Uri
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ColumnScope
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.DropdownMenuItem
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
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.app.shouldApplyDeferredNavigation
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.bots.BotAvatarView
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PinMenuDropdownEntry
import cn.sparkon.tutti.ui.common.PinPlacesDropdownMenu
import cn.sparkon.tutti.ui.common.SessionIdCopyActions
import cn.sparkon.tutti.ui.common.copyResumeCommandToClipboard
import cn.sparkon.tutti.ui.common.copySessionIdToClipboard
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.client.runningWork
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.PinScope
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.RunningWork
import sh.kettu.kit.model.SessionSort
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.buildPinMenuSpec

/** Request payload for confirming archive of a session that has running sub-sessions. */
internal data class ArchiveSessionAsk(
    val host: HostModel,
    val summary: SessionSummary,
    val kids: List<SessionSummary>,
)

/**
 * Resolves whether archiving [summary] requires confirmation (any descendant user sub-session
 * is currently working), or archives directly with an Undo toast.
 */
internal fun handleArchiveSessionRequest(
    app: AppModel,
    host: HostModel,
    summary: SessionSummary,
    onAsk: (ArchiveSessionAsk) -> Unit,
) {
    val kids = ProjectRpcActions.userSubSessionsOf(host.state.value, summary.id)
    if (kids.any { it.hasOpenTurn }) {
        onAsk(ArchiveSessionAsk(host = host, summary = summary, kids = kids))
    } else {
        archiveSessionWithUndo(app = app, host = host, summary = summary, cascadeChildren = true)
    }
}

/** Archives [summary] (clearing any pin) and shows an Undo toast that restores the pin place. */
internal fun archiveSessionWithUndo(
    app: AppModel,
    host: HostModel,
    summary: SessionSummary,
    cascadeChildren: Boolean,
) {
    host.archiveSession(
        sessionId = summary.id,
        cascadeChildren = cascadeChildren,
        showUndoToast = true,
    )
}

/**
 * Full session long-press menu:
 * Stop (while running), Pin (top-level user sessions only, opening pin places), Mark as read/unread,
 * Rename…, Mute/Unmute notifications, Fork, New sub-session, Pull request #N, Copy resume command,
 * Copy session ID, Archive (or Archive all + Archive only this session), and Delete….
 */
@Composable
internal fun ColumnScope.HomeSessionContextMenuItems(
    app: AppModel,
    host: HostModel,
    session: SessionSummary,
    hasKids: Boolean,
    online: Boolean,
    showComputerPlace: Boolean,
    onDismiss: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenPinPlaces: () -> Unit,
    onPinDirect: (PinPlace?) -> Unit,
    onMarkReadToggle: () -> Unit,
    onRename: () -> Unit,
    onArchiveAll: () -> Unit,
    onArchiveOnlyThis: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val hostState = host.state.collectAsState()
    val supportsPins by remember(hostState) { derivedStateOf { hostState.value.supportsSidebarPins } }
    val isMuted = remember(host.cachedNotificationChoices.muted, session.id) {
        session.id in host.cachedNotificationChoices.muted
    }
    val copyActions = remember(session) { SessionIdCopyActions.contextActionsFor(session) }
    val canPin = session.parentId == null && !session.isBotWork && !session.isBotMain
    val pinSpec = remember(
        canPin,
        session.pinnedAt,
        session.pinScope,
        session.scratch,
        showComputerPlace,
        supportsPins,
    ) {
        if (!canPin) {
            null
        } else {
            buildPinMenuSpec(
                kind = if (session.scratch) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
                isPinned = session.isPinned,
                rawScope = session.pinScope,
                showComputerPlace = showComputerPlace,
                hostSupportsSidebarPins = supportsPins,
            )
        }
    }

    if (session.hasOpenTurn) {
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Stop"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.Stop, size = 16.dp, tint = colors.ink) },
            enabled = online,
            onClick = {
                onDismiss()
                app.launchPersistentAction {
                    runCatchingActive { host.client.cancel(session.id) }
                        .onFailure { host.reportActionError(it.message) }
                }
            },
        )
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
    }

    if (pinSpec != null) {
        PinMenuDropdownEntry(
            spec = pinSpec,
            enabled = online,
            onDismissParent = onDismiss,
            onOpenPlaces = onOpenPinPlaces,
            onPickPlace = { place -> onPinDirect(place) },
            onUnpin = { onPinDirect(null) },
        )
    }

    DropdownMenuItem(
        text = {
            Text(
                text = if (session.isUnread) KettuStrings.t("Mark as read") else KettuStrings.t("Mark as unread"),
                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                color = colors.ink,
            )
        },
        leadingIcon = {
            KettuIconView(
                icon = if (session.isUnread) KettuIcon.Circle else KettuIcon.Inbox,
                size = 16.dp,
                tint = colors.ink,
            )
        },
        enabled = online,
        onClick = {
            onDismiss()
            onMarkReadToggle()
        },
    )

    DropdownMenuItem(
        text = { Text(KettuStrings.t("Rename…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
        leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.ink) },
        enabled = online,
        onClick = {
            onDismiss()
            onRename()
        },
    )

    DropdownMenuItem(
        text = {
            Text(
                text = if (isMuted) KettuStrings.t("Unmute notifications") else KettuStrings.t("Mute notifications"),
                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                color = colors.ink,
            )
        },
        leadingIcon = {
            KettuIconView(
                icon = if (isMuted) KettuIcon.Bell else KettuIcon.BellOff,
                size = 16.dp,
                tint = colors.ink,
            )
        },
        enabled = online,
        onClick = {
            onDismiss()
            app.launchPersistentAction {
                ProjectRpcActions.setSessionMuted(host, session.id, !isMuted)
                    .onSuccess { mutedNow ->
                        app.showToast(
                            if (mutedNow) KettuStrings.t("Notifications muted") else KettuStrings.t("Notifications unmuted"),
                        )
                    }
                    .onFailure { host.reportActionError(it.message) }
            }
        },
    )

    HorizontalDivider(thickness = 0.5.dp, color = colors.line)

    DropdownMenuItem(
        text = { Text(KettuStrings.t("Fork"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
        leadingIcon = { KettuIconView(icon = KettuIcon.GitFork, size = 16.dp, tint = colors.ink) },
        enabled = online,
        onClick = {
            val originPlace = app.currentNavigationPlace()
            onDismiss()
            app.launchPersistentAction {
                runCatchingActive { host.client.fork(session.id) }
                    .onSuccess { forked ->
                        host.refreshAll()
                        if (shouldApplyDeferredNavigation(originPlace, app.currentNavigationPlace())) {
                            onNavigate(AppRoute.Session(SessionRef(host.id, forked.id)))
                        }
                    }
                    .onFailure { host.reportActionError(it.message) }
            }
        },
    )

    DropdownMenuItem(
        text = { Text(KettuStrings.t("New sub-session"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
        leadingIcon = { KettuIconView(icon = KettuIcon.Subsession, size = 16.dp, tint = colors.ink) },
        enabled = online,
        onClick = {
            onDismiss()
            onNavigate(AppRoute.NewSubSession(SessionRef(host.id, session.id)))
        },
    )

    if (copyActions.hasAnyAction) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        if (copyActions.hasPullRequest) {
            val prUrl = copyActions.pullRequestUrl!!
            val prNumber = copyActions.pullRequestNumber!!
            DropdownMenuItem(
                text = {
                    Text(
                        text = KettuStrings.tf("Pull request #%@", prNumber.toString()),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Pr, size = 16.dp, tint = colors.ink) },
                onClick = {
                    onDismiss()
                    runCatching {
                        CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(prUrl))
                    }
                },
            )
        }
        if (copyActions.hasCopyResumeCommand) {
            val resumeCmd = copyActions.resumeCommand!!
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Copy resume command"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Terminal, size = 16.dp, tint = colors.ink) },
                onClick = {
                    onDismiss()
                    copyResumeCommandToClipboard(context = context, app = app, resumeCommand = resumeCmd)
                },
            )
        }
        if (copyActions.hasCopySessionId) {
            val copySessionId = copyActions.sessionId!!
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Copy session ID"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.ink) },
                onClick = {
                    onDismiss()
                    copySessionIdToClipboard(context = context, app = app, sessionId = copySessionId)
                },
            )
        }
    }

    HorizontalDivider(thickness = 0.5.dp, color = colors.line)

    if (session.parentId == null) {
        if (hasKids) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Archive all"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onArchiveAll()
                },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Archive only this session"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Doc, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onArchiveOnlyThis()
                },
            )
        } else {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Archive"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onArchiveAll()
                },
            )
        }
    }

    DropdownMenuItem(
        text = { Text(KettuStrings.t("Delete…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.danger) },
        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.danger) },
        enabled = online,
        onClick = {
            onDismiss()
            onDelete()
        },
    )
}

/**
 * Confirmation bottom sheet shown before archiving a session whose sub-sessions are still running
 * (1:1 parity with iOS `ArchiveSheet`).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ArchiveSessionConfirmSheet(
    ask: ArchiveSessionAsk,
    app: AppModel,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var workById by remember(ask.summary.id) { mutableStateOf<Map<String, RunningWork>>(emptyMap()) }

    LaunchedEffect(ask.summary.id, ask.kids) {
        val ids = ask.kids.map { it.id }
        if (ids.isEmpty()) return@LaunchedEffect
        val list = runCatching { ask.host.client.runningWork(ids) }.getOrNull().orEmpty()
        workById = list.associateBy { it.sessionId }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 20.dp)
                .padding(top = 6.dp, bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Text(
                text = KettuStrings.tf("Archive “%@”?", ask.summary.displayTitle),
                style = KettuType.navTitle.copy(fontSize = 20.sp),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )

            Text(
                text = KettuStrings.tf("It has %lld sub-sessions:", ask.kids.size),
                style = KettuType.facts.copy(fontSize = 14.5.sp),
                color = colors.ink2,
            )

            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 14.dp,
                padding = PaddingValues(0.dp),
            ) {
                ask.kids.forEachIndexed { idx, kid ->
                    if (idx > 0) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    }
                    val rw = workById[kid.id]
                    val hasWork = rw != null && (
                        rw.turn || rw.waiting > 0 || rw.commands.isNotEmpty() ||
                            rw.tasks.isNotEmpty() || rw.subagents.isNotEmpty()
                        )
                    val live = kid.hasOpenTurn || hasWork
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        AgentMark(agentId = kid.agentId, size = 18.dp)
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Text(
                                text = kid.displayTitle,
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val detail = buildRunningWorkDetail(rw, kid.hasOpenTurn)
                            if (detail != null) {
                                Text(
                                    text = detail,
                                    style = KettuType.tag,
                                    color = if (live) colors.att else colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (live) {
                            DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                        }
                    }
                }
            }

            // Amber warning banner
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.warningTint)
                    .border(0.5.dp, colors.warning.copy(alpha = 0.25f), RoundedCornerShape(12.dp))
                    .padding(horizontal = 12.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Alert, size = 16.dp, tint = colors.warning)
                Text(
                    text = KettuStrings.t("Archiving all stops running sub-sessions."),
                    style = KettuType.facts,
                    color = colors.ink,
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                KettuButton(
                    text = KettuStrings.t("Archive only this"),
                    style = KettuButtonStyle.Subtle,
                    onClick = {
                        archiveSessionWithUndo(app, ask.host, ask.summary, cascadeChildren = false)
                        onDismiss()
                    },
                    modifier = Modifier.fillMaxWidth(),
                )
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .clickable {
                            archiveSessionWithUndo(app, ask.host, ask.summary, cascadeChildren = true)
                            onDismiss()
                        },
                    shape = RoundedCornerShape(12.dp),
                    color = colors.danger,
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 12.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = KettuStrings.t("Stop and archive all"),
                            style = KettuType.button.copy(fontWeight = FontWeight.SemiBold),
                            color = Color.White,
                        )
                    }
                }
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Ghost,
                    onClick = onDismiss,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

private fun buildRunningWorkDetail(rw: RunningWork?, working: Boolean): String? {
    if (rw != null) {
        val parts = mutableListOf<String>()
        if (rw.waiting > 0) parts.add(KettuStrings.tf("%lld waiting", rw.waiting))
        if (rw.turn) parts.add(KettuStrings.t("Running"))
        if (rw.commands.isNotEmpty()) parts.add(rw.commands.first())
        if (rw.subagents.isNotEmpty()) parts.add(KettuStrings.tf("%d sub-agents", rw.subagents.size))
        if (rw.tasks.isNotEmpty()) parts.add(KettuStrings.tf("%d tasks", rw.tasks.size))
        if (parts.isNotEmpty()) return parts.joinToString(" · ")
    }
    return if (working) KettuStrings.t("Running") else null
}

/**
 * Full iOS-parity project context menu for Home project rows (both Project List & Tree modes).
 */
@Composable
internal fun HomeProjectContextMenu(
    item: HomeProject,
    expanded: Boolean,
    showOpenProject: Boolean,
    online: Boolean,
    showComputerPlace: Boolean,
    onDismiss: () -> Unit,
    onOpenProject: () -> Unit,
    onNewSession: () -> Unit,
    onMarkAllRead: () -> Unit,
    onPinPlace: (PinPlace?) -> Unit,
    onChangeSessionSort: (SessionSort) -> Unit,
    onEditProject: () -> Unit,
    onWorktreeSettings: () -> Unit,
    onImportSessions: () -> Unit,
    onShowArchived: () -> Unit,
    onOpenPanel: (SessionPanelKind) -> Unit,
    onOpenTerminal: () -> Unit,
    onArchiveProject: () -> Unit,
    onRemoveProject: () -> Unit,
) {
    val colors = Palette.colors
    var sortSubmenuOpen by remember(item.id) { mutableStateOf(false) }
    var pinSubmenuOpen by remember(item.id) { mutableStateOf(false) }
    val pinSpec = remember(
        item.project == null,
        item.pinnedAt,
        item.pinScope,
        showComputerPlace,
        item.hostState.supportsSidebarPins,
    ) {
        buildPinMenuSpec(
            kind = if (item.project == null) PinTargetKind.NO_PROJECT else PinTargetKind.PROJECT,
            isPinned = item.isPinned,
            rawScope = item.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = item.hostState.supportsSidebarPins,
        )
    }

    DropdownMenu(
        expanded = expanded,
        onDismissRequest = onDismiss,
    ) {
        if (showOpenProject) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Open project"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.FolderOpen, size = 16.dp, tint = colors.ink) },
                onClick = {
                    onDismiss()
                    onOpenProject()
                },
            )
        }
        DropdownMenuItem(
            text = { Text(KettuStrings.t("New session"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 16.dp, tint = colors.ink) },
            enabled = online && item.project?.missing != true,
            onClick = {
                onDismiss()
                onNewSession()
            },
        )
        DropdownMenuItem(
            text = { Text(KettuStrings.t("Mark all as read"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
            leadingIcon = { KettuIconView(icon = KettuIcon.CheckDouble, size = 16.dp, tint = colors.ink) },
            enabled = item.hasUnread,
            onClick = {
                onDismiss()
                onMarkAllRead()
            },
        )

        HorizontalDivider(thickness = 0.5.dp, color = colors.line)

        PinMenuDropdownEntry(
            spec = pinSpec,
            enabled = online,
            onDismissParent = onDismiss,
            onOpenPlaces = { pinSubmenuOpen = true },
            onPickPlace = { place -> onPinPlace(place) },
            onUnpin = { onPinPlace(null) },
        )

        DropdownMenuItem(
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(KettuStrings.t("Sort by"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink)
                    Text(sessionSortLabel(item.currentSessionSort), style = KettuType.facts, color = colors.ink3)
                }
            },
            leadingIcon = { KettuIconView(icon = KettuIcon.Sort, size = 16.dp, tint = colors.ink) },
            trailingIcon = { KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint) },
            enabled = online,
            onClick = {
                onDismiss()
                sortSubmenuOpen = true
            },
        )

        if (item.project != null) {
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Edit project…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onEditProject()
                },
            )
            if (item.project.isRepository) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Worktree settings…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.GitFork, size = 16.dp, tint = colors.ink) },
                    enabled = online && !item.project.missing,
                    onClick = {
                        onDismiss()
                        onWorktreeSettings()
                    },
                )
            }
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Import sessions…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Download, size = 16.dp, tint = colors.ink) },
                enabled = online && !item.project.missing,
                onClick = {
                    onDismiss()
                    onImportSessions()
                },
            )
        }

        if (item.archivedCount > 0) {
            DropdownMenuItem(
                text = {
                    Text(
                        text = "${KettuStrings.t("Archived sessions")} (${item.archivedCount})",
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                onClick = {
                    onDismiss()
                    onShowArchived()
                },
            )
        }

        if (item.project != null) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Files"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Folder, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onOpenPanel(SessionPanelKind.Files)
                },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Changes"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onOpenPanel(SessionPanelKind.Changes)
                },
            )
            if (item.panelSession != null) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Artifacts"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Artifacts, size = 16.dp, tint = colors.ink) },
                    enabled = online,
                    onClick = {
                        onDismiss()
                        onOpenPanel(SessionPanelKind.Artifacts)
                    },
                )
                if (item.hostState.terminalAllowed && !item.project.missing) {
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Open in terminal"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Terminal, size = 16.dp, tint = colors.ink) },
                        enabled = online,
                        onClick = {
                            onDismiss()
                            onOpenTerminal()
                        },
                    )
                }
            }
        }

        if (item.project != null) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Archive project…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onArchiveProject()
                },
            )
            DropdownMenuItem(
                text = { Text(KettuStrings.t("Remove project…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.danger) },
                leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.danger) },
                enabled = online,
                onClick = {
                    onDismiss()
                    onRemoveProject()
                },
            )
        }
    }

    if (pinSubmenuOpen && pinSpec is PinMenuSpec.Places) {
        PinPlacesDropdownMenu(
            expanded = pinSubmenuOpen,
            spec = pinSpec,
            hostName = item.hostState.name,
            onDismiss = { pinSubmenuOpen = false },
            onPickPlace = { place -> onPinPlace(place) },
            onUnpin = { onPinPlace(null) },
        )
    }

    if (sortSubmenuOpen) {
        DropdownMenu(
            expanded = sortSubmenuOpen,
            onDismissRequest = { sortSubmenuOpen = false },
        ) {
            listOf(
                SessionSort.ACTIVITY to KettuStrings.t("Recent activity"),
                SessionSort.CREATED to KettuStrings.t("Created"),
                SessionSort.NAME to KettuStrings.t("Name"),
                SessionSort.CUSTOM to KettuStrings.t("Custom"),
            ).forEach { (option, label) ->
                DropdownMenuItem(
                    text = { Text(label, style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                    trailingIcon = if (item.currentSessionSort == option) {
                        { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control) }
                    } else null,
                    onClick = {
                        sortSubmenuOpen = false
                        onChangeSessionSort(option)
                    },
                )
            }
        }
    }
}

internal fun sessionSortLabel(sort: SessionSort): String = when (sort) {
    SessionSort.ACTIVITY -> KettuStrings.t("Recent activity")
    SessionSort.CREATED -> KettuStrings.t("Created")
    SessionSort.NAME -> KettuStrings.t("Name")
    SessionSort.CUSTOM -> KettuStrings.t("Custom")
    SessionSort.PIN -> KettuStrings.t("Pinned")
}

/** Confirmation dialog for archiving a project on its host (with Undo toast support). */
@Composable
internal fun ArchiveProjectConfirmDialog(
    app: AppModel,
    host: HostModel,
    project: Project,
    onDismiss: () -> Unit,
    onArchived: () -> Unit = {},
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var working by remember { mutableStateOf(false) }

    AlertDialog(
        onDismissRequest = { if (!working) onDismiss() },
        containerColor = colors.card,
        title = {
            Text(
                text = KettuStrings.tf("Archive “%@”?", project.name),
                style = KettuType.navTitle,
                color = colors.ink,
            )
        },
        text = {
            Text(
                text = KettuStrings.t("Hides the project and its sessions from Home. Your files on disk stay untouched."),
                style = KettuType.body,
                color = colors.ink2,
            )
        },
        dismissButton = {
            TextButton(enabled = !working, onClick = onDismiss) {
                Text(KettuStrings.t("Cancel"), color = colors.ink2)
            }
        },
        confirmButton = {
            TextButton(
                enabled = !working,
                onClick = {
                    working = true
                    val prevPinned = project.isPinned
                    val prevScope = project.pinScope
                    scope.launch {
                        ProjectRpcActions.archiveProject(host, project.path)
                            .onSuccess {
                                working = false
                                onDismiss()
                                onArchived()
                                app.showAsyncToast(
                                    message = KettuStrings.t("Project archived"),
                                    actionLabel = KettuStrings.t("Undo"),
                                    onAction = {
                                        ProjectRpcActions.unarchiveProject(host, project.path)
                                            .onSuccess {
                                                if (prevPinned) {
                                                    val restoreScope = if (
                                                        prevScope == PinScope.SIDEBAR &&
                                                        host.state.value.supportsSidebarPins
                                                    ) {
                                                        PinScope.SIDEBAR
                                                    } else {
                                                        PinScope.GLOBAL
                                                    }
                                                    ProjectRpcActions.pinProject(
                                                        host = host,
                                                        path = project.path,
                                                        pinned = true,
                                                        scope = restoreScope,
                                                    )
                                                }
                                            }
                                            .onFailure { err ->
                                                app.showToast(
                                                    err.message?.takeIf { it.isNotBlank() }
                                                        ?: KettuStrings.t("Undo failed"),
                                                )
                                            }
                                    },
                                )
                            }
                            .onFailure { err ->
                                working = false
                                host.reportActionError(err.message)
                            }
                    }
                },
            ) {
                if (working) {
                    DotMatrix(size = 13.dp, color = colors.control, animated = true)
                } else {
                    Text(KettuStrings.t("Archive"), color = colors.control)
                }
            }
        },
    )
}

/**
 * Bot long-press peek preview & context actions sheet (opened when holding a Bot tile without
 * dragging it to reorder; no standalone `Edit order` entry).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BotPeekContextSheet(
    item: HomeBotItem,
    pinSpec: PinMenuSpec,
    onDismiss: () -> Unit,
    onOpenBot: () -> Unit,
    onNewChat: () -> Unit,
    onOpenPinPlaces: () -> Unit,
    onPinDirect: (PinPlace?) -> Unit,
    onOpenTasks: () -> Unit,
    onTogglePause: () -> Unit,
    onOpenSettings: () -> Unit,
) {
    val colors = Palette.colors
    val bot = item.bot
    val hostState = item.hostState
    val online = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val botRequests = remember(hostState.botRequests, bot.id) {
        hostState.botRequests.filter { it.botId == bot.id }
    }
    val workingReqs = remember(botRequests) {
        botRequests.filter { it.status == BotRequestStatus.Running }
    }
    val queuedReqs = remember(botRequests) {
        botRequests.filter {
            it.status == BotRequestStatus.Queued || it.status == BotRequestStatus.WaitingHost
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Peek summary card
            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 16.dp,
                padding = PaddingValues(14.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    BotAvatarView(
                        avatar = bot.avatar,
                        name = bot.name,
                        size = 46.dp,
                        botId = bot.id,
                        host = item.host,
                        status = bot.effectiveStatus,
                        isPrivate = bot.isPrivate,
                        offline = !online,
                    )
                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = bot.name,
                            style = KettuType.navTitle.copy(fontSize = 16.5.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            HostSystemIcon(system = hostState.platform, size = 11.dp, tint = colors.ink3)
                            val meta = listOfNotNull(
                                hostState.name,
                                hostState.formatModelChoiceLabel(bot.agentId, bot.model),
                            ).joinToString(" · ")
                            Text(
                                text = meta,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }

                Spacer(Modifier.height(10.dp))
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Spacer(Modifier.height(10.dp))

                when {
                    bot.paused -> {
                        Text(
                            text = KettuStrings.t("Paused"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                    workingReqs.isNotEmpty() || queuedReqs.isNotEmpty() -> {
                        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                            if (workingReqs.isNotEmpty()) {
                                Row(
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    DotMatrix(size = 11.dp, color = colors.fox, animated = online)
                                    Text(
                                        text = KettuStrings.tf("%d running", workingReqs.size),
                                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                    )
                                }
                                workingReqs.take(2).forEach { req ->
                                    Text(
                                        text = req.title.ifBlank { req.prompt },
                                        style = KettuType.facts,
                                        color = colors.ink2,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            if (queuedReqs.isNotEmpty()) {
                                Text(
                                    text = KettuStrings.tf("%lld queued", queuedReqs.size),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    else -> {
                        Text(
                            text = KettuStrings.t("Nothing to do right now"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }

            // Action menu card
            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 16.dp,
                padding = PaddingValues(0.dp),
            ) {
                BotPeekActionRow(
                    icon = KettuIcon.Chat,
                    title = KettuStrings.t("Open Bot"),
                    enabled = true,
                    onClick = {
                        onDismiss()
                        onOpenBot()
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 46.dp))
                BotPeekActionRow(
                    icon = KettuIcon.NewSession,
                    title = KettuStrings.t("New chat"),
                    enabled = online,
                    onClick = {
                        onDismiss()
                        onNewChat()
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 46.dp))
                val pinEnabled = online || !hostState.supportsSidebarPins
                when (pinSpec) {
                    is PinMenuSpec.PlainToggle -> {
                        BotPeekActionRow(
                            icon = if (pinSpec.isPinned) KettuIcon.Unpin else KettuIcon.Pin,
                            title = if (pinSpec.isPinned) KettuStrings.t("Unpin") else KettuStrings.t("Pin"),
                            enabled = pinEnabled,
                            onClick = {
                                onDismiss()
                                onPinDirect(if (pinSpec.isPinned) null else pinSpec.targetPlace)
                            },
                        )
                    }
                    is PinMenuSpec.Places -> {
                        BotPeekActionRow(
                            icon = KettuIcon.Pin,
                            title = KettuStrings.t("Pin"),
                            enabled = pinEnabled,
                            showChevron = true,
                            onClick = {
                                onDismiss()
                                onOpenPinPlaces()
                            },
                        )
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 46.dp))
                BotPeekActionRow(
                    icon = KettuIcon.TaskDaily,
                    title = KettuStrings.t("Tasks"),
                    enabled = true,
                    onClick = {
                        onDismiss()
                        onOpenTasks()
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 46.dp))
                BotPeekActionRow(
                    icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                    title = if (bot.paused) KettuStrings.t("Resume") else KettuStrings.t("Pause"),
                    enabled = online,
                    onClick = {
                        onDismiss()
                        onTogglePause()
                    },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle, modifier = Modifier.padding(start = 46.dp))
                BotPeekActionRow(
                    icon = KettuIcon.Settings,
                    title = KettuStrings.t("Bot settings"),
                    enabled = online,
                    onClick = {
                        onDismiss()
                        onOpenSettings()
                    },
                )
            }
        }
    }
}

@Composable
private fun BotPeekActionRow(
    icon: KettuIcon,
    title: String,
    enabled: Boolean,
    showChevron: Boolean = false,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 48.dp)
            .clickable(enabled = enabled, onClick = onClick)
            .alpha(if (enabled) 1f else 0.45f)
            .padding(horizontal = 14.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        KettuIconView(icon = icon, size = 18.dp, tint = colors.ink)
        Text(
            text = title,
            style = KettuType.rowTitle.copy(fontSize = 15.sp),
            color = colors.ink,
            modifier = Modifier.weight(1f),
        )
        if (showChevron) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}
