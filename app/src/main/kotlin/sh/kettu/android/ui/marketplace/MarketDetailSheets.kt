package cn.sparkon.tutti.ui.marketplace

import android.net.Uri
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.selection.selectableGroup
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.hosts.formatMemoryLayersList
import cn.sparkon.tutti.ui.requests.CompactDiffPreview
import sh.kettu.kit.client.addCommunityWorkflow
import sh.kettu.kit.client.addMcp
import sh.kettu.kit.client.addSkill
import sh.kettu.kit.client.addWorkflow
import sh.kettu.kit.client.bundleCommit
import sh.kettu.kit.client.bundlePrepare
import sh.kettu.kit.client.communityListing
import sh.kettu.kit.client.communityWorkflow
import sh.kettu.kit.client.detectSignIn
import sh.kettu.kit.client.editMarketServers
import sh.kettu.kit.client.importMcp
import sh.kettu.kit.client.inspectPlugin
import sh.kettu.kit.client.installPlugin
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.mcpTerminalBackups
import sh.kettu.kit.client.mcpTerminalDrift
import sh.kettu.kit.client.mcpTerminalOff
import sh.kettu.kit.client.mcpTerminalOffPlan
import sh.kettu.kit.client.mcpTerminalOn
import sh.kettu.kit.client.mcpTerminalPlan
import sh.kettu.kit.client.mcpTerminalResolve
import sh.kettu.kit.client.mcpTerminalRestore
import sh.kettu.kit.client.previewMcp
import sh.kettu.kit.client.reportCommunity
import sh.kettu.kit.client.setMarketKeys
import sh.kettu.kit.client.setMarketServers
import sh.kettu.kit.client.setMarketSkills
import sh.kettu.kit.model.BundlePlan
import sh.kettu.kit.model.CatalogServer
import sh.kettu.kit.model.CatalogSkill
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.CommunityItem
import sh.kettu.kit.model.CommunityListing
import sh.kettu.kit.model.CommunityWorkflow
import sh.kettu.kit.model.InstalledKettuPlugin
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.MarketServer
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.McpDiscoveryRow
import sh.kettu.kit.model.McpImportPick
import sh.kettu.kit.model.McpImportPlan
import sh.kettu.kit.model.McpSpec
import sh.kettu.kit.model.McpTerminalApps
import sh.kettu.kit.model.McpTerminalBackup
import sh.kettu.kit.model.McpTerminalDrift
import sh.kettu.kit.model.McpTerminalOffPlan
import sh.kettu.kit.model.McpTerminalPlan
import sh.kettu.kit.model.McpTerminalRow
import sh.kettu.kit.model.areDecided
import sh.kettu.kit.model.commandLine
import sh.kettu.kit.model.firstChoices
import sh.kettu.kit.model.PluginPermission
import sh.kettu.kit.model.PluginPlan
import sh.kettu.kit.model.PluginRisk
import sh.kettu.kit.model.PluginSource
import sh.kettu.kit.model.PluginTag
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.StepBy
import sh.kettu.kit.model.WorkflowEntry
import java.util.Locale

// ============================================================================
// 条目详情（含社区 Workflow 装前预览与举报）、.mcpb 表单、插件审批、导入与终端接管弹窗
// ============================================================================

/** 详情 BottomSheet 承载的条目联合模型。 */
internal sealed interface MarketDetailTarget {
    data class Server(val server: CatalogServer) : MarketDetailTarget
    data class Skill(val skill: CatalogSkill) : MarketDetailTarget
    data class Community(val item: CommunityItem) : MarketDetailTarget
}

/** 终端接管操作弹窗模式。 */
internal sealed interface TerminalSheetAction {
    data class TurnOn(val row: McpTerminalRow) : TerminalSheetAction
    data class TurnOff(val row: McpTerminalRow) : TerminalSheetAction
    data class ResolveDrift(val row: McpTerminalRow) : TerminalSheetAction
    data class Backups(val row: McpTerminalRow) : TerminalSheetAction
}

/** What the switch of a terminal asks for: the sheet with the plan, in both directions. */
internal fun terminalSwitchAction(row: McpTerminalRow, on: Boolean): TerminalSheetAction =
    if (on) TerminalSheetAction.TurnOn(row) else TerminalSheetAction.TurnOff(row)

/** 市场条目详情 BottomSheet（接通 communityListing / communityWorkflow / reportCommunity）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun MarketDetailSheet(
    app: AppModel,
    host: HostModel,
    target: MarketDetailTarget,
    settings: MarketSettings,
    installedPlugins: List<InstalledKettuPlugin>,
    workflows: List<WorkflowEntry>,
    onDismiss: () -> Unit,
    onSettingsUpdated: (MarketSettings) -> Unit,
    onStartOAuth: (serverId: String, title: String) -> Unit,
    onOpenBundleForm: (CommunityItem, BundlePlan) -> Unit,
    onOpenPluginPlan: (PluginPlan) -> Unit,
    onOpenPluginHome: (InstalledKettuPlugin) -> Unit,
    onOpenServerDetail: (MarketServer) -> Unit,
    onWorkflowAdded: (WorkflowEntry) -> Unit,
    onMutated: () -> Unit,
    onOpenUrl: (String) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"

    var communityDetail by remember(target) { mutableStateOf<CommunityListing?>(null) }
    var workflowPreview by remember(target) { mutableStateOf<CommunityWorkflow?>(null) }
    var loadingDetail by remember(target) { mutableStateOf(target is MarketDetailTarget.Community) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var showReportDialog by remember { mutableStateOf(false) }
    var reportText by remember { mutableStateOf("") }
    var reporting by remember { mutableStateOf(false) }
    val keyInputs = remember(target) { mutableStateMapOf<String, String>() }

    LaunchedEffect(target) {
        if (target is MarketDetailTarget.Community) {
            loadingDetail = true
            communityDetail = runCatching { host.client.communityListing(target.item.id) }.getOrNull()
            if (target.item.kind == "workflow") {
                workflowPreview = runCatching { host.client.communityWorkflow(target.item.id) }.getOrNull()
            }
            loadingDetail = false
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")

            when (target) {
                is MarketDetailTarget.Server -> {
                    val srv = target.server
                    val installed = findInstalledServerMatch(srv, settings.mcp)
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MarketIconTile(
                            title = srv.shownTitle(locale),
                            siteUrl = srv.website?.takeIf { it.isNotBlank() } ?: srv.spec.url,
                            fallbackIcon = KettuIcon.Mcp,
                            size = 44.dp,
                            cornerRadius = 11.dp,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(text = srv.shownTitle(locale), style = KettuType.navTitle, color = colors.ink)
                                if (srv.official) MarketOfficialBadge(size = 15.dp)
                            }
                            Text(
                                text = buildList {
                                    add(srv.publisher)
                                    if (srv.version.isNotBlank()) add("v${srv.version}")
                                    if (srv.official) add(KettuStrings.t("Official"))
                                }.joinToString(" · "),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }

                    val desc = srv.shownDescription(locale)
                    if (desc.isNotBlank()) {
                        Text(text = desc, style = KettuType.body, color = colors.ink2)
                    }
                    KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.codeBlock) {
                        Text(text = srv.spec.runs, style = KettuType.code, color = colors.ink2)
                    }
                    if (srv.spec.inputs.isNotEmpty() && installed == null) {
                        Text(text = KettuStrings.t("Required configuration"), style = KettuType.section, color = colors.ink3)
                        srv.spec.inputs.forEach { inp ->
                            MarketTextField(
                                value = keyInputs[inp.name].orEmpty(),
                                onValueChange = { keyInputs[inp.name] = it },
                                placeholder = inp.description ?: inp.name,
                                mono = true,
                                secret = inp.secret,
                            )
                        }
                    }
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (installed != null) {
                            KettuButton(
                                text = KettuStrings.t("Manage server"),
                                icon = KettuIcon.Settings,
                                modifier = Modifier.weight(1f),
                                onClick = {
                                    onDismiss()
                                    onOpenServerDetail(installed)
                                },
                            )
                        } else {
                            val installLabel = when {
                                busy -> KettuStrings.t("Installing…")
                                srv.spec.oauthFlow != null -> KettuStrings.t("Connect")
                                srv.spec.inputs.isNotEmpty() -> KettuStrings.t("Set up (action)")
                                else -> KettuStrings.t("Install MCP server")
                            }
                            KettuButton(
                                text = installLabel,
                                icon = if (srv.spec.oauthFlow != null) KettuIcon.Key else KettuIcon.Download,
                                enabled = !busy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    busy = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            if (keyInputs.isNotEmpty()) {
                                                host.client.setMarketKeys(srv.id, keyInputs.mapValues { it.value.trim().ifBlank { null } })
                                            }
                                            val added = MarketServer(
                                                id = srv.id,
                                                name = MarketServer.nameFor(srv.id, settings.mcp),
                                                title = srv.title,
                                                source = "registry",
                                                version = srv.version.ifBlank { null },
                                                spec = srv.spec,
                                            )
                                            val updated = host.client.editMarketServers(put = listOf(added), kept = settings.mcp)
                                            onSettingsUpdated(updated)
                                            app.showToast(KettuStrings.tf("%@ installed", srv.title))
                                            if (srv.spec.oauthFlow != null) {
                                                onStartOAuth(srv.id, srv.title)
                                            } else {
                                                onDismiss()
                                            }
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }
                    srv.repository?.takeIf { it.isNotBlank() }?.let { repo ->
                        KettuButton(
                            text = KettuStrings.t("View repository"),
                            icon = KettuIcon.External,
                            style = KettuButtonStyle.Ghost,
                            compact = true,
                            onClick = { onOpenUrl(repo) },
                        )
                    }
                }

                is MarketDetailTarget.Skill -> {
                    val sk = target.skill
                    val installed = settings.skills.firstOrNull { it.id == sk.id }
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MarketIconTile(
                            title = sk.shownName(locale),
                            fallbackIcon = KettuIcon.Sparkles,
                            size = 44.dp,
                            cornerRadius = 11.dp,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(text = sk.shownName(locale), style = KettuType.navTitle, color = colors.ink)
                                if (sk.isOfficial) MarketOfficialBadge(size = 15.dp)
                            }
                            Text(
                                text = listOfNotNull(
                                    sk.publisher.takeIf { it.isNotBlank() },
                                    sk.version?.let { "v$it" },
                                    sk.license?.takeIf { it.isNotBlank() },
                                ).joinToString(" · "),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                    }
                    val desc = sk.shownDescription(locale)
                    if (desc.isNotBlank()) {
                        Text(text = desc, style = KettuType.body, color = colors.ink2)
                    }
                    if (!sk.allowedTools.isNullOrEmpty()) {
                        KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                            Text(text = KettuStrings.t("Allowed tools"), style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold), color = colors.ink2)
                            Spacer(Modifier.height(4.dp))
                            Text(text = sk.allowedTools!!.joinToString(", "), style = KettuType.code, color = colors.ink3)
                        }
                    }
                    if (installed != null) {
                        KettuButton(
                            text = KettuStrings.t("Remove skill"),
                            style = KettuButtonStyle.Danger,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy,
                            onClick = {
                                busy = true
                                scope.launch {
                                    runCatching {
                                        val updated = host.client.setMarketSkills(settings.skills.filterNot { it.id == sk.id })
                                        onSettingsUpdated(updated)
                                        onDismiss()
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                    } else {
                        KettuButton(
                            text = if (busy) KettuStrings.t("Installing…") else KettuStrings.t("Add skill"),
                            icon = KettuIcon.Download,
                            modifier = Modifier.fillMaxWidth(),
                            enabled = !busy,
                            onClick = {
                                busy = true
                                scope.launch {
                                    runCatching {
                                        host.client.addSkill(SkillSource.Catalog(sk.id))
                                        app.showToast(KettuStrings.tf("%@ installed", sk.name))
                                        onMutated()
                                        onDismiss()
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                    }
                }

                is MarketDetailTarget.Community -> {
                    val ci = target.item
                    val listed = communityDetail as? CommunityListing.Listed
                    val match = findInstalledCommunityMatch(ci, settings, installedPlugins, workflows)
                    val title = listed?.listing?.shownName(locale) ?: ci.shownName(locale)
                    val iconUrl = listed?.listing?.resolvedIcon ?: ci.icon
                    val fallbackIcon = when (ci.kind) {
                        "workflow" -> KettuIcon.Workflow
                        "skill" -> KettuIcon.Sparkles
                        "mcp-server" -> KettuIcon.Mcp
                        else -> KettuIcon.Puzzle
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        MarketIconTile(
                            title = title,
                            iconUrl = iconUrl,
                            fallbackIcon = fallbackIcon,
                            useInitialFallback = ci.kind == "agent-plugin" || ci.kind == "plugin",
                            size = 46.dp,
                            cornerRadius = 11.dp,
                        )
                        Column(modifier = Modifier.weight(1f)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(text = title, style = KettuType.navTitle, color = colors.ink)
                                if ((listed?.listing?.official ?: ci.official) == true) {
                                    MarketOfficialBadge(size = 15.dp)
                                }
                            }
                            val meta = buildList {
                                add("@${ci.handle}")
                                add(kindLabel(ci.kind))
                                (listed?.listing?.version ?: ci.version)?.takeIf { it.isNotBlank() }?.let { add("v$it") }
                                runtimeTierLabel(listed?.listing?.runtimeTier ?: ci.runtimeTier)?.let { add(it) }
                                val installs = listed?.listing?.installs ?: ci.installs ?: 0
                                if (installs > 0) add(KettuStrings.tf("%lld installs", installs))
                            }.joinToString(" · ")
                            Text(text = meta, style = KettuType.facts, color = colors.ink3)
                        }
                    }

                    val tags = remember(listed?.listing?.adds, ci.adds) {
                        PluginTag.of(listed?.listing?.adds ?: ci.adds)
                    }
                    if (tags.isNotEmpty()) {
                        Row(
                            modifier = Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            tags.forEach { t ->
                                KettuTag(
                                    text = if (t.name != null) t.name!! else "${t.count} ${t.kind.rawValue}",
                                    color = colors.primaryInk,
                                    background = colors.primaryBg,
                                )
                            }
                        }
                    }

                    if (loadingDetail) {
                        MarketLoadingCard(KettuStrings.t("Loading details…"))
                    } else {
                        val about = listed?.listing?.about?.takeIf { it.isNotBlank() }
                            ?: listed?.listing?.shownDescription(locale)?.takeIf { it.isNotBlank() }
                            ?: ci.shownDescription(locale)
                        if (about.isNotBlank()) {
                            KettuMarkdown(markdown = about, modifier = Modifier.fillMaxWidth(), onLinkClick = onOpenUrl)
                        }

                        // 社区 Workflow 装前预览步骤树与依赖（接通 communityWorkflow）
                        if (ci.kind == "workflow") {
                            CommunityWorkflowPreviewCard(
                                preview = workflowPreview,
                                fallbackSteps = ci.steps.orEmpty(),
                                fallbackWaits = ci.waits.orEmpty(),
                                locale = locale,
                            )
                        }

                        if (communityDetail is CommunityListing.TakenDown || communityDetail is CommunityListing.Gone) {
                            MarketBanner(text = KettuStrings.t("This listing is no longer available."), tone = "warn")
                        } else if (match is DiscoverInstalledMatch.Plugin) {
                            KettuButton(
                                text = KettuStrings.t("Open plugin home"),
                                icon = KettuIcon.Settings,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    onDismiss()
                                    onOpenPluginHome(match.plugin)
                                },
                            )
                        } else if (match is DiscoverInstalledMatch.Server) {
                            KettuButton(
                                text = KettuStrings.t("Manage server"),
                                icon = KettuIcon.Settings,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    onDismiss()
                                    onOpenServerDetail(match.server)
                                },
                            )
                        } else if (ci.kind == "workflow") {
                            // 预览完流程图后支持一步“安装并批准”
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuButton(
                                    text = KettuStrings.t("Add to library"),
                                    style = KettuButtonStyle.Subtle,
                                    enabled = !busy,
                                    modifier = Modifier.weight(1f),
                                    onClick = {
                                        busy = true
                                        error = null
                                        scope.launch {
                                            runCatching {
                                                val entry = host.client.addCommunityWorkflow(ci.id, approve = false)
                                                onWorkflowAdded(entry)
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                                KettuButton(
                                    text = if (busy) KettuStrings.t("Installing…") else KettuStrings.t("Install & approve"),
                                    icon = KettuIcon.CheckCircle,
                                    enabled = !busy,
                                    modifier = Modifier.weight(1f),
                                    onClick = {
                                        busy = true
                                        error = null
                                        scope.launch {
                                            runCatching {
                                                val entry = host.client.addCommunityWorkflow(ci.id, approve = true)
                                                onWorkflowAdded(entry)
                                            }.onFailure { error = it.message }
                                            busy = false
                                        }
                                    },
                                )
                            }
                        } else {
                            KettuButton(
                                text = if (busy) KettuStrings.t("Preparing…") else KettuStrings.t("Install"),
                                icon = KettuIcon.Download,
                                enabled = !busy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    busy = true
                                    error = null
                                    scope.launch {
                                        runCatching {
                                            when {
                                                ci.kind == "skill" -> {
                                                    host.client.addSkill(SkillSource.Kettu(ci.id))
                                                    app.showToast(KettuStrings.tf("%@ installed", ci.name))
                                                    onMutated()
                                                    onDismiss()
                                                }
                                                ci.kind == "mcp-server" && listed?.bundle != null -> {
                                                    val plan = host.client.bundlePrepare(ci.id)
                                                    onOpenBundleForm(ci, plan)
                                                }
                                                ci.kind == "mcp-server" && listed?.server != null -> {
                                                    val srv = listed.server!!
                                                    val added = MarketServer(
                                                        id = CommunityIds.kept(ci.id),
                                                        name = MarketServer.nameFor(srv.id, settings.mcp),
                                                        title = srv.title,
                                                        source = "registry",
                                                        version = listed.listing.version.ifBlank { null },
                                                        spec = srv.spec,
                                                    )
                                                    val updated = host.client.editMarketServers(put = listOf(added), kept = settings.mcp)
                                                    onSettingsUpdated(updated)
                                                    app.showToast(KettuStrings.tf("%@ installed", ci.name))
                                                    onDismiss()
                                                }
                                                else -> {
                                                    val plan = host.client.inspectPlugin(PluginSource.Kettu(ci.id))
                                                    onOpenPluginPlan(plan)
                                                }
                                            }
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }

                        // 克制的社区条目举报入口（接通 reportCommunity）
                        if (listed?.listing?.mine != true) {
                            KettuButton(
                                text = KettuStrings.t("Report listing"),
                                icon = KettuIcon.Flag,
                                style = KettuButtonStyle.Ghost,
                                compact = true,
                                onClick = { showReportDialog = true },
                            )
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }

    if (showReportDialog && target is MarketDetailTarget.Community) {
        AlertDialog(
            onDismissRequest = { showReportDialog = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.tf("Report listing: %@", target.item.name), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    Text(
                        text = KettuStrings.t("Describe the security, policy, or misleading behavior issue so Kettu admins can review it."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                    MarketTextField(
                        value = reportText,
                        onValueChange = { reportText = it },
                        placeholder = KettuStrings.t("Reason for report…"),
                        singleLine = false,
                        minLines = 3,
                    )
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !reporting && reportText.trim().length >= 4,
                    onClick = {
                        reporting = true
                        scope.launch {
                            runCatching {
                                host.client.reportCommunity(target.item.id, reportText.trim())
                                app.showToast(KettuStrings.t("Report sent"))
                                reportText = ""
                                showReportDialog = false
                            }.onFailure { error = it.message ?: KettuStrings.t("Could not submit report") }
                            reporting = false
                        }
                    },
                ) { Text(KettuStrings.t("Submit abuse report"), color = colors.dangerStrong) }
            },
            dismissButton = {
                TextButton(onClick = { showReportDialog = false }) { Text(KettuStrings.t("Cancel"), color = colors.ink2) }
            },
        )
    }
}

/** 社区 Workflow 安装前预览步骤树与依赖工具（来自 `market.communityWorkflow`）。 */
@Composable
private fun CommunityWorkflowPreviewCard(
    preview: CommunityWorkflow?,
    fallbackSteps: List<String>,
    fallbackWaits: List<String>,
    locale: String,
) {
    val colors = Palette.colors
    val wf = preview?.workflow
    if (preview?.problem != null) {
        MarketBanner(text = preview.problem!!, tone = "warn")
    }
    if (wf != null) {
        val chart = remember(wf, locale) { wf.toFlowchart(locale = locale) }
        val neededMcp = remember(wf) { wf.steps.flatMap { it.tools.mcp }.distinct() }
        val neededSkills = remember(wf) { wf.steps.flatMap { it.tools.skills }.distinct() }
        KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
            Text(
                text = KettuStrings.tf("Workflow steps (%lld)", chart.nodes.size),
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Spacer(Modifier.height(8.dp))
            chart.nodes.forEachIndexed { idx, node ->
                val outgoing = chart.edges.filter { it.from == node.id }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 3.dp),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(20.dp)
                            .clip(CircleShape)
                            .background(if (node.by == StepBy.YOU) colors.warningTint else colors.primaryBg),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = "${idx + 1}",
                            style = KettuType.tag.copy(fontWeight = FontWeight.Bold),
                            color = if (node.by == StepBy.YOU) colors.warning else colors.primaryInk,
                        )
                    }
                    Column(modifier = Modifier.weight(1f)) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            Text(text = node.name, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                            if (node.by == StepBy.YOU || node.youReview) {
                                KettuTag(
                                    text = if (node.by == StepBy.YOU) KettuStrings.t("You") else KettuStrings.t("Review (step)"),
                                    color = colors.warning,
                                    background = colors.warningTint,
                                )
                            }
                        }
                        outgoing.forEach { edge ->
                            val dest = edge.to?.let { wf.stepName(it, locale) }
                                ?: edge.end?.rawValue?.uppercase(Locale.ROOT)
                                ?: "END"
                            Text(
                                text = "${if (edge.back) "↩" else "→"} ${edge.outcome}: $dest",
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }
            }
            if (neededMcp.isNotEmpty() || neededSkills.isNotEmpty()) {
                Spacer(Modifier.height(8.dp))
                MarketCardDivider(startIndent = 0.dp)
                Spacer(Modifier.height(6.dp))
                Text(
                    text = KettuStrings.t("Requires"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink2,
                )
                val reqs = buildList {
                    neededMcp.forEach { add("MCP · $it") }
                    neededSkills.forEach { add("Skill · $it") }
                }
                Text(text = reqs.joinToString("  ·  "), style = KettuType.tag, color = colors.ink3)
            }
        }
    } else if (fallbackSteps.isNotEmpty()) {
        KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
            Text(
                text = KettuStrings.tf("Workflow steps (%lld)", fallbackSteps.size),
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
            )
            Spacer(Modifier.height(6.dp))
            fallbackSteps.forEachIndexed { idx, step ->
                val waits = step in fallbackWaits
                Text(
                    text = "${idx + 1}. $step" + if (waits) " (${KettuStrings.t("Waits for you")})" else "",
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
        }
    }
}

/** `.mcpb` 包配置与安装确认弹窗。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun BundleConfigSheet(
    host: HostModel,
    item: CommunityItem,
    plan: BundlePlan,
    currentServers: List<MarketServer>,
    onDismiss: () -> Unit,
    onInstalled: (MarketSettings) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val values = remember(plan.token) {
        mutableStateMapOf<String, String>().apply {
            plan.inputs.forEach { inp ->
                put(inp.key, plan.previous?.get(inp.key) ?: inp.default.orEmpty())
            }
        }
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.tf("Configure %@", plan.name), style = KettuType.navTitle, color = colors.ink)
            Text(text = "${plan.type} · v${plan.version}", style = KettuType.facts, color = colors.ink3)
            if (!plan.blocked.isNullOrBlank()) MarketBanner(text = plan.blocked!!, tone = "danger")
            if (plan.runs.isNotBlank()) {
                KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.codeBlock) {
                    Text(text = plan.runs, style = KettuType.code, color = colors.ink2)
                }
            }
            plan.inputs.forEach { inp ->
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    Text(
                        text = if (inp.required) "${inp.title} *" else inp.title,
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                    )
                    if (!inp.description.isNullOrBlank()) {
                        Text(text = inp.description!!, style = KettuType.tag, color = colors.ink3)
                    }
                    if (inp.type == "boolean") {
                        val boolVal = values[inp.key].equals("true", ignoreCase = true)
                        KettuSwitch(
                            checked = boolVal,
                            onCheckedChange = { values[inp.key] = it.toString() },
                            label = inp.title,
                        )
                    } else {
                        MarketTextField(
                            value = values[inp.key].orEmpty(),
                            onValueChange = { values[inp.key] = it },
                            placeholder = inp.default ?: inp.key,
                            mono = inp.type == "directory" || inp.type == "file" || inp.secret,
                            secret = inp.secret,
                        )
                    }
                }
            }
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            KettuButton(
                text = if (busy) KettuStrings.t("Installing…") else KettuStrings.t("Install bundle"),
                enabled = !busy && plan.blocked == null && plan.token != null,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    val missing = plan.inputs.firstOrNull { it.required && values[it.key].isNullOrBlank() }
                    if (missing != null) {
                        error = KettuStrings.tf("Please fill in %@", missing.title)
                        return@KettuButton
                    }
                    busy = true
                    error = null
                    scope.launch {
                        runCatching {
                            val split = plan.split(values.toMap())
                            val server = host.client.bundleCommit(plan.token!!, split.args)
                            if (split.env.isNotEmpty()) {
                                host.client.setMarketKeys(CommunityIds.kept(item.id), split.env)
                            }
                            val added = MarketServer(
                                id = CommunityIds.kept(item.id),
                                name = MarketServer.nameFor(server.id, currentServers),
                                title = server.title,
                                source = "registry",
                                version = plan.version.ifBlank { null },
                                spec = server.spec,
                            )
                            val updated = host.client.editMarketServers(put = listOf(added), kept = currentServers)
                            onInstalled(updated)
                        }.onFailure { error = it.message }
                        busy = false
                    }
                },
            )
            Spacer(Modifier.height(10.dp))
        }
    }
}

/** 插件安装前权限审计与整包确认弹窗。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun PluginInstallPlanSheet(
    host: HostModel,
    plan: PluginPlan,
    onDismiss: () -> Unit,
    onInstalled: (InstalledKettuPlugin) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"
    val permissions = remember(plan.contents.permissions) { PluginPermission.listed(plan.contents.permissions) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        val maxSheetHeight = (androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp * 0.85f)
            .coerceAtLeast(320f).dp
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = maxSheetHeight)
                .navigationBarsPadding()
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(12.dp),
                ) {
                    MarketIconTile(
                        title = plan.contents.shownTitle(locale),
                        iconUrl = plan.contents.icon,
                        fallbackIcon = KettuIcon.Puzzle,
                        useInitialFallback = true,
                        size = 44.dp,
                    )
                    Column(modifier = Modifier.weight(1f)) {
                        Text(text = plan.contents.shownTitle(locale), style = KettuType.navTitle, color = colors.ink)
                        val meta = listOfNotNull(
                            plan.contents.version?.let { "v$it" },
                            runtimeTierLabel(plan.contents.runtimeTier),
                        ).joinToString(" · ")
                        if (meta.isNotBlank()) Text(text = meta, style = KettuType.facts, color = colors.ink3)
                    }
                }
                val desc = plan.contents.shownDescription(locale)
                if (desc.isNotBlank()) Text(text = desc, style = KettuType.facts, color = colors.ink2)

                if (!plan.blocked.isNullOrBlank()) MarketBanner(text = plan.blocked!!, tone = "danger")
                if (plan.contents.hooks) {
                    MarketBanner(text = KettuStrings.t("This plugin's portable hooks do not run in Kettu."), tone = "info")
                }
                if (!plan.skipped.isNullOrEmpty()) {
                    MarketBanner(
                        text = KettuStrings.tf(
                            "Skipped duplicate skills: %@",
                            plan.skipped!!.joinToString(", ") { "${it.name} (${it.from})" },
                        ),
                        tone = "warn",
                    )
                }
                plan.contents.warnings.forEach { w -> MarketBanner(text = w, tone = "warn") }

                // Memory backend provider summary (when declared by the plugin)
                plan.contents.memoryBackend?.let { mb ->
                    KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Brain, size = 14.dp, tint = colors.ink2)
                            Text(
                                text = KettuStrings.t("Memory provider"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.ink2,
                            )
                        }
                        Spacer(Modifier.height(4.dp))
                        Text(
                            text = mb.shownTitle(locale),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                        )
                        if (mb.layers.isNotEmpty()) {
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = KettuStrings.tf("Memory layers: %@", formatMemoryLayersList(mb.layers)),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                        mb.shownDescription(locale)?.let { mbDesc ->
                            Spacer(Modifier.height(2.dp))
                            Text(
                                text = mbDesc,
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                        }
                    }
                }

                // 包含内容清单
                val summaryItems = buildList {
                    if (plan.contents.memoryBackend != null) add(KettuStrings.t("Memory provider"))
                    if (plan.contents.skills.isNotEmpty()) add(KettuStrings.tf("%lld skills", plan.contents.skills.size))
                    if (plan.contents.servers.isNotEmpty()) add(KettuStrings.tf("%lld MCP servers", plan.contents.servers.size))
                    if (plan.contents.workflows.isNotEmpty()) add(KettuStrings.tf("%lld workflows", plan.contents.workflows.size))
                    if (plan.contents.commands.isNotEmpty()) add(KettuStrings.tf("%lld commands", plan.contents.commands.size))
                    if (plan.contents.roles.isNotEmpty()) add(KettuStrings.tf("%lld roles", plan.contents.roles.size))
                    if (plan.contents.botChannels.isNotEmpty()) add(KettuStrings.tf("%lld bot channels", plan.contents.botChannels.size))
                    if (plan.contents.channels.isNotEmpty()) add(KettuStrings.tf("%lld notification channels", plan.contents.channels.size))
                }
                if (summaryItems.isNotEmpty()) {
                    KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                        Text(text = KettuStrings.t("Includes"), style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold), color = colors.ink2)
                        Spacer(Modifier.height(4.dp))
                        Text(text = summaryItems.joinToString(" · "), style = KettuType.facts, color = colors.ink)
                    }
                }

                if (permissions.isNotEmpty()) {
                    Text(text = KettuStrings.t("Requested permissions"), style = KettuType.section, color = colors.ink3)
                    KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                        permissions.forEach { perm ->
                            val riskColor = when (perm.risk) {
                                PluginRisk.HIGH -> colors.dangerStrong
                                PluginRisk.CAUTION -> colors.warning
                                PluginRisk.NORMAL -> colors.ink2
                            }
                            Text(
                                text = "• ${perm.raw}",
                                style = KettuType.code,
                                color = riskColor,
                                modifier = Modifier.padding(vertical = 2.dp),
                            )
                        }
                    }
                }
            }

            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.spacedBy(10.dp)) {
                KettuButton(
                    text = KettuStrings.t("Cancel"),
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    onClick = onDismiss,
                )
                KettuButton(
                    text = if (busy) KettuStrings.t("Installing…") else KettuStrings.t("Approve & install"),
                    enabled = !busy && plan.blocked == null,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        busy = true
                        scope.launch {
                            runCatching { host.client.installPlugin(plan.token) }
                                .onSuccess { onInstalled(it) }
                                .onFailure { error = it.message }
                            busy = false
                        }
                    },
                )
            }
            Spacer(Modifier.height(6.dp))
        }
    }
}

/** 已安装 MCP 服务器密钥配置弹窗（仅写入主机加密存储，绝不回传明文）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun ServerKeysSheet(
    host: HostModel,
    server: MarketServer,
    setKeys: Set<String>,
    onDismiss: () -> Unit,
    onSaved: (Map<String, List<String>>) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val drafts = remember(server.id) { mutableStateMapOf<String, String>() }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(text = KettuStrings.tf("%@ keys", server.title.ifBlank { server.name }), style = KettuType.navTitle, color = colors.ink)
            server.spec.inputs.forEach { inp ->
                Text(
                    text = inp.name + if (inp.name in setKeys) " (${KettuStrings.t("set")})" else "",
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                )
                MarketTextField(
                    value = drafts[inp.name].orEmpty(),
                    onValueChange = { drafts[inp.name] = it },
                    placeholder = inp.description ?: inp.name,
                    mono = true,
                    secret = inp.secret,
                )
            }
            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")
            KettuButton(
                text = if (busy) KettuStrings.t("Saving…") else KettuStrings.t("Save keys"),
                enabled = !busy && drafts.isNotEmpty(),
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    busy = true
                    scope.launch {
                        runCatching {
                            val updated = host.client.setMarketKeys(server.id, drafts.mapValues { it.value.trim().ifBlank { null } })
                            onSaved(updated)
                        }.onFailure { error = it.message }
                        busy = false
                    }
                },
            )
            Spacer(Modifier.height(10.dp))
        }
    }
}

/** 右上角 `+` 添加自定义条目弹窗（MCP 接通 `previewMcp` / `addMcp`，兼容旧宿主回退手动 HTTP）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun AddMarketItemSheet(
    host: HostModel,
    defaultMode: String,
    currentServers: List<MarketServer>,
    onDismiss: () -> Unit,
    onWorkflowAdded: (WorkflowEntry) -> Unit,
    onSettingsUpdated: (MarketSettings) -> Unit,
    onMcpPreviewReady: (List<McpDiscoveryRow>) -> Unit,
    onInspectPlugin: (PluginPlan) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var mode by remember(defaultMode) { mutableStateOf(defaultMode) }
    var workflowInputMode by remember { mutableStateOf("url") }
    var urlOrPath by remember { mutableStateOf("") }
    var titleOrFile by remember { mutableStateOf("") }
    var rawBody by remember { mutableStateOf("") }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(text = KettuStrings.t("Add your own"), style = KettuType.navTitle, color = colors.ink)
            KettuSegmentedControl(
                options = listOf(
                    "mcp" to "MCP",
                    "plugin" to KettuStrings.t("Plugin"),
                    "skill" to KettuStrings.t("Skill"),
                    "workflow" to KettuStrings.t("Workflow"),
                ),
                selected = mode,
                onSelect = {
                    mode = it
                    error = null
                },
                modifier = Modifier.fillMaxWidth(),
            )

            when (mode) {
                "mcp" -> {
                    Text(
                        text = KettuStrings.t("Paste a URL, command, mcpServers JSON, or claude mcp add line. Kettu checks what will run before adding anything."),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                    MarketTextField(
                        value = rawBody,
                        onValueChange = { rawBody = it },
                        placeholder = "https://mcp.example.com/mcp  or  npx -y @org/mcp-server",
                        mono = true,
                        singleLine = false,
                        minLines = 3,
                    )
                }
                "workflow" -> {
                    KettuSegmentedControl(
                        options = listOf(
                            "url" to KettuStrings.t("From URL"),
                            "yaml" to KettuStrings.t("Paste YAML / MD"),
                        ),
                        selected = workflowInputMode,
                        onSelect = { workflowInputMode = it },
                        modifier = Modifier.fillMaxWidth(),
                    )
                    if (workflowInputMode == "url") {
                        MarketTextField(
                            value = urlOrPath,
                            onValueChange = { urlOrPath = it },
                            placeholder = "https://github.com/org/repo/blob/main/workflow.yaml",
                            mono = true,
                        )
                    } else {
                        MarketTextField(
                            value = titleOrFile,
                            onValueChange = { titleOrFile = it },
                            placeholder = "my-workflow.yaml",
                            mono = true,
                        )
                        MarketTextField(
                            value = rawBody,
                            onValueChange = { rawBody = it },
                            placeholder = KettuStrings.t("Paste workflow YAML or Markdown definition…"),
                            mono = true,
                            singleLine = false,
                            minLines = 6,
                        )
                    }
                }
                "skill" -> {
                    MarketTextField(
                        value = urlOrPath,
                        onValueChange = { urlOrPath = it },
                        placeholder = KettuStrings.t("GitHub URL or host folder path (/path/to/skill)"),
                        mono = true,
                    )
                }
                "plugin" -> {
                    MarketTextField(
                        value = urlOrPath,
                        onValueChange = { urlOrPath = it },
                        placeholder = KettuStrings.t("GitHub URL or host folder path (/path/to/plugin)"),
                        mono = true,
                    )
                }
            }

            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")

            KettuButton(
                text = if (busy) KettuStrings.t("Checking…") else if (mode == "mcp") KettuStrings.t("Preview & add") else KettuStrings.t("Add"),
                enabled = !busy,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    busy = true
                    error = null
                    scope.launch {
                        runCatching {
                            when (mode) {
                                "mcp" -> {
                                    val pasted = rawBody.trim()
                                    require(pasted.isNotEmpty()) { KettuStrings.t("Paste a server URL, command, or JSON first.") }
                                    val preview = runCatching { host.client.previewMcp(pasted) }.getOrNull()
                                    if (!preview.isNullOrEmpty()) {
                                        onMcpPreviewReady(preview)
                                    } else if (pasted.startsWith("https://") || pasted.startsWith("http://")) {
                                        // 兼容旧版主机：无 previewMcp 时回退手动 HTTP 添加
                                        val oauthFlow = runCatching { host.client.detectSignIn(pasted, emptyList()) }.getOrNull()
                                        val specJson = buildJsonObject {
                                            put("type", "http")
                                            put("url", pasted)
                                            put("transport", "streamable-http")
                                            if (oauthFlow != null) {
                                                put("oauth", buildJsonObject { put("flow", oauthFlow) })
                                            }
                                        }
                                        val label = Uri.parse(pasted).host ?: KettuStrings.t("Custom MCP")
                                        val srv = MarketServer(
                                            id = "manual:${System.currentTimeMillis()}",
                                            name = MarketServer.nameFor(label, currentServers),
                                            title = label,
                                            source = "manual",
                                            spec = McpSpec(specJson),
                                        )
                                        val updated = host.client.setMarketServers(currentServers + srv)
                                        onSettingsUpdated(updated)
                                    } else {
                                        error = KettuStrings.t("Could not parse any MCP server from this text.")
                                    }
                                }
                                "workflow" -> {
                                    val entry = if (workflowInputMode == "url") {
                                        host.client.addWorkflow(urlOrPath.trim())
                                    } else {
                                        host.client.addWorkflow(
                                            fileName = titleOrFile.trim().ifBlank { "workflow.yaml" },
                                            text = rawBody,
                                        )
                                    }
                                    onWorkflowAdded(entry)
                                }
                                "skill" -> {
                                    val raw = urlOrPath.trim()
                                    val src = if (raw.startsWith("http://") || raw.startsWith("https://")) {
                                        SkillSource.GitHub(raw)
                                    } else {
                                        SkillSource.Local(raw)
                                    }
                                    host.client.addSkill(src)
                                    val updated = host.client.marketplace()
                                    onSettingsUpdated(updated)
                                }
                                "plugin" -> {
                                    val raw = urlOrPath.trim()
                                    val src = if (raw.startsWith("http://") || raw.startsWith("https://")) {
                                        PluginSource.GitHub(raw)
                                    } else {
                                        PluginSource.Local(raw)
                                    }
                                    val plan = host.client.inspectPlugin(src)
                                    onInspectPlugin(plan)
                                }
                            }
                        }.onFailure { error = it.message ?: KettuStrings.t("Could not add item") }
                        busy = false
                    }
                },
            )
            Spacer(Modifier.height(10.dp))
        }
    }
}

/** 外部发现导入或粘贴预览确认弹窗（支持多来源密钥选择、名称冲突改名与批量提交）。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun McpImportSheet(
    app: AppModel,
    host: HostModel,
    rows: List<McpDiscoveryRow>,
    isAddMode: Boolean,
    givenRowId: String?,
    keptNames: List<String>,
    agentNames: Map<String, String>,
    onDismiss: () -> Unit,
    onCompleted: (List<String>) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var picks by remember(rows, isAddMode, givenRowId) {
        mutableStateOf(McpImportPlan.picks(rows, add = isAddMode, given = givenRowId))
    }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    val rowById = remember(rows) { rows.associateBy { it.id } }
    val validChoices = remember(picks, isAddMode, keptNames) {
        McpImportPlan.choices(picks, add = isAddMode, keptNames = keptNames)
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = if (isAddMode) KettuStrings.t("Confirm MCP servers") else KettuStrings.t("Import MCP servers"),
                style = KettuType.navTitle,
                color = colors.ink,
            )
            Text(
                text = KettuStrings.t("Hardcoded secrets are moved into Kettu's encrypted key store on this computer."),
                style = KettuType.facts,
                color = colors.ink3,
            )

            picks.forEachIndexed { idx, pick ->
                val row = rowById[pick.rowId] ?: return@forEachIndexed
                val onTogglePick: (Boolean) -> Unit = { checked ->
                    picks = picks.toMutableList().also { it[idx] = pick.copy(checked = checked) }
                }
                KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .then(
                                if (!isAddMode) {
                                    Modifier.kettuSwitchRow(
                                        checked = pick.checked,
                                        onCheckedChange = onTogglePick,
                                    )
                                } else {
                                    Modifier
                                },
                            ),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Column(modifier = Modifier.weight(1f)) {
                            Text(text = row.name, style = KettuType.rowTitle, color = colors.ink)
                            Text(
                                text = row.spec.runs,
                                style = KettuType.code.copy(fontSize = 11.sp),
                                color = colors.ink3,
                                maxLines = 2,
                            )
                        }
                        if (!isAddMode) {
                            KettuSwitch(
                                checked = pick.checked,
                                onCheckedChange = onTogglePick,
                                decorative = true,
                            )
                        }
                    }

                    if (row.differentKeys.isNotEmpty()) {
                        Spacer(Modifier.height(6.dp))
                        Text(
                            text = KettuStrings.tf("Different values for %@ — pick which file to import:", row.differentKeys.joinToString(", ")),
                            style = KettuType.tag,
                            color = colors.warning,
                        )
                        Spacer(Modifier.height(4.dp))
                        Row(
                            modifier = Modifier.horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            row.sources.forEach { src ->
                                val disabled = McpImportPlan.blocked(src, pick, picks)
                                val label = src.app?.let { McpTerminalApps.NAMES[it] ?: it }
                                    ?: src.agentId?.let { agentNames[it] ?: it }
                                    ?: src.name
                                MarketFilterChip(
                                    label = label,
                                    selected = pick.sourceId == src.id,
                                    onClick = {
                                        if (!disabled) {
                                            picks = picks.toMutableList().also {
                                                it[idx] = McpImportPlan.choose(src.id, row, pick).copy(checked = true)
                                            }
                                        }
                                    },
                                )
                            }
                        }
                    }

                    if (row.nameConflict || pick.copy || !McpImportPlan.validName(pick.name)) {
                        Spacer(Modifier.height(8.dp))
                        Text(
                            text = if (row.nameConflict) KettuStrings.t("Name already in use — choose a unique name") else KettuStrings.t("Server name"),
                            style = KettuType.tag,
                            color = colors.ink2,
                        )
                        Spacer(Modifier.height(4.dp))
                        MarketTextField(
                            value = pick.name,
                            onValueChange = { nextName ->
                                picks = picks.toMutableList().also { it[idx] = pick.copy(name = nextName.lowercase(Locale.ROOT)) }
                            },
                            placeholder = "server-name",
                            mono = true,
                        )
                    }
                }
            }

            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")

            KettuButton(
                text = if (busy) KettuStrings.t("Saving…") else if (isAddMode) KettuStrings.t("Add to library") else KettuStrings.t("Import selected"),
                enabled = !busy && validChoices != null,
                modifier = Modifier.fillMaxWidth(),
                onClick = {
                    val choices = validChoices ?: return@KettuButton
                    busy = true
                    error = null
                    scope.launch {
                        runCatching {
                            val ids = if (isAddMode) host.client.addMcp(choices) else host.client.importMcp(choices)
                            app.showToast(KettuStrings.tf("%lld servers added", ids.size))
                            onCompleted(ids)
                        }.onFailure { error = it.message ?: KettuStrings.t("Could not import servers") }
                        busy = false
                    }
                },
            )
            Spacer(Modifier.height(10.dp))
        }
    }
}

/** An entry changed outside Kettu: what the file has now and what Kettu would put back, one of them picked. */
@Composable
private fun McpDriftCard(
    drift: McpTerminalDrift,
    agent: String,
    isApp: Boolean,
    kettuCommand: String?,
    picked: String?,
    onPick: (String) -> Unit,
) {
    val colors = Palette.colors
    val fileNow = when {
        drift.isRemoved && isApp -> KettuStrings.tf("%@ goes without this server", agent)
        drift.isRemoved -> KettuStrings.tf("%@ goes without this server in a terminal", agent)
        !drift.isReadable -> KettuStrings.t("What the file has now can’t be read. Look at it on the computer before you choose.")
        else -> listOfNotNull(
            listOfNotNull(drift.command, KettuStrings.t("has a key").takeIf { drift.keys == true }).joinToString(" · "),
            KettuStrings.tf("%@ runs it itself, and Kettu lists it under Found elsewhere", agent),
        ).joinToString("\n")
    }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .background(colors.subtle)
            .selectableGroup(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 16.dp, end = 16.dp, top = 12.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Text(text = drift.name, style = KettuType.rowTitle, color = colors.ink, modifier = Modifier.weight(1f))
            Text(
                text = if (drift.isRemoved) KettuStrings.t("Removed") else KettuStrings.t("Changed"),
                style = KettuType.tag,
                color = if (drift.isRemoved) colors.ink3 else colors.warning,
            )
        }
        MarketRadioRow(
            selected = picked == "file",
            title = if (drift.isRemoved) KettuStrings.t("Leave it out") else KettuStrings.t("Keep the file’s version"),
            subtitle = fileNow,
            onClick = { onPick("file") },
        )
        MarketRadioRow(
            selected = picked == "kettu",
            title = KettuStrings.t("Put Kettu’s back"),
            subtitle = listOfNotNull(
                kettuCommand?.takeIf { it.isNotBlank() },
                KettuStrings.tf("%@ gets it through Kettu again", agent),
            ).joinToString("\n"),
            onClick = { onPick("kettu") },
        )
    }
}

/** 终端与第三方应用 MCP 接管预览、关闭还原、漂移解决与备份恢复弹窗。 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
internal fun McpTerminalActionSheet(
    app: AppModel,
    host: HostModel,
    action: TerminalSheetAction,
    agentNames: Map<String, String>,
    onDismiss: () -> Unit,
    onCompleted: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val targetRow = when (action) {
        is TerminalSheetAction.TurnOn -> action.row
        is TerminalSheetAction.TurnOff -> action.row
        is TerminalSheetAction.ResolveDrift -> action.row
        is TerminalSheetAction.Backups -> action.row
    }
    val displayName = McpTerminalApps.displayName(targetRow.target, agentNames[targetRow.target])

    var loading by remember(action) { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    var onPlan by remember(action) { mutableStateOf<McpTerminalPlan?>(null) }
    var offPlan by remember(action) { mutableStateOf<McpTerminalOffPlan?>(null) }
    var drifts by remember(action) { mutableStateOf<List<McpTerminalDrift>>(emptyList()) }
    val driftChoices = remember(action) { mutableStateMapOf<String, String>() }
    var kettuCommands by remember(action) { mutableStateOf<Map<String, String>>(emptyMap()) }
    var backups by remember(action) { mutableStateOf<List<McpTerminalBackup>>(emptyList()) }

    LaunchedEffect(action) {
        loading = true
        error = null
        runCatching {
            when (action) {
                is TerminalSheetAction.TurnOn -> onPlan = host.client.mcpTerminalPlan(targetRow.target)
                is TerminalSheetAction.TurnOff -> offPlan = host.client.mcpTerminalOffPlan(targetRow.target)
                is TerminalSheetAction.ResolveDrift -> {
                    val list = host.client.mcpTerminalDrift(targetRow.target)
                    driftChoices.putAll(list.firstChoices())
                    // Only what Kettu's side shows; the choice is there without it.
                    kettuCommands = runCatching {
                        host.client.marketplace().mcp.associate { it.name to it.spec.commandLine }
                    }.getOrDefault(emptyMap())
                    drifts = list
                }
                is TerminalSheetAction.Backups -> backups = host.client.mcpTerminalBackups(targetRow.target)
            }
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load terminal plan") }
        loading = false
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.card,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(
                text = when (action) {
                    is TerminalSheetAction.TurnOn -> KettuStrings.tf("Use Kettu's servers in %@", displayName)
                    is TerminalSheetAction.TurnOff -> KettuStrings.tf("Turn off for %@", displayName)
                    is TerminalSheetAction.ResolveDrift -> KettuStrings.tf("Resolve changes in %@", displayName)
                    is TerminalSheetAction.Backups -> KettuStrings.tf("%@ backups", displayName)
                },
                style = KettuType.navTitle,
                color = colors.ink,
            )

            if (!error.isNullOrBlank()) MarketBanner(text = error!!, tone = "danger")

            if (loading) {
                MarketLoadingCard(KettuStrings.t("Checking configuration…"))
            } else {
                when (action) {
                    is TerminalSheetAction.TurnOn -> {
                        val plan = onPlan
                        if (plan != null) {
                            Text(
                                text = KettuStrings.t("Kettu backs up the original config first, imports own servers into Kettu's library, and writes lightweight bridge entries with no plaintext secrets."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            if (plan.imports.isNotEmpty()) {
                                KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                                    Text(text = KettuStrings.tf("Imports first (%lld)", plan.imports.size), style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold), color = colors.ink)
                                    Spacer(Modifier.height(4.dp))
                                    plan.imports.forEach { imp ->
                                        Text(text = "• ${imp.name}: ${imp.command}", style = KettuType.code, color = colors.ink2)
                                    }
                                }
                            }
                            if (plan.entries.isNotEmpty()) {
                                KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                                    Text(text = KettuStrings.tf("Bridge entries (%lld)", plan.entries.size), style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold), color = colors.ink)
                                    Spacer(Modifier.height(4.dp))
                                    Text(text = plan.entries.joinToString(", ") { it.name }, style = KettuType.facts, color = colors.ink2)
                                }
                            }
                            plan.files.forEach { file ->
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    Text(text = file.path, style = KettuType.code, color = colors.ink3)
                                    CompactDiffPreview(
                                        remember(file) { LineDiff.compute(file.before, file.after, context = 2) },
                                    )
                                }
                            }
                            KettuButton(
                                text = if (busy) KettuStrings.t("Applying…") else KettuStrings.t("Turn on"),
                                enabled = !busy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            host.client.mcpTerminalOn(targetRow.target, plan.id)
                                            app.showToast(KettuStrings.tf("%@ now uses Kettu’s servers", displayName))
                                            onCompleted()
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }

                    is TerminalSheetAction.TurnOff -> {
                        val plan = offPlan
                        if (plan != null) {
                            Text(
                                text = KettuStrings.tf(
                                    "Removes %lld Kettu bridge entries and restores %lld original entries.",
                                    plan.removed.size,
                                    plan.back.size,
                                ),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                                Text(text = targetRow.file, style = KettuType.code, color = colors.ink3)
                                plan.removed.forEach { name ->
                                    Text(text = "− $name", style = KettuType.code, color = colors.removed)
                                }
                                plan.back.forEach { entry ->
                                    // A key is never shown; the line then says only that the entry comes back.
                                    val command = entry.command.takeIf { !entry.keys && it.isNotBlank() }
                                    Text(
                                        text = listOfNotNull("+ ${entry.name}", command).joinToString(": "),
                                        style = KettuType.code,
                                        color = colors.added,
                                    )
                                }
                            }
                            KettuButton(
                                text = if (busy) KettuStrings.t("Restoring…") else KettuStrings.t("Turn off & restore"),
                                style = KettuButtonStyle.Danger,
                                enabled = !busy,
                                modifier = Modifier.fillMaxWidth(),
                                onClick = {
                                    busy = true
                                    scope.launch {
                                        runCatching {
                                            host.client.mcpTerminalOff(targetRow.target)
                                            app.showToast(KettuStrings.tf("%@ uses its own servers again", displayName))
                                            onCompleted()
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                    }

                    is TerminalSheetAction.ResolveDrift -> {
                        Text(
                            text = KettuStrings.tf(
                                "In %@, entries Kettu wrote were changed outside Kettu. Kettu won’t change them back on its own.",
                                targetRow.file,
                            ),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                        drifts.forEach { d ->
                            McpDriftCard(
                                drift = d,
                                agent = displayName,
                                isApp = McpTerminalApps.appOf(targetRow.target) != null,
                                kettuCommand = kettuCommands[d.name],
                                picked = driftChoices[d.name],
                                onPick = { driftChoices[d.name] = it },
                            )
                        }
                        Text(
                            text = KettuStrings.t("Kettu backs up the file again before it writes."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        KettuButton(
                            text = if (busy) KettuStrings.t("Applying…") else KettuStrings.t("Apply choices"),
                            enabled = !busy && drifts.areDecided(driftChoices),
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                busy = true
                                scope.launch {
                                    runCatching {
                                        host.client.mcpTerminalResolve(targetRow.target, driftChoices.toMap())
                                        app.showToast(KettuStrings.t("Changes resolved"))
                                        onCompleted()
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                    }

                    is TerminalSheetAction.Backups -> {
                        if (backups.isEmpty()) {
                            Text(text = KettuStrings.t("No backups saved yet."), style = KettuType.facts, color = colors.ink3)
                        } else {
                            backups.forEach { bk ->
                                KettuCard(modifier = Modifier.fillMaxWidth(), backgroundColor = colors.subtle) {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Column(modifier = Modifier.weight(1f)) {
                                            Text(
                                                text = if (bk.first) KettuStrings.t("Before takeover") else bk.reason,
                                                style = KettuType.rowTitle,
                                                color = colors.ink,
                                            )
                                            Text(
                                                text = "${formatRelativeMillis(bk.at)} · ${KettuStrings.tf("%lld servers", bk.servers)}",
                                                style = KettuType.facts,
                                                color = colors.ink3,
                                            )
                                        }
                                        KettuButton(
                                            text = KettuStrings.t("Restore"),
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            enabled = !busy,
                                            onClick = {
                                                busy = true
                                                scope.launch {
                                                    runCatching {
                                                        host.client.mcpTerminalRestore(targetRow.target, bk.id)
                                                        app.showToast(KettuStrings.tf("%@ restored", displayName))
                                                        onCompleted()
                                                    }.onFailure { error = it.message }
                                                    busy = false
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }
            }
            Spacer(Modifier.height(10.dp))
        }
    }
}
