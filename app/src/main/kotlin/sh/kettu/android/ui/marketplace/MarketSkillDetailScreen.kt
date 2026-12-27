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
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CheckboxDefaults
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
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
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import sh.kettu.kit.client.addSkill
import sh.kettu.kit.client.checkSkillUpdates
import sh.kettu.kit.client.communityInstalled
import sh.kettu.kit.client.marketplace
import sh.kettu.kit.client.reloadSkill
import sh.kettu.kit.client.setMarketSkills
import sh.kettu.kit.client.setSkillTerminal
import sh.kettu.kit.client.skillFiles
import sh.kettu.kit.client.skillTerminal
import sh.kettu.kit.model.CommunityIds
import sh.kettu.kit.model.MarketAgents
import sh.kettu.kit.model.MarketSettings
import sh.kettu.kit.model.MarketSkill
import sh.kettu.kit.model.SkillFilesResult
import sh.kettu.kit.model.SkillSource
import sh.kettu.kit.model.SkillTerminalRow
import sh.kettu.kit.model.SkillUpdateInfo

// ============================================================================
// MarketSkillDetailScreen: Installed Skill page (Who can use it + Also in the
// terminal + SKILL.md & files viewer + Reload / Check updates + Uninstall)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun MarketSkillDetailScreen(
    app: AppModel,
    host: HostModel,
    skillId: String,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val hostUi by host.state.collectAsState()
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val agentNames = remember(hostUi.agents) { hostUi.agents.associate { it.id to it.name } }
    val allAgentIds = remember(hostUi.agents) { hostUi.agents.map { it.id }.ifEmpty { listOf("claude-code", "codex") } }

    var settings by remember(host.id) { mutableStateOf(MarketSettings()) }
    var skillFilesResult by remember(host.id, skillId) { mutableStateOf<SkillFilesResult?>(null) }
    var terminalRows by remember(host.id) { mutableStateOf<List<SkillTerminalRow>>(emptyList()) }
    var updateInfo by remember(host.id, skillId) { mutableStateOf<SkillUpdateInfo?>(null) }
    var loading by remember(host.id, skillId) { mutableStateOf(true) }
    var busy by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }
    var showMenu by remember { mutableStateOf(false) }
    var showFilesSheet by remember { mutableStateOf(false) }
    var confirmUninstall by remember { mutableStateOf(false) }

    val skill = remember(settings.skills, skillId) { settings.skills.firstOrNull { it.id == skillId } }

    suspend fun reload() {
        loading = true
        error = null
        runCatching {
            settings = runCatching { host.client.marketplace() }.getOrDefault(settings)
            skillFilesResult = runCatching {
                host.client.skillFiles(id = skillId, kind = "installed")
            }.getOrNull()
            terminalRows = runCatching { host.client.skillTerminal() }.getOrDefault(emptyList())
        }.onFailure { error = it.message ?: KettuStrings.t("Could not load skill") }
        loading = false
    }

    LaunchedEffect(host.id, skillId) { reload() }

    fun saveSkill(updated: MarketSkill) {
        scope.launch {
            busy = true
            error = null
            runCatching {
                val next = settings.skills.map { if (it.id == updated.id) updated else it }
                settings = host.client.setMarketSkills(next)
                host.marketplaceState.markInstalledDirty()
            }.onFailure { error = it.message }
            busy = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.desk)
            .navigationBarsPadding(),
    ) {
        MarketTopBar(
            title = "",
            onBack = onBack,
            showDivider = false,
            trailing = {
                Box {
                    MarketIconButton(
                        icon = KettuIcon.More,
                        enabled = !busy,
                        onClick = { showMenu = true },
                    )
                    DropdownMenu(
                        expanded = showMenu,
                        onDismissRequest = { showMenu = false },
                        containerColor = colors.card,
                    ) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Check for updates"), color = colors.ink) },
                            leadingIcon = { KettuIconView(KettuIcon.Refresh, size = 18.dp, tint = colors.ink2) },
                            onClick = {
                                showMenu = false
                                scope.launch {
                                    busy = true
                                    error = null
                                    runCatching {
                                        val res = host.client.checkSkillUpdates(listOf(skillId))
                                        var nextUpdate = res.updates[skillId]
                                        val listingId = CommunityIds.listingOf(skillId)
                                        if (listingId != null) {
                                            val ci = runCatching {
                                                host.client.communityInstalled(refresh = true)
                                            }.getOrNull()
                                            if (ci != null) {
                                                host.marketplaceState.update { it.copy(communityInstalledState = ci) }
                                                val remoteVer = ci.standings[listingId]?.updateFrom(skill?.version)
                                                if (remoteVer != null && nextUpdate?.hasUpdate != true) {
                                                    nextUpdate = SkillUpdateInfo(
                                                        id = skillId,
                                                        current = skill?.version,
                                                        latest = remoteVer,
                                                        hasUpdate = true,
                                                    )
                                                }
                                            }
                                        }
                                        updateInfo = nextUpdate
                                        val hasUpdate = nextUpdate?.hasUpdate == true
                                        app.showToast(
                                            when {
                                                hasUpdate && !nextUpdate?.latest.isNullOrBlank() ->
                                                    KettuStrings.tf("Update v%@ available", nextUpdate!!.latest!!)
                                                hasUpdate -> KettuStrings.t("Update available")
                                                else -> KettuStrings.t("Up to date")
                                            },
                                        )
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                        if (skill?.source == "local") {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Reload from folder"), color = colors.ink) },
                                leadingIcon = { KettuIconView(KettuIcon.Refresh, size = 18.dp, tint = colors.ink2) },
                                onClick = {
                                    showMenu = false
                                    scope.launch {
                                        busy = true
                                        runCatching {
                                            host.client.reloadSkill(skillId)
                                            reload()
                                            app.showToast(KettuStrings.t("Skill reloaded"))
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                },
                            )
                        }
                        val discoverRoute = when {
                            CommunityIds.listingOf(skillId) != null ->
                                AppRoute.MarketItem(host.id, "community", CommunityIds.listingOf(skillId)!!)
                            skill?.source == "catalog" ->
                                AppRoute.MarketItem(host.id, "skill", skillId)
                            else -> null
                        }
                        if (discoverRoute != null) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("View in Discover"), color = colors.ink) },
                                leadingIcon = { KettuIconView(KettuIcon.Marketplace, size = 18.dp, tint = colors.ink2) },
                                onClick = {
                                    showMenu = false
                                    onNavigate(discoverRoute)
                                },
                            )
                        }
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong) },
                            leadingIcon = { KettuIconView(KettuIcon.Trash, size = 18.dp, tint = colors.dangerStrong) },
                            onClick = {
                                showMenu = false
                                confirmUninstall = true
                            },
                        )
                    }
                }
            },
        )

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, top = 6.dp, bottom = 32.dp),
            verticalArrangement = Arrangement.spacedBy(16.dp),
        ) {
            if (!error.isNullOrBlank()) {
                item(key = "skill_error") { MarketBanner(text = error!!, tone = "danger") }
            }

            if (loading && skill == null) {
                item(key = "skill_loading") { MarketLoadingCard(KettuStrings.t("Loading skill…")) }
                return@LazyColumn
            }

            if (skill == null) {
                item(key = "skill_missing") {
                    MarketGroupedCard {
                        Box(modifier = Modifier.padding(16.dp)) {
                            Text(
                                text = KettuStrings.t("This skill is no longer installed on this computer."),
                                style = KettuType.body,
                                color = colors.ink3,
                            )
                        }
                    }
                }
                return@LazyColumn
            }

            // Hero
            item(key = "skill_hero") {
                Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(14.dp),
                    ) {
                        MarketIconTile(
                            title = skill.name,
                            fallbackIcon = KettuIcon.Sparkles,
                            size = 64.dp,
                            cornerRadius = 16.dp,
                        )
                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Text(
                                text = skill.name,
                                style = KettuType.navTitle.copy(fontSize = 22.sp, fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                            val meta = buildList {
                                when (skill.source) {
                                    "github" -> skill.origin.takeIf { it.isNotBlank() }?.let { add(it) }
                                    "local" -> add(KettuStrings.t("Local folder"))
                                    "catalog" -> skill.origin.takeIf { it.isNotBlank() }?.let { add(it) }
                                }
                                add(KettuStrings.t("Skill"))
                            }.joinToString(" · ")
                            Text(
                                text = meta,
                                style = KettuType.facts,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }

                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        MarketStatusPill(
                            text = if (skill.on) KettuStrings.t("Ready") else KettuStrings.t("Off"),
                            tone = if (skill.on) "ok" else "muted",
                        )
                        if (updateInfo?.hasUpdate == true) {
                            MarketStatusPill(
                                text = KettuStrings.t("Update available"),
                                tone = "info",
                            )
                        }
                    }

                    if (skill.description.isNotBlank()) {
                        Text(
                            text = skill.description,
                            style = KettuType.body.copy(fontSize = 15.sp, lineHeight = 22.sp),
                            color = colors.ink2,
                        )
                    }

                    if (updateInfo?.hasUpdate == true) {
                        MarketPillButton(
                            text = KettuStrings.t("Update skill"),
                            variant = MarketPillButtonVariant.Primary,
                            loading = busy,
                            enabled = !busy,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = {
                                scope.launch {
                                    busy = true
                                    error = null
                                    runCatching {
                                        val listingId = CommunityIds.listingOf(skill.id)
                                        val source = when {
                                            listingId != null -> SkillSource.Kettu(listingId)
                                            skill.source == "catalog" -> SkillSource.Catalog(skill.id)
                                            skill.source == "github" && skill.origin.isNotBlank() -> SkillSource.GitHub(skill.origin)
                                            else -> null
                                        }
                                        if (source != null) {
                                            host.client.addSkill(source)
                                        } else {
                                            host.client.reloadSkill(skill.id)
                                        }
                                        host.marketplaceState.markInstalledDirty()
                                        updateInfo = null
                                        reload()
                                        app.showToast(KettuStrings.t("Skill updated"))
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            },
                        )
                    }
                }
            }

            // Who can use it (All your agents + Also in the terminal)
            item(key = "skill_who_can_use") {
                val isAllAgents = skill.agents is MarketAgents.All
                val chosenIds = when (val a = skill.agents) {
                    MarketAgents.All -> allAgentIds.toSet()
                    is MarketAgents.Some -> a.ids.toSet()
                }
                val cliTargets = terminalRows
                val terminalOn = cliTargets.any { it.on }

                Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                    MarketSectionHeader(title = KettuStrings.t("Who can use it"))
                    MarketGroupedCard {
                        val onToggleAllAgents: (Boolean) -> Unit = { all ->
                            val nextAgents = if (all) MarketAgents.All else MarketAgents.Some(allAgentIds)
                            saveSkill(skill.copy(agents = nextAgents))
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .kettuSwitchRow(
                                    checked = isAllAgents,
                                    enabled = !busy,
                                    onCheckedChange = onToggleAllAgents,
                                )
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = KettuStrings.t("All your agents"),
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("Agents you add later get it too"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                            KettuSwitch(
                                checked = isAllAgents,
                                enabled = !busy,
                                onCheckedChange = onToggleAllAgents,
                                decorative = true,
                            )
                        }

                        if (!isAllAgents) {
                            allAgentIds.forEach { agId ->
                                MarketCardDivider()
                                val checked = agId in chosenIds
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable(enabled = !busy) {
                                            val next = if (checked) chosenIds - agId else chosenIds + agId
                                            saveSkill(skill.copy(agents = MarketAgents.Some(next.toList())))
                                        }
                                        .padding(horizontal = 12.dp, vertical = 8.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    Checkbox(
                                        checked = checked,
                                        enabled = !busy,
                                        onCheckedChange = { on ->
                                            val next = if (on) chosenIds + agId else chosenIds - agId
                                            saveSkill(skill.copy(agents = MarketAgents.Some(next.toList())))
                                        },
                                        colors = CheckboxDefaults.colors(checkedColor = colors.control),
                                    )
                                    Text(
                                        text = agentNames[agId] ?: agId,
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                }
                            }
                        }

                        if (cliTargets.isNotEmpty()) {
                            MarketCardDivider()
                            val cliListText = cliTargets
                                .map { agentNames[it.agentId] ?: it.agentId }
                                .distinct()
                                .joinToString(", ")
                            val onToggleTerminal: (Boolean) -> Unit = { on ->
                                scope.launch {
                                    busy = true
                                    error = null
                                    runCatching {
                                        var latest = cliTargets
                                        cliTargets.forEach { row ->
                                            if (row.on != on) {
                                                latest = host.client.setSkillTerminal(row.agentId, on)
                                            }
                                        }
                                        terminalRows = latest
                                    }.onFailure { error = it.message }
                                    busy = false
                                }
                            }
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .kettuSwitchRow(
                                        checked = terminalOn,
                                        enabled = !busy,
                                        onCheckedChange = onToggleTerminal,
                                    )
                                    .padding(horizontal = 14.dp, vertical = 14.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(12.dp),
                            ) {
                                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                    Text(
                                        text = KettuStrings.t("Also in the terminal"),
                                        style = KettuType.rowTitle,
                                        color = colors.ink,
                                    )
                                    Text(
                                        text = KettuStrings.tf(
                                            "%@ use Kettu's skills when you run them yourself on %@",
                                            cliListText,
                                            hostUi.name,
                                        ),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                                KettuSwitch(
                                    checked = terminalOn,
                                    enabled = !busy,
                                    onCheckedChange = onToggleTerminal,
                                    decorative = true,
                                )
                            }
                        }
                    }
                }
            }

            // What it tells agents (SKILL.md preview & file browser)
            val filesRes = skillFilesResult
            if (filesRes != null && (filesRes.skillMd.isNotBlank() || filesRes.files.isNotEmpty())) {
                item(key = "skill_instructions") {
                    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        MarketSectionHeader(title = KettuStrings.t("What it tells agents"))
                        MarketGroupedCard {
                            Column(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(14.dp),
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                val preview = filesRes.skillMd.lines().take(12).joinToString("\n")
                                SelectionContainer {
                                    Text(
                                        text = preview,
                                        style = KettuType.facts.copy(
                                            fontFamily = FontFamily.Monospace,
                                            fontSize = 12.sp,
                                            lineHeight = 18.sp,
                                        ),
                                        color = colors.ink2,
                                    )
                                }
                                val otherCount = (filesRes.files.size - 1).coerceAtLeast(0)
                                val linkLabel = if (otherCount > 0) {
                                    KettuStrings.tf("Open SKILL.md and %lld other files", otherCount)
                                } else {
                                    KettuStrings.t("Show full SKILL.md")
                                }
                                Text(
                                    text = linkLabel,
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.primaryInk,
                                    modifier = Modifier.clickable { showFilesSheet = true },
                                )
                            }
                        }
                    }
                }
            }

            // Turned on + source/version card
            item(key = "skill_controls") {
                val listingId = CommunityIds.listingOf(skill.id)
                MarketGroupedCard {
                    val onToggleSkillOn: (Boolean) -> Unit = { on -> saveSkill(skill.copy(on = on)) }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .kettuSwitchRow(
                                checked = skill.on,
                                enabled = !busy,
                                onCheckedChange = onToggleSkillOn,
                            )
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Turned on"),
                                style = KettuType.rowTitle,
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.tf("On %@", hostUi.name),
                                style = KettuType.facts,
                                color = colors.ink3,
                            )
                        }
                        KettuSwitch(
                            checked = skill.on,
                            enabled = !busy,
                            onCheckedChange = onToggleSkillOn,
                            decorative = true,
                        )
                    }

                    val versionText = skill.version?.takeIf { it.isNotBlank() }
                    val sourceDetail = skill.origin.takeIf { it.isNotBlank() }
                    if (versionText != null || sourceDetail != null || listingId != null) {
                        MarketCardDivider()
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = if (versionText != null) {
                                        KettuStrings.tf("Version %@", versionText)
                                    } else {
                                        KettuStrings.t("Source")
                                    },
                                    style = KettuType.rowTitle,
                                    color = colors.ink,
                                )
                                if (!sourceDetail.isNullOrBlank()) {
                                    Text(
                                        text = sourceDetail,
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                        maxLines = 2,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            if (listingId != null) {
                                Text(
                                    text = KettuStrings.t("View in Discover"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.primaryInk,
                                    modifier = Modifier.clickable {
                                        onNavigate(AppRoute.MarketItem(host.id, "community", listingId))
                                    },
                                )
                            }
                        }
                    }

                    if (skill.source == "local") {
                        MarketCardDivider()
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !busy) {
                                    scope.launch {
                                        busy = true
                                        runCatching {
                                            host.client.reloadSkill(skill.id)
                                            reload()
                                            app.showToast(KettuStrings.t("Skill reloaded"))
                                        }.onFailure { error = it.message }
                                        busy = false
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            Text(
                                text = KettuStrings.t("Reload from folder"),
                                style = KettuType.rowTitle,
                                color = colors.primaryInk,
                            )
                            KettuIconView(icon = KettuIcon.Refresh, size = 16.dp, tint = colors.primaryInk)
                        }
                    }
                }
            }

            // Uninstall card
            item(key = "skill_uninstall") {
                MarketGroupedCard {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = !busy) { confirmUninstall = true }
                            .padding(horizontal = 14.dp, vertical = 14.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Uninstall"),
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                            color = colors.dangerStrong,
                        )
                        Text(
                            text = KettuStrings.tf("Removes it from every agent on %@", hostUi.name),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }

    if (showFilesSheet && skillFilesResult != null) {
        SkillFilesViewerSheet(
            host = host,
            skillId = skillId,
            initial = skillFilesResult!!,
            onDismiss = { showFilesSheet = false },
        )
    }

    if (confirmUninstall && skill != null) {
        AlertDialog(
            onDismissRequest = { confirmUninstall = false },
            title = { Text(KettuStrings.tf("Uninstall %@?", skill.name)) },
            text = { Text(KettuStrings.tf("Removes it from every agent on %@.", hostUi.name)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmUninstall = false
                        scope.launch {
                            busy = true
                            runCatching {
                                host.client.setMarketSkills(settings.skills.filterNot { it.id == skill.id })
                                host.marketplaceState.markInstalledDirty()
                                app.showToast(KettuStrings.t("Skill uninstalled"))
                                onBack()
                            }.onFailure { error = it.message }
                            busy = false
                        }
                    },
                ) {
                    Text(KettuStrings.t("Uninstall"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmUninstall = false }) {
                    Text(KettuStrings.t("Cancel"))
                }
            },
        )
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SkillFilesViewerSheet(
    host: HostModel,
    skillId: String,
    initial: SkillFilesResult,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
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
                title = initial.name.ifBlank { "SKILL.md" },
                onClose = onDismiss,
            )
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f, fill = false)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.card)
                        .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(12.dp))
                        .padding(14.dp),
                ) {
                    SelectionContainer {
                        Text(
                            text = initial.skillMd.ifBlank { KettuStrings.t("(empty)") },
                            style = KettuType.facts.copy(
                                fontFamily = FontFamily.Monospace,
                                fontSize = 12.sp,
                                lineHeight = 18.sp,
                            ),
                            color = colors.ink,
                        )
                    }
                }
                if (initial.files.isNotEmpty()) {
                    MarketSectionHeader(
                        title = KettuStrings.t("Files"),
                        count = initial.files.size,
                    )
                    MarketGroupedCard {
                        initial.files.forEachIndexed { idx, file ->
                            if (idx > 0) MarketCardDivider()
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.SpaceBetween,
                            ) {
                                Text(
                                    text = file.path,
                                    style = KettuType.code,
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                if (file.size > 0) {
                                    Text(
                                        text = formatMarketBytes(file.size),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
