package cn.sparkon.tutti.ui.marketplace

import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.BrokenThemeNotice
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.CommunityInstalled
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.InstalledTheme
import sh.kettu.kit.model.MarketAgents
import sh.kettu.kit.model.MarketConnection
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkill
import sh.kettu.kit.model.MarketSkills
import sh.kettu.kit.model.McpDiscovery
import sh.kettu.kit.model.McpDiscoveryRow
import sh.kettu.kit.model.McpTerminalApps
import sh.kettu.kit.model.McpTerminalRow
import sh.kettu.kit.model.McpToolChanges
import sh.kettu.kit.model.AgentOwnSkill
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.SkillUpdateInfo
import sh.kettu.kit.model.WorkflowApproval
import sh.kettu.kit.model.WorkflowEntry
import sh.kettu.kit.model.WorkflowOrigin

// ============================================================================
// Pure domain model & grouping helpers for Installed space (PR 2)
// ============================================================================

/** Category filter chips shown in the Installed space. */
internal enum class InstalledKindFilter { All, Plugins, Skills, Mcp, Workflows, Themes }

/** Actionable problem displayed in the Needs attention card. */
internal sealed interface InstalledAttentionAction {
    data class SignInMcp(val server: MarketServer) : InstalledAttentionAction
    data class ReviewMcpTools(val server: MarketServer) : InstalledAttentionAction
    data class OpenPlugin(val plugin: InstalledKettuPlugin) : InstalledAttentionAction
    data class OpenWorkflow(val workflow: WorkflowEntry) : InstalledAttentionAction
    data class ResolveTerminalDrift(val row: McpTerminalRow) : InstalledAttentionAction
    data object OpenInstalledThemes : InstalledAttentionAction
}

/** Single row in the Needs attention card (one problem per item, no left stripe). */
internal data class InstalledAttentionRow(
    val key: String,
    val title: String,
    val warning: String,
    val explanation: String,
    val actionLabel: String,
    val filterKind: InstalledKindFilter,
    val iconUrl: String? = null,
    val siteUrl: String? = null,
    val action: InstalledAttentionAction,
)

/** Unified update candidate across plugins, community items, and GitHub skills. */
internal sealed interface InstalledUpdateCandidate {
    val id: String
    val name: String
    val targetVersion: String?

    data class PluginUpdate(
        val plugin: InstalledKettuPlugin,
        override val targetVersion: String?,
    ) : InstalledUpdateCandidate {
        override val id: String = "plugin:${plugin.id}"
        override val name: String = plugin.contents.title.ifBlank { plugin.id }
    }

    data class SkillUpdate(
        val skill: MarketSkill,
        val info: SkillUpdateInfo?,
        override val targetVersion: String?,
    ) : InstalledUpdateCandidate {
        override val id: String = "skill:${skill.id}"
        override val name: String = skill.name
    }

    data class CommunityWorkflowUpdate(
        val workflow: WorkflowEntry,
        val listingId: String,
        override val targetVersion: String,
    ) : InstalledUpdateCandidate {
        override val id: String = "workflow:${workflow.id}"
        override val name: String = workflow.name
    }

    data class ThemeUpdate(
        val theme: InstalledTheme,
        val listingId: String,
        override val targetVersion: String,
    ) : InstalledUpdateCandidate {
        override val id: String = "theme:${theme.id}"
        override val name: String = theme.theme.name
    }
}

/** Unified external item discovered in user's agents (MCP servers + unmanaged agent skills). */
internal sealed interface ExternalImportCandidate {
    val key: String
    val name: String
    val kindLabel: String
    val sourceSummary: String
    val agentLabels: List<String>

    data class ExternalMcp(
        val row: McpDiscoveryRow,
        override val sourceSummary: String,
        override val agentLabels: List<String>,
    ) : ExternalImportCandidate {
        override val key: String = "mcp:${row.id}"
        override val name: String = row.name
        override val kindLabel: String = "MCP server"
    }

    data class ExternalSkill(
        val skill: AgentOwnSkill,
        override val sourceSummary: String,
        override val agentLabels: List<String>,
    ) : ExternalImportCandidate {
        override val key: String = "skill:${skill.path.ifBlank { "${skill.agentId}:${skill.name}" }}"
        override val name: String = skill.name
        override val kindLabel: String = "Skill"
    }
}

/** Counts per Installed filter chip (Built into Kettu excluded, matching spec). */
internal data class InstalledCounts(
    val plugins: Int,
    val skills: Int,
    val mcp: Int,
    val workflows: Int,
    val themes: Int = 0,
) {
    val total: Int get() = plugins + skills + mcp + workflows + themes
    fun countFor(filter: InstalledKindFilter): Int = when (filter) {
        InstalledKindFilter.All -> total
        InstalledKindFilter.Plugins -> plugins
        InstalledKindFilter.Skills -> skills
        InstalledKindFilter.Mcp -> mcp
        InstalledKindFilter.Workflows -> workflows
        InstalledKindFilter.Themes -> 1 + themes
    }
}

/** Builds actionable rows for the Needs attention card (also drives the Installed (N) badge). */
internal fun buildInstalledAttentionRows(
    locale: String,
    plugins: List<InstalledKettuPlugin>,
    servers: List<MarketServer>,
    connections: Map<String, MarketConnection>,
    toolChanges: Map<String, McpToolChanges>,
    terminalRows: List<McpTerminalRow>,
    workflows: List<WorkflowEntry>,
    agentNames: Map<String, String>,
    brokenTheme: BrokenThemeNotice? = null,
): List<InstalledAttentionRow> {
    val rows = mutableListOf<InstalledAttentionRow>()

    // 1. MCP servers needing sign-in or tool change review (one problem per item)
    servers.forEach { srv ->
        val displayTitle = srv.title.ifBlank { srv.name }
        val conn = connections[srv.id]
        val changes = toolChanges[srv.id]
        val needsSignIn = srv.on && srv.spec.oauthFlow != null && conn !is MarketConnection.Connected
        when {
            needsSignIn -> {
                val warning = if (conn is MarketConnection.NeedsReconnect) {
                    KettuStrings.t("Sign-in expired")
                } else {
                    KettuStrings.t("Needs sign-in")
                }
                rows += InstalledAttentionRow(
                    key = "mcp-auth:${srv.id}",
                    title = displayTitle,
                    warning = warning,
                    explanation = KettuStrings.tf("Agents can't use %@ until you sign in again", displayTitle),
                    actionLabel = KettuStrings.t("Sign in"),
                    filterKind = InstalledKindFilter.Mcp,
                    siteUrl = srv.spec.url,
                    action = InstalledAttentionAction.SignInMcp(srv),
                )
            }
            changes != null && changes.count > 0 -> {
                val warn = KettuStrings.tf("%lld tools changed", changes.count)
                rows += InstalledAttentionRow(
                    key = "mcp-tools:${srv.id}",
                    title = displayTitle,
                    warning = warn,
                    explanation = KettuStrings.t("Agents won't see them until you review"),
                    actionLabel = KettuStrings.t("Review"),
                    filterKind = InstalledKindFilter.Mcp,
                    siteUrl = srv.spec.url,
                    action = InstalledAttentionAction.ReviewMcpTools(srv),
                )
            }
        }
    }

    // 2. Plugins needing setup, errored, or holding an update awaiting approval
    plugins.forEach { plugin ->
        val title = plugin.contents.shownTitle(locale)
        when {
            plugin.state == InstalledKettuPlugin.State.NEEDS_SETUP -> {
                rows += InstalledAttentionRow(
                    key = "plugin-setup:${plugin.id}",
                    title = title,
                    warning = KettuStrings.t("Needs setup"),
                    explanation = KettuStrings.t("Finish setup before agents and Kettu can use it"),
                    actionLabel = KettuStrings.t("Set up"),
                    filterKind = InstalledKindFilter.Plugins,
                    iconUrl = plugin.contents.icon,
                    action = InstalledAttentionAction.OpenPlugin(plugin),
                )
            }
            plugin.state == InstalledKettuPlugin.State.ERROR -> {
                rows += InstalledAttentionRow(
                    key = "plugin-err:${plugin.id}",
                    title = title,
                    warning = KettuStrings.t("Error"),
                    explanation = plugin.status?.takeIf { it.isNotBlank() }
                        ?: KettuStrings.t("Open the plugin page to inspect the problem"),
                    actionLabel = KettuStrings.t("Review"),
                    filterKind = InstalledKindFilter.Plugins,
                    iconUrl = plugin.contents.icon,
                    action = InstalledAttentionAction.OpenPlugin(plugin),
                )
            }
            plugin.held != null -> {
                rows += InstalledAttentionRow(
                    key = "plugin-held:${plugin.id}",
                    title = title,
                    warning = KettuStrings.t("Update needs approval"),
                    explanation = KettuStrings.t("The new version asks for extra permissions"),
                    actionLabel = KettuStrings.t("Review"),
                    filterKind = InstalledKindFilter.Plugins,
                    iconUrl = plugin.contents.icon,
                    action = InstalledAttentionAction.OpenPlugin(plugin),
                )
            }
        }
    }

    // 3. Workflows needing approval or changed on disk
    workflows.forEach { wf ->
        if (wf.approval == WorkflowApproval.PENDING || wf.approval == WorkflowApproval.CHANGED) {
            rows += InstalledAttentionRow(
                key = "wf-approval:${wf.id}",
                title = wf.name,
                warning = if (wf.approval == WorkflowApproval.CHANGED) {
                    KettuStrings.t("Workflow changed")
                } else {
                    KettuStrings.t("Needs approval")
                },
                explanation = KettuStrings.t("Review steps before agents can run it"),
                actionLabel = KettuStrings.t("Review"),
                filterKind = InstalledKindFilter.Workflows,
                action = InstalledAttentionAction.OpenWorkflow(wf),
            )
        }
    }

    // 4. Terminal configs modified outside Kettu
    terminalRows.filter { it.changed > 0 }.forEach { row ->
        val name = McpTerminalApps.displayName(row.target, agentNames[row.target])
        rows += InstalledAttentionRow(
            key = "terminal-drift:${row.target}",
            title = name,
            warning = KettuStrings.tf("%lld entries changed outside Kettu", row.changed),
            explanation = KettuStrings.t("Review changes to keep terminal configs in sync"),
            actionLabel = KettuStrings.t("Review"),
            filterKind = InstalledKindFilter.Mcp,
            action = InstalledAttentionAction.ResolveTerminalDrift(row),
        )
    }

    // 5. Broken active theme recovery
    if (brokenTheme != null) {
        rows += InstalledAttentionRow(
            key = "theme-broken:${brokenTheme.id}",
            title = brokenTheme.name,
            warning = KettuStrings.t("Theme couldn't load"),
            explanation = brokenTheme.reason,
            actionLabel = KettuStrings.t("Review"),
            filterKind = InstalledKindFilter.Themes,
            action = InstalledAttentionAction.OpenInstalledThemes,
        )
    }

    return rows
}

/** Collects real available updates across plugins, skills, community workflows, and themes. */
internal fun buildInstalledUpdates(
    plugins: List<InstalledKettuPlugin>,
    skills: List<MarketSkill>,
    skillUpdates: List<SkillUpdateInfo>,
    communityInstalled: CommunityInstalled?,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
): List<InstalledUpdateCandidate> {
    val result = mutableListOf<InstalledUpdateCandidate>()
    val skillUpdateMap = skillUpdates.associateBy { it.id }

    plugins.forEach { plugin ->
        if (plugin.held == null) {
            val listingId = (plugin.source as? PluginSource.Kettu)?.id
            val nextVer = listingId?.let { communityInstalled?.standings?.get(it)?.updateFrom(plugin.contents.version) }
            if (nextVer != null) {
                result += InstalledUpdateCandidate.PluginUpdate(plugin, nextVer)
            }
        }
    }

    skills.forEach { skill ->
        val gitUpdate = skillUpdateMap[skill.id]?.takeIf { it.hasUpdate }
        val listingId = CommunityIds.listingOf(skill.id)
        val communityVer = listingId?.let { communityInstalled?.standings?.get(it)?.updateFrom(skill.version) }
        if (gitUpdate != null || communityVer != null) {
            result += InstalledUpdateCandidate.SkillUpdate(
                skill = skill,
                info = gitUpdate,
                targetVersion = communityVer ?: gitUpdate?.latest?.take(7),
            )
        }
    }

    workflows.forEach { wf ->
        val origin = wf.origin as? WorkflowOrigin.Community ?: return@forEach
        val communityVer = communityInstalled?.standings?.get(origin.listingId)?.updateFrom(origin.version)
        if (communityVer != null) {
            result += InstalledUpdateCandidate.CommunityWorkflowUpdate(
                workflow = wf,
                listingId = origin.listingId,
                targetVersion = communityVer,
            )
        }
    }

    installedThemes.forEach { theme ->
        val source = theme.marketplace ?: return@forEach
        val communityVer = communityInstalled?.standings?.get(source.listingId)?.updateFrom(source.version)
        if (communityVer != null) {
            result += InstalledUpdateCandidate.ThemeUpdate(
                theme = theme,
                listingId = source.listingId,
                targetVersion = communityVer,
            )
        }
    }

    return result
}

/** Collects unmanaged MCP servers and unmanaged agent skills discovered on the host. */
internal fun buildExternalImportCandidates(
    discovery: McpDiscovery?,
    skillsCatalog: MarketSkills?,
    settings: MarketSettings,
    agentNames: Map<String, String>,
): List<ExternalImportCandidate> {
    val out = mutableListOf<ExternalImportCandidate>()

    discovery?.servers?.filter { it.listedAsFound }.orEmpty().forEach { row ->
        val agents = row.sources.mapNotNull { src ->
            src.app?.let { McpTerminalApps.NAMES[it] ?: it }
                ?: src.agentId?.let { agentNames[it] ?: it }
                ?: src.project
        }.distinct()
        val summary = agents.joinToString(", ").ifBlank { row.spec.runs }
        out += ExternalImportCandidate.ExternalMcp(
            row = row,
            sourceSummary = summary,
            agentLabels = agents,
        )
    }

    val managedNames = settings.skills.map { it.name.lowercase() }.toSet()
    val managedPaths = settings.skills
        .filter { it.source == "local" }
        .mapNotNull { it.origin.takeIf { p -> p.isNotBlank() } }
        .toSet()
    val dedupedOwn = skillsCatalog?.own.orEmpty()
        .filter { own ->
            val pathMatches = own.path.isNotBlank() && own.path in managedPaths
            val nameMatches = own.name.lowercase() in managedNames
            !pathMatches && !nameMatches
        }
        .distinctBy { it.path.ifBlank { "${it.agentId}:${it.name}" } }

    dedupedOwn.forEach { own ->
        val agentLabel = agentNames[own.agentId] ?: McpTerminalApps.NAMES[own.agentId] ?: own.agentId
        val pathSummary = own.path.takeIf { it.isNotBlank() }?.let { shortenHomePath(it) } ?: agentLabel
        out += ExternalImportCandidate.ExternalSkill(
            skill = own,
            sourceSummary = pathSummary,
            agentLabels = listOf(agentLabel),
        )
    }

    return out
}

/** Summarizes the distinct agent names behind external candidates (e.g. "Claude Code and Codex"). */
internal fun formatExternalAgentsSummary(candidates: List<ExternalImportCandidate>): String {
    val distinct = candidates.flatMap { it.agentLabels }.map { it.trim() }.filter { it.isNotEmpty() }.distinct()
    return when (distinct.size) {
        0 -> KettuStrings.t("your agents")
        1 -> distinct[0]
        2 -> "${distinct[0]} ${KettuStrings.t("and")} ${distinct[1]}"
        else -> "${distinct.take(2).joinToString(", ")} ${KettuStrings.t("and")} +${distinct.size - 2}"
    }
}

/** Formats the concise agent availability phrase shown under installed Skills / MCP items. */
internal fun formatAgentScopeSummary(
    agents: MarketAgents,
    agentNames: Map<String, String>,
): String = when (agents) {
    MarketAgents.All -> KettuStrings.t("All your agents")
    is MarketAgents.Some -> {
        val names = agents.ids.map { agentNames[it] ?: it }.distinct()
        when (names.size) {
            0 -> KettuStrings.t("No agents selected")
            1 -> KettuStrings.tf("Only %@", names[0])
            2 -> KettuStrings.tf("Only %@ and %@", names[0], names[1])
            else -> KettuStrings.tf("Only %@ and %lld more", names.take(2).joinToString(", "), names.size - 2)
        }
    }
}

private fun shortenHomePath(path: String): String {
    val homePrefix = Regex("""^/(Users|home)/[^/]+/""")
    val replaced = path.replace(homePrefix, "~/")
    val slashIdx = replaced.lastIndexOf('/')
    return if (slashIdx > 2) replaced.substring(0, slashIdx) else replaced
}

/** Computes counts per Installed category filter. */
internal fun computeInstalledCounts(
    plugins: List<InstalledKettuPlugin>,
    settings: MarketSettings,
    workflows: List<WorkflowEntry>,
    installedThemes: List<InstalledTheme> = emptyList(),
): InstalledCounts = InstalledCounts(
    plugins = plugins.size,
    skills = settings.skills.size,
    mcp = settings.mcp.size,
    workflows = workflows.size,
    themes = installedThemes.size,
)
