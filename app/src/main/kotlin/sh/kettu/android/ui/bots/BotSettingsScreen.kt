package cn.sparkon.tutti.ui.bots

import androidx.activity.compose.rememberLauncherForActivityResult
import androidx.activity.result.contract.ActivityResultContracts
import androidx.compose.foundation.BorderStroke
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
import androidx.compose.foundation.layout.statusBarsPadding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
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
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.hosts.MemoryEditorSheet
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.client.memoryEntries
import sh.kettu.kit.client.routines
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotChannelMode
import sh.kettu.kit.model.BotCheckFolderResult
import sh.kettu.kit.model.BotCollab
import sh.kettu.kit.model.BotExportResult
import sh.kettu.kit.model.BotGrant
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHandoffStatus
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotNotify
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotSshGrantLevel
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWebhookSecretResult
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ManagedSshServer
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.menuAgents
import java.util.Locale

private val DELIVERY_SECTION_REGEX = Regex("(?im)^#{1,3}\\s*(delivery|交付|交付规则)")

/**
 * 4-tab Bot v3 instant-save settings screen matching iOS `BotSettingsView.swift` & Desktop:
 * 1. Brain (Identity + avatar picker, Default engine & chatLevel, ROLE.md, Bot memory summary & proposals)
 * 2. Access (Pending grantAsks, Projects/Folders/Computers, Managed SSH, MCP Tool Grants, Workspace entry)
 * 3. Triggers (Private mode linkage, You, Chat channels, Webhooks with auth mode badge, Routines, Privacy & Collab)
 * 4. System (Notifications, Optional limits, Move home computer, Pause, Reset default chat, Export .zip, Delete)
 */
@Composable
fun BotSettingsScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    initialTab: BotSettingsTab = BotSettingsTab.Brain,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
    onDeleted: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    var selectedTab by rememberSaveable(host.id, botId, initialTab) { mutableStateOf(initialTab) }
    var spaceSummary by remember(host.id, botId) { mutableStateOf<BotSpaceList?>(null) }
    var botRoutines by remember(host.id, botId) { mutableStateOf<List<Routine>>(emptyList()) }
    var memoryEntries by remember(host.id, botId) { mutableStateOf<List<MemoryEntry>>(emptyList()) }

    fun reloadMemories() {
        if (!isOnline) return
        scope.launch {
            host.refreshBotMemoryProposals(botId)
            runCatching { host.client.memoryEntries(MemoryScope.Bot(botId)) }
                .onSuccess { memoryEntries = it }
            host.refreshBot(botId)
        }
    }

    LaunchedEffect(host.id, botId, isOnline) {
        if (isOnline) {
            host.refreshBot(botId)
            host.refreshBotTargets(botId)
            host.refreshSshServers()
            host.refreshBotChannels()
            host.refreshBotMemoryProposals(botId)
            if (hostState.agentOptions.isEmpty()) {
                host.refreshAgentOptions()
            }
            host.botSpaceList(botId).onSuccess { spaceSummary = it }
            runCatching { host.client.routines() }
                .onSuccess { list -> botRoutines = list.routines.filter { it.botId == botId } }
            runCatching { host.client.memoryEntries(MemoryScope.Bot(botId)) }
                .onSuccess { memoryEntries = it }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // Top bar + 4 Bot v3 segmented tabs
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .statusBarsPadding(),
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
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Bot settings"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    if (bot != null) {
                        Text(
                            text = "${bot.name} · ${hostState.name}",
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            KettuSegmentedControl(
                options = BotSettingsTab.entries.map { it to it.localizedTitle() },
                selected = selectedTab,
                onSelect = { selectedTab = it },
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 8.dp),
            )
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        if (bot == null) {
            BotDetailEmptyStage(
                icon = KettuIcon.Bot,
                title = KettuStrings.t("Bot not found"),
            )
            return
        }

        fun instantUpdate(changes: BotChanges, successToast: String? = null) {
            if (!isOnline) return
            scope.launch {
                host.updateBot(bot.id, changes)
                    .onSuccess { if (successToast != null) app.showToast(successToast) }
                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Save failed")) }
            }
        }

        when (selectedTab) {
            BotSettingsTab.Brain -> BotSettingsBrainTab(
                app = app,
                host = host,
                hostState = hostState,
                bot = bot,
                memoryEntries = memoryEntries,
                memoryProposals = hostState.botMemoryProposals[bot.id].orEmpty(),
                isOnline = isOnline,
                onUpdate = ::instantUpdate,
                onReloadMemories = ::reloadMemories,
                onNavigate = onNavigate,
            )

            BotSettingsTab.Access -> BotSettingsAccessTab(
                host = host,
                hostState = hostState,
                bot = bot,
                spaceSummary = spaceSummary,
                isOnline = isOnline,
                onUpdateGrants = { nextGrants, toast ->
                    instantUpdate(BotChanges(grants = nextGrants), toast)
                },
                onNavigate = onNavigate,
            )

            BotSettingsTab.Triggers -> BotSettingsTriggersTab(
                app = app,
                host = host,
                hostState = hostState,
                bot = bot,
                botRoutines = botRoutines,
                isOnline = isOnline,
                onUpdateCollab = { next -> instantUpdate(BotChanges(collab = next)) },
                onNavigate = onNavigate,
            )

            BotSettingsTab.System -> BotSettingsSystemTab(
                app = app,
                host = host,
                hostState = hostState,
                bot = bot,
                isOnline = isOnline,
                onUpdate = ::instantUpdate,
                onDeleted = onDeleted,
            )
        }
    }
}

// ============================================================================
// Tab 1: Brain (Identity, Default Engine & Chat Level, ROLE.md, Bot Memory)
// ============================================================================

@Composable
private fun BotSettingsBrainTab(
    app: AppModel,
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    memoryEntries: List<MemoryEntry>,
    memoryProposals: List<BotMemoryProposal>,
    isOnline: Boolean,
    onUpdate: (BotChanges, String?) -> Unit,
    onReloadMemories: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var name by remember(bot.id, bot.name) { mutableStateOf(bot.name) }
    var handle by remember(bot.id, bot.handle) { mutableStateOf(bot.handle) }
    var description by remember(bot.id, bot.description) { mutableStateOf(bot.description) }
    var roleText by remember(bot.id, bot.roleMarkdown) { mutableStateOf(bot.roleMarkdown) }
    var avatarPickerOpen by remember { mutableStateOf(false) }
    var agentMenuOpen by remember { mutableStateOf(false) }
    var modelMenuOpen by remember { mutableStateOf(false) }
    var effortMenuOpen by remember { mutableStateOf(false) }
    var levelMenuOpen by remember { mutableStateOf(false) }
    var memoryEditorOpen by remember { mutableStateOf(false) }
    var editingMemory by remember { mutableStateOf<MemoryEntry?>(null) }
    var memoryEditorInitialEdit by remember { mutableStateOf(false) }
    var answeringProposalId by remember { mutableStateOf<String?>(null) }

    val identityDirty = name.trim() != bot.name || handle.trim() != bot.handle || description.trim() != bot.description
    val roleDirty = roleText != bot.roleMarkdown
    val hasDeliveryRules = remember(bot.roleMarkdown) { DELIVERY_SECTION_REGEX.containsMatchIn(bot.roleMarkdown) }
    val memoryScope = remember(bot.id) { MemoryScope.Bot(bot.id) }
    val totalMemoryCount = maxOf(bot.memoryCount, memoryEntries.size)

    val availableAgents = remember(hostState.agents) {
        val listed = hostState.agents.menuAgents()
        if (listed.isNotEmpty()) listed else hostState.agents
    }
    val agentEntry = remember(hostState.agentOptions, bot.agentId) {
        hostState.agentOptions.firstOrNull { it.agentId == bot.agentId }
    }
    val modelChoices = remember(agentEntry) {
        agentEntry?.config
            ?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
            ?.choices
            .orEmpty()
    }
    // Respect noLevels: effortOption(effectiveModel) returns null for models without reasoning levels.
    val effectiveModelId = bot.model?.takeIf { it.isNotBlank() }
        ?: (agentEntry?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL }?.value as? sh.kettu.kit.model.ConfigValue.Text)?.value
    val effortOption = remember(agentEntry, effectiveModelId) {
        agentEntry?.effortOption(effectiveModelId)
    }
    val effortChoices = effortOption?.choices.orEmpty()

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // Identity card
        item(key = "brain_identity") {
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
                                .clickable(enabled = isOnline) { avatarPickerOpen = true },
                        ) {
                            BotAvatarView(
                                avatar = bot.avatar,
                                name = bot.name,
                                size = 58.dp,
                                botId = bot.id,
                                host = host,
                                status = bot.effectiveStatus,
                                isPrivate = bot.isPrivate,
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
                        placeholder = KettuStrings.t("Summary"),
                    )
                    if (identityDirty && isOnline) {
                        KettuButton(
                            text = KettuStrings.t("Save identity"),
                            style = KettuButtonStyle.Primary,
                            compact = true,
                            enabled = name.trim().isNotEmpty(),
                            onClick = {
                                onUpdate(
                                    BotChanges(
                                        name = name.trim(),
                                        handle = handle.trim().takeIf { it.isNotEmpty() },
                                        description = description.trim(),
                                    ),
                                    KettuStrings.t("Saved"),
                                )
                            },
                        )
                    }
                }
            }
        }

        // Default engine & persistent default chat level (Desktop #4807)
        item(key = "brain_engine") {
            BotFormSectionCard(
                title = KettuStrings.t("Default engine"),
                footer = KettuStrings.t("Direct chats start at this default permission level; dispatched project work stays within Access."),
            ) {
                // Agent
                Box {
                    val agentName = availableAgents.firstOrNull { it.id == bot.agentId }?.name ?: bot.agentId
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline && availableAgents.isNotEmpty()) { agentMenuOpen = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        AgentMark(agentId = bot.agentId, size = 18.dp)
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
                                trailingIcon = if (a.id == bot.agentId) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    agentMenuOpen = false
                                    onUpdate(BotChanges(agentId = a.id, clearModel = true, clearEffort = true), null)
                                },
                            )
                        }
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                // Model
                Box {
                    val modelLabel = modelChoices.firstOrNull { it.value == bot.model }?.name
                        ?: bot.model?.takeIf { it.isNotBlank() }
                        ?: KettuStrings.t("Agent default")
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline && modelChoices.isNotEmpty()) { modelMenuOpen = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(text = KettuStrings.t("Model"), style = KettuType.facts, color = colors.ink3)
                        Spacer(Modifier.weight(1f))
                        Text(
                            text = modelLabel,
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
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
                            trailingIcon = if (bot.model.isNullOrBlank()) {
                                { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                            } else null,
                            onClick = {
                                modelMenuOpen = false
                                onUpdate(BotChanges(clearModel = true, clearEffort = true), null)
                            },
                        )
                        modelChoices.forEach { ch ->
                            DropdownMenuItem(
                                text = { Text(ch.name, style = KettuType.facts, color = colors.ink) },
                                trailingIcon = if (ch.value == bot.model) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    modelMenuOpen = false
                                    onUpdate(BotChanges(model = ch.value, clearEffort = true), null)
                                },
                            )
                        }
                    }
                }

                // Effort (only when the model supports reasoning levels)
                if (effortChoices.isNotEmpty()) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Box {
                        val effortLabel = effortChoices.firstOrNull { it.value == bot.effort }?.name
                            ?: bot.effort?.takeIf { it.isNotBlank() }
                            ?: KettuStrings.t("Model default")
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = isOnline) { effortMenuOpen = true }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            Text(text = KettuStrings.t("Reasoning effort"), style = KettuType.facts, color = colors.ink3)
                            Spacer(Modifier.weight(1f))
                            Text(text = effortLabel, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                        }
                        DropdownMenu(
                            expanded = effortMenuOpen,
                            onDismissRequest = { effortMenuOpen = false },
                            containerColor = colors.raised,
                        ) {
                            DropdownMenuItem(
                                text = { Text(KettuStrings.t("Model default"), style = KettuType.facts, color = colors.ink) },
                                trailingIcon = if (bot.effort.isNullOrBlank()) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    effortMenuOpen = false
                                    onUpdate(BotChanges(clearEffort = true), null)
                                },
                            )
                            effortChoices.forEach { ch ->
                                DropdownMenuItem(
                                    text = { Text(ch.name, style = KettuType.facts, color = colors.ink) },
                                    trailingIcon = if (ch.value == bot.effort) {
                                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                    } else null,
                                    onClick = {
                                        effortMenuOpen = false
                                        onUpdate(BotChanges(effort = ch.value), null)
                                    },
                                )
                            }
                        }
                    }
                }

                // Default chat level (kept persistent per Desktop #4807)
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Box {
                    val curLevel = bot.chatLevel ?: BotView.DEFAULT_CHAT_LEVEL
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline) { levelMenuOpen = true }
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Text(text = KettuStrings.t("Default chat level"), style = KettuType.facts, color = colors.ink3)
                        Spacer(Modifier.weight(1f))
                        BotGrantLevelPill(curLevel)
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
                                        Text(text = BotV2Labels.grantLevelSummary(lvl), style = KettuType.tag, color = colors.ink3)
                                    }
                                },
                                trailingIcon = if (lvl == curLevel) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    levelMenuOpen = false
                                    onUpdate(BotChanges(chatLevel = lvl), null)
                                },
                            )
                        }
                    }
                }
            }
        }

        // ROLE.md card
        item(key = "brain_role_md") {
            val updatedAt = BotV2Labels.formatRelativeTime(bot.roleChangedAt)
            BotFormSectionCard(
                title = "ROLE.md",
                footer = KettuStrings.tf(
                    "Include a Delivery section if you want %@ to push, open PRs, or merge automatically.",
                    bot.name,
                ),
                headerTrailing = if (hasDeliveryRules || updatedAt.isNotBlank()) {
                    {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            if (hasDeliveryRules) {
                                BotMiniTag(
                                    text = KettuStrings.t("Delivery rules"),
                                    fg = colors.success,
                                    bg = colors.successTint,
                                )
                            }
                            if (updatedAt.isNotBlank()) {
                                Text(KettuStrings.tf("Updated %@", updatedAt), style = KettuType.tag, color = colors.faint)
                            }
                        }
                    }
                } else null,
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Box(modifier = Modifier.fillMaxWidth()) {
                        if (roleText.isEmpty()) {
                            Text(
                                text = KettuStrings.t("Write instructions, boundaries, and delivery preferences…"),
                                style = KettuType.facts,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = roleText,
                            onValueChange = { roleText = it },
                            minLines = 5,
                            maxLines = 16,
                            textStyle = KettuType.code.copy(fontSize = 13.sp, color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (roleDirty && isOnline) {
                        KettuButton(
                            text = KettuStrings.t("Save ROLE.md"),
                            style = KettuButtonStyle.Primary,
                            compact = true,
                            onClick = { onUpdate(BotChanges(roleMarkdown = roleText), KettuStrings.t("ROLE.md saved")) },
                        )
                    }
                }
            }
        }

        // Bot Memory summary & quick management
        item(key = "brain_memory") {
            BotFormSectionCard(
                title = KettuStrings.tf("Bot memory (%lld)", totalMemoryCount.toLong()),
                footer = KettuStrings.tf(
                    "Priority: Project › %@ › Global. Shared across every chat with %@.",
                    bot.name,
                    bot.name,
                ),
                headerTrailing = if (isOnline) {
                    {
                        Text(
                            text = KettuStrings.t("+ Add"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .clickable {
                                    editingMemory = null
                                    memoryEditorInitialEdit = true
                                    memoryEditorOpen = true
                                }
                                .padding(horizontal = 6.dp, vertical = 2.dp),
                        )
                    }
                } else null,
            ) {
                // Pending external memory proposals inline
                if (memoryProposals.isNotEmpty()) {
                    memoryProposals.forEachIndexed { idx, prop ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(colors.attTint.copy(alpha = 0.55f))
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Idea, size = 14.dp, tint = colors.att)
                                Text(
                                    text = prop.title.ifBlank { KettuStrings.t("Memory proposal") },
                                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                            }
                            if (prop.description.isNotBlank()) {
                                Text(
                                    text = prop.description,
                                    style = KettuType.tag,
                                    color = colors.ink2,
                                    maxLines = 2,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                val busy = answeringProposalId == prop.id
                                KettuButton(
                                    text = KettuStrings.t("Remember"),
                                    style = KettuButtonStyle.Primary,
                                    compact = true,
                                    enabled = isOnline && !busy,
                                    onClick = {
                                        answeringProposalId = prop.id
                                        scope.launch {
                                            host.answerBotMemoryProposal(bot.id, prop.sessionId, prop.entryId, remember = true)
                                                .onSuccess { onReloadMemories() }
                                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                            answeringProposalId = null
                                        }
                                    },
                                )
                                KettuButton(
                                    text = KettuStrings.t("Skip"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    enabled = isOnline && !busy,
                                    onClick = {
                                        answeringProposalId = prop.id
                                        scope.launch {
                                            host.answerBotMemoryProposal(bot.id, prop.sessionId, prop.entryId, remember = false)
                                                .onSuccess { onReloadMemories() }
                                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                            answeringProposalId = null
                                        }
                                    },
                                )
                            }
                        }
                        if (idx < memoryProposals.lastIndex || memoryEntries.isNotEmpty()) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }

                if (memoryEntries.isEmpty() && memoryProposals.isEmpty()) {
                    Text(
                        text = KettuStrings.tf("No shared memories yet. Tap + Add to write one for %@.", bot.name),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    memoryEntries.take(5).forEachIndexed { idx, entry ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    editingMemory = entry
                                    memoryEditorInitialEdit = false
                                    memoryEditorOpen = true
                                }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Idea, size = 15.dp, tint = colors.ink3)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = entry.title.ifBlank { entry.id },
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val sub = entry.description.ifBlank { entry.body }.trim()
                                if (sub.isNotEmpty()) {
                                    Text(
                                        text = sub,
                                        style = KettuType.tag,
                                        color = colors.ink3,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                        }
                        if (idx < minOf(memoryEntries.lastIndex, 4)) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }

                // Always offer quick jump to full Bot Memory screen
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Memory)) }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Layers, size = 16.dp, tint = colors.control)
                    Text(
                        text = if (totalMemoryCount > 5) {
                            KettuStrings.tf("View all %lld memories", totalMemoryCount.toLong())
                        } else {
                            KettuStrings.t("View all memories")
                        },
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                }
            }
        }
    }

    if (avatarPickerOpen) {
        BotAvatarPickerSheet(
            initialAvatar = bot.avatar,
            botName = bot.name,
            host = host,
            botId = bot.id,
            onPick = { picked ->
                if (picked !is sh.kettu.kit.model.BotAvatar.Image) {
                    onUpdate(BotChanges(avatar = picked), KettuStrings.t("Avatar updated"))
                } else {
                    app.showToast(KettuStrings.t("Avatar updated"))
                }
            },
            onDismiss = { avatarPickerOpen = false },
        )
    }

    if (memoryEditorOpen) {
        MemoryEditorSheet(
            host = host,
            scope = memoryScope,
            existing = editingMemory,
            initialEditMode = memoryEditorInitialEdit,
            onDismiss = { memoryEditorOpen = false },
            onSaved = {
                memoryEditorOpen = false
                onReloadMemories()
            },
            onDeleted = {
                memoryEditorOpen = false
                onReloadMemories()
            },
            onMovedToGlobal = {
                memoryEditorOpen = false
                onReloadMemories()
            },
        )
    }
}

// ============================================================================
// Tab 2: Access (Pending Grant Asks, Projects/Folders/Computers, SSH, MCP Tools, Workspace)
// ============================================================================

@Composable
private fun BotSettingsAccessTab(
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    spaceSummary: BotSpaceList?,
    isOnline: Boolean,
    onUpdateGrants: (List<BotGrant>, String?) -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    // Always mutate against the full `grants` list so BotGrant.McpTool entries are never dropped.
    val grants = bot.effectiveGrants
    val placeGrants = remember(grants) { grants.filter { it.isPlaceGrant } }
    val sshGrants = remember(grants) { grants.filterIsInstance<BotGrant.Ssh>() }
    val mcpToolGrants = remember(grants) { grants.filterIsInstance<BotGrant.McpTool>() }
    val grantAsks = bot.grantAsks.orEmpty()

    var addOpen by remember { mutableStateOf(false) }
    var pendingFullConfirm by remember { mutableStateOf<BotGrant?>(null) }

    fun applyLevel(grant: BotGrant, level: BotGrantLevel) {
        if (level == BotGrantLevel.FULL && !grant.isFullAccess) {
            pendingFullConfirm = grant
            return
        }
        onUpdateGrants(BotGrant.updating(grants, grant.withLevel(level)), null)
    }

    fun applySshLevel(grant: BotGrant.Ssh, level: BotSshGrantLevel) {
        onUpdateGrants(BotGrant.updating(grants, grant.withSshLevel(level)), null)
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        item(key = "access_add_cta") {
            Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                    color = colors.subtle,
                    border = BorderStroke(0.5.dp, colors.lineSubtle),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                        verticalAlignment = Alignment.Top,
                    ) {
                        KettuIconView(icon = KettuIcon.Shield, size = 16.dp, tint = colors.ink2)
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Two-layer permission boundary"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("Outside channels and webhooks never exceed Commands even if a resource has Full access."),
                                style = KettuType.tag.copy(lineHeight = 16.sp),
                                color = colors.ink3,
                            )
                        }
                    }
                }
                KettuButton(
                    text = KettuStrings.t("Add resource"),
                    icon = KettuIcon.Plus,
                    style = KettuButtonStyle.Primary,
                    enabled = isOnline,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { addOpen = true },
                )
            }
        }

        // Pending access requests (grantAsks)
        if (grantAsks.isNotEmpty()) {
            item(key = "access_grant_asks") {
                BotFormSectionCard(
                    title = KettuStrings.tf("Pending access requests (%lld)", grantAsks.size.toLong()),
                ) {
                    grantAsks.forEachIndexed { idx, ask ->
                        val matchingChat = bot.allChats.firstOrNull { it.sessionId == ask.sessionId }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    if (matchingChat != null) {
                                        onNavigate(AppRoute.BotChat(host.id, bot.id, matchingChat.id))
                                    } else {
                                        onNavigate(AppRoute.Session(SessionRef(host.id, ask.sessionId)))
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(
                                icon = when {
                                    ask.registerProjectOnly -> KettuIcon.FolderAdd
                                    ask.ssh != null -> KettuIcon.Server
                                    else -> KettuIcon.Shield
                                },
                                size = 17.dp,
                                tint = colors.att,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = ask.ssh?.alias
                                        ?: ask.projectName?.takeIf { it.isNotBlank() }
                                        ?: ask.hostName.ifBlank { KettuStrings.t("Resource access") },
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val sub = when {
                                    ask.registerProjectOnly -> KettuStrings.t("Register folder as project")
                                    ask.hostName.isNotBlank() -> ask.hostName
                                    else -> KettuStrings.t("Waiting for your approval")
                                }
                                Text(
                                    text = sub,
                                    style = KettuType.tag,
                                    color = colors.att,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            ask.ssh?.let { ssh ->
                                BotSshLevelPill(ssh.level)
                            } ?: if (!ask.registerProjectOnly) {
                                BotGrantLevelPill(ask.level)
                            } else {
                                BotMiniTag(
                                    text = KettuStrings.t("Project"),
                                    fg = colors.control,
                                    bg = colors.controlTint,
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                        }
                        if (idx < grantAsks.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Projects, folders & computers
        item(key = "access_places") {
            BotFormSectionCard(
                title = KettuStrings.t("Projects & Computers"),
            ) {
                if (placeGrants.isEmpty()) {
                    Text(
                        text = KettuStrings.tf(
                            "No projects or computers granted yet. %@ will ask you in chat before touching anything.",
                            bot.name,
                        ),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    placeGrants.forEachIndexed { idx, grant ->
                        var levelMenuOpen by remember(grant.id) { mutableStateOf(false) }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(
                                icon = BotV2Labels.grantKindIcon(grant),
                                size = 17.dp,
                                tint = if (grant.isFullAccess) colors.dangerStrong else colors.ink2,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = BotV2Labels.grantTitle(grant),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = BotV2Labels.grantSubtitle(grant, hostState.name),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Box {
                                Box(
                                    modifier = Modifier.clickable(enabled = isOnline) { levelMenuOpen = true },
                                ) {
                                    when (grant) {
                                        is BotGrant.Project -> BotGrantLevelPill(grant.level)
                                        is BotGrant.Folder -> BotGrantLevelPill(grant.level)
                                        is BotGrant.Computer -> BotGrantLevelPill(grant.level)
                                        else -> Unit
                                    }
                                }
                                DropdownMenu(
                                    expanded = levelMenuOpen,
                                    onDismissRequest = { levelMenuOpen = false },
                                    containerColor = colors.raised,
                                ) {
                                    BotGrantLevel.entries.forEach { lvl ->
                                        DropdownMenuItem(
                                            text = {
                                                Text(
                                                    text = BotV2Labels.grantLevelLabel(lvl),
                                                    style = KettuType.facts,
                                                    color = if (lvl == BotGrantLevel.FULL) colors.dangerStrong else colors.ink,
                                                )
                                            },
                                            onClick = {
                                                levelMenuOpen = false
                                                applyLevel(grant, lvl)
                                            },
                                        )
                                    }
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                    DropdownMenuItem(
                                        text = { Text(KettuStrings.t("Remove"), style = KettuType.facts, color = colors.dangerStrong) },
                                        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 14.dp, tint = colors.dangerStrong) },
                                        onClick = {
                                            levelMenuOpen = false
                                            onUpdateGrants(BotGrant.removing(grants, grant.id), null)
                                        },
                                    )
                                }
                            }
                        }
                        if (idx < placeGrants.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Managed SSH servers
        item(key = "access_ssh") {
            BotFormSectionCard(title = KettuStrings.t("SSH Servers")) {
                if (sshGrants.isEmpty()) {
                    Text(
                        text = KettuStrings.t("No SSH servers granted."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    sshGrants.forEachIndexed { idx, grant ->
                        var levelMenuOpen by remember(grant.id) { mutableStateOf(false) }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Server, size = 17.dp, tint = colors.ink2)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = BotV2Labels.grantTitle(grant),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = BotV2Labels.grantSubtitle(grant, hostState.name),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Box {
                                Box(modifier = Modifier.clickable(enabled = isOnline) { levelMenuOpen = true }) {
                                    BotSshLevelPill(grant.level)
                                }
                                DropdownMenu(
                                    expanded = levelMenuOpen,
                                    onDismissRequest = { levelMenuOpen = false },
                                    containerColor = colors.raised,
                                ) {
                                    BotSshGrantLevel.entries.forEach { lvl ->
                                        DropdownMenuItem(
                                            text = { Text(BotV2Labels.sshLevelLabel(lvl), style = KettuType.facts, color = colors.ink) },
                                            trailingIcon = if (grant.level == lvl) {
                                                { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                            } else null,
                                            onClick = {
                                                levelMenuOpen = false
                                                applySshLevel(grant, lvl)
                                            },
                                        )
                                    }
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                                    DropdownMenuItem(
                                        text = { Text(KettuStrings.t("Remove"), style = KettuType.facts, color = colors.dangerStrong) },
                                        leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 14.dp, tint = colors.dangerStrong) },
                                        onClick = {
                                            levelMenuOpen = false
                                            onUpdateGrants(BotGrant.removing(grants, grant.id), null)
                                        },
                                    )
                                }
                            }
                        }
                        if (idx < sshGrants.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Bot-scoped MCP tool grants (Kettu#4605 parity)
        item(key = "access_mcp_tools") {
            val title = if (mcpToolGrants.isNotEmpty()) {
                KettuStrings.tf("MCP tool grants (%lld)", mcpToolGrants.size.toLong())
            } else {
                KettuStrings.t("MCP tool grants")
            }
            BotFormSectionCard(
                title = title,
                footer = KettuStrings.t("MCP tools allowed for this Bot run without asking again. Revoke any tool to require confirmation again."),
            ) {
                if (mcpToolGrants.isEmpty()) {
                    Text(
                        text = KettuStrings.t("No MCP tools permanently allowed yet."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    mcpToolGrants.forEachIndexed { idx, grant ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Wrench, size = 16.dp, tint = colors.control)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = grant.displayName,
                                    style = KettuType.rowTitle.copy(fontSize = 14.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val sub = grant.grantedAt?.let { ts ->
                                    val rel = BotV2Labels.formatRelativeTime(ts.toDouble())
                                    if (rel.isNotBlank()) KettuStrings.tf("Allowed %@", rel) else null
                                } ?: KettuStrings.t("Always allowed for this Bot")
                                Text(
                                    text = sub,
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            Text(
                                text = KettuStrings.t("Revoke (MCP grant)"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = if (isOnline) colors.dangerStrong else colors.disabled,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .background(if (isOnline) colors.dangerTint else colors.subtle)
                                    .clickable(enabled = isOnline) {
                                        onUpdateGrants(
                                            BotGrant.removing(grants, grant.id),
                                            KettuStrings.t("MCP tool grant revoked"),
                                        )
                                    }
                                    .padding(horizontal = 9.dp, vertical = 4.dp),
                            )
                        }
                        if (idx < mcpToolGrants.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Workspace quick entry
        item(key = "access_workspace") {
            BotFormSectionCard(
                title = KettuStrings.t("Workspace"),
                footer = KettuStrings.t("Chats run inside this folder without extra project grants."),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Space)) }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Folder, size = 18.dp, tint = colors.folder)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.tf("%@’s workspace", bot.name),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val sub = if (spaceSummary != null && spaceSummary.totalFileCount > 0) {
                            KettuStrings.tf(
                                "%lld items · %@",
                                spaceSummary.totalFileCount.toLong(),
                                BotV2Labels.formatBytes(spaceSummary.totalBytes),
                            )
                        } else {
                            KettuStrings.t("Notes, files you send, and temporary files")
                        }
                        Text(
                            text = sub,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                }
            }
        }
    }

    if (addOpen) {
        BotAddResourceSheet(
            host = host,
            existingGrants = grants,
            onAdd = { added ->
                addOpen = false
                if (added.isFullAccess) {
                    pendingFullConfirm = added
                } else {
                    onUpdateGrants(BotGrant.merging(grants, listOf(added)), null)
                }
            },
            onDismiss = { addOpen = false },
        )
    }

    pendingFullConfirm?.let { target ->
        AlertDialog(
            onDismissRequest = { pendingFullConfirm = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Grant Full access?"), style = KettuType.navTitle, color = colors.dangerStrong) },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "%@ will be able to edit files and run commands in “%@” without asking for confirmation each step.",
                        bot.name,
                        BotV2Labels.grantTitle(target),
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { pendingFullConfirm = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val g = target.withLevel(BotGrantLevel.FULL)
                        pendingFullConfirm = null
                        onUpdateGrants(BotGrant.merging(grants, listOf(g)), null)
                    },
                ) {
                    Text(KettuStrings.t("Grant Full access"), color = colors.dangerStrong)
                }
            },
        )
    }
}

// ============================================================================
// Tab 3: Triggers (Private linkage, You, Chat Channels, Webhooks, Routines, Privacy & Collab)
// ============================================================================

@Composable
private fun BotSettingsTriggersTab(
    app: AppModel,
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    botRoutines: List<Routine>,
    isOnline: Boolean,
    onUpdateCollab: (BotCollab) -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val isZh = KettuStrings.isChinese()
    val locale = if (isZh) "zh-CN" else "en"
    val scheduleLocale = if (isZh) Locale.SIMPLIFIED_CHINESE else Locale.ENGLISH

    val collab = bot.collab ?: BotCollab.STANDARD
    val isPrivate = collab.isPrivate
    val otherBots = remember(hostState.bots, bot.id) { hostState.bots.filter { it.id != bot.id } }
    val recentHandoffs = bot.handoffs.orEmpty()
    val channels = hostState.botChannels
    val webhooks = bot.webhooks.orEmpty()

    var newWebhookOpen by remember { mutableStateOf(false) }
    var secretResult by remember { mutableStateOf<BotWebhookSecretResult?>(null) }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // Private mode live banner
        if (isPrivate) {
            item(key = "triggers_private_banner") {
                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                    color = colors.attTint,
                    border = BorderStroke(0.5.dp, colors.attRing),
                ) {
                    Row(
                        modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Lock, size = 16.dp, tint = colors.att)
                        Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = KettuStrings.t("Private mode is on"),
                                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.ink,
                            )
                            Text(
                                text = KettuStrings.t("External chat channels, webhooks, and handoffs from other Bots are paused."),
                                style = KettuType.tag.copy(lineHeight = 16.sp),
                                color = colors.ink2,
                            )
                        }
                    }
                }
            }
        }

        // You (direct chats)
        item(key = "triggers_you") {
            BotFormSectionCard(title = KettuStrings.t("You")) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Chat, size = 17.dp, tint = colors.control)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.t("Bot page & mobile"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("Default chat and any extra chats you open"),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    BotMiniTag(
                        text = KettuStrings.t("Always on"),
                        fg = colors.success,
                        bg = colors.successTint,
                    )
                }
            }
        }

        // Installed chat channels
        item(key = "triggers_channels") {
            BotFormSectionCard(
                title = KettuStrings.t("Chat channels"),
                headerTrailing = if (isPrivate) {
                    {
                        BotMiniTag(
                            text = KettuStrings.t("Paused by Private"),
                            fg = colors.att,
                            bg = colors.attTint,
                        )
                    }
                } else null,
                modifier = Modifier.alpha(if (isPrivate) 0.6f else 1f),
            ) {
                if (channels.isEmpty()) {
                    Text(
                        text = KettuStrings.t("No channel plugins installed on this computer. Install Telegram, Discord, Slack, or Feishu from Marketplace."),
                        style = KettuType.facts,
                        color = colors.ink3,
                        modifier = Modifier.padding(14.dp),
                    )
                } else {
                    channels.forEachIndexed { idx, ch ->
                        val conn = ch.connection(bot.id)
                        val binding = bot.binding(ch.channelKey)
                        val connected = if (ch.effectiveMode == BotChannelMode.CONNECTIONS) {
                            conn?.active == true
                        } else {
                            binding?.enabled == true
                        }
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    onNavigate(AppRoute.BotChannelEntry(host.id, bot.id, ch.channelKey))
                                }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            BotPluginIconTile(label = ch.displayShortLabel, size = 34.dp)
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = ch.localizedTitle(locale),
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                val sub = when {
                                    conn?.conflict == true -> KettuStrings.t("Credential conflict")
                                    conn?.identity != null -> conn.identity!!.label
                                    connected -> KettuStrings.t("Connected")
                                    else -> KettuStrings.t("Not connected")
                                }
                                Text(
                                    text = sub,
                                    style = KettuType.tag,
                                    color = if (conn?.conflict == true) colors.dangerStrong else colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                            if (connected) {
                                Box(
                                    modifier = Modifier
                                        .size(8.dp)
                                        .clip(CircleShape)
                                        .background(colors.success),
                                )
                            }
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                        }
                        if (idx < channels.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Webhooks (with auth mode badge parity for Kettu#4808)
        item(key = "triggers_webhooks") {
            BotFormSectionCard(
                title = KettuStrings.tf("Webhooks (%lld)", webhooks.size.toLong()),
                footer = if (isPrivate) {
                    KettuStrings.t("Turn off Private Bot below to accept webhooks again.")
                } else null,
                headerTrailing = when {
                    isPrivate -> {
                        {
                            BotMiniTag(
                                text = KettuStrings.t("Paused by Private"),
                                fg = colors.att,
                                bg = colors.attTint,
                            )
                        }
                    }
                    isOnline -> {
                        {
                            Text(
                                text = KettuStrings.t("+ New"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.control,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { newWebhookOpen = true }
                                    .padding(horizontal = 6.dp, vertical = 2.dp),
                            )
                        }
                    }
                    else -> null
                },
                modifier = Modifier.alpha(if (isPrivate) 0.6f else 1f),
            ) {
                if (webhooks.isEmpty()) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline && !isPrivate) { newWebhookOpen = true }
                            .padding(14.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.PlusCircle, size = 17.dp, tint = colors.control)
                        Text(
                            text = KettuStrings.t("Create a webhook trigger (CI, GitHub, alerts)"),
                            style = KettuType.facts,
                            color = colors.ink2,
                        )
                    }
                } else {
                    webhooks.forEachIndexed { idx, wh ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable {
                                    onNavigate(AppRoute.BotWebhookDetail(host.id, bot.id, wh.id))
                                }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(
                                icon = KettuIcon.Bolt,
                                size = 17.dp,
                                tint = if (wh.enabled) colors.control else colors.ink3,
                            )
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = wh.name.ifBlank { wh.id },
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = if (wh.enabled) KettuStrings.t("Enabled (status)") else KettuStrings.t("Disabled"),
                                    style = KettuType.tag,
                                    color = if (wh.enabled) colors.success else colors.ink3,
                                )
                            }
                            BotWebhookAuthModePill(wh.authMode)
                            BotGrantLevelPill(wh.maxLevel)
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                        }
                        if (idx < webhooks.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Scheduled Routines bound to this Bot
        item(key = "triggers_routines") {
            BotFormSectionCard(
                title = if (botRoutines.isNotEmpty()) {
                    KettuStrings.tf("Routines (%lld)", botRoutines.size.toLong())
                } else {
                    KettuStrings.t("Routines")
                },
            ) {
                botRoutines.forEach { routine ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { onNavigate(AppRoute.RoutineDetail(host.id, routine.id)) }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(
                            icon = KettuIcon.Routines,
                            size = 16.dp,
                            tint = if (routine.enabled) colors.control else colors.ink3,
                        )
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = routine.name.ifBlank { routine.id },
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = routine.schedule.describe(scheduleLocale),
                                style = KettuType.tag,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                        if (!routine.enabled) {
                            BotMiniTag(
                                text = KettuStrings.t("Paused"),
                                fg = colors.ink3,
                                bg = colors.subtle,
                            )
                        }
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                }

                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onNavigate(AppRoute.Routines(host.id)) }
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Routines, size = 16.dp, tint = colors.control)
                    Text(
                        text = KettuStrings.t("Manage Routines"),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                }
            }
        }

        // Privacy & Bot collaboration
        item(key = "triggers_collab") {
            BotFormSectionCard(
                title = KettuStrings.t("Privacy & Bot collaboration"),
                footer = KettuStrings.t("Private Bots stay hidden from other Bots and only accept private owner chats (no groups or webhooks)."),
            ) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(text = KettuStrings.t("Private Bot"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink)
                        Text(text = KettuStrings.t("Hidden from other Bots and outside group chats."), style = KettuType.tag, color = colors.ink3)
                    }
                    KettuSwitch(
                        checked = collab.isPrivate,
                        enabled = isOnline,
                        onCheckedChange = { priv -> onUpdateCollab(collab.copy(isPrivate = priv)) },
                    )
                }
                if (!collab.isPrivate) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(text = KettuStrings.t("Accept handoffs"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink)
                            Text(text = KettuStrings.t("Allow other Bots on this computer to delegate work here."), style = KettuType.tag, color = colors.ink3)
                        }
                        KettuSwitch(
                            checked = collab.acceptHandoffs,
                            enabled = isOnline,
                            onCheckedChange = { onUpdateCollab(collab.copy(acceptHandoffs = it)) },
                        )
                    }
                }
            }
        }

        // Handoff exceptions (shown when Private Bot is enabled, matching iOS & Desktop)
        if (collab.isPrivate && otherBots.isNotEmpty()) {
            item(key = "triggers_collab_exceptions") {
                BotFormSectionCard(
                    title = KettuStrings.t("Handoff exceptions"),
                    footer = KettuStrings.tf("Bots selected here may still hand work to %@ when you ask them directly.", bot.name),
                ) {
                    otherBots.forEachIndexed { idx, other ->
                        val isException = other.id in collab.exceptions
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = isOnline) {
                                    val next = if (isException) {
                                        collab.exceptions - other.id
                                    } else {
                                        collab.exceptions + other.id
                                    }
                                    onUpdateCollab(collab.copy(exceptions = next))
                                }
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            BotAvatarView(avatar = other.avatar, name = other.name, size = 28.dp, botId = other.id, host = host)
                            Text(
                                text = other.name,
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            if (isException) {
                                KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.control)
                            }
                        }
                        if (idx < otherBots.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }

        // Recent handoffs
        if (recentHandoffs.isNotEmpty()) {
            item(key = "triggers_collab_recent") {
                BotFormSectionCard(title = KettuStrings.t("Recent handoffs")) {
                    recentHandoffs.take(10).forEachIndexed { idx, ho ->
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                Text(
                                    text = ho.title.ifBlank { KettuStrings.t("Handoff") },
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                Text(
                                    text = BotV2Labels.formatRelativeTime(ho.createdAt),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                )
                            }
                            BotMiniTag(
                                text = when (ho.status) {
                                    BotHandoffStatus.RUNNING -> KettuStrings.t("Running")
                                    BotHandoffStatus.COMPLETED -> KettuStrings.t("Done")
                                    BotHandoffStatus.FAILED -> KettuStrings.t("Failed")
                                },
                                fg = when (ho.status) {
                                    BotHandoffStatus.RUNNING -> colors.fox
                                    BotHandoffStatus.COMPLETED -> colors.success
                                    BotHandoffStatus.FAILED -> colors.dangerStrong
                                },
                                bg = when (ho.status) {
                                    BotHandoffStatus.RUNNING -> colors.controlTint
                                    BotHandoffStatus.COMPLETED -> colors.successTint
                                    BotHandoffStatus.FAILED -> colors.dangerTint
                                },
                            )
                        }
                        if (idx < minOf(recentHandoffs.lastIndex, 9)) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }
    }

    if (newWebhookOpen) {
        BotNewWebhookSheet(
            host = host,
            bot = bot,
            onCreated = { secret ->
                newWebhookOpen = false
                secretResult = secret
            },
            onDismiss = { newWebhookOpen = false },
        )
    }

    secretResult?.let { secret ->
        BotWebhookSecretSheet(
            result = secret,
            onCopied = { app.showToast(KettuStrings.t("Copied")) },
            onDismiss = { secretResult = null },
        )
    }
}

// ============================================================================
// Tab 4: System (Notify, Limits, Move Home, Reset Main, Pause, Export, Delete)
// ============================================================================

@Composable
private fun BotSettingsSystemTab(
    app: AppModel,
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    isOnline: Boolean,
    onUpdate: (BotChanges, String?) -> Unit,
    onDeleted: () -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val appState by app.state.collectAsState()

    val notify = bot.notify ?: BotNotify.STANDARD
    val limits = bot.limits
    val otherOnlineHosts = appState.hosts.mapNotNull { target ->
        if (target.id == host.id) return@mapNotNull null
        val state by target.state.collectAsState()
        if (state.effectiveLinkVisual() == HostLinkVisual.Online) target to state.name else null
    }

    var moveMenuOpen by remember { mutableStateOf(false) }
    var confirmResetMain by remember { mutableStateOf(false) }
    var showDeleteSheet by remember { mutableStateOf(false) }
    var exporting by remember { mutableStateOf(false) }
    var pendingExport by remember { mutableStateOf<BotExportResult?>(null) }

    val saveLauncher = rememberLauncherForActivityResult(
        contract = ActivityResultContracts.CreateDocument("application/zip"),
    ) { uri ->
        val payload = pendingExport
        pendingExport = null
        if (payload == null || uri == null) {
            exporting = false
            return@rememberLauncherForActivityResult
        }
        scope.launch {
            runCatching {
                withContext(Dispatchers.IO) {
                    context.contentResolver.openOutputStream(uri)?.use { it.write(payload.bytes) }
                        ?: error("Cannot open output stream")
                }
            }.onSuccess {
                app.showToast(KettuStrings.t("Backup exported"))
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Couldn't save it"))
            }
            exporting = false
        }
    }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(14.dp),
    ) {
        // Notifications
        item(key = "adv_notify") {
            BotFormSectionCard(title = KettuStrings.t("Notifications")) {
                BotSwitchRow(
                    title = KettuStrings.t("Needs your approval"),
                    checked = notify.waiting,
                    enabled = isOnline,
                    onCheckedChange = { onUpdate(BotChanges(notify = notify.copy(waiting = it)), null) },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                BotSwitchRow(
                    title = KettuStrings.t("Task finished"),
                    checked = notify.done,
                    enabled = isOnline,
                    onCheckedChange = { onUpdate(BotChanges(notify = notify.copy(done = it)), null) },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                BotSwitchRow(
                    title = KettuStrings.t("Task failed"),
                    checked = notify.failed,
                    enabled = isOnline,
                    onCheckedChange = { onUpdate(BotChanges(notify = notify.copy(failed = it)), null) },
                )
            }
        }

        // 可选防跑飞限额（默认四项全部无限制，点击可按需切换上限或恢复无限制）
        item(key = "adv_limits") {
            BotFormSectionCard(title = KettuStrings.t("Optional limits")) {
                BotOptionalLimitRow(
                    title = KettuStrings.t("At the same time"),
                    hint = KettuStrings.t("Unlimited by default; set a cap to queue extra jobs first come, first served"),
                    value = limits.maxConcurrent,
                    choices = botLimitChoicesWithCurrent(BOT_CONCURRENT_CHOICES, limits.maxConcurrent),
                    formatValue = { count ->
                        if (count == null) {
                            KettuStrings.t("Unlimited")
                        } else {
                            KettuStrings.tf("^[%lld session](inflect: true)", count.toLong())
                        }
                    },
                    enabled = isOnline,
                    onChange = { onUpdate(BotChanges(limits = limits.copy(maxConcurrent = it)), null) },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                BotOptionalLimitRow(
                    title = KettuStrings.t("A day at most"),
                    hint = KettuStrings.t("Unlimited by default; caps unattended triggers only (your direct chats are never blocked)"),
                    value = limits.maxDaily,
                    choices = botLimitChoicesWithCurrent(BOT_DAILY_CHOICES, limits.maxDaily),
                    formatValue = { count ->
                        if (count == null) {
                            KettuStrings.t("Unlimited")
                        } else {
                            KettuStrings.tf("^[%lld session](inflect: true)", count.toLong())
                        }
                    },
                    enabled = isOnline,
                    onChange = { onUpdate(BotChanges(limits = limits.copy(maxDaily = it)), null) },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                BotOptionalLimitRow(
                    title = KettuStrings.t("Time limit for triggered sessions"),
                    hint = KettuStrings.t("Unlimited by default; counts working time only, not time waiting for you or a computer"),
                    value = limits.timeLimitMinutes,
                    choices = botLimitChoicesWithCurrent(Routine.TIME_LIMITS, limits.timeLimitMinutes),
                    formatValue = { minutes ->
                        if (minutes == null) {
                            KettuStrings.t("Unlimited")
                        } else {
                            formatBotTimeLimitMinutes(minutes)
                        }
                    },
                    enabled = isOnline,
                    onChange = { onUpdate(BotChanges(limits = limits.copy(timeLimitMinutes = it)), null) },
                )
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                BotOptionalLimitRow(
                    title = KettuStrings.t("Unattended back-and-forth"),
                    hint = KettuStrings.t("Unlimited by default; pauses unattended report wakeups after this many rounds"),
                    value = limits.maxUnattendedRounds,
                    choices = botLimitChoicesWithCurrent(BOT_UNATTENDED_ROUND_CHOICES, limits.maxUnattendedRounds),
                    formatValue = { rounds ->
                        if (rounds == null) {
                            KettuStrings.t("Unlimited")
                        } else {
                            KettuStrings.tf("^[%lld round](inflect: true)", rounds.toLong())
                        }
                    },
                    enabled = isOnline,
                    onChange = { onUpdate(BotChanges(limits = limits.copy(maxUnattendedRounds = it)), null) },
                )
            }
        }

        // Home computer + move home
        item(key = "adv_home") {
            BotFormSectionCard(title = KettuStrings.t("Home computer")) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    HostSystemIcon(system = hostState.platform, size = 18.dp, tint = colors.ink2)
                    Text(
                        text = hostState.name,
                        style = KettuType.rowTitle.copy(fontSize = 15.sp),
                        color = colors.ink,
                        modifier = Modifier.weight(1f),
                    )
                    if (otherOnlineHosts.isNotEmpty() && isOnline) {
                        Box {
                            Text(
                                text = KettuStrings.t("Move…"),
                                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                color = colors.control,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(7.dp))
                                    .clickable { moveMenuOpen = true }
                                    .padding(horizontal = 8.dp, vertical = 4.dp),
                            )
                            DropdownMenu(
                                expanded = moveMenuOpen,
                                onDismissRequest = { moveMenuOpen = false },
                                containerColor = colors.raised,
                            ) {
                                otherOnlineHosts.forEach { (target, targetName) ->
                                    DropdownMenuItem(
                                        text = { Text(targetName, style = KettuType.facts, color = colors.ink) },
                                        onClick = {
                                            moveMenuOpen = false
                                            scope.launch {
                                                host.moveBotHome(bot.id, target.id)
                                                    .onSuccess {
                                                        app.showToast(KettuStrings.tf("Moved to %@", targetName))
                                                        onDeleted()
                                                    }
                                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Move failed")) }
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

        // Actions: Pause, Reset main, Export .zip, Delete
        item(key = "adv_actions") {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                KettuButton(
                    text = if (bot.paused) KettuStrings.t("Resume Bot") else KettuStrings.t("Pause Bot"),
                    icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                    style = KettuButtonStyle.Subtle,
                    enabled = isOnline,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { host.setBotPaused(bot.id, !bot.paused) },
                )
                KettuButton(
                    text = KettuStrings.t("Reset default conversation"),
                    icon = KettuIcon.Refresh,
                    style = KettuButtonStyle.Subtle,
                    enabled = isOnline,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { confirmResetMain = true },
                )
                KettuButton(
                    text = if (exporting) KettuStrings.t("Exporting…") else KettuStrings.t("Export Bot backup (.zip)"),
                    icon = KettuIcon.Download,
                    style = KettuButtonStyle.Subtle,
                    enabled = isOnline && !exporting,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        exporting = true
                        scope.launch {
                            host.exportBot(bot.id)
                                .onSuccess { res ->
                                    pendingExport = res
                                    runCatching {
                                        saveLauncher.launch(res.fileName.ifBlank { "${bot.handle.ifBlank { bot.id }}.zip" })
                                    }.onFailure {
                                        pendingExport = null
                                        shareBotExportZip(context, res)
                                        exporting = false
                                        app.showToast(KettuStrings.t("Backup ready to share"))
                                    }
                                }
                                .onFailure { err ->
                                    exporting = false
                                    app.showToast(err.message ?: KettuStrings.t("Export failed"))
                                }
                        }
                    },
                )
                KettuButton(
                    text = KettuStrings.t("Delete Bot…"),
                    icon = KettuIcon.Trash,
                    style = KettuButtonStyle.Danger,
                    enabled = isOnline,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = { showDeleteSheet = true },
                )
            }
        }
    }

    if (confirmResetMain) {
        AlertDialog(
            onDismissRequest = { confirmResetMain = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Reset default conversation?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("Starts a fresh default conversation. ROLE.md, memory, space, and previous work sessions stay untouched."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { confirmResetMain = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmResetMain = false
                        scope.launch {
                            host.resetBotMain(bot.id)
                                .onSuccess { app.showToast(KettuStrings.t("Conversation reset")) }
                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Reset failed")) }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Reset"), color = colors.dangerStrong)
                }
            },
        )
    }

    if (showDeleteSheet) {
        BotDeleteSheet(
            bot = bot,
            host = host,
            onDeleted = {
                showDeleteSheet = false
                app.setBotPinned(host.id, bot.id, pinned = false)
                app.showToast(KettuStrings.t("Bot deleted"))
                onDeleted()
            },
            onToast = { app.showToast(it) },
            onDismiss = { showDeleteSheet = false },
        )
    }
}

@Composable
private fun BotSwitchRow(
    title: String,
    checked: Boolean,
    enabled: Boolean,
    onCheckedChange: (Boolean) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = title,
            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
            color = colors.ink,
            modifier = Modifier.weight(1f),
        )
        KettuSwitch(checked = checked, enabled = enabled, onCheckedChange = onCheckedChange)
    }
}

/** 同时运行会话数可选档位（与桌面端保持一致）。 */
internal val BOT_CONCURRENT_CHOICES: List<Int> = listOf(1, 2, 3, 4, 5, 6, 8, 10)

/** 每日无人值守派发上限可选档位（与桌面端保持一致）。 */
internal val BOT_DAILY_CHOICES: List<Int> = listOf(10, 20, 50, 100, 200, 500)

/** 无人值守来回唤醒次数可选档位（与桌面端保持一致）。 */
internal val BOT_UNATTENDED_ROUND_CHOICES: List<Int> = listOf(5, 10, 20, 50)

/**
 * 组合可选限额下拉选项：首项始终为 `null`（无限制），后续为升序去重档位；
 * 若当前值不在默认预设中也会合并保留，防止自定义值在菜单中丢失。
 */
internal fun botLimitChoicesWithCurrent(presets: List<Int>, current: Int?): List<Int?> {
    val numeric = if (current == null || current in presets) {
        presets
    } else {
        (presets + current).sorted()
    }
    return listOf<Int?>(null) + numeric
}

/** 格式化 Bot 触发会话单次时长上限文本（与定时任务时限格式一致）。 */
internal fun formatBotTimeLimitMinutes(minutes: Int): String = when {
    minutes == 60 -> KettuStrings.t("1 hour")
    minutes > 0 && minutes % 60 == 0 -> KettuStrings.tf("%lld hours", (minutes / 60).toLong())
    else -> KettuStrings.tf("%lld minutes", minutes.toLong())
}

/** 可选防跑飞限额配置行：首项提供「无限制（null）」，支持下拉选择预设档位。 */
@Composable
private fun BotOptionalLimitRow(
    title: String,
    hint: String,
    value: Int?,
    choices: List<Int?>,
    formatValue: (Int?) -> String,
    enabled: Boolean,
    onChange: (Int?) -> Unit,
) {
    val colors = Palette.colors
    var menuOpen by remember { mutableStateOf(false) }

    Box {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(enabled = enabled) { menuOpen = true }
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                    color = colors.ink,
                )
                Text(
                    text = hint,
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = formatValue(value),
                    style = KettuType.facts.copy(
                        fontWeight = if (value == null) FontWeight.Normal else FontWeight.Medium,
                    ),
                    color = if (value == null) colors.ink3 else colors.ink,
                    maxLines = 1,
                )
                KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
            }
        }
        DropdownMenu(
            expanded = menuOpen,
            onDismissRequest = { menuOpen = false },
            containerColor = colors.raised,
        ) {
            choices.forEach { choice ->
                val selected = choice == value
                DropdownMenuItem(
                    text = {
                        Text(
                            text = formatValue(choice),
                            style = KettuType.facts.copy(
                                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                            ),
                            color = colors.ink,
                        )
                    },
                    trailingIcon = if (selected) {
                        { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                    } else null,
                    onClick = {
                        menuOpen = false
                        if (choice != value) {
                            onChange(choice)
                        }
                    },
                )
            }
        }
    }
}

// ============================================================================
// BotAddResourceSheet (Projects, Folders via bots.checkFolder, Whole Computer, Managed SSH)
// ============================================================================

private enum class ResourcePickerKind { Project, Folder, Computer, Ssh }

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotAddResourceSheet(
    host: HostModel,
    existingGrants: List<BotGrant>,
    onAdd: (BotGrant) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val targets = hostState.botTargets
    val sshServers: List<ManagedSshServer> = hostState.sshServers

    LaunchedEffect(host.id) {
        host.refreshBotTargets()
        host.refreshSshServers()
    }

    var kind by remember { mutableStateOf(ResourcePickerKind.Project) }
    var level by remember { mutableStateOf(BotGrantLevel.COMMANDS) }
    var sshLevel by remember { mutableStateOf(BotSshGrantLevel.READ) }
    var folderHostId by remember(targets) { mutableStateOf<String?>(null) }
    var folderPath by remember { mutableStateOf("") }
    var checkingFolder by remember { mutableStateOf(false) }
    var folderError by remember { mutableStateOf<String?>(null) }

    val existingIds = remember(existingGrants) { existingGrants.map { it.id }.toSet() }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Add resource"),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            KettuSegmentedControl(
                options = listOf(
                    ResourcePickerKind.Project to KettuStrings.t("Project"),
                    ResourcePickerKind.Folder to KettuStrings.t("Folder"),
                    ResourcePickerKind.Computer to KettuStrings.t("Computer"),
                    ResourcePickerKind.Ssh to "SSH",
                ),
                selected = kind,
                onSelect = {
                    kind = it
                    folderError = null
                },
                modifier = Modifier.fillMaxWidth(),
            )

            // Level picker
            if (kind == ResourcePickerKind.Ssh) {
                KettuSegmentedControl(
                    options = listOf(
                        BotSshGrantLevel.READ to BotV2Labels.sshLevelLabel(BotSshGrantLevel.READ),
                        BotSshGrantLevel.EXEC to BotV2Labels.sshLevelLabel(BotSshGrantLevel.EXEC),
                    ),
                    selected = sshLevel,
                    onSelect = { sshLevel = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            } else {
                KettuSegmentedControl(
                    options = BotGrantLevel.entries.map { it to BotV2Labels.grantLevelLabel(it) },
                    selected = level,
                    onSelect = { level = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            when (kind) {
                ResourcePickerKind.Project -> {
                    val allProjects = targets.flatMap { t ->
                        t.projects.map { p -> Triple(t, p.path, p.name.ifBlank { p.path.substringAfterLast('/') }) }
                    }
                    if (allProjects.isEmpty()) {
                        Text(
                            text = KettuStrings.t("No projects registered on connected computers."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    } else {
                        BotFormSectionCard {
                            allProjects.forEachIndexed { idx, (target, path, pName) ->
                                val candidate = BotGrant.Project(
                                    hostId = if (target.isSelf) null else target.hostId,
                                    hostName = target.name,
                                    path = path,
                                    name = pName,
                                    level = level,
                                )
                                val added = candidate.id in existingIds
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onAdd(candidate) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Branch, size = 16.dp, tint = colors.ink2)
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(text = pName, style = KettuType.facts.copy(fontWeight = FontWeight.Medium), color = colors.ink)
                                        Text(text = "${target.name} · ${BotV2Labels.shortenGrantPath(path)}", style = KettuType.tag, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                                    }
                                    if (added) {
                                        KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                                    }
                                }
                                if (idx < allProjects.lastIndex) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                }
                            }
                        }
                    }
                }

                ResourcePickerKind.Folder -> {
                    if (targets.size > 1) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .horizontalScroll(rememberScrollState()),
                            horizontalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            targets.forEach { t ->
                                val tid = if (t.isSelf) null else t.hostId
                                val selected = folderHostId == tid
                                Box(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(10.dp))
                                        .background(if (selected) colors.primaryInk else colors.card)
                                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                                        .clickable { folderHostId = tid }
                                        .padding(horizontal = 10.dp, vertical = 6.dp),
                                ) {
                                    Text(
                                        text = t.name,
                                        style = KettuType.tag,
                                        color = if (selected) Color.White else colors.ink2,
                                    )
                                }
                            }
                        }
                    }
                    BotInlineField(
                        value = folderPath,
                        onValueChange = {
                            folderPath = it
                            folderError = null
                        },
                        placeholder = "/Users/you/notes",
                        mono = true,
                    )
                    if (!folderError.isNullOrBlank()) {
                        Text(text = folderError!!, style = KettuType.tag, color = colors.dangerStrong)
                    }
                    KettuButton(
                        text = if (checkingFolder) KettuStrings.t("Checking…") else KettuStrings.t("Add folder"),
                        style = KettuButtonStyle.Primary,
                        enabled = folderPath.trim().isNotEmpty() && !checkingFolder,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = {
                            val trimmed = folderPath.trim()
                            checkingFolder = true
                            folderError = null
                            scope.launch {
                                host.checkBotFolder(folderHostId, trimmed)
                                    .onSuccess { res ->
                                        checkingFolder = false
                                        when (res) {
                                            is BotCheckFolderResult.Ok -> {
                                                val hName = targets.firstOrNull { (if (it.isSelf) null else it.hostId) == folderHostId }?.name
                                                    ?: hostState.name
                                                onAdd(
                                                    BotGrant.Folder(
                                                        hostId = folderHostId,
                                                        hostName = hName,
                                                        path = res.path,
                                                        name = res.name.ifBlank { null },
                                                        level = level,
                                                    ),
                                                )
                                            }
                                            is BotCheckFolderResult.Denied -> {
                                                folderError = res.reason.ifBlank { KettuStrings.t("Folder cannot be added.") }
                                            }
                                        }
                                    }
                                    .onFailure { err ->
                                        checkingFolder = false
                                        folderError = err.message ?: KettuStrings.t("Check failed")
                                    }
                            }
                        },
                    )
                }

                ResourcePickerKind.Computer -> {
                    BotFormSectionCard {
                        targets.forEachIndexed { idx, target ->
                            val candidate = BotGrant.Computer(
                                hostId = if (target.isSelf) null else target.hostId,
                                hostName = target.name,
                                level = level,
                            )
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onAdd(candidate) }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                HostSystemIcon(system = target.platform, size = 17.dp, tint = colors.ink2)
                                Text(
                                    text = target.name,
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                    modifier = Modifier.weight(1f),
                                )
                                if (candidate.id in existingIds) {
                                    KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                                }
                            }
                            if (idx < targets.lastIndex) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                        }
                    }
                }

                ResourcePickerKind.Ssh -> {
                    if (sshServers.isEmpty()) {
                        Text(
                            text = KettuStrings.t("No Managed SSH servers configured on this computer."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    } else {
                        BotFormSectionCard {
                            sshServers.forEachIndexed { idx, srv ->
                                val candidate = BotGrant.Ssh(
                                    serverId = srv.id,
                                    name = srv.alias.ifBlank { srv.endpoint },
                                    level = sshLevel,
                                )
                                Row(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .clickable { onAdd(candidate) }
                                        .padding(horizontal = 14.dp, vertical = 11.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                                ) {
                                    KettuIconView(
                                        icon = KettuIcon.Server,
                                        size = 16.dp,
                                        tint = if (srv.tier == ManagedSshServer.Tier.PRODUCTION) colors.dangerStrong else colors.ink2,
                                    )
                                    Column(modifier = Modifier.weight(1f)) {
                                        Text(
                                            text = srv.alias.ifBlank { srv.endpoint },
                                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                            color = colors.ink,
                                        )
                                        Text(
                                            text = srv.endpoint,
                                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                                            color = colors.ink3,
                                        )
                                    }
                                    if (srv.tier == ManagedSshServer.Tier.PRODUCTION) {
                                        BotMiniTag(
                                            text = KettuStrings.t("Production"),
                                            fg = colors.dangerStrong,
                                            bg = colors.dangerTint,
                                        )
                                    }
                                    if (candidate.id in existingIds) {
                                        KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                                    }
                                }
                                if (idx < sshServers.lastIndex) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                }
                            }
                        }
                    }
                }
            }
        }
    }
}
