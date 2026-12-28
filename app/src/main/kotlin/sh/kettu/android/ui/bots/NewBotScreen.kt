package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.ModelMenuText
import cn.sparkon.tutti.ui.common.ModelWithOrigin
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.TextButton
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.ModelLabel
import cn.sparkon.tutti.app.modelLabel
import cn.sparkon.tutti.app.selectableModels
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.bottomSafeInsetPadding
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import cn.sparkon.tutti.ui.common.filterEffectiveOnlineHosts
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.client.answerBotChange
import sh.kettu.kit.model.BotAvatar
import sh.kettu.kit.model.BotChangeEntry
import sh.kettu.kit.model.BotDraft
import sh.kettu.kit.model.BotExampleSpec
import sh.kettu.kit.model.BotGrant
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotLimits
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.menuAgents

/**
 * Push-style Bot creation wizard matching iOS `NewBotPage.swift`:
 * - Top `Examples` menu with 3 built-in starter templates (`BotExampleSpec.ALL`)
 * - Avatar picker (`BotAvatarPickerSheet`), Home computer picker, name / `@handle` / summary
 * - Agent, model, default chat level, initial resources (`BotAddResourceSheet`), and `ROLE.md`
 * - Supports `bot_change` `"Edit first"` prefill and confirms the card upon creation
 */
@Composable
fun NewBotScreen(
    app: AppModel,
    initialHostId: String?,
    prefill: NewBotPrefill?,
    onCreated: (hostId: String, botId: String) -> Unit,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val appState by app.state.collectAsState()

    val allHostPairs = collectKeyedHostStates(appState.hosts)
    val onlineHostPairs = remember(allHostPairs) {
        filterEffectiveOnlineHosts(
            hostStates = allHostPairs,
            hostIdOf = HostModel::id,
        )
    }
    val onlineHosts = remember(onlineHostPairs) { onlineHostPairs.map { it.first } }
    var selectedHostId by remember(initialHostId, prefill) {
        mutableStateOf(initialHostId ?: onlineHosts.firstOrNull()?.id ?: appState.hosts.firstOrNull()?.id)
    }
    val host = if (selectedHostId == null) onlineHosts.firstOrNull() else selectedHostId?.let(app::hostById)
    LaunchedEffect(host?.id) {
        if (selectedHostId == null) selectedHostId = host?.id
    }
    val hostState = host?.let { target ->
        allHostPairs.firstOrNull { it.first.id == target.id }?.second
            ?: key(target.id, target.state) { target.state.collectAsState().value }
    }

    LaunchedEffect(host?.id, host?.isOnline) {
        if (host != null && host.isOnline) {
            host.refreshAgentOptions()
            host.refreshBotTargets()
            host.refreshSshServers()
        }
    }

    var avatar by remember(prefill) { mutableStateOf(prefill?.avatar ?: BotAvatar.DEFAULT) }
    var name by remember(prefill) { mutableStateOf(prefill?.name.orEmpty()) }
    var handle by remember(prefill) { mutableStateOf(prefill?.handle.orEmpty()) }
    var description by remember(prefill) { mutableStateOf(prefill?.description.orEmpty()) }
    var roleMarkdown by remember(prefill) { mutableStateOf(prefill?.roleMarkdown.orEmpty()) }
    val source = prefill.takeIf { initialHostId == host?.id }
    var grants by remember(host?.id, source) { mutableStateOf(source?.grants.orEmpty()) }
    var limits by remember { mutableStateOf(BotLimits.STANDARD) }
    var defaultChatLevel by remember(prefill) { mutableStateOf(prefill?.defaultChatLevel ?: BotGrantLevel.COMMANDS) }

    val availableAgents = remember(hostState?.agents) {
        val raw = hostState?.agents.orEmpty()
        val listed = raw.menuAgents()
        if (listed.isNotEmpty()) listed else raw
    }
    var agentId by remember(host?.id, source, availableAgents.isEmpty()) {
        mutableStateOf(
            source?.agentId?.takeIf { it.isNotBlank() }
                ?: availableAgents.firstOrNull()?.id
                ?: "claude-code",
        )
    }
    var model by remember(host?.id, source) { mutableStateOf(source?.model.orEmpty()) }
    var effort by remember(host?.id, source) { mutableStateOf(source?.effort.orEmpty()) }

    var examplesMenuOpen by remember { mutableStateOf(false) }
    var pendingExample by remember(host?.id) { mutableStateOf<BotExampleSpec?>(null) }
    var hostMenuOpen by remember { mutableStateOf(false) }
    var agentMenuOpen by remember { mutableStateOf(false) }
    var modelMenuOpen by remember { mutableStateOf(false) }
    var levelMenuOpen by remember { mutableStateOf(false) }
    var avatarPickerOpen by remember { mutableStateOf(false) }
    var addResourceOpen by remember(host?.id) { mutableStateOf(false) }
    var creating by remember { mutableStateOf(false) }
    var error by remember { mutableStateOf<String?>(null) }

    fun applyExample(spec: BotExampleSpec) {
        avatar = spec.avatar
        name = BotV2Labels.exampleTitle(spec)
        handle = spec.defaultHandle
        description = BotV2Labels.exampleSubtitle(spec)
        roleMarkdown = BotV2Labels.exampleRoleMarkdown(spec)
        defaultChatLevel = spec.defaultChatLevel
        limits = spec.limits
    }

    val agentEntry = remember(hostState?.agentOptions, agentId) {
        hostState?.agentOptions?.firstOrNull { it.agentId == agentId }
    }
    val modelChoices = remember(hostState?.agentOptions, hostState?.providers, hostState?.agentProviders, agentId) {
        hostState?.selectableModels(agentId).orEmpty()
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // Top bar with Examples menu
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                Text(
                    text = KettuStrings.t("New Bot"),
                    style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                Box {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(10.dp))
                            .background(colors.subtle)
                            .clickable { examplesMenuOpen = true }
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Sparkles, size = 14.dp, tint = colors.control)
                        Text(
                            text = KettuStrings.t("Examples"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                    }
                    DropdownMenu(
                        expanded = examplesMenuOpen,
                        onDismissRequest = { examplesMenuOpen = false },
                        containerColor = colors.raised,
                    ) {
                        BotExampleSpec.ALL.forEach { spec ->
                            DropdownMenuItem(
                                text = {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                                    ) {
                                        BotAvatarView(
                                            avatar = spec.avatar,
                                            name = BotV2Labels.exampleTitle(spec),
                                            size = 28.dp,
                                        )
                                        Column {
                                            Text(
                                                text = BotV2Labels.exampleTitle(spec),
                                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                                color = colors.ink,
                                            )
                                            Text(
                                                text = "@${spec.defaultHandle}",
                                                style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                                                color = colors.ink3,
                                            )
                                        }
                                    }
                                },
                                onClick = {
                                    examplesMenuOpen = false
                                    if (name.isNotBlank() || description.isNotBlank() || handle.isNotBlank() || roleMarkdown.isNotBlank()) {
                                        pendingExample = spec
                                    } else {
                                        applyExample(spec)
                                    }
                                },
                            )
                        }
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Identity header (Avatar + Name + Handle + Summary)
            item(key = "newbot_identity") {
                BotFormSectionCard(title = KettuStrings.t("Identity")) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(12.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(16.dp))
                                    .clickable { avatarPickerOpen = true },
                            ) {
                                BotAvatarView(
                                    avatar = avatar,
                                    name = name.ifBlank { "B" },
                                    size = 58.dp,
                                )
                            }
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                BotInlineField(
                                    value = name,
                                    onValueChange = { name = it.take(48) },
                                    placeholder = KettuStrings.t("Bot name"),
                                )
                                BotInlineField(
                                    value = handle,
                                    onValueChange = { raw ->
                                        handle = raw.lowercase().filter { it.isLetterOrDigit() || it == '-' || it == '_' }.take(24)
                                    },
                                    placeholder = "@handle",
                                    mono = true,
                                )
                            }
                        }
                        BotInlineField(
                            value = description,
                            onValueChange = { description = it.take(200) },
                            placeholder = KettuStrings.t("Short description (optional)"),
                        )
                    }
                }
            }

            if (appState.hosts.size > 1 || host == null) {
                item(key = "newbot_host") {
                    BotFormSectionCard(title = KettuStrings.t("Home computer")) {
                        Box {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = !creating && prefill?.changeSessionId.isNullOrBlank()) { hostMenuOpen = true }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                HostSystemIcon(
                                    system = hostState?.platform ?: "darwin",
                                    size = 17.dp,
                                    tint = colors.ink2,
                                )
                                Text(
                                    text = hostState?.name ?: KettuStrings.t("Choose a computer"),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                            }
                            DropdownMenu(
                                expanded = hostMenuOpen,
                                onDismissRequest = { hostMenuOpen = false },
                                containerColor = colors.raised,
                            ) {
                                onlineHostPairs.forEach { (candidate, st) ->
                                    DropdownMenuItem(
                                        text = { Text(st.name, style = KettuType.facts, color = colors.ink) },
                                        trailingIcon = if (candidate.id == host?.id) {
                                            { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                        } else null,
                                        onClick = {
                                            selectedHostId = candidate.id
                                            hostMenuOpen = false
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Agent, Model, Default Chat Level
            item(key = "newbot_engine") {
                BotFormSectionCard(title = KettuStrings.t("Default agent & level")) {
                    // Agent row
                    Box {
                        val agentName = availableAgents.firstOrNull { it.id == agentId }?.name ?: agentId
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = availableAgents.isNotEmpty()) { agentMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            AgentMark(agentId = agentId, size = 18.dp)
                            Text(text = KettuStrings.t("Agent"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            Text(text = agentName, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = agentMenuOpen,
                            onDismissRequest = { agentMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            availableAgents.forEach { a ->
                                DropdownMenuItem(
                                    text = { Text(a.name, style = KettuType.facts, color = colors.ink) },
                                    trailingIcon = if (a.id == agentId) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        agentId = a.id
                                        model = ""
                                        effort = ""
                                        agentMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Model row
                    Box {
                        val modelDisplay = hostState?.modelLabel(agentId, model)
                            ?: ModelLabel(null, model.ifBlank { KettuStrings.t("Agent default") })
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = modelChoices.isNotEmpty()) { modelMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(text = KettuStrings.t("Model"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            ModelWithOrigin(
                                origin = modelDisplay.origin,
                                name = modelDisplay.name,
                                nameStyle = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                quietStyle = KettuType.facts,
                                quietColor = colors.ink3,
                            )
                            if (modelChoices.isNotEmpty()) {
                                KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                            }
                        }
                        DropdownMenu(
                            expanded = modelMenuOpen,
                            onDismissRequest = { modelMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Agent default"), style = KettuType.facts, color = colors.ink) },
                                trailingIcon = if (model.isBlank()) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    model = ""
                                    modelMenuOpen = false
                                },
                            )
                            modelChoices.forEach { ch ->
                                DropdownMenuItem(
                                    text = { ModelMenuText(ch) },
                                    trailingIcon = if (ch.value == model) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        model = ch.value
                                        modelMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Default chat level row
                    Box {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable { levelMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(text = KettuStrings.t("Default chat level"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            BotGrantLevelPill(defaultChatLevel)
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = levelMenuOpen,
                            onDismissRequest = { levelMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            BotGrantLevel.entries.forEach { lvl ->
                                DropdownMenuItem(
                                    text = {
                                        Column {
                                            Text(
                                                text = BotV2Labels.grantLevelLabel(lvl),
                                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                                color = if (lvl == BotGrantLevel.FULL) colors.dangerStrong else colors.ink,
                                            )
                                            Text(
                                                text = BotV2Labels.grantLevelSummary(lvl),
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                            )
                                        }
                                    },
                                    trailingIcon = if (lvl == defaultChatLevel) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        defaultChatLevel = lvl
                                        levelMenuOpen = false
                                    },
                                )
                            }
                        }
                    }
                }
            }

            // Initial resources
            item(key = "newbot_resources") {
                BotFormSectionCard(
                    title = KettuStrings.t("Resources"),
                    headerTrailing = if (host != null && host.isOnline) {
                        {
                            Text(
                                text = KettuStrings.t("+ Add"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.control,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { addResourceOpen = true }
                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                            )
                        }
                    } else null,
                ) {
                    if (grants.isEmpty()) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = host?.isOnline == true) { addResourceOpen = true }
                                .padding(14.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.PlusCircle, size = 17.dp, tint = colors.control)
                            Text(
                                text = KettuStrings.t("Add projects, folders, computers, or SSH servers"),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                        }
                    } else {
                        grants.forEachIndexed { idx, grant ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = BotV2Labels.grantKindIcon(grant), size = 16.dp, tint = colors.ink2)
                                Column(modifier = Modifier.weight(1f)) {
                                    Text(
                                        text = BotV2Labels.grantTitle(grant),
                                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    Text(
                                        text = BotV2Labels.grantSubtitle(grant, hostState?.name),
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                                when (grant) {
                                    is BotGrant.Ssh -> BotSshLevelPill(grant.level)
                                    is BotGrant.Project -> BotGrantLevelPill(grant.level)
                                    is BotGrant.Folder -> BotGrantLevelPill(grant.level)
                                    is BotGrant.Computer -> BotGrantLevelPill(grant.level)
                                    is BotGrant.McpTool -> BotMiniTag(
                                        text = KettuStrings.t("Always allow"),
                                        fg = colors.control,
                                        bg = colors.controlTint,
                                    )
                                }
                                KettuIconView(
                                    icon = KettuIcon.Close,
                                    size = 15.dp,
                                    tint = colors.faint,
                                    modifier = Modifier.clickable {
                                        grants = grants.filterNot { it.id == grant.id }
                                    },
                                )
                            }
                            if (idx < grants.lastIndex) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                        }
                    }
                }
            }

            // ROLE.md editor
            item(key = "newbot_role") {
                BotFormSectionCard(
                    title = KettuStrings.t("Bot instructions"),
                    headerTrailing = {
                        if (host != null) {
                            BotTemplateButton(host, roleMarkdown, host.isOnline && !creating) { title, instructions ->
                                if (name.isBlank() && title.length <= BOT_NAME_MAX_CHARS) name = title
                                roleMarkdown = instructions
                            }
                        }
                    },
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                    ) {
                        if (roleMarkdown.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Instructions, responsibilities, and delivery rules for this Bot…"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = roleMarkdown,
                            onValueChange = { roleMarkdown = it },
                            minLines = 5,
                            maxLines = 14,
                            textStyle = KettuType.code.copy(fontSize = 13.sp, color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                }
            }

            if (roleMarkdown.length > BOT_ROLE_MAX_CHARS) {
                item(key = "newbot_role_limit") {
                    Text(KettuStrings.t("Bot instructions can be up to 20,000 characters."), color = colors.dangerStrong)
                }
            }
            if (!error.isNullOrBlank()) {
                item(key = "newbot_err") {
                    Text(text = error!!, style = KettuType.facts, color = colors.dangerStrong)
                }
            }
        }

        // Bottom Create CTA
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp),
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
        ) {
            Box(modifier = Modifier.padding(horizontal = 16.dp, vertical = 10.dp)) {
                KettuButton(
                    text = if (creating) KettuStrings.t("Creating…") else KettuStrings.t("Create Bot"),
                    style = KettuButtonStyle.Primary,
                    enabled = host != null && host.isOnline && name.trim().isNotEmpty() &&
                        roleMarkdown.length <= BOT_ROLE_MAX_CHARS && !creating,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        val h = host ?: return@KettuButton
                        creating = true
                        error = null
                        scope.launch {
                            val draft = BotDraft(
                                name = name.trim(),
                                handle = handle.trim().takeIf { it.isNotEmpty() },
                                description = description.trim(),
                                avatar = avatar,
                                agentId = agentId,
                                model = model.trim().takeIf { it.isNotEmpty() },
                                effort = effort.trim().takeIf { it.isNotEmpty() },
                                grants = grants,
                                limits = limits,
                                roleMarkdown = roleMarkdown.trim(),
                                chatLevel = defaultChatLevel,
                            )
                            h.createBot(draft)
                                .onSuccess { created ->
                                    if (!prefill?.changeSessionId.isNullOrBlank() && !prefill?.changeRequestId.isNullOrBlank()) {
                                        runCatching {
                                            h.client.answerBotChange(
                                                sessionId = prefill!!.changeSessionId!!,
                                                entryId = prefill.changeRequestId!!,
                                                decision = BotChangeEntry.Decision.CONFIRM,
                                                createdBotId = created.id,
                                            )
                                        }
                                    }
                                    creating = false
                                    onCreated(h.id, created.id)
                                }
                                .onFailure { err ->
                                    creating = false
                                    error = err.message ?: KettuStrings.t("Failed to create Bot")
                                }
                        }
                    },
                )
            }
        }
    }

    pendingExample?.let { example ->
        AlertDialog(
            onDismissRequest = { pendingExample = null },
            title = { Text(KettuStrings.t("Use this example?")) },
            text = { Text(KettuStrings.t("This replaces the Bot’s identity, instructions, limits and chat access.")) },
            dismissButton = {
                TextButton(onClick = { pendingExample = null }) { Text(KettuStrings.t("Cancel")) }
            },
            confirmButton = {
                TextButton(onClick = {
                    applyExample(example)
                    pendingExample = null
                }) { Text(KettuStrings.t("Use example")) }
            },
        )
    }
    if (avatarPickerOpen) {
        BotAvatarPickerSheet(
            initialAvatar = avatar,
            botName = name.ifBlank { "B" },
            onPick = { avatar = it },
            onDismiss = { avatarPickerOpen = false },
        )
    }

    if (addResourceOpen && host != null) {
        BotAddResourceSheet(
            host = host,
            existingGrants = grants,
            onAdd = { added ->
                grants = BotGrant.merging(grants, listOf(added))
                addResourceOpen = false
            },
            onDismiss = { addResourceOpen = false },
        )
    }
}

@Composable
internal fun BotInlineField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    mono: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Box(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(horizontal = 11.dp, vertical = 9.dp),
    ) {
        if (value.isEmpty()) {
            Text(
                text = placeholder,
                style = if (mono) KettuType.code.copy(fontSize = 13.sp) else KettuType.facts,
                color = colors.faint,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            singleLine = true,
            textStyle = (if (mono) KettuType.code.copy(fontSize = 13.sp) else KettuType.facts).copy(color = colors.ink),
            cursorBrush = SolidColor(colors.control),
            modifier = Modifier.fillMaxWidth(),
        )
    }
}
