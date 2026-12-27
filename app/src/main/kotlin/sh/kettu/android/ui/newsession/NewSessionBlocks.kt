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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyRow
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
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
import androidx.compose.ui.graphics.compositeOver
import androidx.compose.ui.semantics.heading
import androidx.compose.ui.semantics.selected
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DashedFolderMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.ProjectIconMark
import cn.sparkon.tutti.ui.projects.ProjectRpcActions
import sh.kettu.kit.client.checkAgents
import sh.kettu.kit.client.detectedPrograms
import sh.kettu.kit.client.installAgent
import sh.kettu.kit.client.reloadEnvironment
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.GitStatus
import sh.kettu.kit.model.KettuRole
import sh.kettu.kit.model.Project
import sh.kettu.kit.model.WorkflowEntry

/** Compact v21 block heading with an optional trailing blue `"All N ›"` button. */
@Composable
internal fun NewSessionSectionHeader(
    title: String,
    allCount: Int? = null,
    onAll: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 18.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = title,
            style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
            modifier = Modifier
                .weight(1f)
                .semantics { heading() },
        )
        if (allCount != null && onAll != null) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable(onClick = onAll)
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = KettuStrings.tf("All %lld", allCount),
                    style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                    color = colors.control,
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
            }
        }
    }
}

/**
 * Block 2: Computer capsules (1:1 parity with iOS `NewSessionComputerBlock`).
 * - Hidden when only 1 computer is paired.
 * - 2–4 computers: all shown inline (online first, unreachable dimmed — tapping unreachable opens
 *   the All computers sheet explaining why).
 * - 5+ computers: top 3 online capsules (keeping selected visible) + `"All N ›"`.
 */
@Composable
internal fun NewSessionComputerBlock(
    pairedHosts: List<HostModel>,
    hostStates: Map<String, HostUiState>,
    selectedHostId: String?,
    onSelectHost: (HostModel) -> Unit,
    onOpenAllComputers: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (pairedHosts.size <= 1) return
    val colors = Palette.colors

    val ordered = remember(pairedHosts, hostStates) {
        val online = pairedHosts.filter { hostStates[it.id]?.effectiveLinkVisual() == HostLinkVisual.Online }
        val unreachable = pairedHosts.filterNot { hostStates[it.id]?.effectiveLinkVisual() == HostLinkVisual.Online }
        online + unreachable
    }
    val displayed = remember(ordered, hostStates, selectedHostId) {
        if (ordered.size < 5) {
            ordered
        } else {
            val online = ordered.filter { hostStates[it.id]?.effectiveLinkVisual() == HostLinkVisual.Online }
            val pool = online.ifEmpty { ordered }
            val top = pool.take(3).toMutableList()
            if (selectedHostId != null && top.none { it.id == selectedHostId }) {
                ordered.firstOrNull { it.id == selectedHostId }?.let { picked ->
                    if (top.size >= 3) top[2] = picked else top.add(picked)
                }
            }
            top
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        NewSessionSectionHeader(
            title = KettuStrings.t("Computer"),
            allCount = if (pairedHosts.size >= 5) pairedHosts.size else null,
            onAll = if (pairedHosts.size >= 5) onOpenAllComputers else null,
        )
        LazyRow(
            contentPadding = PaddingValues(horizontal = 16.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            items(displayed, key = { it.id }) { host ->
                val st = hostStates[host.id]
                val online = st?.effectiveLinkVisual() == HostLinkVisual.Online
                val isSelected = online && host.id == selectedHostId
                Row(
                    modifier = Modifier
                        .heightIn(min = 36.dp)
                        .clip(CircleShape)
                        .background(
                            when {
                                isSelected -> colors.controlTint
                                online -> colors.card
                                else -> colors.subtle
                            },
                        )
                        .border(
                            width = if (isSelected) 1.2.dp else 0.5.dp,
                            color = if (isSelected) colors.control else colors.line,
                            shape = CircleShape,
                        )
                        .alpha(if (online) 1f else 0.55f)
                        .semantics { selected = isSelected }
                        .clickable {
                            if (online) onSelectHost(host) else onOpenAllComputers()
                        }
                        .padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    HostSystemIcon(
                        system = st?.platform,
                        size = 14.dp,
                        tint = when {
                            isSelected -> colors.control
                            online -> colors.iconInk
                            else -> colors.faint
                        },
                    )
                    Text(
                        text = st?.name ?: host.knownHost.name,
                        style = KettuType.buttonSmall.copy(
                            fontSize = 14.sp,
                            fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                        ),
                        color = when {
                            isSelected -> colors.control
                            online -> colors.ink
                            else -> colors.ink3
                        },
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }
    }
}

/**
 * Block 3: Project + Where it works two-row card (1:1 parity with iOS `NewSessionProjectBlock`).
 */
@Composable
internal fun NewSessionProjectBlock(
    hostState: HostUiState,
    projectPath: String?,
    noProject: Boolean,
    projectNeedsChoice: Boolean,
    workflowMode: Boolean,
    gitStatus: GitStatus?,
    inWorktree: Boolean,
    worktreeBase: String?,
    customFullBranch: String?,
    branchError: String?,
    switchNote: String?,
    onOpenProject: () -> Unit,
    onOpenWorktree: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val activeProjects = remember(hostState.projects) {
        hostState.projects.filterNot { it.missing || it.archivedAt != null }
    }
    val selectedProject: Project? = remember(projectPath, noProject, projectNeedsChoice, activeProjects) {
        if (projectPath == null || noProject || projectNeedsChoice) null
        else activeProjects.firstOrNull { it.path == projectPath }
    }
    val isGitRepo = gitStatus?.repo != null && gitStatus.head.oid != null
    val gitBase = gitStatus?.head?.branch ?: gitStatus?.defaultBranch
    val uncommittedCount = remember(gitStatus) {
        val c = gitStatus?.changes ?: return@remember 0
        c.staged + c.unstaged + c.untracked
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        NewSessionSectionHeader(title = KettuStrings.t("Project"))

        KettuCard(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp),
            cornerRadius = 16.dp,
            padding = PaddingValues(0.dp),
        ) {
            // Row 1: Project selector
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 54.dp)
                    .clickable(onClick = onOpenProject)
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp),
            ) {
                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                    when {
                        projectNeedsChoice -> KettuIconView(icon = KettuIcon.Folder, size = 19.dp, tint = colors.control)
                        noProject || projectPath == null -> DashedFolderMark(size = 19.dp, color = colors.iconInk)
                        else -> ProjectIconMark(
                            icon = selectedProject?.icon,
                            size = 19.dp,
                            defaultTint = colors.iconInk,
                            iconDefaultTint = colors.iconInk,
                            isRepository = selectedProject?.isRepository == true || isGitRepo,
                        )
                    }
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    when {
                        projectNeedsChoice -> {
                            Text(
                                text = KettuStrings.t("Choose a project"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.control,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = KettuStrings.tf("%lld on %@, or No project", activeProjects.size, hostState.name),
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        noProject || projectPath == null -> {
                            Text(
                                text = KettuStrings.t("No project"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                            )
                            Text(
                                text = KettuStrings.tf("Scratch folder on %@", hostState.name),
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        else -> {
                            Text(
                                text = selectedProject?.name ?: ProjectRpcActions.folderName(projectPath),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = ProjectRpcActions.shortDisplayPath(projectPath),
                                style = KettuType.facts.copy(fontSize = 12.5.sp, fontFamily = FontFamily.Monospace),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
                KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
            }

            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(start = 46.dp),
            )

            // Row 2: Where it works (Local vs New worktree)
            when {
                workflowMode -> {
                    val dimmed = projectNeedsChoice || noProject || projectPath == null
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp)
                            .alpha(if (dimmed) 0.45f else 1f)
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            KettuIconView(icon = KettuIcon.Branch, size = 18.dp, tint = colors.iconInk)
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = if (gitBase != null) KettuStrings.t("New worktree") else KettuStrings.t("Project folder"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                            )
                            Text(
                                text = if (gitBase != null) {
                                    KettuStrings.tf("Each step runs on a new branch cut from %@", gitBase)
                                } else {
                                    KettuStrings.t("Each step runs in its own session")
                                },
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                }
                projectNeedsChoice || noProject || projectPath == null -> {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp)
                            .alpha(0.45f)
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            KettuIconView(icon = KettuIcon.Branch, size = 18.dp, tint = colors.iconInk)
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Where it works"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                            )
                            Text(
                                text = KettuStrings.t("After you choose a project"),
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                            )
                        }
                    }
                }
                isGitRepo -> {
                    val baseLabel = worktreeBase ?: gitBase
                    val subtitle = when {
                        branchError != null -> KettuStrings.tf("Invalid branch name: %@", branchError)
                        inWorktree -> {
                            if (!customFullBranch.isNullOrBlank()) {
                                if (!baseLabel.isNullOrBlank()) KettuStrings.tf("%@ from %@", customFullBranch, baseLabel)
                                else customFullBranch
                            } else {
                                if (!baseLabel.isNullOrBlank()) KettuStrings.tf("Auto branch from %@", baseLabel)
                                else KettuStrings.t("Auto branch")
                            }
                        }
                        else -> {
                            val current = gitBase ?: KettuStrings.t("Project folder")
                            if (uncommittedCount > 0) {
                                KettuStrings.tf("%@ · %lld changed", current, uncommittedCount)
                            } else {
                                current
                            }
                        }
                    }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp)
                            .clickable(onClick = onOpenWorktree)
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            KettuIconView(
                                icon = if (inWorktree) KettuIcon.GitFork else KettuIcon.Branch,
                                size = 18.dp,
                                tint = if (inWorktree) colors.control else colors.iconInk,
                            )
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = if (inWorktree) KettuStrings.t("New worktree") else KettuStrings.t("Local"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                            )
                            Text(
                                text = subtitle,
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = if (branchError != null) colors.dangerStrong else colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
                    }
                }
                else -> {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 52.dp)
                            .alpha(0.75f)
                            .padding(horizontal = 14.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(11.dp),
                    ) {
                        Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                            KettuIconView(icon = KettuIcon.Branch, size = 18.dp, tint = colors.iconInk)
                        }
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(1.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Local"),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                            )
                            Text(
                                text = KettuStrings.t("Project folder"),
                                style = KettuType.facts.copy(fontSize = 12.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
        }

        if (!switchNote.isNullOrBlank()) {
            Text(
                text = switchNote,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
        }
    }
}

/**
 * Block 4: Agent cards grid (1:1 parity with iOS `NewSessionAgentBlock`).
 * - 1 usable agent: single full-width card
 * - 2–4 usable agents: 2-column grid
 * - 5+ usable agents (or when outdated / turned-off / not-installed agents or Roles exist):
 *   top 4 cards (keeping selected visible) + `"All N ›"` button opening [NewSessionAgentSheet].
 */
@Composable
internal fun NewSessionAgentBlock(
    hostState: HostUiState,
    usableAgents: List<AgentStatus>,
    allVisibleAgentsCount: Int,
    selectedAgentId: String?,
    agentNeedsChoice: Boolean,
    activeRole: KettuRole?,
    hasRoles: Boolean,
    switchNote: String?,
    onSelectAgent: (AgentStatus) -> Unit,
    onSignInAgent: (AgentStatus) -> Unit,
    onOpenAllAgents: () -> Unit,
    modifier: Modifier = Modifier,
) {
    if (usableAgents.isEmpty()) return
    val colors = Palette.colors

    val showsAll = allVisibleAgentsCount > usableAgents.size || usableAgents.size >= 5 || hasRoles
    val visibleCards = remember(usableAgents, selectedAgentId, agentNeedsChoice) {
        if (usableAgents.size <= 4) {
            usableAgents
        } else {
            val top = usableAgents.take(4).toMutableList()
            if (!agentNeedsChoice && selectedAgentId != null && top.none { it.id == selectedAgentId }) {
                usableAgents.firstOrNull { it.id == selectedAgentId }?.let { picked ->
                    top[3] = picked
                }
            }
            top
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        NewSessionSectionHeader(
            title = KettuStrings.t("Agent"),
            allCount = if (showsAll) allVisibleAgentsCount else null,
            onAll = if (showsAll) onOpenAllAgents else null,
        )

        if (visibleCards.size == 1) {
            NewSessionAgentCard(
                status = visibleCards.first(),
                hostState = hostState,
                selected = !agentNeedsChoice && visibleCards.first().id == selectedAgentId,
                onSelect = { onSelectAgent(visibleCards.first()) },
                onSignIn = { onSignInAgent(visibleCards.first()) },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
            )
        } else {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                visibleCards.chunked(2).forEach { pair ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        pair.forEach { status ->
                            NewSessionAgentCard(
                                status = status,
                                hostState = hostState,
                                selected = !agentNeedsChoice && status.id == selectedAgentId,
                                onSelect = { onSelectAgent(status) },
                                onSignIn = { onSignInAgent(status) },
                                modifier = Modifier.weight(1f),
                            )
                        }
                        if (pair.size == 1) {
                            Spacer(modifier = Modifier.weight(1f))
                        }
                    }
                }
            }
        }

        if (activeRole != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 20.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(icon = KettuIcon.User, size = 13.dp, tint = colors.control)
                Text(
                    text = KettuStrings.tf("Starting as %@", activeRole.title),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = KettuStrings.t("Change"),
                    style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onOpenAllAgents)
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                )
            }
        }

        if (!switchNote.isNullOrBlank()) {
            Text(
                text = switchNote,
                style = KettuType.facts.copy(fontSize = 12.5.sp),
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 20.dp),
            )
        }
    }
}

@Composable
private fun NewSessionAgentCard(
    status: AgentStatus,
    hostState: HostUiState,
    selected: Boolean,
    onSelect: () -> Unit,
    onSignIn: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val officialDisabled = hostState.isOfficialDisabled(status.id)
    val boundProviderNames = remember(hostState.providers, hostState.agentProviders, status.id) {
        hostState.boundProviders(status.id).map { it.provider.name }
    }
    val needsSignIn = status.signIn == "required" && boundProviderNames.isEmpty() && !officialDisabled
    val fallbackHarnessName = remember(hostState.agents, status.harnessId) {
        hostState.agents.firstOrNull { it.id == status.harnessId }?.name
    }
    val title = remember(status, fallbackHarnessName) {
        NewSessionAgentFormat.title(status, fallbackHarnessName = fallbackHarnessName)
    }
    val subtitle = remember(status, officialDisabled, boundProviderNames, fallbackHarnessName) {
        NewSessionAgentFormat.cardSubtitle(
            status = status,
            officialDisabled = officialDisabled,
            boundProviderNames = boundProviderNames,
            fallbackHarnessName = fallbackHarnessName,
        )
    }
    val shape = RoundedCornerShape(15.dp)
    val dotRingColor = if (selected) colors.controlTint.compositeOver(colors.card) else colors.card

    Row(
        modifier = modifier
            .heightIn(min = 56.dp)
            .clip(shape)
            .background(if (selected) colors.controlTint else colors.card)
            .border(
                width = if (selected) 1.2.dp else 0.5.dp,
                color = if (selected) colors.control else colors.line,
                shape = shape,
            )
            .semantics { this.selected = selected }
            .clickable { if (needsSignIn) onSignIn() else onSelect() }
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        AgentMark(
            agentId = status.id,
            size = 22.dp,
            color = status.color,
            dotRingColor = dotRingColor,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = KettuType.buttonSmall.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (subtitle.text.isNotEmpty()) {
                Text(
                    text = subtitle.text,
                    style = KettuType.tag.copy(
                        fontSize = 12.sp,
                        fontWeight = if (subtitle.warning) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = if (subtitle.warning) colors.att else colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        if (selected) {
            KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control)
        }
    }
}

/**
 * Shown when the chosen online computer has zero usable agents (1:1 parity with iOS `AgentGuide`).
 * Uses native 3x3 [DotMatrix] loaders — zero circular spinners.
 */
@Composable
internal fun NewSessionAgentGuideCard(
    host: HostModel,
    hostState: HostUiState,
    onOpenAgentDetail: (String) -> Unit,
    onOpenManageAgents: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val guideIds = remember { listOf("claude-code", "codex", "opencode", "pi") }
    val statuses = remember(hostState.agents) {
        guideIds.mapNotNull { id -> hostState.agents.firstOrNull { it.id == id } }
    }
    var detecting by remember(host.id) { mutableStateOf(false) }
    var detectError by remember(host.id) { mutableStateOf<String?>(null) }
    val installing = remember(host.id) { mutableStateMapOf<String, Boolean>() }
    val failures = remember(host.id) { mutableStateMapOf<String, String>() }

    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        cornerRadius = 16.dp,
        padding = PaddingValues(start = 14.dp, end = 14.dp, top = 14.dp, bottom = 8.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = KettuStrings.t("No agent yet"),
                style = KettuType.rowTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("Install one to start. A program you installed in a terminal shows up after Re-detect."),
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.ink3,
            )
        }

        Spacer(modifier = Modifier.size(8.dp))

        statuses.forEachIndexed { idx, status ->
            if (idx > 0) {
                HorizontalDivider(
                    thickness = 0.5.dp,
                    color = colors.lineSubtle,
                    modifier = Modifier.padding(start = 38.dp),
                )
            }
            val failure = failures[status.id]
                ?: status.task?.takeIf { it.state == "failed" }?.let { it.error ?: KettuStrings.t("Install failed") }
            val running = status.task?.state == "running" ||
                status.state == "installing" ||
                installing[status.id] == true
            val found = !running && failure == null && NewSessionAgentFormat.hasProgram(status)

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp),
            ) {
                AgentMark(agentId = status.id, size = 22.dp)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = status.harnessName ?: status.name,
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (found) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = colors.success)
                            Text(
                                text = KettuStrings.t("Found on this computer"),
                                style = KettuType.tag.copy(fontSize = 12.5.sp),
                                color = colors.success,
                            )
                        }
                    } else {
                        val about = when (status.id) {
                            "claude-code" -> KettuStrings.t("From Anthropic. Sign in with a Claude plan or an API key.")
                            "codex" -> KettuStrings.t("From OpenAI. Sign in with ChatGPT or an API key.")
                            "opencode" -> KettuStrings.t("Open source. Bring any provider.")
                            else -> KettuStrings.t("A small, extensible terminal agent.")
                        }
                        Text(
                            text = failure ?: about,
                            style = KettuType.tag.copy(fontSize = 12.5.sp),
                            color = if (failure == null) colors.ink3 else colors.dangerStrong,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (running) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        DotMatrix(size = 11.dp, color = colors.fox, animated = true)
                        Text(
                            text = KettuStrings.t("Installing…"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                } else if (!found) {
                    KettuButton(
                        text = if (failure != null) KettuStrings.t("Retry") else KettuStrings.t("Install"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = {
                            if (NewSessionAgentFormat.installKind(status) != NewSessionAgentFormat.InstallKind.PACKAGE) {
                                onOpenAgentDetail(status.id)
                            } else {
                                failures.remove(status.id)
                                installing[status.id] = true
                                scope.launch {
                                    runCatching { host.client.installAgent(status.id) }
                                        .onSuccess { host.refreshAll() }
                                        .onFailure { err ->
                                            failures[status.id] = err.message ?: KettuStrings.t("Install failed")
                                        }
                                    installing.remove(status.id)
                                }
                            }
                        },
                    )
                }
            }
        }

        if (!detectError.isNullOrBlank()) {
            Text(
                text = detectError!!,
                style = KettuType.tag,
                color = colors.dangerStrong,
                modifier = Modifier.padding(bottom = 6.dp),
            )
        }

        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(top = 6.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(enabled = !detecting) {
                        detecting = true
                        detectError = null
                        scope.launch {
                            runCatching {
                                host.client.reloadEnvironment()
                                host.client.detectedPrograms()
                                host.client.checkAgents()
                                host.refreshAll()
                            }.onFailure { err ->
                                detectError = err.message ?: KettuStrings.t("Couldn't detect the agents")
                            }
                            detecting = false
                        }
                    }
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (detecting) {
                    DotMatrix(size = 11.dp, color = colors.control, animated = true)
                } else {
                    KettuIconView(icon = KettuIcon.Refresh, size = 14.dp, tint = colors.ink2)
                }
                Text(
                    text = KettuStrings.t("Re-detect"),
                    style = KettuType.buttonSmall,
                    color = colors.ink2,
                )
            }
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .clickable(onClick = onOpenManageAgents)
                    .padding(horizontal = 8.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(icon = KettuIcon.Plus, size = 14.dp, tint = colors.control)
                Text(
                    text = KettuStrings.t("Add an agent…"),
                    style = KettuType.buttonSmall,
                    color = colors.control,
                )
            }
        }
    }
}

/** Workflow summary card in Workflow mode showing selected workflow & steps chain. */
@Composable
internal fun NewSessionWorkflowRowCard(
    selectedEntry: WorkflowEntry?,
    onChoose: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        NewSessionSectionHeader(title = KettuStrings.t("Workflow"))
        KettuCard(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .clickable(onClick = onChoose),
            cornerRadius = 16.dp,
            padding = PaddingValues(horizontal = 14.dp, vertical = 11.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(11.dp),
            ) {
                Box(modifier = Modifier.width(24.dp), contentAlignment = Alignment.Center) {
                    KettuIconView(icon = KettuIcon.Workflow, size = 18.dp, tint = colors.iconInk)
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    val wfName = selectedEntry?.workflow?.text()?.first
                        ?: selectedEntry?.name
                        ?: KettuStrings.t("Choose a workflow")
                    Text(
                        text = wfName,
                        style = KettuType.rowTitle.copy(fontSize = 15.5.sp, fontWeight = FontWeight.Medium),
                        color = if (selectedEntry == null) colors.control else colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val stepChain = selectedEntry?.workflow?.steps?.joinToString(" → ") { it.name }
                    Text(
                        text = stepChain?.takeIf { it.isNotBlank() }
                            ?: KettuStrings.t("Multi-step task on a new worktree"),
                        style = KettuType.facts.copy(fontSize = 12.5.sp),
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                KettuIconView(icon = KettuIcon.ChevronRight, size = 15.dp, tint = colors.faint)
            }
        }
    }
}
