package cn.sparkon.tutti.ui.hosts
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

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
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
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
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.DashedFolderMark
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.common.SessionIdCopyActions
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.common.copySessionIdToClipboard
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.home.SessionAgentBubble
import cn.sparkon.tutti.ui.home.displayTitle
import cn.sparkon.tutti.ui.home.formatRelativeClock
import cn.sparkon.tutti.ui.projects.formatYearMonthHeader
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.model.ArchivedDateBucket
import sh.kettu.kit.model.ArchivedDateGroup
import sh.kettu.kit.model.ArchivedProjectFilter
import sh.kettu.kit.model.ArchivedSessionsModel
import sh.kettu.kit.model.KettuThemeBackgroundRegion
import sh.kettu.kit.model.SessionSummary

/**
 * Redesigned Archived Sessions screen (1:1 parity with iOS `ArchivedSessionsView.swift` PR #122):
 * - Search bar (`Search N archived`) with highlighted matching query words
 * - Horizontal Project (`ProjectIconMark` / `No project` + counts) and Agent (`AgentMark` + counts) filter chips
 * - Date-grouped sections (`Today`, `Yesterday`, `Earlier this week`, Month)
 * - Compact rows with `AgentMark`, Bot tag, project mark, relative archive time, quiet Restore & Delete icon buttons
 * - RowDust dissolve on single & batch delete, read-only preview on tap
 * - `Select` batch mode (`N selected`, `All`/`None`, per-group select, floating bottom `Restore` / `Delete` bar)
 */
@Composable
fun ArchivedSessionsRedesignScreen(
    app: AppModel,
    host: HostModel,
    initialProjectPath: String? = null,
    initialNoProject: Boolean = false,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val dustCoordinator = LocalDustCoordinator.current

    val hostState by host.state.collectAsState()
    val online = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val allArchived = hostState.archivedSessions

    var projectFilter by remember(host.id, initialProjectPath, initialNoProject) {
        mutableStateOf<ArchivedProjectFilter>(
            when {
                initialNoProject -> ArchivedProjectFilter.NoProject
                !initialProjectPath.isNullOrBlank() -> ArchivedProjectFilter.Project(initialProjectPath)
                else -> ArchivedProjectFilter.All
            },
        )
    }
    var agentFilter by remember(host.id) { mutableStateOf<String?>(null) }
    var query by remember(host.id) { mutableStateOf("") }
    var selecting by remember(host.id) { mutableStateOf(false) }
    var selectedIds by remember(host.id) { mutableStateOf<Set<String>>(emptySet()) }
    var deletingOne by remember { mutableStateOf<SessionSummary?>(null) }
    var confirmingBatchDelete by remember { mutableStateOf(false) }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var projectMenuOpen by remember { mutableStateOf(false) }
    var agentMenuOpen by remember { mutableStateOf(false) }

    val searchWords = remember(query) { ArchivedSessionsModel.queryWords(query) }
    val shown = remember(allArchived, projectFilter, agentFilter, query, hostState.projects, hostState.agents) {
        ArchivedSessionsModel.filter(
            sessions = allArchived,
            project = projectFilter,
            agentId = agentFilter,
            query = query,
            projectName = { hostState.projectName(it) },
            agentName = { hostState.agentName(it) },
        )
    }
    val groups = remember(shown) { ArchivedSessionsModel.groupByDate(shown) }
    val projectFacets = remember(allArchived, hostState.projects) {
        ArchivedSessionsModel.projectFacets(
            sessions = allArchived,
            projectName = { hostState.projectName(it) },
            noProjectLabel = KettuStrings.t("No project"),
        )
    }
    val agentFacets = remember(allArchived, projectFilter, hostState.projects, hostState.agents) {
        val scoped = ArchivedSessionsModel.filter(
            sessions = allArchived,
            project = projectFilter,
            agentId = null,
            query = "",
            projectName = { hostState.projectName(it) },
            agentName = { hostState.agentName(it) },
        )
        ArchivedSessionsModel.agentFacets(scoped, agentName = { hostState.agentName(it) })
    }

    val visibleIds = remember(shown) { shown.map { it.id }.toSet() }
    val activeSelectedIds = remember(selectedIds, visibleIds) { selectedIds.intersect(visibleIds) }
    val hasActiveFilter = projectFilter != ArchivedProjectFilter.All || agentFilter != null || searchWords.isNotEmpty()

    LaunchedEffect(allArchived.isEmpty()) {
        if (allArchived.isEmpty() && selecting) {
            selecting = false
            selectedIds = emptySet()
        }
    }

    fun exitSelection() {
        selecting = false
        selectedIds = emptySet()
    }

    fun restoreSessions(ids: List<String>) {
        if (ids.isEmpty()) return
        scope.launch {
            var restored = 0
            for (sid in ids) {
                runCatching { host.client.unarchive(sid) }.onSuccess { restored++ }
            }
            host.refreshAll()
            if (restored > 0) {
                app.showToast(
                    message = if (restored == 1) {
                        KettuStrings.t("Session restored")
                    } else {
                        KettuStrings.tf("Restored %d sessions", restored)
                    },
                    actionLabel = if (restored == 1) KettuStrings.t("Undo") else null,
                    onAction = if (restored == 1) {
                        { host.archiveSession(ids.first()) }
                    } else null,
                )
            }
        }
    }

    fun deleteSingle(summary: SessionSummary) {
        if (dustCoordinator != null) {
            dustCoordinator.deleteSession(host, summary.id, context)
        } else {
            host.deleteSession(summary.id)
        }
    }

    fun deleteBatch(ids: List<String>) {
        exitSelection()
        ids.forEach { sid ->
            if (dustCoordinator != null) {
                dustCoordinator.deleteSession(host, sid, context)
            } else {
                host.deleteSession(sid)
            }
        }
    }

    Box(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        ThemeBackgroundLayer(region = KettuThemeBackgroundRegion.WINDOW)
        Column(modifier = Modifier.fillMaxSize()) {
            // Top bar
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .topSafeInsetPadding(),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(54.dp)
                        .padding(horizontal = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (selecting) {
                        TextButton(onClick = ::exitSelection) {
                            Text(KettuStrings.t("Cancel"), color = colors.ink2)
                        }
                    } else {
                        SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                    }

                    Column(
                        modifier = Modifier
                            .weight(1f)
                            .padding(horizontal = 6.dp),
                        horizontalAlignment = Alignment.CenterHorizontally,
                    ) {
                        Text(
                            text = if (selecting) {
                                if (activeSelectedIds.isNotEmpty()) {
                                    KettuStrings.tf("%d selected", activeSelectedIds.size)
                                } else {
                                    KettuStrings.t("Select sessions")
                                }
                            } else {
                                KettuStrings.t("Archived sessions")
                            },
                            style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            HostSystemIcon(system = hostState.platform, size = 11.dp, tint = colors.ink3)
                            val countSuffix = when {
                                selecting -> when (val pf = projectFilter) {
                                    ArchivedProjectFilter.All -> null
                                    ArchivedProjectFilter.NoProject -> KettuStrings.t("No project")
                                    is ArchivedProjectFilter.Project -> hostState.projectName(pf.path)
                                }
                                hasActiveFilter -> KettuStrings.tf("%d matches", shown.size)
                                else -> allArchived.size.toString()
                            }
                            Text(
                                text = if (countSuffix != null) "${hostState.name} · $countSuffix" else hostState.name,
                                style = KettuType.tag,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    if (selecting) {
                        val allSelected = shown.isNotEmpty() && activeSelectedIds.size == shown.size
                        TextButton(
                            enabled = shown.isNotEmpty(),
                            onClick = {
                                selectedIds = if (allSelected) emptySet() else shown.map { it.id }.toSet()
                            },
                        ) {
                            Text(
                                text = if (allSelected) KettuStrings.t("None") else KettuStrings.t("All"),
                                color = if (shown.isNotEmpty()) colors.primaryInk else colors.faint,
                            )
                        }
                    } else if (allArchived.isNotEmpty()) {
                        TextButton(
                            onClick = {
                                selectedIds = emptySet()
                                selecting = true
                            },
                        ) {
                            Text(KettuStrings.t("Select"), color = colors.primaryInk)
                        }
                    } else {
                        Spacer(modifier = Modifier.width(48.dp))
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }

            // Search bar
            if (allArchived.isNotEmpty()) {
                Surface(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    shape = RoundedCornerShape(14.dp),
                    color = colors.card,
                    border = BorderStroke(0.5.dp, colors.line),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.ink3)
                        Box(modifier = Modifier.weight(1f)) {
                            if (query.isEmpty()) {
                                Text(
                                    text = KettuStrings.tf("Search %d archived", allArchived.size),
                                    style = KettuType.facts,
                                    color = colors.faint,
                                    maxLines = 1,
                                )
                            }
                            BasicTextField(
                                value = query,
                                onValueChange = { query = it },
                                singleLine = true,
                                textStyle = KettuType.facts.copy(color = colors.ink),
                                cursorBrush = SolidColor(colors.control),
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                        if (query.isNotEmpty()) {
                            Box(
                                modifier = Modifier
                                    .size(20.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle)
                                    .clickable { query = "" },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Close, size = 11.dp, tint = colors.ink3)
                            }
                        }
                    }
                }
            }

            // Horizontal Project & Agent filter chips (hidden in batch select mode)
            if (!selecting && allArchived.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 2.dp),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    // Project filter chip + DropdownMenu
                    if (projectFacets.size > 1 ||
                        projectFacets.firstOrNull()?.filter == ArchivedProjectFilter.NoProject ||
                        projectFilter != ArchivedProjectFilter.All
                    ) {
                        val active = projectFilter != ArchivedProjectFilter.All
                        Box {
                            ArchivedFilterChip(
                                active = active,
                                label = when (val pf = projectFilter) {
                                    ArchivedProjectFilter.All -> KettuStrings.t("Project")
                                    ArchivedProjectFilter.NoProject -> KettuStrings.t("No project")
                                    is ArchivedProjectFilter.Project -> hostState.projectName(pf.path)
                                },
                                leading = {
                                    when (val pf = projectFilter) {
                                        ArchivedProjectFilter.All -> KettuIconView(icon = KettuIcon.Folder, size = 14.dp, tint = colors.ink2)
                                        ArchivedProjectFilter.NoProject -> DashedFolderMark(size = 14.dp, color = colors.primaryInk)
                                        is ArchivedProjectFilter.Project -> ProjectIconMark(
                                            icon = hostState.projectIcon(pf.path),
                                            size = 14.dp,
                                            isRepository = hostState.project(pf.path)?.isRepository == true,
                                        )
                                    }
                                },
                                onClick = { projectMenuOpen = true },
                                onClear = if (active) {
                                    { projectFilter = ArchivedProjectFilter.All }
                                } else null,
                            )
                            DropdownMenu(
                                expanded = projectMenuOpen,
                                onDismissRequest = { projectMenuOpen = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.tf("All projects (%d)", allArchived.size), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                                    trailingIcon = if (projectFilter == ArchivedProjectFilter.All) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        projectMenuOpen = false
                                        projectFilter = ArchivedProjectFilter.All
                                    },
                                )
                                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                projectFacets.forEach { facet ->
                                    val selected = projectFilter == facet.filter
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                text = "${facet.name} (${facet.count})",
                                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        },
                                        leadingIcon = {
                                            when (val f = facet.filter) {
                                                ArchivedProjectFilter.NoProject -> DashedFolderMark(size = 15.dp, color = colors.iconInk)
                                                is ArchivedProjectFilter.Project -> ProjectIconMark(
                                                    icon = hostState.projectIcon(f.path),
                                                    size = 15.dp,
                                                    isRepository = hostState.project(f.path)?.isRepository == true,
                                                )
                                                ArchivedProjectFilter.All -> KettuIconView(icon = KettuIcon.Folder, size = 15.dp, tint = colors.ink2)
                                            }
                                        },
                                        trailingIcon = if (selected) {
                                            { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control) }
                                        } else null,
                                        onClick = {
                                            projectMenuOpen = false
                                            projectFilter = facet.filter
                                        },
                                    )
                                }
                            }
                        }
                    }

                    // Agent filter chip + DropdownMenu
                    if (agentFacets.size > 1 || agentFilter != null) {
                        val active = agentFilter != null
                        Box {
                            ArchivedFilterChip(
                                active = active,
                                label = agentFilter?.let { hostState.agentName(it) } ?: KettuStrings.t("Agent"),
                                leading = {
                                    val af = agentFilter
                                    if (af != null) {
                                        AgentMark(agentId = af, size = 14.dp)
                                    } else {
                                        KettuIconView(icon = KettuIcon.Bot, size = 14.dp, tint = colors.ink2)
                                    }
                                },
                                onClick = { agentMenuOpen = true },
                                onClear = if (active) {
                                    { agentFilter = null }
                                } else null,
                            )
                            DropdownMenu(
                                expanded = agentMenuOpen,
                                onDismissRequest = { agentMenuOpen = false },
                            ) {
                                DropdownMenuItem(
                                    text = { Text(KettuStrings.t("All agents"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                                    trailingIcon = if (agentFilter == null) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        agentMenuOpen = false
                                        agentFilter = null
                                    },
                                )
                                HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                agentFacets.forEach { facet ->
                                    val selected = agentFilter == facet.agentId
                                    DropdownMenuItem(
                                        text = {
                                            Text(
                                                text = "${facet.name} (${facet.count})",
                                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                                color = colors.ink,
                                            )
                                        },
                                        leadingIcon = { AgentMark(agentId = facet.agentId, size = 15.dp) },
                                        trailingIcon = if (selected) {
                                            { KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control) }
                                        } else null,
                                        onClick = {
                                            agentMenuOpen = false
                                            agentFilter = facet.agentId
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Empty state or date-grouped archived sessions list
            if (shown.isEmpty()) {
                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth()
                        .padding(horizontal = 24.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    Column(
                        horizontalAlignment = Alignment.CenterHorizontally,
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(
                            icon = if (hasActiveFilter) KettuIcon.Search else KettuIcon.Archive,
                            size = 30.dp,
                            tint = colors.ink3,
                        )
                        Text(
                            text = if (hasActiveFilter) {
                                KettuStrings.t("No matching archived sessions")
                            } else {
                                KettuStrings.t("No archived sessions")
                            },
                            style = KettuType.rowTitle,
                            color = colors.ink,
                        )
                        if (hasActiveFilter) {
                            KettuButton(
                                text = KettuStrings.t("Clear filters"),
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                onClick = {
                                    projectFilter = ArchivedProjectFilter.All
                                    agentFilter = null
                                    query = ""
                                },
                            )
                        }
                    }
                }
            } else {
                LazyColumn(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                    contentPadding = PaddingValues(bottom = if (selecting) 104.dp else 28.dp),
                ) {
                    val uniqueGroups = LazyListKeyUtils.deduplicateAcrossSections(
                        sections = groups.map { it.bucket to it.sessions },
                        keyOf = { it.id },
                    )
                    uniqueGroups.forEach { (bucket, groupSessions) ->
                        item(key = "grp_$bucket") {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(start = 20.dp, end = 14.dp, top = 14.dp, bottom = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = archivedBucketTitle(bucket),
                                    style = KettuType.section.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                )
                                Spacer(modifier = Modifier.width(6.dp))
                                Text(
                                    text = groupSessions.size.toString(),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                                Spacer(modifier = Modifier.weight(1f))
                                if (selecting) {
                                    val groupIds = groupSessions.map { it.id }.toSet()
                                    val allInGroup = groupIds.all { it in selectedIds }
                                    Text(
                                        text = if (allInGroup) KettuStrings.t("Deselect") else KettuStrings.t("Select"),
                                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                        color = colors.primaryInk,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(8.dp))
                                            .clickable {
                                                selectedIds = if (allInGroup) {
                                                    selectedIds - groupIds
                                                } else {
                                                    selectedIds + groupIds
                                                }
                                            }
                                            .padding(horizontal = 8.dp, vertical = 4.dp),
                                    )
                                }
                            }
                        }

                        itemsIndexed(
                            items = groupSessions,
                            key = { _, s -> "arch_${bucket}_${s.id}" },
                        ) { idx, summary ->
                            val isSelected = summary.id in selectedIds
                            ArchivedSessionRowItem(
                                host = host,
                                summary = summary,
                                projectLabel = if (summary.scratch) KettuStrings.t("No project") else hostState.projectName(summary.projectPath),
                                projectIcon = if (summary.scratch) null else hostState.projectIcon(summary.projectPath),
                                projectIsRepository = !summary.scratch && hostState.projects.firstOrNull { it.path == summary.projectPath }?.isRepository == true,
                                searchWords = searchWords,
                                online = online,
                                selecting = selecting,
                                selected = isSelected,
                                showTopDivider = idx > 0,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                onTap = {
                                    if (selecting) {
                                        selectedIds = if (isSelected) selectedIds - summary.id else selectedIds + summary.id
                                    } else {
                                        onNavigate(AppRoute.Session(SessionRef(host.id, summary.id)))
                                    }
                                },
                                onRestore = { restoreSessions(listOf(summary.id)) },
                                onDelete = { deletingOne = summary },
                                onCopySessionId = SessionIdCopyActions.sessionIdToCopy(summary)?.let { sid ->
                                    { copySessionIdToClipboard(context = context, app = app, sessionId = sid) }
                                },
                                onStartSelect = {
                                    haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                    selecting = true
                                    selectedIds = setOf(summary.id)
                                },
                            )
                        }
                    }
                }
            }
        }

        // Batch floating bottom action bar in Select mode
        if (selecting) {
            val count = activeSelectedIds.size
            Surface(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                shape = RoundedCornerShape(24.dp),
                color = colors.card.copy(alpha = 0.96f),
                border = BorderStroke(0.5.dp, colors.line),
                shadowElevation = 10.dp,
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Text(
                        text = KettuStrings.tf("%d selected", count),
                        style = KettuType.buttonSmall,
                        color = colors.ink2,
                        modifier = Modifier.weight(1f),
                    )
                    KettuButton(
                        text = if (count > 0) KettuStrings.tf("Restore %d", count) else KettuStrings.t("Restore"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = online && count > 0,
                        onClick = {
                            val ids = activeSelectedIds.toList()
                            exitSelection()
                            restoreSessions(ids)
                        },
                    )
                    KettuButton(
                        text = if (count > 0) KettuStrings.tf("Delete %d", count) else KettuStrings.t("Delete"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = online && count > 0,
                        onClick = { confirmingBatchDelete = true },
                    )
                }
            }
        }
    }

    // Single delete confirmation
    deletingOne?.let { target ->
        AlertDialog(
            onDismissRequest = { deletingOne = null },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete “%@”?", target.displayTitle),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf("The conversation is deleted from %@. This can’t be undone.", hostState.name),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { deletingOne = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val s = target
                        deletingOne = null
                        deleteSingle(s)
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.danger)
                }
            },
        )
    }

    // Batch delete confirmation
    if (confirmingBatchDelete) {
        val count = activeSelectedIds.size
        AlertDialog(
            onDismissRequest = { confirmingBatchDelete = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.tf("Delete %d archived sessions?", count),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf("These conversations are permanently deleted from %@. This can’t be undone.", hostState.name),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { confirmingBatchDelete = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val ids = activeSelectedIds.toList()
                        confirmingBatchDelete = false
                        deleteBatch(ids)
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.danger)
                }
            },
        )
    }
}

@Composable
private fun ArchivedFilterChip(
    active: Boolean,
    label: String,
    leading: @Composable () -> Unit,
    onClick: () -> Unit,
    onClear: (() -> Unit)?,
) {
    val colors = Palette.colors
    Surface(
        shape = CircleShape,
        color = if (active) colors.controlTint else colors.card,
        border = BorderStroke(0.5.dp, if (active) colors.control.copy(alpha = 0.4f) else colors.line),
        modifier = Modifier
            .clip(CircleShape)
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier.padding(start = 10.dp, end = if (onClear != null) 6.dp else 10.dp, top = 6.dp, bottom = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            leading()
            Text(
                text = label,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = if (active) colors.primaryInk else colors.ink2,
                maxLines = 1,
            )
            if (onClear != null) {
                Box(
                    modifier = Modifier
                        .size(18.dp)
                        .clip(CircleShape)
                        .clickable(onClick = onClear),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 11.dp, tint = colors.primaryInk)
                }
            } else {
                KettuIconView(icon = KettuIcon.ChevronDown, size = 11.dp, tint = colors.ink3)
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun ArchivedSessionRowItem(
    host: HostModel,
    summary: SessionSummary,
    projectLabel: String,
    projectIcon: sh.kettu.kit.model.ProjectIcon?,
    projectIsRepository: Boolean,
    searchWords: List<String>,
    online: Boolean,
    selecting: Boolean,
    selected: Boolean,
    showTopDivider: Boolean,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    onTap: () -> Unit,
    onRestore: () -> Unit,
    onDelete: () -> Unit,
    onCopySessionId: (() -> Unit)?,
    onStartSelect: () -> Unit,
) {
    val colors = Palette.colors
    var menuOpen by remember(summary.id) { mutableStateOf(false) }
    val dustKey = DustKey.session(host.id, summary.id)

    val trailingSwipe = if (!selecting && online) {
        listOf(
            SwipeRowAction(
                icon = KettuIcon.Undo,
                label = KettuStrings.t("Restore"),
                backgroundColor = colors.control,
                onClick = onRestore,
            ),
            SwipeRowAction(
                icon = KettuIcon.Trash,
                label = KettuStrings.t("Delete"),
                backgroundColor = colors.danger,
                onClick = onDelete,
            ),
        )
    } else emptyList()

    Column(modifier = Modifier.fillMaxWidth()) {
        if (showTopDivider) {
            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(start = 56.dp, end = 16.dp),
            )
        }
        SwipeRevealRow(
            itemKey = "arch_${summary.id}",
            openedKey = openedSwipeKey,
            onOpenedKeyChange = onOpenedSwipeKeyChange,
            trailingActions = trailingSwipe,
            contentBackground = colors.app,
            idleBackground = Color.Transparent,
            modifier = Modifier.dustAnchor(key = dustKey, part = DustPart.Primary, background = colors.app),
        ) { isRevealed, close ->
            Box {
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
                                    onTap()
                                }
                            },
                            onLongClick = {
                                if (selecting) {
                                    onTap()
                                } else {
                                    menuOpen = true
                                }
                            },
                        )
                        .padding(horizontal = 16.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    if (selecting) {
                        Box(
                            modifier = Modifier
                                .size(22.dp)
                                .clip(CircleShape)
                                .background(if (selected) colors.control else colors.subtle)
                                .border(
                                    width = 1.dp,
                                    color = if (selected) colors.control else colors.line,
                                    shape = CircleShape,
                                ),
                            contentAlignment = Alignment.Center,
                        ) {
                            if (selected) {
                                KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
                            }
                        }
                    }

                    SessionAgentBubble(summary.agentId)

                    Column(
                        modifier = Modifier.weight(1f),
                        verticalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = highlightQuery(summary.displayTitle, searchWords, colors.attTint, colors.ink),
                            style = KettuType.rowTitle.copy(fontSize = 15.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (summary.isBotWork) {
                                KettuTag(text = summary.bot?.botName ?: KettuStrings.t("Bot"))
                            }
                            if (summary.scratch) {
                                DashedFolderMark(size = 12.dp, color = colors.ink3)
                            } else {
                                ProjectIconMark(
                                    icon = projectIcon,
                                    size = 12.dp,
                                    defaultTint = colors.ink3,
                                    isRepository = projectIsRepository,
                                )
                            }
                            Text(
                                text = highlightQuery(projectLabel, searchWords, colors.attTint, colors.ink3),
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f, fill = false),
                            )
                            Text("·", style = KettuType.facts, color = colors.faint)
                            Text(
                                text = formatRelativeClock(summary.archivedAt ?: summary.updatedAt),
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                            )
                        }
                    }

                    // Quiet Restore & Delete icon buttons when not in batch selection mode
                    if (!selecting) {
                        Row(horizontalArrangement = Arrangement.spacedBy(4.dp)) {
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle)
                                    .alpha(if (online) 1f else 0.45f)
                                    .clickable(enabled = online, onClick = onRestore),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Undo, size = 15.dp, tint = colors.ink2)
                            }
                            Box(
                                modifier = Modifier
                                    .size(32.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle)
                                    .alpha(if (online) 1f else 0.45f)
                                    .clickable(enabled = online, onClick = onDelete),
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.Trash, size = 15.dp, tint = colors.danger)
                            }
                        }
                    }
                }

                // Long-press context menu
                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                ) {
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Open read-only"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            menuOpen = false
                            onTap()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Restore"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Undo, size = 16.dp, tint = colors.ink) },
                        enabled = online,
                        onClick = {
                            menuOpen = false
                            onRestore()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Select"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            menuOpen = false
                            onStartSelect()
                        },
                    )
                    if (onCopySessionId != null) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Copy session ID"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Copy, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onCopySessionId()
                            },
                        )
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Delete…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.danger) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.danger) },
                        enabled = online,
                        onClick = {
                            menuOpen = false
                            onDelete()
                        },
                    )
                }
            }
        }
    }
}

private fun archivedBucketTitle(bucket: ArchivedDateBucket): String = when (bucket) {
    ArchivedDateBucket.Today -> KettuStrings.t("Today")
    ArchivedDateBucket.Yesterday -> KettuStrings.t("Yesterday")
    ArchivedDateBucket.ThisWeek -> KettuStrings.t("Earlier this week")
    is ArchivedDateBucket.Month -> formatYearMonthHeader(bucket.yearMonth)
}

private fun highlightQuery(
    text: String,
    words: List<String>,
    highlightBg: Color,
    highlightFg: Color,
): AnnotatedString {
    if (words.isEmpty() || text.isEmpty()) return AnnotatedString(text)
    val ranges = ArchivedSessionsModel.matchRanges(text, words)
    if (ranges.isEmpty()) return AnnotatedString(text)
    return buildAnnotatedString {
        append(text)
        for (range in ranges) {
            val start = range.first.coerceIn(0, text.length)
            val end = (range.last + 1).coerceIn(start, text.length)
            if (start < end) {
                addStyle(
                    style = SpanStyle(
                        background = highlightBg,
                        color = highlightFg,
                        fontWeight = FontWeight.SemiBold,
                    ),
                    start = start,
                    end = end,
                )
            }
        }
    }
}
