package cn.sparkon.tutti.ui.marketplace

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyListScope
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.BrokenThemeNotice
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeStoreState
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.HostFolderBrowserSheet
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.addSkill
import sh.kettu.kit.client.bundlePrepareLocal
import sh.kettu.kit.client.importExternalSkill
import sh.kettu.kit.client.importMcp
import sh.kettu.kit.client.inspectPlugin
import sh.kettu.kit.client.previewLocalSkill
import sh.kettu.kit.model.AgentOwnPlugins
import sh.kettu.kit.model.BuiltInSkill
import sh.kettu.kit.model.BundlePlan
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.ExternalSkillConflictStrategy
import sh.kettu.kit.model.ExternalSkillImportResult
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.LocalSkillPreview
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkill
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.McpCheck
import sh.kettu.kit.model.McpImportChoice
import sh.kettu.kit.model.McpServerInsight
import sh.kettu.kit.model.McpStatus
import sh.kettu.kit.model.McpToolChanges
import sh.kettu.kit.model.PluginPlan
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.WorkflowApproval
import sh.kettu.kit.model.WorkflowEntry

// ============================================================================
// Installed space: Needs attention, Updates & external discovery, category chips,
// 4 grouped cards (Plugins / Skills / MCP servers / Workflows), Built into Kettu,
// empty state, and unified Import from your agents sheet.
// ============================================================================

internal fun LazyListScope.installedSectionItems(
    locale: String,
    host: HostModel,
    hostName: String,
    isOnline: Boolean,
    agentNames: Map<String, String>,
    selectedFilter: InstalledKindFilter,
    onSelectFilter: (InstalledKindFilter) -> Unit,
    attentionRows: List<InstalledAttentionRow>,
    updates: List<InstalledUpdateCandidate>,
    updatingAll: Boolean,
    externalCandidates: List<ExternalImportCandidate>,
    installedPlugins: List<InstalledKettuPlugin>,
    ownPlugins: AgentOwnPlugins?,
    settings: MarketSettings,
    connections: Map<String, MarketConnection>,
    mcpStatus: McpStatus?,
    mcpChecks: Map<String, McpCheck>,
    mcpInsights: Map<String, McpServerInsight>,
    mcpToolChanges: Map<String, McpToolChanges>,
    skillsCatalog: MarketSkills?,
    builtInSkills: List<BuiltInSkill>,
    communityInstalled: CommunityInstalled?,
    workflows: List<WorkflowEntry>,
    themeState: ThemeStoreState,
    reinstallingBrokenTheme: Boolean,
    starterEntries: List<DiscoverEntry>,
    installingKeys: Set<String>,
    onHandleAttention: (InstalledAttentionRow) -> Unit,
    onUpdateAll: () -> Unit,
    onOpenImportAgents: () -> Unit,
    onBrowseDiscover: () -> Unit,
    onOpenStarterItem: (DiscoverEntry) -> Unit,
    onInstallStarter: (DiscoverEntry) -> Unit,
    onTogglePlugin: (InstalledKettuPlugin, Boolean) -> Unit,
    onOpenPluginHome: (InstalledKettuPlugin) -> Unit,
    onOpenPluginById: (String) -> Unit,
    onToggleSkill: (MarketSkill, Boolean) -> Unit,
    onOpenSkillDetail: (MarketSkill) -> Unit,
    onToggleServer: (MarketServer, Boolean) -> Unit,
    onOpenServerDetail: (MarketServer) -> Unit,
    onToggleWorkflow: (WorkflowEntry, Boolean) -> Unit,
    onOpenWorkflowDetail: (WorkflowEntry) -> Unit,
    onOpenTheme: (InstalledTheme) -> Unit,
    onUseTheme: (String) -> Unit,
    onUpdateTheme: (InstalledTheme, String) -> Unit,
    onRemoveTheme: (InstalledTheme) -> Unit,
    onImportThemeFile: () -> Unit,
    onReinstallBrokenTheme: (BrokenThemeNotice) -> Unit,
    onOpenBuiltin: () -> Unit,
) {
    val counts = computeInstalledCounts(installedPlugins, settings, workflows, themeState.installed)

    // Empty state (matching single-column layout), unless viewing Themes where built-in Kettu always lives.
    if (counts.total == 0 && selectedFilter != InstalledKindFilter.Themes && themeState.brokenActiveTheme == null) {
        item(key = "installed_empty_chips") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                val chips = listOf(
                    InstalledKindFilter.All to KettuStrings.t("All"),
                    InstalledKindFilter.Themes to KettuStrings.t("Themes"),
                )
                chips.forEach { (filter, label) ->
                    MarketFilterChip(
                        label = label,
                        selected = selectedFilter == filter,
                        count = if (filter == InstalledKindFilter.Themes) 1 else 0,
                        showZeroCount = true,
                        enabled = true,
                        onClick = { onSelectFilter(filter) },
                    )
                }
            }
        }
        item(key = "installed_empty_state") {
            InstalledEmptyCard(
                agentNames = agentNames,
                externalCount = externalCandidates.size,
                onImportFromAgents = onOpenImportAgents,
                onBrowseDiscover = onBrowseDiscover,
            )
        }
        if (starterEntries.isNotEmpty()) {
            item(key = "installed_starters") {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    MarketSectionHeader(title = KettuStrings.t("People usually start with"))
                    MarketGroupedCard {
                        starterEntries.take(3).forEachIndexed { idx, entry ->
                            if (idx > 0) MarketCardDivider()
                            MarketDiscoverRow(
                                entry = entry,
                                omitKindInMeta = false,
                                installing = entry.key in installingKeys,
                                onOpen = { onOpenStarterItem(entry) },
                                onInstallClick = { onInstallStarter(entry) },
                            )
                        }
                    }
                }
            }
        }
        val builtinCount = builtInSkills.size.takeIf { it > 0 } ?: skillsCatalog?.builtIn?.size ?: 0
        val builtinServer = mcpStatus?.servers?.firstOrNull { it.builtIn }
        if (builtinServer != null || builtinCount > 0) {
            item(key = "installed_builtin_empty") {
                BuiltIntoKettuSection(
                    builtinServer = builtinServer,
                    builtInSkillCount = builtinCount,
                    onClick = onOpenBuiltin,
                )
            }
        }
        return
    }

    // 1. Needs attention card (one problem per item, no left accent stripe)
    if (attentionRows.isNotEmpty()) {
        item(key = "installed_needs_attention") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("Needs attention"),
                    count = attentionRows.size,
                )
                MarketGroupedCard {
                    attentionRows.forEachIndexed { idx, row ->
                        if (idx > 0) MarketCardDivider()
                        AttentionCardRow(
                            row = row,
                            onAction = { onHandleAttention(row) },
                        )
                    }
                }
            }
        }
    }

    // 2. Combined secondary card: available updates + external items found in agents
    if (updates.isNotEmpty() || externalCandidates.isNotEmpty()) {
        item(key = "installed_secondary_actions") {
            MarketGroupedCard {
                var shownFirst = false
                if (updates.isNotEmpty()) {
                    shownFirst = true
                    UpdatesSummaryRow(
                        updates = updates,
                        busy = updatingAll,
                        onUpdateAll = onUpdateAll,
                    )
                }
                if (externalCandidates.isNotEmpty()) {
                    if (shownFirst) MarketCardDivider()
                    ExternalDiscoverySummaryRow(
                        candidates = externalCandidates,
                        onReview = onOpenImportAgents,
                    )
                }
            }
        }
    }

    // 3. Category filter chips with counts
    item(key = "installed_filter_chips") {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val chips = listOf(
                InstalledKindFilter.All to KettuStrings.t("All"),
                InstalledKindFilter.Plugins to KettuStrings.t("Plugins"),
                InstalledKindFilter.Skills to KettuStrings.t("Skills"),
                InstalledKindFilter.Mcp to KettuStrings.t("MCP servers"),
                InstalledKindFilter.Workflows to KettuStrings.t("Workflows"),
                InstalledKindFilter.Themes to KettuStrings.t("Themes"),
            )
            chips.forEach { (filter, label) ->
                val count = counts.countFor(filter)
                MarketFilterChip(
                    label = label,
                    selected = selectedFilter == filter,
                    count = count,
                    showZeroCount = true,
                    enabled = filter == InstalledKindFilter.All ||
                        filter == InstalledKindFilter.Themes ||
                        count > 0 ||
                        selectedFilter == filter,
                    onClick = { onSelectFilter(filter) },
                )
            }
        }
    }

    // 4. Plugins group
    if ((selectedFilter == InstalledKindFilter.All || selectedFilter == InstalledKindFilter.Plugins) &&
        installedPlugins.isNotEmpty()
    ) {
        item(key = "installed_group_plugins") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("Plugins"),
                    count = installedPlugins.size,
                )
                MarketGroupedCard {
                    installedPlugins.forEachIndexed { idx, plugin ->
                        if (idx > 0) MarketCardDivider()
                        InstalledPluginCardRow(
                            plugin = plugin,
                            locale = locale,
                            onToggle = { on -> onTogglePlugin(plugin, on) },
                            onClick = { onOpenPluginHome(plugin) },
                        )
                    }
                }
            }
        }
    }

    // 5. Skills group
    if ((selectedFilter == InstalledKindFilter.All || selectedFilter == InstalledKindFilter.Skills) &&
        settings.skills.isNotEmpty()
    ) {
        item(key = "installed_group_skills") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("Skills"),
                    count = settings.skills.size,
                )
                MarketGroupedCard {
                    settings.skills.forEachIndexed { idx, skill ->
                        if (idx > 0) MarketCardDivider()
                        InstalledSkillCardRow(
                            skill = skill,
                            agentNames = agentNames,
                            communityInstalled = communityInstalled,
                            onToggle = { on -> onToggleSkill(skill, on) },
                            onClick = { onOpenSkillDetail(skill) },
                        )
                    }
                }
            }
        }
    }

    // 6. MCP servers group
    if ((selectedFilter == InstalledKindFilter.All || selectedFilter == InstalledKindFilter.Mcp) &&
        settings.mcp.isNotEmpty()
    ) {
        item(key = "installed_group_mcp") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("MCP servers"),
                    count = settings.mcp.size,
                )
                MarketGroupedCard {
                    settings.mcp.forEachIndexed { idx, server ->
                        if (idx > 0) MarketCardDivider()
                        InstalledMcpCardRow(
                            server = server,
                            connection = connections[server.id],
                            check = mcpChecks[server.id],
                            insight = mcpInsights[server.id],
                            toolChanges = mcpToolChanges[server.id],
                            onToggle = { on -> onToggleServer(server, on) },
                            onClick = { onOpenServerDetail(server) },
                        )
                    }
                }
            }
        }
    }

    // 7. Workflows group
    if ((selectedFilter == InstalledKindFilter.All || selectedFilter == InstalledKindFilter.Workflows) &&
        workflows.isNotEmpty()
    ) {
        item(key = "installed_group_workflows") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("Workflows"),
                    count = workflows.size,
                )
                MarketGroupedCard {
                    workflows.forEachIndexed { idx, wf ->
                        if (idx > 0) MarketCardDivider()
                        InstalledWorkflowCardRow(
                            workflow = wf,
                            onToggle = { on -> onToggleWorkflow(wf, on) },
                            onClick = { onOpenWorkflowDetail(wf) },
                        )
                    }
                }
            }
        }
    }

    // 7.5 Themes group (always shown in Themes filter; shown in All when custom/broken themes exist)
    if (selectedFilter == InstalledKindFilter.Themes ||
        (selectedFilter == InstalledKindFilter.All &&
            (themeState.installed.isNotEmpty() || themeState.brokenActiveTheme != null || themeState.failed.isNotEmpty()))
    ) {
        installedThemesSectionItems(
            host = host,
            hostName = hostName,
            isOnline = isOnline,
            themeState = themeState,
            communityInstalled = communityInstalled,
            compactOverview = selectedFilter != InstalledKindFilter.Themes,
            reinstallingBroken = reinstallingBrokenTheme,
            onOpenTheme = onOpenTheme,
            onUseTheme = onUseTheme,
            onUpdateTheme = onUpdateTheme,
            onRemoveTheme = onRemoveTheme,
            onOpenPlugin = onOpenPluginById,
            onImportFile = onImportThemeFile,
            onReinstallBroken = onReinstallBrokenTheme,
        )
    }

    // 8. Built into Kettu (always on, no toggle; opens dedicated built-in management page)
    val builtinCount = builtInSkills.size.takeIf { it > 0 } ?: skillsCatalog?.builtIn?.size ?: 0
    val builtinServer = mcpStatus?.servers?.firstOrNull { it.builtIn }
    if (selectedFilter == InstalledKindFilter.All && (builtinServer != null || builtinCount > 0)) {
        item(key = "installed_builtin_kettu") {
            BuiltIntoKettuSection(
                builtinServer = builtinServer,
                builtInSkillCount = builtinCount,
                onClick = onOpenBuiltin,
            )
        }
    }

    // 9. Read-only native agent plugins (kept reachable at the bottom when present)
    val externalPlugins = ownPlugins?.plugins.orEmpty()
    if (externalPlugins.isNotEmpty() &&
        (selectedFilter == InstalledKindFilter.All || selectedFilter == InstalledKindFilter.Plugins)
    ) {
        item(key = "installed_agent_own_plugins") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                MarketSectionHeader(
                    title = KettuStrings.t("Agent's own plugins"),
                    count = externalPlugins.size,
                )
                MarketGroupedCard {
                    externalPlugins.forEachIndexed { idx, op ->
                        if (idx > 0) MarketCardDivider()
                        val agName = agentNames[op.agentId] ?: op.agentId
                        val sub = listOfNotNull(
                            agName,
                            op.version?.let { "v$it" },
                            KettuStrings.t("Managed by agent"),
                        ).joinToString(" · ")
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            MarketIconTile(
                                title = op.name,
                                fallbackIcon = KettuIcon.Puzzle,
                                size = 40.dp,
                                cornerRadius = 10.dp,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = op.name,
                                    style = KettuType.rowTitle,
                                    color = Palette.colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = sub,
                                    style = KettuType.facts,
                                    color = Palette.colors.ink3,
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

@Composable
private fun InstalledEmptyCard(
    agentNames: Map<String, String>,
    externalCount: Int,
    onImportFromAgents: () -> Unit,
    onBrowseDiscover: () -> Unit,
) {
    val colors = Palette.colors
    val agentsList = agentNames.values.distinct().take(4).joinToString(", ")
    val body = if (agentsList.isNotBlank()) {
        KettuStrings.tf(
            "What you install here works in every agent on this computer: %@ share one copy.",
            agentsList,
        )
    } else {
        KettuStrings.t("What you install here works in every agent on this computer.")
    }

    MarketGroupedCard {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 26.dp),
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(48.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Marketplace, size = 24.dp, tint = colors.ink2)
            }
            Text(
                text = KettuStrings.t("Nothing installed yet"),
                style = KettuType.navTitle.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                textAlign = TextAlign.Center,
            )
            Text(
                text = body,
                style = KettuType.facts,
                color = colors.ink3,
                textAlign = TextAlign.Center,
            )
            Spacer(Modifier.height(4.dp))
            if (externalCount > 0) {
                MarketPillButton(
                    text = KettuStrings.tf("Import %lld from your agents", externalCount),
                    variant = MarketPillButtonVariant.Primary,
                    onClick = onImportFromAgents,
                    modifier = Modifier.fillMaxWidth(),
                )
                MarketPillButton(
                    text = KettuStrings.t("Browse Discover"),
                    variant = MarketPillButtonVariant.Tonal,
                    onClick = onBrowseDiscover,
                    modifier = Modifier.fillMaxWidth(),
                )
            } else {
                MarketPillButton(
                    text = KettuStrings.t("Browse Discover"),
                    variant = MarketPillButtonVariant.Primary,
                    onClick = onBrowseDiscover,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun AttentionCardRow(
    row: InstalledAttentionRow,
    onAction: () -> Unit,
) {
    val colors = Palette.colors
    val icon = when (row.filterKind) {
        InstalledKindFilter.Plugins -> KettuIcon.Puzzle
        InstalledKindFilter.Skills -> KettuIcon.Sparkles
        InstalledKindFilter.Mcp -> KettuIcon.Mcp
        InstalledKindFilter.Workflows -> KettuIcon.Workflow
        InstalledKindFilter.Themes -> KettuIcon.Appearance
        InstalledKindFilter.All -> KettuIcon.Marketplace
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onAction)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = row.title,
            iconUrl = row.iconUrl,
            siteUrl = row.siteUrl,
            fallbackIcon = icon,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            Text(
                text = row.title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            MarketWarningInline(text = row.warning)
            Text(
                text = row.explanation,
                style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                color = colors.ink2,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        MarketTonalSmallButton(
            text = row.actionLabel,
            onClick = onAction,
        )
    }
}

@Composable
private fun UpdatesSummaryRow(
    updates: List<InstalledUpdateCandidate>,
    busy: Boolean,
    onUpdateAll: () -> Unit,
) {
    val colors = Palette.colors
    val title = KettuStrings.tf("%lld updates", updates.size)
    val names = updates.map { it.name }.take(4).joinToString(", ")
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(colors.primaryBg),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Download, size = 17.dp, tint = colors.primaryInk)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = names,
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.ink3,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        MarketTonalSmallButton(
            text = KettuStrings.t("Update all"),
            loading = busy,
            enabled = !busy,
            onClick = onUpdateAll,
        )
    }
}

@Composable
private fun ExternalDiscoverySummaryRow(
    candidates: List<ExternalImportCandidate>,
    onReview: () -> Unit,
) {
    val colors = Palette.colors
    val agentSummary = formatExternalAgentsSummary(candidates)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onReview)
            .padding(horizontal = 14.dp, vertical = 14.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Box(
            modifier = Modifier
                .size(34.dp)
                .clip(CircleShape)
                .background(colors.primaryBg),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(icon = KettuIcon.Search, size = 17.dp, tint = colors.primaryInk)
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = KettuStrings.tf("%lld more in %@", candidates.size, agentSummary),
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = KettuStrings.t("They set these up themselves, so your other agents can't use them yet."),
                style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                color = colors.ink3,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        MarketTonalSmallButton(
            text = KettuStrings.t("Review"),
            onClick = onReview,
        )
    }
}

@Composable
private fun InstalledPluginCardRow(
    plugin: InstalledKettuPlugin,
    locale: String,
    onToggle: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val title = plugin.contents.shownTitle(locale)
    val needsWarning = plugin.state == InstalledKettuPlugin.State.NEEDS_SETUP ||
        plugin.state == InstalledKettuPlugin.State.ERROR ||
        plugin.held != null
    val warningText = when {
        plugin.state == InstalledKettuPlugin.State.NEEDS_SETUP -> KettuStrings.t("Needs setup")
        plugin.state == InstalledKettuPlugin.State.ERROR -> plugin.status?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Error")
        plugin.held != null -> KettuStrings.t("Update needs approval")
        else -> null
    }
    val subText = if (!plugin.enabled) {
        KettuStrings.t("Off")
    } else {
        buildList {
            plugin.status?.takeIf { it.isNotBlank() }?.let { add(it) }
            val surfaceParts = buildList {
                if (plugin.contents.views.any { it.pane == true }) add(KettuStrings.t("panel"))
                if (plugin.contents.mentions.isNotEmpty()) add(KettuStrings.t("@mentions"))
                val channels = plugin.declaredBotChannels.size
                if (channels > 0) add(KettuStrings.tf("%lld bot channels", channels))
            }
            if (surfaceParts.isNotEmpty()) add(surfaceParts.joinToString(" and "))
            if (isEmpty()) {
                plugin.contents.version?.let { add("v$it") } ?: add(pluginStateLabel(plugin.state))
            }
        }.joinToString(" · ")
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = title,
            iconUrl = plugin.contents.icon,
            fallbackIcon = KettuIcon.Puzzle,
            useInitialFallback = true,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (needsWarning && warningText != null) {
                MarketWarningInline(text = warningText)
            } else {
                Text(
                    text = subText,
                    style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        KettuSwitch(
            checked = plugin.enabled,
            onCheckedChange = onToggle,
            label = title,
        )
    }
}

@Composable
private fun InstalledSkillCardRow(
    skill: MarketSkill,
    agentNames: Map<String, String>,
    communityInstalled: CommunityInstalled?,
    onToggle: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val listingId = CommunityIds.listingOf(skill.id)
    val updateVer = listingId?.let { communityInstalled?.standings?.get(it)?.updateFrom(skill.version) }
    val subtitle = when {
        !skill.on -> KettuStrings.t("Off")
        skill.source == "local" -> {
            val slug = skill.id.removePrefix("local:").ifBlank { skill.name }
            KettuStrings.tf("Local folder · %@", slug)
        }
        updateVer != null -> "${formatAgentScopeSummary(skill.agents, agentNames)} · ${KettuStrings.tf("Update v%@", updateVer)}"
        else -> formatAgentScopeSummary(skill.agents, agentNames)
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = skill.name,
            fallbackIcon = KettuIcon.Sparkles,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = skill.name,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = if (updateVer != null && skill.on) colors.primaryInk else colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        KettuSwitch(
            checked = skill.on,
            onCheckedChange = onToggle,
            label = skill.name,
        )
    }
}

@Composable
private fun InstalledMcpCardRow(
    server: MarketServer,
    connection: MarketConnection?,
    check: McpCheck?,
    insight: McpServerInsight?,
    toolChanges: McpToolChanges?,
    onToggle: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val title = server.title.ifBlank { server.name }
    val needsSignIn = server.on && server.spec.oauthFlow != null && connection !is MarketConnection.Connected
    val changeCount = toolChanges?.count ?: 0
    val shownCheck = McpCheck.shown(check = check, oauth = server.spec.oauthFlow != null, connection = connection)
    val warningText = when {
        needsSignIn -> if (connection is MarketConnection.NeedsReconnect) {
            KettuStrings.t("Sign-in expired")
        } else {
            KettuStrings.t("Needs sign-in")
        }
        changeCount > 0 -> KettuStrings.tf("%lld tools changed", changeCount)
        else -> null
    }
    val subText = when {
        !server.on -> KettuStrings.t("Off")
        insight?.tools != null -> KettuStrings.tf("Ready · %lld tools", insight.tools!!.size)
        shownCheck is McpCheck.Connected -> KettuStrings.tf("Ready · %lld tools", shownCheck.tools)
        shownCheck != null -> mcpCheckSummary(shownCheck, server.on)
        else -> KettuStrings.t("Ready")
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = title,
            siteUrl = server.spec.url,
            fallbackIcon = KettuIcon.Mcp,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = title,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (warningText != null) {
                MarketWarningInline(text = warningText)
            } else {
                Text(
                    text = subText,
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        KettuSwitch(
            checked = server.on,
            onCheckedChange = onToggle,
            label = title,
        )
    }
}

@Composable
private fun InstalledWorkflowCardRow(
    workflow: WorkflowEntry,
    onToggle: (Boolean) -> Unit,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val needsApproval = workflow.approval == WorkflowApproval.PENDING || workflow.approval == WorkflowApproval.CHANGED
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 13.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        MarketIconTile(
            title = workflow.name,
            fallbackIcon = KettuIcon.Workflow,
            size = 44.dp,
            cornerRadius = 11.dp,
        )
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = workflow.name,
                style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (needsApproval && workflow.enabled) {
                MarketWarningInline(
                    text = if (workflow.approval == WorkflowApproval.CHANGED) {
                        KettuStrings.t("Workflow changed")
                    } else {
                        KettuStrings.t("Needs approval")
                    },
                )
            } else {
                Text(
                    text = if (workflow.enabled) {
                        KettuStrings.t("In the Workflow menu")
                    } else {
                        KettuStrings.t("Off")
                    },
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        KettuSwitch(
            checked = workflow.enabled,
            onCheckedChange = onToggle,
            label = workflow.name,
        )
    }
}

@Composable
private fun BuiltIntoKettuSection(
    builtinServer: McpStatus.Server?,
    builtInSkillCount: Int,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val subtitle = buildList {
        val toolCount = builtinServer?.tools?.size ?: 0
        if (toolCount > 0) add(KettuStrings.tf("%lld tools", toolCount))
        if (builtInSkillCount > 0) add(KettuStrings.tf("%lld skills", builtInSkillCount))
        if (builtinServer?.error != null) add(KettuStrings.t("Needs retry"))
        else add(KettuStrings.t("always on for every agent"))
    }.joinToString(" · ")

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        MarketSectionHeader(title = KettuStrings.t("Built into Kettu"))
        MarketGroupedCard {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable(onClick = onClick)
                    .padding(horizontal = 14.dp, vertical = 14.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                MarketKettuTile(size = 44.dp)
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = "Tutti",
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                    )
                    if (builtinServer?.error != null) {
                        SelectionContainer {
                            MarketWarningInline(text = builtinServer.error!!)
                        }
                    } else {
                        Text(
                            text = subtitle,
                            style = KettuType.facts.copy(fontSize = 13.sp, lineHeight = 18.sp),
                            color = colors.ink3,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.ink3)
            }
        }
    }
}

// ============================================================================
// Unified Import from your agents sheet (MCP servers + external agent Skills)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ImportFromAgentsSheet(
    app: AppModel,
    host: HostModel,
    candidates: List<ExternalImportCandidate>,
    onImported: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val selected = remember(candidates) {
        mutableStateMapOf<String, Boolean>().apply {
            candidates.forEach { put(it.key, true) }
        }
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var conflictSkill by remember { mutableStateOf<Pair<ExternalImportCandidate.ExternalSkill, ExternalSkillImportResult.Conflict>?>(null) }

    val selectedList = candidates.filter { selected[it.key] == true }

    ModalBottomSheet(
        onDismissRequest = { if (!busy) onDismiss() },
        sheetState = sheetState,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(
                title = KettuStrings.t("Import from your agents"),
                onClose = { if (!busy) onDismiss() },
            )
            Text(
                text = KettuStrings.t("Kettu keeps one copy of each and gives it to every agent. Your agents' own settings stay as they are."),
                style = KettuType.facts.copy(fontSize = 14.sp, lineHeight = 20.sp),
                color = colors.ink2,
            )

            if (!error.isNullOrBlank()) {
                MarketBanner(text = error!!, tone = "danger")
            }

            if (candidates.isEmpty()) {
                MarketGroupedCard {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(20.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = KettuStrings.t("Nothing else found in your agents right now."),
                            style = KettuType.facts,
                            color = colors.ink3,
                            textAlign = TextAlign.Center,
                        )
                    }
                }
            } else {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .verticalScroll(rememberScrollState()),
                ) {
                    MarketGroupedCard {
                        candidates.forEachIndexed { idx, candidate ->
                            if (idx > 0) MarketCardDivider()
                            val checked = selected[candidate.key] == true
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !busy) { selected[candidate.key] = !checked }
                                    .padding(horizontal = 12.dp, vertical = 11.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                Checkbox(
                                    checked = checked,
                                    onCheckedChange = { if (!busy) selected[candidate.key] = it },
                                    colors = CheckboxDefaults.colors(
                                        checkedColor = colors.control,
                                        uncheckedColor = colors.ink3,
                                    ),
                                )
                                MarketIconTile(
                                    title = candidate.name,
                                    siteUrl = (candidate as? ExternalImportCandidate.ExternalMcp)?.row?.spec?.url,
                                    fallbackIcon = when (candidate) {
                                        is ExternalImportCandidate.ExternalMcp -> KettuIcon.Mcp
                                        is ExternalImportCandidate.ExternalSkill -> KettuIcon.Sparkles
                                    },
                                    size = 38.dp,
                                    cornerRadius = 9.dp,
                                )
                                Column(
                                    modifier = Modifier.weight(1f),
                                    verticalArrangement = Arrangement.spacedBy(2.dp),
                                ) {
                                    Text(
                                        text = candidate.name,
                                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    val kindText = when (candidate) {
                                        is ExternalImportCandidate.ExternalMcp -> KettuStrings.t("MCP server")
                                        is ExternalImportCandidate.ExternalSkill -> KettuStrings.t("Skill")
                                    }
                                    Text(
                                        text = KettuStrings.tf("%@ · in %@", kindText, candidate.sourceSummary),
                                        style = KettuType.facts.copy(fontSize = 12.5.sp),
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

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = KettuStrings.tf("%lld selected", selectedList.size),
                    style = KettuType.facts,
                    color = colors.ink3,
                    modifier = Modifier.weight(1f),
                )
                TextButton(enabled = !busy, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
                MarketPillButton(
                    text = if (selectedList.isEmpty()) {
                        KettuStrings.t("Import")
                    } else {
                        KettuStrings.tf("Import %lld", selectedList.size)
                    },
                    variant = MarketPillButtonVariant.Primary,
                    loading = busy,
                    enabled = !busy && selectedList.isNotEmpty(),
                    onClick = {
                        busy = true
                        error = null
                        scope.launch {
                            var importedCount = 0
                            var pendingConflict: Pair<ExternalImportCandidate.ExternalSkill, ExternalSkillImportResult.Conflict>? = null
                            runCatching {
                                val mcpChoices = selectedList
                                    .filterIsInstance<ExternalImportCandidate.ExternalMcp>()
                                    .map { McpImportChoice(id = it.row.id, name = it.row.name) }
                                if (mcpChoices.isNotEmpty()) {
                                    host.client.importMcp(mcpChoices)
                                    importedCount += mcpChoices.size
                                }
                                val skills = selectedList.filterIsInstance<ExternalImportCandidate.ExternalSkill>()
                                for (sk in skills) {
                                    val res = host.client.importExternalSkill(
                                        path = sk.skill.path,
                                        conflict = ExternalSkillConflictStrategy.CHECK,
                                    )
                                    when (res) {
                                        is ExternalSkillImportResult.Imported -> importedCount++
                                        is ExternalSkillImportResult.Conflict -> {
                                            pendingConflict = sk to res
                                            break
                                        }
                                    }
                                }
                            }.onFailure { err ->
                                error = err.message ?: KettuStrings.t("Could not import items")
                            }
                            busy = false
                            if (pendingConflict != null) {
                                conflictSkill = pendingConflict
                                if (importedCount > 0) onImported()
                            } else if (error == null) {
                                app.showToast(KettuStrings.tf("Imported %lld items", importedCount))
                                onImported()
                                onDismiss()
                            }
                        }
                    },
                )
            }
        }
    }

    val conflict = conflictSkill
    if (conflict != null) {
        val (cand, info) = conflict
        val suggestedRename = "${info.incomingName.ifBlank { cand.name }}-imported"
        AlertDialog(
            onDismissRequest = { conflictSkill = null },
            title = { Text(KettuStrings.tf("Skill name in use: %@", info.existing.name)) },
            text = {
                Text(
                    KettuStrings.tf(
                        "A managed skill named %@ already exists. Replace it, or keep both as %@?",
                        info.existing.name,
                        suggestedRename,
                    ),
                )
            },
            confirmButton = {
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    TextButton(
                        onClick = {
                            conflictSkill = null
                            scope.launch {
                                runCatching {
                                    host.client.importExternalSkill(
                                        path = cand.skill.path,
                                        conflict = ExternalSkillConflictStrategy.RENAME,
                                        newName = suggestedRename,
                                    )
                                    app.showToast(KettuStrings.tf("Imported %@", suggestedRename))
                                    onImported()
                                }.onFailure { error = it.message }
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Keep both"))
                    }
                    TextButton(
                        onClick = {
                            conflictSkill = null
                            scope.launch {
                                runCatching {
                                    host.client.importExternalSkill(
                                        path = cand.skill.path,
                                        conflict = ExternalSkillConflictStrategy.REPLACE,
                                    )
                                    app.showToast(KettuStrings.tf("Replaced %@", cand.skill.name))
                                    onImported()
                                }.onFailure { error = it.message }
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Replace"), color = colors.dangerStrong)
                    }
                }
            },
            dismissButton = {
                TextButton(onClick = { conflictSkill = null }) {
                    Text(KettuStrings.t("Skip"))
                }
            },
        )
    }
}

// ============================================================================
// AddFromFolderSheet: Add a skill, plugin, workflow, or .mcpb bundle from a
// path on the paired computer (uses HostFolderBrowserSheet + previewLocalSkill
// / inspectPlugin(Local) / bundlePrepareLocal).
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AddFromFolderSheet(
    app: AppModel,
    host: HostModel,
    hostName: String,
    onSkillAdded: () -> Unit,
    onPluginPlanReady: (PluginPlan) -> Unit,
    onBundlePlanReady: (CommunityItem, BundlePlan) -> Unit,
    onOpenWorkflowManual: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    var kind by remember { mutableStateOf("skill") }
    var pathDraft by remember { mutableStateOf("") }
    var skillPreview by remember { mutableStateOf<LocalSkillPreview?>(null) }
    var showFolderBrowser by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(onDismissRequest = { if (!busy) onDismiss() }, sheetState = sheetState) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp)
                .verticalScroll(rememberScrollState()),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            MarketSheetHeader(
                title = KettuStrings.tf("From a folder on %@", hostName),
                onClose = { if (!busy) onDismiss() },
            )
            Text(
                text = KettuStrings.t("Choose a skill folder, a Kettu plugin folder, a .mcpb bundle file, or add a workflow."),
                style = KettuType.facts,
                color = colors.ink2,
            )

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                listOf(
                    "skill" to KettuStrings.t("Skill"),
                    "plugin" to KettuStrings.t("Plugin"),
                    "bundle" to ".mcpb",
                    "workflow" to KettuStrings.t("Workflow"),
                ).forEach { (id, label) ->
                    MarketFilterChip(
                        label = label,
                        selected = kind == id,
                        onClick = {
                            kind = id
                            error = null
                            skillPreview = null
                        },
                    )
                }
            }

            if (kind == "workflow") {
                MarketGroupedCard {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Add a workflow from a URL or paste YAML directly."),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                        MarketPillButton(
                            text = KettuStrings.t("Continue"),
                            variant = MarketPillButtonVariant.Primary,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                onDismiss()
                                onOpenWorkflowManual()
                            },
                        )
                    }
                }
            } else {
                MarketTextField(
                    value = pathDraft,
                    onValueChange = {
                        pathDraft = it
                        skillPreview = null
                        error = null
                    },
                    placeholder = when (kind) {
                        "bundle" -> "/path/to/server.mcpb"
                        "plugin" -> "/path/to/my-plugin"
                        else -> "/path/to/my-skill"
                    },
                    mono = true,
                )

                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    MarketTonalSmallButton(
                        text = KettuStrings.t("Browse folder"),
                        enabled = !busy,
                        onClick = { showFolderBrowser = true },
                    )
                    if (kind == "skill" && pathDraft.isNotBlank()) {
                        MarketTonalSmallButton(
                            text = KettuStrings.t("Preview"),
                            enabled = !busy,
                            onClick = {
                                busy = true
                                error = null
                                scope.launch {
                                    runCatching {
                                        skillPreview = host.client.previewLocalSkill(pathDraft.trim())
                                    }.onFailure { error = it.message ?: KettuStrings.t("Could not read folder") }
                                    busy = false
                                }
                            },
                        )
                    }
                }

                skillPreview?.let { preview ->
                    MarketGroupedCard {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(14.dp),
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Text(
                                text = preview.name.ifBlank { pathDraft.substringAfterLast('/') },
                                style = KettuType.rowTitle.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            if (preview.description.isNotBlank()) {
                                Text(text = preview.description, style = KettuType.facts, color = colors.ink2)
                            }
                            if (preview.conflict != null) {
                                MarketWarningInline(
                                    text = KettuStrings.tf("A skill named %@ already exists", preview.conflict!!.name),
                                )
                            }
                        }
                    }
                }

                if (!error.isNullOrBlank()) {
                    MarketBanner(text = error!!, tone = "danger")
                }

                MarketPillButton(
                    text = when (kind) {
                        "plugin" -> KettuStrings.t("Inspect plugin")
                        "bundle" -> KettuStrings.t("Prepare bundle")
                        else -> KettuStrings.t("Add skill")
                    },
                    variant = MarketPillButtonVariant.Primary,
                    loading = busy,
                    enabled = !busy && pathDraft.trim().isNotEmpty(),
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        val trimmed = pathDraft.trim()
                        busy = true
                        error = null
                        scope.launch {
                            runCatching {
                                when (kind) {
                                    "plugin" -> {
                                        val plan = host.client.inspectPlugin(PluginSource.Local(trimmed))
                                        onDismiss()
                                        onPluginPlanReady(plan)
                                    }
                                    "bundle" -> {
                                        val plan = host.client.bundlePrepareLocal(trimmed)
                                        val item = CommunityItem(
                                            id = "local-bundle",
                                            handle = "",
                                            slug = "local-bundle",
                                            name = plan.name.ifBlank { trimmed.substringAfterLast('/') },
                                            kind = "mcp-server",
                                        )
                                        onDismiss()
                                        onBundlePlanReady(item, plan)
                                    }
                                    else -> {
                                        val added = host.client.addSkill(SkillSource.Local(trimmed))
                                        app.showToast(KettuStrings.tf("%@ added", added.name))
                                        onSkillAdded()
                                        onDismiss()
                                    }
                                }
                            }.onFailure { err ->
                                error = err.message ?: KettuStrings.t("Could not open path")
                            }
                            busy = false
                        }
                    },
                )
            }
        }
    }

    if (showFolderBrowser) {
        HostFolderBrowserSheet(
            host = host,
            actionLabel = KettuStrings.t("Choose"),
            verbLabel = KettuStrings.t("Chooses"),
            onDismiss = { showFolderBrowser = false },
            onChoose = { picked ->
                pathDraft = picked
                showFolderBrowser = false
                if (kind == "skill") {
                    runCatching { skillPreview = host.client.previewLocalSkill(picked) }
                }
            },
        )
    }
}
