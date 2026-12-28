package cn.sparkon.tutti.ui.newsession

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.DashedFolderMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.sheetProtectedBody
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.composer.PluginMentionGroup
import cn.sparkon.tutti.ui.main.pickerConnection
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.client.installAgent
import sh.kettu.kit.client.updateAgent
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.BranchList
import sh.kettu.kit.model.BranchName
import sh.kettu.kit.model.CommandOrigin
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.KettuRole
import sh.kettu.kit.model.PluginMentionItem
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.ProjectWorktreeSettings
import sh.kettu.kit.model.menuAgents
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayRegionService
import kotlin.math.roundToInt

/** Worktree local draft configuration for New Session. */
internal data class WorktreeChoice(
    val enabled: Boolean = false,
    val base: String? = null,
    val customSlug: String = "",
)

// ============================================================================
// 1. All Computers Picker Sheet (search + live CPU/Mem + distinct Update needed)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewSessionComputerSheet(
    pairedHosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    selectedHostId: String?,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String = Relay.MAIN,
    nowMs: Long,
    onSelect: (HostModel) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var query by remember { mutableStateOf("") }

    val filtered = remember(pairedHosts, hostStates, query) {
        val trimmed = query.trim()
        val source = if (trimmed.isEmpty()) {
            pairedHosts
        } else {
            pairedHosts.filter { h ->
                val name = hostStates[h.id]?.name ?: h.knownHost.name
                name.contains(trimmed, ignoreCase = true)
            }
        }
        val online = source.filter { hostStates[it.id]?.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
        val offline = source.filterNot { hostStates[it.id]?.effectiveLinkVisual(nowMs) == HostLinkVisual.Online }
        online + offline
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SheetHeaderRow(
                title = KettuStrings.t("Computer"),
                note = KettuStrings.tf("%lld computers", pairedHosts.size),
                onClose = onDismiss,
            )

            if (pairedHosts.size > 8) {
                PickerSearchField(
                    query = query,
                    onQueryChange = { query = it },
                    placeholder = KettuStrings.t("Search computers…"),
                )
            }

            if (filtered.isEmpty()) {
                Text(
                    text = KettuStrings.t("No computers match"),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 20.dp),
                )
            } else {
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .sheetProtectedBody(),
                    cornerRadius = 16.dp,
                    padding = PaddingValues(0.dp),
                ) {
                    LazyColumn(modifier = Modifier.heightIn(max = 380.dp)) {
                        items(filtered, key = { it.id }) { host ->
                            val idx = filtered.indexOf(host)
                            if (idx > 0) {
                                HorizontalDivider(
                                    thickness = 0.5.dp,
                                    color = colors.lineSubtle,
                                    modifier = Modifier.padding(start = 46.dp),
                                )
                            }
                            val st = hostStates[host.id]
                            val online = st?.effectiveLinkVisual(nowMs) == HostLinkVisual.Online
                            val selected = online && host.id == selectedHostId
                            val needsUpdate = st?.needsKettuUpdate == true
                            val connText = when {
                                needsUpdate -> KettuStrings.t("Update Kettu on this computer to connect")
                                st != null -> st.pickerConnection(regionSnapshot, relayMain, nowMs)
                                else -> KettuStrings.t("Offline")
                            }

                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 54.dp)
                                    .alpha(if (online) 1f else 0.6f)
                                    .clickable(enabled = online) {
                                        onSelect(host)
                                        onDismiss()
                                    }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(11.dp),
                            ) {
                                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                    HostSystemIcon(
                                        system = st?.platform,
                                        size = 18.dp,
                                        tint = if (online) colors.iconInk else colors.faint,
                                    )
                                }
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(1.dp),
                                ) {
                                    Text(
                                        text = st?.name ?: host.knownHost.name,
                                        style = KettuType.rowTitle.copy(
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                        ),
                                        color = if (online) colors.ink else colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = connText,
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                                        color = if (needsUpdate) colors.warning else colors.ink3,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                val load = st?.load
                                if (online && load != null) {
                                    val cpuPct = load.cpu.percent.roundToInt().coerceIn(0, 100)
                                    val memPct = load.memory.percent.roundToInt().coerceIn(0, 100)
                                    Text(
                                        text = "CPU $cpuPct% · Mem $memPct%",
                                        style = KettuType.tag.tabular,
                                        color = colors.ink3,
                                        maxLines = 1,
                                    )
                                }
                                if (selected) {
                                    KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }

            Text(
                text = KettuStrings.t("The project and agent stay if that computer has them. What you attached here is dropped."),
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
        }
    }
}

// ============================================================================
// 2. Project Picker Sheet (Search + No project + Recent + Open folder + Import)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewSessionProjectSheet(
    hostState: HostUiState,
    selectedPath: String?,
    noProject: Boolean,
    projectNeedsChoice: Boolean,
    allowNoProject: Boolean,
    canBrowseHost: Boolean,
    onSelect: (String?) -> Unit,
    onOpenFolder: () -> Unit,
    onImportSessions: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var query by remember { mutableStateOf("") }
    var expanded by remember { mutableStateOf(false) }

    val recentProjects = remember(hostState.projects) {
        hostState.projects
            .filterNot { it.missing || it.archivedAt != null }
            .sortedWith(
                compareByDescending<Project> { it.isPinnedGlobally }
                    .thenByDescending { it.isPinned }
                    .thenBy { it.pinnedAt ?: Double.MAX_VALUE }
                    .thenByDescending { it.lastOpenedAt },
            )
    }
    val trimmed = query.trim()
    val matching = remember(recentProjects, trimmed) {
        if (trimmed.isEmpty()) recentProjects
        else recentProjects.filter {
            it.name.contains(trimmed, ignoreCase = true) ||
                it.path.contains(trimmed, ignoreCase = true)
        }
    }
    val shown = remember(matching, trimmed, expanded) {
        if (trimmed.isNotEmpty() || expanded) matching else matching.take(4)
    }
    val remaining = (matching.size - shown.size).coerceAtLeast(0)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.desk,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .imePadding()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            SheetHeaderRow(
                title = KettuStrings.t("Project"),
                note = KettuStrings.tf("%lld on %@", recentProjects.size, hostState.name),
                onClose = onDismiss,
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .sheetProtectedBody()
                    .verticalScroll(rememberScrollState())
                    .padding(bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
            PickerSearchField(
                query = query,
                onQueryChange = { query = it },
                placeholder = KettuStrings.t("Search projects…"),
            )

            if (allowNoProject) {
                val noProjectOn = noProject && !projectNeedsChoice
                KettuCard(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable {
                            onSelect(null)
                            onDismiss()
                        },
                    cornerRadius = 16.dp,
                    padding = PaddingValues(horizontal = 14.dp, vertical = 12.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            DashedFolderMark(size = 19.dp, color = colors.iconInk)
                        }
                        Text(
                            text = KettuStrings.t("No project"),
                            style = KettuType.rowTitle.copy(
                                fontWeight = if (noProjectOn) FontWeight.SemiBold else FontWeight.Normal,
                            ),
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                        )
                        if (noProjectOn) {
                            KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                        }
                    }
                }
            }

            if (matching.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    Text(
                        text = if (trimmed.isEmpty()) KettuStrings.t("Recent") else KettuStrings.t("Matching projects"),
                        style = KettuType.section.copy(fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                        modifier = Modifier.padding(horizontal = 4.dp),
                    )
                    KettuCard(
                        modifier = Modifier.fillMaxWidth(),
                        cornerRadius = 16.dp,
                        padding = PaddingValues(0.dp),
                    ) {
                        shown.forEachIndexed { idx, project ->
                            if (idx > 0) {
                                HorizontalDivider(
                                    thickness = 0.5.dp,
                                    color = colors.lineSubtle,
                                    modifier = Modifier.padding(start = 46.dp),
                                )
                            }
                            val selected = !noProject && !projectNeedsChoice && selectedPath == project.path
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 52.dp)
                                    .clickable {
                                        onSelect(project.path)
                                        onDismiss()
                                    }
                                    .padding(horizontal = 14.dp, vertical = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(11.dp),
                            ) {
                                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                    ProjectIconMark(
                                        icon = project.icon,
                                        size = 19.dp,
                                        defaultTint = colors.iconInk,
                                        iconDefaultTint = colors.iconInk,
                                        isRepository = project.isRepository,
                                    )
                                }
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(1.dp),
                                ) {
                                    Text(
                                        text = project.name,
                                        style = KettuType.rowTitle.copy(
                                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                                        ),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = ProjectRpcActions.shortDisplayPath(project.path),
                                        style = KettuType.facts.copy(
                                            fontSize = 12.5.sp,
                                            fontFamily = FontFamily.Monospace,
                                        ),
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                if (selected) {
                                    KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                                }
                            }
                        }

                        if (remaining > 0) {
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = colors.lineSubtle,
                                modifier = Modifier.padding(start = 46.dp),
                            )
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 46.dp)
                                    .clickable { expanded = true }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(11.dp),
                            ) {
                                Spacer(modifier = Modifier.width(24.dp))
                                Text(
                                    text = KettuStrings.tf("%lld more", remaining),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                    color = colors.control,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuIconView(icon = KettuIcon.ChevronDown, size = 15.dp, tint = colors.control)
                            }
                        }
                    }
                }
            } else if (trimmed.isNotEmpty()) {
                Text(
                    text = KettuStrings.t("No projects match"),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 6.dp, vertical = 12.dp),
                )
            }

            // Actions card: Open a folder on <Host>… + Import sessions…
            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 16.dp,
                padding = PaddingValues(0.dp),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 50.dp)
                        .alpha(if (canBrowseHost) 1f else 0.45f)
                        .clickable(enabled = canBrowseHost) {
                            onDismiss()
                            onOpenFolder()
                        }
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                        KettuIconView(icon = KettuIcon.FolderOpen, size = 19.dp, tint = colors.iconInk)
                    }
                    Text(
                        text = KettuStrings.tf("Open a folder on %@…", hostState.name),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                }

                if (recentProjects.isNotEmpty()) {
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = colors.lineSubtle,
                        modifier = Modifier.padding(start = 46.dp),
                    )
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 50.dp)
                            .alpha(if (canBrowseHost) 1f else 0.45f)
                            .clickable(enabled = canBrowseHost) {
                                onDismiss()
                                onImportSessions()
                            }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            KettuIconView(icon = KettuIcon.Download, size = 19.dp, tint = colors.iconInk)
                        }
                        Text(
                            text = KettuStrings.t("Import sessions…"),
                            style = KettuType.rowTitle,
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                    }
                }
            }
            }
        }
    }
}

// ============================================================================
// 3. Full Agent / Role Picker Sheet (Usable + Outdated + Turned off + Not installed + Roles)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun NewSessionAgentSheet(
    host: HostModel,
    hostState: HostUiState,
    selectedAgentId: String?,
    agentNeedsChoice: Boolean,
    roles: List<KettuRole>,
    activeRoleRef: String?,
    onSelectAgent: (AgentStatus) -> Unit,
    onSelectRole: (KettuRole) -> Unit,
    onSignIn: (AgentStatus) -> Unit,
    onOpenAgentDetail: (AgentStatus) -> Unit,
    onManageAgents: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val busyAgents = remember(host.id) { mutableStateMapOf<String, Boolean>() }

    val usableAgents = remember(hostState.agents) { hostState.agents.menuAgents() }
    val configuredDefaultAgentId = remember(
        usableAgents,
        hostState.defaultAgentId,
        hostState.disabledAgentIds,
    ) {
        resolveConfiguredDefaultAgentId(
            usableAgents = usableAgents,
            configuredDefaultAgentId = hostState.defaultAgentId,
            disabledAgentIds = hostState.disabledAgentIds,
        )
    }
    val outdatedAgents = remember(hostState.agents) {
        hostState.agents.filter { NewSessionAgentFormat.isOutdatedForNewSession(it) }
    }
    val turnedOffAgents = remember(hostState.agents) {
        hostState.agents.filter { NewSessionAgentFormat.isTurnedOff(it) }
    }
    val notInstalledAgents = remember(hostState.agents) {
        hostState.agents.filter { NewSessionAgentFormat.isNotInstalled(it) }
    }
    val allListed = remember(usableAgents, outdatedAgents, turnedOffAgents, notInstalledAgents) {
        usableAgents + outdatedAgents + turnedOffAgents + notInstalledAgents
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
                .padding(horizontal = 16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            SheetHeaderRow(
                title = KettuStrings.t("Agent"),
                note = KettuStrings.tf("%lld agents on %@", allListed.size, hostState.name),
                onClose = onDismiss,
            )

            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .sheetProtectedBody()
                    .verticalScroll(rememberScrollState())
                    .padding(bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
            Text(
                text = KettuStrings.t("Agents"),
                style = KettuType.section.copy(fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )

            KettuCard(
                modifier = Modifier.fillMaxWidth(),
                cornerRadius = 16.dp,
                padding = PaddingValues(0.dp),
            ) {
                allListed.forEachIndexed { idx, status ->
                    if (idx > 0) {
                        HorizontalDivider(
                            thickness = 0.5.dp,
                            color = colors.lineSubtle,
                            modifier = Modifier.padding(start = 46.dp),
                        )
                    }
                    val isUsable = status in usableAgents
                    val isOutdated = status in outdatedAgents
                    val isTurnedOff = status in turnedOffAgents
                    val isNotInstalled = status in notInstalledAgents
                    val officialDisabled = hostState.isOfficialDisabled(status.id)
                    val boundProviderNames = hostState.boundProviders(status.id).map { it.provider.name }
                    val needsSignIn = isUsable && status.signIn == "required" && boundProviderNames.isEmpty() && !officialDisabled
                    val isSelected = isUsable && !agentNeedsChoice && status.id == selectedAgentId
                    val isBusy = busyAgents[status.id] == true || status.task?.state == "running"
                    val fallbackHarnessName = hostState.agents.firstOrNull { it.id == status.harnessId }?.name
                    val title = NewSessionAgentFormat.title(
                        status = status,
                        fallbackHarnessName = fallbackHarnessName,
                    )
                    val subtitle = NewSessionAgentFormat.sheetSubtitle(
                        status = status,
                        officialDisabled = officialDisabled,
                        boundProviderNames = boundProviderNames,
                        fallbackHarnessName = fallbackHarnessName,
                    )
                    val usageTag = if (isUsable && !needsSignIn && !officialDisabled) {
                        NewSessionAgentFormat.usageWarningTag(status)
                    } else null

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 54.dp)
                            .alpha(if (isTurnedOff || isNotInstalled) 0.72f else 1f)
                            .clickable {
                                when {
                                    isOutdated || isTurnedOff || isNotInstalled -> {
                                        onDismiss()
                                        onOpenAgentDetail(status)
                                    }
                                    needsSignIn -> {
                                        onDismiss()
                                        onSignIn(status)
                                    }
                                    else -> {
                                        onSelectAgent(status)
                                        onDismiss()
                                    }
                                }
                            }
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            AgentMark(
                                agentId = status.id,
                                size = 20.dp,
                                color = status.color,
                                dotRingColor = colors.card,
                            )
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = title,
                                style = KettuType.rowTitle.copy(
                                    fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                                ),
                                color = if (isOutdated || isTurnedOff || isNotInstalled) colors.ink2 else colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            if (subtitle.text.isNotEmpty()) {
                                Text(
                                    text = subtitle.text,
                                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                                    color = if (subtitle.warning) colors.warning else colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }

                        if (isUsable && status.id == configuredDefaultAgentId && !needsSignIn) {
                            KettuTag(
                                text = KettuStrings.t("Default"),
                                color = colors.ink3,
                                background = colors.subtle,
                            )
                        }
                        if (usageTag != null) {
                            KettuTag(
                                text = usageTag.first,
                                color = if (usageTag.second) colors.dangerStrong else colors.warning,
                                background = if (usageTag.second) colors.dangerTint else colors.warningTint,
                            )
                        }

                        when {
                            isBusy -> DotMatrix(size = 13.dp, color = colors.fox, animated = true)
                            needsSignIn -> {
                                KettuButton(
                                    text = KettuStrings.t("Sign in"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        onDismiss()
                                        onSignIn(status)
                                    },
                                )
                            }
                            isOutdated -> {
                                KettuButton(
                                    text = KettuStrings.t("Update"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        if (status.state == "node-outdated") {
                                            onDismiss()
                                            onOpenAgentDetail(status)
                                        } else {
                                            busyAgents[status.id] = true
                                            scope.launch {
                                                runCatching { host.client.updateAgent(status.id) }
                                                    .onSuccess { host.refreshAll() }
                                                    .onFailure {
                                                        onDismiss()
                                                        onOpenAgentDetail(status)
                                                    }
                                                busyAgents.remove(status.id)
                                            }
                                        }
                                    },
                                )
                            }
                            isTurnedOff -> {
                                KettuTag(
                                    text = KettuStrings.t("Turned off"),
                                    color = colors.ink3,
                                    background = colors.subtle,
                                )
                            }
                            isNotInstalled -> {
                                KettuButton(
                                    text = KettuStrings.t("Install"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        if (NewSessionAgentFormat.installKind(status) != NewSessionAgentFormat.InstallKind.PACKAGE) {
                                            onDismiss()
                                            onOpenAgentDetail(status)
                                        } else {
                                            busyAgents[status.id] = true
                                            scope.launch {
                                                runCatching { host.client.installAgent(status.id) }
                                                    .onSuccess { host.refreshAll() }
                                                    .onFailure {
                                                        onDismiss()
                                                        onOpenAgentDetail(status)
                                                    }
                                                busyAgents.remove(status.id)
                                            }
                                        }
                                    },
                                )
                            }
                            isSelected -> {
                                KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                            }
                        }
                    }
                }
            }

            if (roles.isNotEmpty()) {
                Text(
                    text = KettuStrings.t("Role templates"),
                    style = KettuType.section.copy(fontSize = 12.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink3,
                    modifier = Modifier.padding(start = 4.dp, top = 4.dp),
                )
                KettuCard(
                    modifier = Modifier.fillMaxWidth(),
                    cornerRadius = 16.dp,
                    padding = PaddingValues(0.dp),
                ) {
                    roles.forEachIndexed { idx, role ->
                        if (idx > 0) {
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = colors.lineSubtle,
                                modifier = Modifier.padding(start = 46.dp),
                            )
                        }
                        val isSelected = role.ref == activeRoleRef
                        val suggestion = listOfNotNull(
                            role.suggests.agent?.let { aid ->
                                hostState.agents.firstOrNull { it.id == aid }?.name ?: aid
                            },
                            role.suggests.agent?.let { hostState.formatModelChoiceLabel(it, role.suggests.model) }
                                ?: role.suggests.model,
                            role.suggests.effort,
                        ).joinToString(" · ").takeIf { it.isNotEmpty() }
                        val originLabel = when (val orig = role.origin) {
                            is CommandOrigin.Plugin -> orig.title
                            CommandOrigin.User -> KettuStrings.t("Yours")
                        }

                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 52.dp)
                                .clickable {
                                    onSelectRole(role)
                                    onDismiss()
                                }
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(11.dp),
                        ) {
                            Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                                KettuIconView(icon = KettuIcon.User, size = 18.dp, tint = colors.iconInk)
                            }
                            Column(
                                modifier = Modifier.weight(1f),
                                verticalArrangement = Arrangement.spacedBy(1.dp),
                            ) {
                                Text(
                                    text = role.title,
                                    style = KettuType.rowTitle.copy(
                                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Normal,
                                    ),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (suggestion != null) {
                                    Text(
                                        text = suggestion,
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            Text(
                                text = originLabel,
                                style = KettuType.tag,
                                color = colors.faint,
                                maxLines = 1,
                            )
                            if (isSelected) {
                                KettuIconView(icon = KettuIcon.Check, size = 17.dp, tint = colors.control)
                            }
                        }
                    }
                }
            }

            // Manage agents… entry
            KettuCard(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 4.dp)
                    .clickable {
                        onDismiss()
                        onManageAgents()
                    },
                cornerRadius = 16.dp,
                padding = PaddingValues(horizontal = 14.dp, vertical = 13.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(11.dp),
                ) {
                    Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                        KettuIconView(icon = KettuIcon.Sliders, size = 18.dp, tint = colors.iconInk)
                    }
                    Text(
                        text = KettuStrings.t("Manage agents…"),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                }
            }
            }
        }
    }
}

// ============================================================================
// 4. Inline `@` Mention Popup for New Session (Files + Plugin mention sources)
// ============================================================================

@Composable
internal fun NewSessionMentionPopup(
    files: List<String>,
    pluginGroups: List<PluginMentionGroup>,
    loading: Boolean,
    onPickFile: (String) -> Unit,
    onPickPlugin: (PluginMentionGroup, PluginMentionItem) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val visiblePlugins = pluginGroups.filter { it.items.isNotEmpty() || !it.failure.isNullOrBlank() }
    val hasContent = files.isNotEmpty() || visiblePlugins.isNotEmpty() || loading
    if (!hasContent) return

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(colors.raised)
            .border(0.5.dp, colors.line, RoundedCornerShape(14.dp))
            .heightIn(max = 220.dp)
            .verticalScroll(rememberScrollState())
            .padding(vertical = 6.dp),
    ) {
        if (loading && files.isEmpty() && visiblePlugins.isEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                DotMatrix(size = 11.dp, color = colors.fox, animated = true)
                Text(
                    text = KettuStrings.t("Searching…"),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            }
        }

        if (files.isNotEmpty()) {
            Text(
                text = KettuStrings.t("Files"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
            )
            files.forEach { path ->
                val name = path.substringAfterLast('/')
                val dir = path.substringBeforeLast('/', "").takeIf { it.isNotEmpty() }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onPickFile(path) }
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Doc, size = 15.dp, tint = colors.ink2)
                    Column(modifier = Modifier.weight(1f)) {
                        Text(
                            text = name,
                            style = KettuType.rowTitle.copy(fontSize = 14.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (dir != null) {
                            Text(
                                text = dir,
                                style = KettuType.tag.copy(fontFamily = FontFamily.Monospace),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
            }
        }

        visiblePlugins.forEach { group ->
            if (files.isNotEmpty()) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                    modifier = Modifier.padding(vertical = 4.dp),
                )
            }
            Text(
                text = group.plugin.title.ifBlank { group.source.id },
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
            )
            if (!group.failure.isNullOrBlank()) {
                Text(
                    text = group.failure,
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 4.dp),
                )
            } else {
                group.items.take(6).forEach { item ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onPickPlugin(group, item) }
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.At, size = 14.dp, tint = colors.control)
                        Column(modifier = Modifier.weight(1f)) {
                            Text(
                                text = item.title,
                                style = KettuType.rowTitle.copy(fontSize = 14.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            item.subtitle?.takeIf { it.isNotBlank() }?.let { sub ->
                                Text(
                                    text = sub,
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// 5. Worktree Sheet (with 3x3 DotMatrix loader & Worktree settings… entry)
// ============================================================================

@Composable
internal fun NewSessionWorktreeSheetContent(
    choice: WorktreeChoice,
    settings: ProjectWorktreeSettings,
    branchList: BranchList?,
    gitStatus: GitStatus?,
    loading: Boolean,
    onChange: (WorktreeChoice) -> Unit,
    onOpenWorktreeSettings: () -> Unit,
    onDone: () -> Unit,
) {
    val colors = Palette.colors
    var branchFilter by remember { mutableStateOf("") }
    val (prefix, suffix) = remember(settings.branchTemplate) { BranchName.frame(settings.branchTemplate) }
    val previewFull = remember(choice.customSlug, settings.branchTemplate) {
        BranchName.named(choice.customSlug.trim().ifEmpty { null }, settings.branchTemplate)
    }
    val validationError = remember(previewFull) {
        previewFull?.let { BranchName.problem(it) }
    }
    val uncommitted = remember(gitStatus) {
        val c = gitStatus?.changes ?: return@remember 0
        c.staged + c.unstaged + c.untracked
    }

    val q = branchFilter.trim().lowercase()
    val localBranches = remember(branchList, q) {
        branchList?.branches.orEmpty()
            .filter { q.isEmpty() || it.name.lowercase().contains(q) }
            .sortedByDescending { it.current }
    }
    val remoteBranches = remember(branchList, q) {
        branchList?.remoteBranches.orEmpty()
            .filter { q.isEmpty() || it.name.lowercase().contains(q) }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .imePadding()
            .navigationBarsPadding()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Row(verticalAlignment = Alignment.CenterVertically) {
            Text(
                text = KettuStrings.t("Where it works"),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuButton(
                text = KettuStrings.t("Done"),
                compact = true,
                enabled = !choice.enabled || validationError == null,
                onClick = onDone,
            )
        }

        KettuSegmentedControl(
            options = listOf(
                false to KettuStrings.t("Local"),
                true to KettuStrings.t("New worktree"),
            ),
            selected = choice.enabled,
            onSelect = { enabled -> onChange(choice.copy(enabled = enabled)) },
            modifier = Modifier.fillMaxWidth(),
        )

        if (!choice.enabled) {
            Text(
                text = KettuStrings.t("Work directly in the project's current folder and branch."),
                style = KettuType.facts,
                color = colors.ink2,
                modifier = Modifier.padding(vertical = 4.dp),
            )
        } else {
            if (uncommitted > 0) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.warningTint)
                        .padding(horizontal = 12.dp, vertical = 8.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.warning)
                    SelectionContainer(modifier = Modifier.weight(1f)) {
                        Text(
                            text = KettuStrings.tf(
                                "%lld uncommitted changes in the local folder won't be copied to the worktree.",
                                uncommitted,
                            ),
                            style = KettuType.facts,
                            color = colors.warning,
                        )
                    }
                }
            }

            // Branch name with template prefix/suffix and purple Auto badge
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(text = KettuStrings.t("Branch"), style = KettuType.section, color = colors.ink3)
                    if (choice.customSlug.isBlank()) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(3.dp),
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.violetTint)
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Sparkles, size = 11.dp, tint = colors.violet)
                            Text(text = KettuStrings.t("Auto"), style = KettuType.tag, color = colors.violet)
                        }
                    }
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(
                            0.8.dp,
                            if (validationError != null) colors.dangerStrong else colors.line,
                            RoundedCornerShape(10.dp),
                        )
                        .padding(horizontal = 12.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (prefix.isNotEmpty() && choice.customSlug.isNotBlank()) {
                        Text(text = prefix, style = KettuType.code, color = colors.ink3)
                    }
                    Box(modifier = Modifier.weight(1f)) {
                        if (choice.customSlug.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Auto-named from first message"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = choice.customSlug,
                            onValueChange = { onChange(choice.copy(customSlug = it)) },
                            singleLine = true,
                            textStyle = KettuType.code.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (suffix.isNotEmpty() && choice.customSlug.isNotBlank()) {
                        Text(text = suffix, style = KettuType.code, color = colors.ink3)
                    }
                }
                if (validationError != null) {
                    SelectionContainer {
                        Text(
                            text = KettuStrings.tf("Invalid branch name: %@", validationError),
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                        )
                    }
                }
            }

            Text(text = KettuStrings.t("Based on"), style = KettuType.section, color = colors.ink3)
            PickerSearchField(
                query = branchFilter,
                onQueryChange = { branchFilter = it },
                placeholder = KettuStrings.t("Filter branches…"),
            )

            if (loading) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(84.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                }
            } else {
                LazyColumn(modifier = Modifier.heightIn(max = 220.dp)) {
                    if (localBranches.isNotEmpty()) {
                        item(key = "hdr_local") {
                            Text(
                                text = KettuStrings.t("Local branches"),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.padding(vertical = 4.dp),
                            )
                        }
                        items(localBranches, key = { "loc/${it.name}" }) { b ->
                            val picked = choice.base == b.name
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onChange(choice.copy(base = b.name)) }
                                    .padding(horizontal = 8.dp, vertical = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Branch, size = 14.dp, tint = colors.ink2)
                                Text(
                                    text = b.name,
                                    style = KettuType.code,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (b.current) {
                                    KettuTag(
                                        text = KettuStrings.t("Current (branch)"),
                                        color = colors.control,
                                        background = colors.controlTint,
                                    )
                                }
                                if (picked) {
                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                    if (remoteBranches.isNotEmpty()) {
                        item(key = "hdr_remote") {
                            Text(
                                text = KettuStrings.t("Remote branches"),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.padding(top = 8.dp, bottom = 4.dp),
                            )
                        }
                        items(remoteBranches, key = { "rem/${it.name}" }) { b ->
                            val picked = choice.base == b.name
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onChange(choice.copy(base = b.name)) }
                                    .padding(horizontal = 8.dp, vertical = 9.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Cloud, size = 14.dp, tint = colors.ink3)
                                Text(
                                    text = b.name,
                                    style = KettuType.code,
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (picked) {
                                    KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }
        }

        // Worktree settings… entry (matches hi-fi g2-new/where.html)
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .clickable(onClick = onOpenWorktreeSettings)
                .padding(horizontal = 4.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Sliders, size = 17.dp, tint = colors.iconInk)
            Text(
                text = KettuStrings.t("Worktree settings…"),
                style = KettuType.rowTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
        }
        Spacer(Modifier.height(4.dp))
    }
}

// ============================================================================
// Shared Sheet Chrome
// ============================================================================

@Composable
private fun SheetHeaderRow(
    title: String,
    note: String,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = title,
                style = KettuType.navTitle.copy(fontSize = 18.sp),
                color = colors.ink,
                maxLines = 1,
            )
            Text(
                text = note,
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
            )
        }
        Box(
            modifier = Modifier
                .size(32.dp)
                .clip(CircleShape)
                .background(colors.subtle)
                .clickable(onClick = onClose),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
        }
    }
}

@Composable
private fun PickerSearchField(
    query: String,
    onQueryChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .height(40.dp)
            .clip(shape)
            .background(colors.subtle)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
        Box(modifier = Modifier.weight(1f)) {
            if (query.isEmpty()) {
                Text(
                    text = placeholder,
                    style = KettuType.facts.copy(fontSize = 15.sp),
                    color = colors.faint,
                    maxLines = 1,
                )
            }
            BasicTextField(
                value = query,
                onValueChange = onQueryChange,
                singleLine = true,
                textStyle = KettuType.facts.copy(fontSize = 15.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (query.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .size(20.dp)
                    .clip(CircleShape)
                    .background(colors.card)
                    .clickable { onQueryChange("") },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 11.dp, tint = colors.ink3)
            }
        }
    }
}
