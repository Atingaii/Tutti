package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.ModelMenuText
import cn.sparkon.tutti.ui.common.ModelWithOrigin
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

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
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.rememberLazyListState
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
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.ModelLabel
import cn.sparkon.tutti.app.SessionRef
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
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import cn.sparkon.tutti.ui.common.filterEffectiveOnlineHosts
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.client.routines
import sh.kettu.kit.model.BotChanges
import sh.kettu.kit.model.BotChannelMode
import sh.kettu.kit.model.BotCheckFolderResult
import sh.kettu.kit.model.BotCollab
import sh.kettu.kit.model.BotExportResult
import sh.kettu.kit.model.BotGrant
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHandoffStatus
import sh.kettu.kit.model.BotNotify
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotSshGrantLevel
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWebhookSecretResult
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ManagedSshServer
import sh.kettu.kit.model.Routine
import sh.kettu.kit.model.menuAgents
import java.util.Locale

private val DELIVERY_SECTION_REGEX = Regex("(?im)^#{1,3}\\s*(delivery|交付|交付规则)")

/**
 * Unified single-page 8-section Bot Settings screen matching Desktop 12-08 hi-fi & iOS PR #222:
 * - Sticky horizontal section-jump pill bar: Role, Model, Access, Who can call it, Notifications, Limits, Computer, Pause or delete
 * - Top Identity card (avatar w/ edit badge -> avatar picker; name, `@handle · on <Host>`, description -> identity editor sheet)
 * - Preserves ALL PR #193 capabilities: ROLE.md full-page editor, persistent default chat level, pending grantAsks,
 *   Projects/Folders/Computers/SSH grants, MCP tool grants, channel permission rules, flexible webhook auth modes,
 *   Routines, Private/Handoffs, Notifications, Optional limits, Move home computer, Pause, Reset default chat, Export .zip, Delete.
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
    val context = LocalContext.current
    val scope = rememberCoroutineScope()
    val appState by app.state.collectAsState()
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    val initialAnchor = remember(initialTab) { BotSettingsAnchor.fromInitialTab(initialTab) }
    val listState = rememberLazyListState()
    var manualAnchor by remember(host.id, botId, initialTab) { mutableStateOf<BotSettingsAnchor?>(initialAnchor) }
    var didInitialScroll by remember(host.id, botId, initialTab) { mutableStateOf(false) }

    val scrollDerivedAnchor by remember {
        derivedStateOf {
            val idx = listState.firstVisibleItemIndex
            val anchorIdx = (idx - 1).coerceIn(0, BotSettingsAnchor.entries.lastIndex)
            BotSettingsAnchor.entries[anchorIdx]
        }
    }
    val activeAnchor = if (listState.isScrollInProgress) scrollDerivedAnchor else (manualAnchor ?: scrollDerivedAnchor)

    LaunchedEffect(listState.isScrollInProgress) {
        if (listState.isScrollInProgress) {
            manualAnchor = null
        }
    }

    var spaceSummary by remember(host.id, botId) { mutableStateOf<BotSpaceList?>(null) }
    var botRoutines by remember(host.id, botId) { mutableStateOf<List<Routine>>(emptyList()) }

    var avatarPickerOpen by remember { mutableStateOf(false) }
    var identitySheetOpen by remember { mutableStateOf(false) }
    var roleEditorOpen by remember(host.id, botId) { mutableStateOf(false) }
    var addResourceOpen by remember { mutableStateOf(false) }
    var pendingFullConfirm by remember { mutableStateOf<BotGrant?>(null) }
    var newWebhookOpen by remember { mutableStateOf(false) }
    var secretResult by remember { mutableStateOf<BotWebhookSecretResult?>(null) }
    var confirmMoveHost by remember { mutableStateOf<HostModel?>(null) }
    var movingHome by remember { mutableStateOf(false) }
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

    LaunchedEffect(host.id, botId, isOnline) {
        if (isOnline) {
            host.refreshBot(botId)
            host.refreshBotTargets(botId)
            host.refreshSshServers()
            host.refreshBotChannels()
            if (hostState.agentOptions.isEmpty()) {
                host.refreshAgentOptions()
            }
            host.botSpaceList(botId).onSuccess { spaceSummary = it }
            runCatching { host.client.routines() }
                .onSuccess { list -> botRoutines = list.routines.filter { it.botId == botId } }
        }
    }

    LaunchedEffect(bot?.id, initialAnchor) {
        if (bot != null && !didInitialScroll) {
            didInitialScroll = true
            if (initialAnchor != BotSettingsAnchor.Role) {
                listState.scrollToItem(initialAnchor.ordinal + 1)
            }
        }
    }

    val allHostPairs = collectKeyedHostStates(appState.hosts)
    val otherOnlineHosts = remember(allHostPairs, host.id) {
        filterEffectiveOnlineHosts(
            hostStates = allHostPairs,
            hostIdOf = HostModel::id,
            excludeHostId = host.id,
        )
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // Top bar + sticky horizontal 8-section jump bar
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

            if (bot != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState())
                        .padding(horizontal = 16.dp, vertical = 8.dp),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    BotSettingsAnchor.entries.forEach { anchor ->
                        val active = activeAnchor == anchor
                        Box(
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(if (active) colors.primaryBg else colors.card)
                                .border(
                                    width = 0.5.dp,
                                    color = if (active) colors.control.copy(alpha = 0.35f) else colors.line,
                                    shape = CircleShape,
                                )
                                .clickable {
                                    manualAnchor = anchor
                                    scope.launch {
                                        listState.animateScrollToItem(anchor.ordinal + 1)
                                    }
                                }
                                .padding(horizontal = 11.dp, vertical = 6.dp),
                        ) {
                            Text(
                                text = anchor.localizedTitle(),
                                style = KettuType.tag.copy(
                                    fontSize = 12.5.sp,
                                    fontWeight = if (active) FontWeight.SemiBold else FontWeight.Medium,
                                ),
                                color = if (active) colors.primaryInk else colors.ink2,
                                maxLines = 1,
                            )
                        }
                    }
                }
            }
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

        LazyColumn(
            state = listState,
            modifier = Modifier
                .fillMaxSize()
                .navigationBarsPadding(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(18.dp),
        ) {
            // Index 0: Top Identity Card
            item(key = "section_identity") {
                BotIdentitySummaryCard(
                    host = host,
                    hostName = hostState.name,
                    bot = bot,
                    isOnline = isOnline,
                    onEditAvatar = { avatarPickerOpen = true },
                    onEditIdentity = { identitySheetOpen = true },
                )
            }

            // Index 1 (Role): Section 1 — Role (ROLE.md summary -> full-page editor)
            item(key = "section_role") {
                BotRoleSettingsCard(
                    bot = bot,
                    onOpenEditor = { roleEditorOpen = true },
                )
            }

            // Index 2 (Model): Section 2 — Model (Agent, Model, Effort, Default chat level)
            item(key = "section_model") {
                BotModelSettingsCard(
                    hostState = hostState,
                    bot = bot,
                    isOnline = isOnline,
                    onUpdate = ::instantUpdate,
                )
            }

            // Index 3 (Access): Section 3 — Access (grantAsks, Projects/Folders/Computers, SSH, Bot files, MCP tool grants)
            item(key = "section_access") {
                BotAccessSettingsBlock(
                    host = host,
                    hostState = hostState,
                    bot = bot,
                    spaceSummary = spaceSummary,
                    isOnline = isOnline,
                    onAddResource = { addResourceOpen = true },
                    onRequestFullAccess = { pendingFullConfirm = it },
                    onUpdateGrants = { nextGrants, toast ->
                        instantUpdate(BotChanges(grants = nextGrants), toast)
                    },
                    onNavigate = onNavigate,
                )
            }

            // Index 4 (WhoCanCall): Section 4 — Who can call it (You, Channels, Webhooks, Routines, Privacy & Collab)
            item(key = "section_who_can_call") {
                BotWhoCanCallSettingsBlock(
                    host = host,
                    hostState = hostState,
                    bot = bot,
                    botRoutines = botRoutines,
                    isOnline = isOnline,
                    onNewWebhook = { newWebhookOpen = true },
                    onUpdateCollab = { next -> instantUpdate(BotChanges(collab = next)) },
                    onNavigate = onNavigate,
                )
            }

            // Index 5 (Notifications): Section 5 — Notifications
            item(key = "section_notifications") {
                val notify = bot.notify ?: BotNotify.STANDARD
                BotFormSectionCard(
                    title = KettuStrings.t("Notifications"),
                    footer = KettuStrings.t("Choose when Kettu notifies you about this Bot’s background work."),
                ) {
                    BotSwitchRow(
                        title = KettuStrings.t("Waiting for approval"),
                        checked = notify.waiting,
                        enabled = isOnline,
                        onCheckedChange = { instantUpdate(BotChanges(notify = notify.copy(waiting = it))) },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotSwitchRow(
                        title = KettuStrings.t("Task finished"),
                        checked = notify.done,
                        enabled = isOnline,
                        onCheckedChange = { instantUpdate(BotChanges(notify = notify.copy(done = it))) },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotSwitchRow(
                        title = KettuStrings.t("Task failed"),
                        checked = notify.failed,
                        enabled = isOnline,
                        onCheckedChange = { instantUpdate(BotChanges(notify = notify.copy(failed = it))) },
                    )
                }
            }

            // Index 6 (Limits): Section 6 — Limits
            item(key = "section_limits") {
                val limits = bot.limits
                BotFormSectionCard(
                    title = KettuStrings.t("Limits"),
                    footer = KettuStrings.t("Guardrails for unattended triggers (channels, Routines, and webhooks). Your own direct chats are never blocked."),
                ) {
                    BotOptionalLimitRow(
                        title = KettuStrings.t("At the same time"),
                        hint = KettuStrings.t("Unlimited by default; set a cap to queue extra jobs first come, first served"),
                        value = limits.maxConcurrent,
                        choices = botLimitChoicesWithCurrent(BOT_CONCURRENT_CHOICES, limits.maxConcurrent),
                        formatValue = { count ->
                            if (count == null) KettuStrings.t("Unlimited")
                            else KettuStrings.tf("^[%lld session](inflect: true)", count.toLong())
                        },
                        enabled = isOnline,
                        onChange = { instantUpdate(BotChanges(limits = limits.copy(maxConcurrent = it))) },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotOptionalLimitRow(
                        title = KettuStrings.t("A day at most"),
                        hint = KettuStrings.t("Unlimited by default; caps unattended triggers only (your direct chats are never blocked)"),
                        value = limits.maxDaily,
                        choices = botLimitChoicesWithCurrent(BOT_DAILY_CHOICES, limits.maxDaily),
                        formatValue = { count ->
                            if (count == null) KettuStrings.t("Unlimited")
                            else KettuStrings.tf("^[%lld session](inflect: true)", count.toLong())
                        },
                        enabled = isOnline,
                        onChange = { instantUpdate(BotChanges(limits = limits.copy(maxDaily = it))) },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotOptionalLimitRow(
                        title = KettuStrings.t("Time limit for triggered sessions"),
                        hint = KettuStrings.t("Unlimited by default; counts working time only, not time waiting for you or a computer"),
                        value = limits.timeLimitMinutes,
                        choices = botLimitChoicesWithCurrent(Routine.TIME_LIMITS, limits.timeLimitMinutes),
                        formatValue = { minutes ->
                            if (minutes == null) KettuStrings.t("Unlimited")
                            else formatBotTimeLimitMinutes(minutes)
                        },
                        enabled = isOnline,
                        onChange = { instantUpdate(BotChanges(limits = limits.copy(timeLimitMinutes = it))) },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotOptionalLimitRow(
                        title = KettuStrings.t("Unattended back-and-forth"),
                        hint = KettuStrings.t("Unlimited by default; pauses unattended report wakeups after this many rounds"),
                        value = limits.maxUnattendedRounds,
                        choices = botLimitChoicesWithCurrent(BOT_UNATTENDED_ROUND_CHOICES, limits.maxUnattendedRounds),
                        formatValue = { rounds ->
                            if (rounds == null) KettuStrings.t("Unlimited")
                            else KettuStrings.tf("^[%lld round](inflect: true)", rounds.toLong())
                        },
                        enabled = isOnline,
                        onChange = { instantUpdate(BotChanges(limits = limits.copy(maxUnattendedRounds = it))) },
                    )
                }
            }

            // Index 7 (Computer): Section 7 — Computer (Lives on + Move to another computer)
            item(key = "section_computer") {
                var moveMenuOpen by remember { mutableStateOf(false) }
                BotFormSectionCard(
                    title = KettuStrings.t("Computer"),
                    footer = KettuStrings.tf(
                        "Where %@’s chats, memory, and files live. It can still dispatch tasks to any authorized computer.",
                        bot.name,
                    ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 12.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        HostSystemIcon(system = hostState.platform, size = 18.dp, tint = colors.ink2)
                        Text(
                            text = KettuStrings.t("Lives on"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        Spacer(Modifier.weight(1f))
                        Text(
                            text = hostState.name,
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    if (otherOnlineHosts.isNotEmpty() && isOnline) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        val moveEnabled = !movingHome && bot.activeCount == 0
                        Box {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable(enabled = moveEnabled) { moveMenuOpen = true }
                                    .padding(horizontal = 14.dp, vertical = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                if (movingHome) {
                                    DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                                } else {
                                    KettuIconView(
                                        icon = KettuIcon.Swap,
                                        size = 16.dp,
                                        tint = if (moveEnabled) colors.control else colors.disabled,
                                    )
                                }
                                Text(
                                    text = KettuStrings.t("Move to another computer…"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = if (moveEnabled) colors.control else colors.disabled,
                                    modifier = Modifier.weight(1f),
                                )
                                KettuIconView(icon = KettuIcon.ChevronDown, size = 14.dp, tint = colors.ink3)
                            }
                            DropdownMenu(
                                expanded = moveMenuOpen,
                                onDismissRequest = { moveMenuOpen = false },
                                containerColor = colors.raised,
                            ) {
                                otherOnlineHosts.forEach { (target, targetState) ->
                                    DropdownMenuItem(
                                        text = { Text(targetState.name, style = KettuType.facts, color = colors.ink) },
                                        onClick = {
                                            moveMenuOpen = false
                                            confirmMoveHost = target
                                        },
                                    )
                                }
                            }
                        }
                    }
                }
            }

            // Index 8 (PauseOrDelete): Section 8 — Pause or delete
            item(key = "section_pause_or_delete") {
                BotFormSectionCard(
                    title = KettuStrings.t("Pause or delete"),
                    footer = KettuStrings.tf(
                        "Pausing keeps %@’s memory and files intact while turning away new work. Deleting can export a .zip first.",
                        bot.name,
                    ),
                ) {
                    // Pause / Resume
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline) { host.setBotPaused(bot.id, !bot.paused) }
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(
                            icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                            size = 16.dp,
                            tint = if (isOnline) colors.ink else colors.disabled,
                        )
                        Text(
                            text = if (bot.paused) KettuStrings.tf("Resume %@", bot.name) else KettuStrings.tf("Pause %@", bot.name),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = if (isOnline) colors.ink else colors.disabled,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Reset default conversation
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline) { confirmResetMain = true }
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(
                            icon = KettuIcon.Refresh,
                            size = 16.dp,
                            tint = if (isOnline) colors.ink else colors.disabled,
                        )
                        Text(
                            text = KettuStrings.t("Reset default conversation"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = if (isOnline) colors.ink else colors.disabled,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Export Bot (.zip)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline && !exporting) {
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
                            }
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        if (exporting) {
                            DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                        } else {
                            KettuIconView(
                                icon = KettuIcon.Download,
                                size = 16.dp,
                                tint = if (isOnline) colors.ink else colors.disabled,
                            )
                        }
                        Text(
                            text = if (exporting) KettuStrings.t("Exporting .zip…") else KettuStrings.t("Export Bot (.zip)"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = if (isOnline) colors.ink else colors.disabled,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                    // Delete Bot
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable(enabled = isOnline) { showDeleteSheet = true }
                            .padding(horizontal = 14.dp, vertical = 13.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(
                            icon = KettuIcon.Trash,
                            size = 16.dp,
                            tint = if (isOnline) colors.dangerStrong else colors.disabled,
                        )
                        Text(
                            text = KettuStrings.tf("Delete %@…", bot.name),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                            color = if (isOnline) colors.dangerStrong else colors.disabled,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        // Sheets & confirmation dialogs
        if (avatarPickerOpen) {
            BotAvatarPickerSheet(
                initialAvatar = bot.avatar,
                botName = bot.name,
                host = host,
                botId = bot.id,
                onPick = { picked ->
                    if (picked !is sh.kettu.kit.model.BotAvatar.Image) {
                        instantUpdate(BotChanges(avatar = picked), KettuStrings.t("Avatar updated"))
                    } else {
                        app.showToast(KettuStrings.t("Avatar updated"))
                    }
                },
                onDismiss = { avatarPickerOpen = false },
            )
        }

        if (identitySheetOpen) {
            BotIdentityEditorSheet(
                bot = bot,
                isOnline = isOnline,
                onSave = { changes ->
                    identitySheetOpen = false
                    instantUpdate(changes, KettuStrings.t("Saved"))
                },
                onDismiss = { identitySheetOpen = false },
            )
        }

        if (roleEditorOpen) {
            BotRoleEditorSheet(
                host = host,
                bot = bot,
                isOnline = isOnline,
                onSaved = {
                    roleEditorOpen = false
                    app.showToast(KettuStrings.t("Bot instructions saved"))
                },
                onDismiss = { roleEditorOpen = false },
            )
        }

        if (addResourceOpen) {
            val grants = bot.effectiveGrants
            BotAddResourceSheet(
                host = host,
                existingGrants = grants,
                onAdd = { added ->
                    addResourceOpen = false
                    if (added.isFullAccess) {
                        pendingFullConfirm = added
                    } else {
                        instantUpdate(BotChanges(grants = BotGrant.merging(grants, listOf(added))), null)
                    }
                },
                onDismiss = { addResourceOpen = false },
            )
        }

        pendingFullConfirm?.let { target ->
            val grants = bot.effectiveGrants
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
                            instantUpdate(BotChanges(grants = BotGrant.merging(grants, listOf(g))), null)
                        },
                    ) {
                        Text(KettuStrings.t("Grant Full access"), color = colors.dangerStrong)
                    }
                },
            )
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

        confirmMoveHost?.let { target ->
            val targetName = target.state.collectAsState().value.name
            AlertDialog(
                onDismissRequest = { confirmMoveHost = null },
                containerColor = colors.card,
                title = {
                    Text(
                        text = KettuStrings.tf("Move %@ to %@?", bot.name, targetName),
                        style = KettuType.navTitle,
                        color = colors.ink,
                    )
                },
                text = {
                    Text(
                        text = KettuStrings.tf(
                            "All chats, memory, files, and configuration will move to %@. Make sure no active tasks are running.",
                            targetName,
                        ),
                        style = KettuType.body,
                        color = colors.ink2,
                    )
                },
                dismissButton = {
                    TextButton(onClick = { confirmMoveHost = null }) {
                        Text(KettuStrings.t("Cancel"), color = colors.ink2)
                    }
                },
                confirmButton = {
                    TextButton(
                        onClick = {
                            val targetId = target.id
                            confirmMoveHost = null
                            movingHome = true
                            scope.launch {
                                host.moveBotHome(bot.id, targetId)
                                    .onSuccess {
                                        movingHome = false
                                        app.showToast(KettuStrings.tf("Moved to %@", targetName))
                                        onDeleted()
                                    }
                                    .onFailure { err ->
                                        movingHome = false
                                        app.showToast(err.message ?: KettuStrings.t("Move failed"))
                                    }
                            }
                        },
                    ) {
                        Text(KettuStrings.t("Move computer"), color = colors.control)
                    }
                },
            )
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
}

// ============================================================================
// Top Identity Summary Card & Modal Identity Editor
// ============================================================================

@Composable
private fun BotIdentitySummaryCard(
    host: HostModel,
    hostName: String,
    bot: BotView,
    isOnline: Boolean,
    onEditAvatar: () -> Unit,
    onEditIdentity: () -> Unit,
) {
    val colors = Palette.colors
    BotFormSectionCard {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(13.dp),
        ) {
            Box(
                modifier = Modifier
                    .clickable(enabled = isOnline, onClick = onEditAvatar),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 52.dp,
                    botId = bot.id,
                    host = host,
                    status = bot.effectiveStatus,
                    isPrivate = bot.isPrivate,
                    offline = !isOnline,
                )
                if (isOnline) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomEnd)
                            .offset(x = 3.dp, y = 3.dp)
                            .size(19.dp)
                            .clip(CircleShape)
                            .background(colors.ink),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Edit, size = 10.dp, tint = Color.White)
                    }
                }
            }

            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(enabled = isOnline, onClick = onEditIdentity)
                    .padding(vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = bot.name,
                        style = KettuType.navTitle.copy(fontSize = 16.5.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val handleHost = if (bot.handle.isNotBlank()) {
                        KettuStrings.tf("@%@ · on %@", bot.handle, hostName)
                    } else {
                        KettuStrings.tf("on %@", hostName)
                    }
                    Text(
                        text = handleHost,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (bot.description.isNotBlank()) {
                        Text(
                            text = bot.description,
                            style = KettuType.tag,
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotIdentityEditorSheet(
    bot: BotView,
    isOnline: Boolean,
    onSave: (BotChanges) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var name by remember(bot.id, bot.name) { mutableStateOf(bot.name) }
    var handle by remember(bot.id, bot.handle) { mutableStateOf(bot.handle) }
    var description by remember(bot.id, bot.description) { mutableStateOf(bot.description) }

    val canSave = isOnline && name.trim().isNotEmpty() &&
        (name.trim() != bot.name || handle.trim() != bot.handle || description.trim() != bot.description)

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
                Text(
                    text = KettuStrings.t("Edit identity"),
                    style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                )
                TextButton(
                    enabled = canSave,
                    onClick = {
                        onSave(
                            BotChanges(
                                name = name.trim(),
                                handle = handle.trim().takeIf { it.isNotEmpty() },
                                description = description.trim(),
                            ),
                        )
                    },
                ) {
                    Text(
                        text = KettuStrings.t("Save"),
                        color = if (canSave) colors.control else colors.disabled,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }

            BotFormSectionCard(title = KettuStrings.t("Name & handle")) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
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

            BotFormSectionCard(title = KettuStrings.t("One-line summary")) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(14.dp),
                ) {
                    BotInlineField(
                        value = description,
                        onValueChange = { description = it.take(200) },
                        placeholder = KettuStrings.t("What does this Bot help you with?"),
                    )
                }
            }
        }
    }
}

// ============================================================================
// Section 1: Role (ROLE.md summary card & full-height editor sheet)
// ============================================================================

@Composable
private fun BotRoleSettingsCard(
    bot: BotView,
    onOpenEditor: () -> Unit,
) {
    val colors = Palette.colors
    val trimmedRole = remember(bot.roleMarkdown) { bot.roleMarkdown.trim() }
    val lineCount = remember(trimmedRole) { if (trimmedRole.isEmpty()) 0 else trimmedRole.lines().size }
    val hasDeliveryRules = remember(trimmedRole) { DELIVERY_SECTION_REGEX.containsMatchIn(trimmedRole) }
    val headline = remember(bot.roleMarkdown, bot.name, bot.description) {
        extractRoleFirstSentence(bot.roleMarkdown, bot.name, "")
    }
    val updatedAt = BotV2Labels.formatRelativeTime(bot.roleChangedAt)

    BotFormSectionCard(
        title = KettuStrings.t("Bot instructions"),
        footer = KettuStrings.tf(
            "Include a Delivery section if you want %@ to push, open PRs, or merge automatically.",
            bot.name,
        ),
        headerTrailing = if (updatedAt.isNotBlank()) {
            { Text(KettuStrings.tf("Updated %@", updatedAt), style = KettuType.tag, color = colors.faint) }
        } else null,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clickable(onClick = onOpenEditor)
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(4.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    Text(
                        text = headline.ifBlank { KettuStrings.t("No role written yet") },
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = if (headline.isBlank()) colors.ink3 else colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    if (hasDeliveryRules) {
                        BotMiniTag(
                            text = KettuStrings.t("Delivery rules"),
                            fg = colors.primaryInk,
                            bg = colors.primaryBg,
                        )
                    }
                }
                Text(
                    text = if (lineCount > 0) {
                        KettuStrings.tf("ROLE.md · ^[%lld line](inflect: true) · Tap to read or edit", lineCount.toLong())
                    } else {
                        KettuStrings.t("Describe responsibilities and code delivery rules")
                    },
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

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotRoleEditorSheet(
    host: HostModel,
    bot: BotView,
    isOnline: Boolean,
    onSaved: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val original = remember(host.id, bot.id) { bot.roleMarkdown }
    val revision = remember(host.id, bot.id) { bot.roleHash }
    var roleText by remember(host.id, bot.id) { mutableStateOf(original) }
    var saving by remember { mutableStateOf(false) }
    var failure by remember { mutableStateOf<String?>(null) }
    val canSave = isOnline && roleText != original && !saving && roleText.length <= BOT_ROLE_MAX_CHARS

    ModalBottomSheet(
        onDismissRequest = { if (!saving) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .heightIn(min = 380.dp, max = 660.dp)
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                TextButton(enabled = !saving, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
                Text(
                    text = KettuStrings.t("Bot instructions"),
                    style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                )
                TextButton(
                    enabled = canSave,
                    onClick = {
                        if (saving) return@TextButton
                        saving = true
                        failure = null
                        val changes = BotChanges(roleMarkdown = roleText, expectedRoleHash = revision)
                        scope.launch {
                            try {
                                host.updateBot(bot.id, changes)
                                    .onSuccess { onSaved() }
                                    .onFailure { failure = it.message ?: KettuStrings.t("Save failed") }
                            } finally {
                                saving = false
                            }
                        }
                    },
                ) {
                    Text(
                        text = KettuStrings.t("Save"),
                        color = if (canSave) colors.control else colors.disabled,
                        fontWeight = FontWeight.SemiBold,
                    )
                }
            }
            BotTemplateButton(host, roleText, isOnline && !saving) { _, instructions ->
                roleText = instructions
                failure = null
            }
            if (roleText.length > BOT_ROLE_MAX_CHARS) {
                Text(KettuStrings.t("Bot instructions can be up to 20,000 characters."), color = colors.dangerStrong)
            } else {
                failure?.let { Text(it, style = KettuType.facts, color = colors.dangerStrong) }
            }

            Surface(
                modifier = Modifier
                    .fillMaxWidth()
                    .weight(1f),
                shape = RoundedCornerShape(14.dp),
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .verticalScroll(rememberScrollState())
                        .padding(14.dp),
                ) {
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
                        readOnly = !isOnline || saving,
                        minLines = 12,
                        textStyle = KettuType.code.copy(fontSize = 13.5.sp, lineHeight = 20.sp, color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }
}

// ============================================================================
// Section 2: Model (Agent, Model, Reasoning effort, Default chat level)
// ============================================================================

@Composable
private fun BotModelSettingsCard(
    hostState: HostUiState,
    bot: BotView,
    isOnline: Boolean,
    onUpdate: (BotChanges, String?) -> Unit,
) {
    val colors = Palette.colors
    var agentMenuOpen by remember { mutableStateOf(false) }
    var modelMenuOpen by remember { mutableStateOf(false) }
    var effortMenuOpen by remember { mutableStateOf(false) }
    var levelMenuOpen by remember { mutableStateOf(false) }

    val availableAgents = remember(hostState.agents) {
        val listed = hostState.agents.menuAgents()
        if (listed.isNotEmpty()) listed else hostState.agents
    }
    val agentEntry = remember(hostState.agentOptions, bot.agentId) {
        hostState.agentOptions.firstOrNull { it.agentId == bot.agentId }
    }
    val modelChoices = remember(hostState.agentOptions, hostState.providers, hostState.agentProviders, bot.agentId) {
        hostState.selectableModels(bot.agentId)
    }
    val effectiveModelId = bot.model?.takeIf { it.isNotBlank() }
        ?: (agentEntry?.config?.firstOrNull { it.category == ConfigOption.Category.MODEL }?.value as? sh.kettu.kit.model.ConfigValue.Text)?.value
    val effortOption = remember(agentEntry, effectiveModelId) {
        agentEntry?.effortOption(effectiveModelId)
    }
    val effortChoices = effortOption?.choices.orEmpty()

    BotFormSectionCard(
        title = KettuStrings.t("Model"),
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
            val modelLabel = hostState.modelLabel(bot.agentId, bot.model)
                ?: ModelLabel(null, KettuStrings.t("Agent default"))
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
                ModelWithOrigin(
                    origin = modelLabel.origin,
                    name = modelLabel.name,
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
                        text = { ModelMenuText(ch) },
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

        // Reasoning effort (when supported by selected model)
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

        // Persistent Default chat level (Desktop #4807)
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

// ============================================================================
// Section 3: Access (Pending grantAsks, Projects/Folders/Computers, SSH, Files, MCP Tool Grants)
// ============================================================================

@Composable
private fun BotAccessSettingsBlock(
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    spaceSummary: BotSpaceList?,
    isOnline: Boolean,
    onAddResource: () -> Unit,
    onRequestFullAccess: (BotGrant) -> Unit,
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

    fun applyLevel(grant: BotGrant, level: BotGrantLevel) {
        if (level == BotGrantLevel.FULL && !grant.isFullAccess) {
            onRequestFullAccess(grant)
            return
        }
        onUpdateGrants(BotGrant.updating(grants, grant.withLevel(level)), null)
    }

    fun applySshLevel(grant: BotGrant.Ssh, level: BotSshGrantLevel) {
        onUpdateGrants(BotGrant.updating(grants, grant.withSshLevel(level)), null)
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Pending access requests (grantAsks)
        if (grantAsks.isNotEmpty()) {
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
                            Text(text = sub, style = KettuType.tag, color = colors.att, maxLines = 1, overflow = TextOverflow.Ellipsis)
                        }
                        ask.ssh?.let { ssh ->
                            BotSshLevelPill(ssh.level)
                        } ?: if (!ask.registerProjectOnly) {
                            BotGrantLevelPill(ask.level)
                        } else {
                            BotMiniTag(text = KettuStrings.t("Project"), fg = colors.control, bg = colors.controlTint)
                        }
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                    }
                    if (idx < grantAsks.lastIndex) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    }
                }
            }
        }

        // Main Access card (Add resource, Projects/Folders/Computers, SSH, <Bot>'s files)
        BotFormSectionCard(
            title = KettuStrings.t("Access"),
            footer = KettuStrings.tf(
                "Projects, computers, and SSH servers %@ may touch when dispatched. Outside channels stay capped by their own entry limit.",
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
                            .clickable(onClick = onAddResource)
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            } else null,
        ) {
            if (placeGrants.isEmpty() && sshGrants.isEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable(enabled = isOnline, onClick = onAddResource)
                        .padding(horizontal = 14.dp, vertical = 12.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.PlusCircle, size = 17.dp, tint = colors.control)
                    Text(
                        text = KettuStrings.t("Add projects, computers, or SSH servers…"),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            } else {
                placeGrants.forEach { grant ->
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
                            Box(modifier = Modifier.clickable(enabled = isOnline) { levelMenuOpen = true }) {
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
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                }

                sshGrants.forEach { grant ->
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
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                }
            }

            // <Bot>'s files (Always accessible)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Space)) }
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(icon = KettuIcon.FolderOpen, size = 17.dp, tint = colors.folder)
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = KettuStrings.tf("%@’s files", bot.name),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val sub = if (spaceSummary != null && spaceSummary.totalFileCount > 0) {
                        KettuStrings.tf(
                            "%lld files · %@",
                            spaceSummary.totalFileCount.toLong(),
                            BotV2Labels.formatBytes(spaceSummary.totalBytes),
                        )
                    } else {
                        KettuStrings.t("Notes, files you send, and temporary files")
                    }
                    Text(text = sub, style = KettuType.tag, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
                }
                BotMiniTag(text = KettuStrings.t("Always"), fg = colors.success, bg = colors.successTint)
                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
            }
        }

        // Bot-scoped MCP tool grants (preserving PR #193 / Kettu#4605 parity)
        if (mcpToolGrants.isNotEmpty()) {
            BotFormSectionCard(
                title = KettuStrings.tf("MCP tool grants (%lld)", mcpToolGrants.size.toLong()),
                footer = KettuStrings.tf(
                    "MCP tools permanently allowed for %@ run without asking again. Revoke any tool to require confirmation.",
                    bot.name,
                ),
            ) {
                mcpToolGrants.forEachIndexed { idx, grant ->
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Mcp, size = 16.dp, tint = colors.control)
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
                            Text(text = sub, style = KettuType.tag, color = colors.ink3, maxLines = 1, overflow = TextOverflow.Ellipsis)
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
}

// ============================================================================
// Section 4: Who can call it (You, Channels, Webhooks, Routines, Privacy & Handoffs)
// ============================================================================

@Composable
private fun BotWhoCanCallSettingsBlock(
    host: HostModel,
    hostState: HostUiState,
    bot: BotView,
    botRoutines: List<Routine>,
    isOnline: Boolean,
    onNewWebhook: () -> Unit,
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

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        BotFormSectionCard(
            title = KettuStrings.t("Who can call it"),
            footer = KettuStrings.tf(
                "Ways to reach %@ besides your own chats: chat channels, webhooks, Routines, and handoffs from other Bots.",
                bot.name,
            ),
        ) {
            if (isPrivate) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .background(colors.attTint.copy(alpha = 0.7f))
                        .padding(horizontal = 14.dp, vertical = 10.dp),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Lock, size = 15.dp, tint = colors.att)
                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.t("Private mode is on"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("Channels, webhooks, and handoffs from other Bots are paused while Private Bot is enabled."),
                            style = KettuType.tag.copy(lineHeight = 16.sp),
                            color = colors.ink2,
                        )
                    }
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }

            // You (direct chats — always on)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 11.dp),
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
                BotMiniTag(text = KettuStrings.t("Always on"), fg = colors.success, bg = colors.successTint)
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            // Chat channels
            if (channels.isEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Discover)) }
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Plug, size = 17.dp, tint = colors.ink2)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(
                            text = KettuStrings.t("No channel plugin installed"),
                            style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                            color = colors.ink,
                        )
                        Text(
                            text = KettuStrings.t("Install Telegram, Feishu, or GitHub from Marketplace"),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            } else {
                channels.forEach { ch ->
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
                            .alpha(if (isPrivate) 0.55f else 1f)
                            .clickable { onNavigate(AppRoute.BotChannelEntry(host.id, bot.id, ch.channelKey)) }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        BotPluginIconTile(label = ch.displayShortLabel, size = 32.dp)
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Text(
                                text = ch.localizedTitle(locale),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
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
                        if (connected && !isPrivate) {
                            Box(
                                modifier = Modifier
                                    .size(7.dp)
                                    .clip(CircleShape)
                                    .background(colors.success),
                            )
                        }
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                }
            }

            // Webhooks (preserving PR #193 flexible auth modes)
            webhooks.forEach { wh ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .alpha(if (isPrivate) 0.55f else 1f)
                        .clickable { onNavigate(AppRoute.BotWebhookDetail(host.id, bot.id, wh.id)) }
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(
                        icon = KettuIcon.Link,
                        size = 16.dp,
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
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                }
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .alpha(if (!isOnline || isPrivate) 0.5f else 1f)
                    .clickable(enabled = isOnline && !isPrivate, onClick = onNewWebhook)
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(icon = KettuIcon.PlusCircle, size = 16.dp, tint = colors.control)
                Text(
                    text = KettuStrings.t("New webhook…"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.control,
                    modifier = Modifier.weight(1f),
                )
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            // Routines bound to this Bot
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
                        BotMiniTag(text = KettuStrings.t("Paused"), fg = colors.ink3, bg = colors.subtle)
                    }
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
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
                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            // Privacy & Bot handoffs switches
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .kettuSwitchRow(
                        checked = collab.isPrivate,
                        enabled = isOnline,
                        onCheckedChange = { priv -> onUpdateCollab(collab.copy(isPrivate = priv)) },
                    )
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
                    decorative = true,
                )
            }

            if (!collab.isPrivate) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .kettuSwitchRow(
                            checked = collab.acceptHandoffs,
                            enabled = isOnline,
                            onCheckedChange = { onUpdateCollab(collab.copy(acceptHandoffs = it)) },
                        )
                        .padding(horizontal = 14.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                        Text(text = KettuStrings.t("Accept handoffs from other Bots"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink)
                        Text(text = KettuStrings.t("Allow other Bots on this computer to delegate work here."), style = KettuType.tag, color = colors.ink3)
                    }
                    KettuSwitch(
                        checked = collab.acceptHandoffs,
                        enabled = isOnline,
                        onCheckedChange = { onUpdateCollab(collab.copy(acceptHandoffs = it)) },
                        decorative = true,
                    )
                }
            }
        }

        // Handoff exceptions (when Private Bot is enabled)
        if (collab.isPrivate && otherBots.isNotEmpty()) {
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
                                val next = if (isException) collab.exceptions - other.id else collab.exceptions + other.id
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

        // Recent handoffs
        if (recentHandoffs.isNotEmpty()) {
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
                            Text(text = BotV2Labels.formatRelativeTime(ho.createdAt), style = KettuType.tag, color = colors.ink3)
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
            .kettuSwitchRow(
                checked = checked,
                enabled = enabled,
                onCheckedChange = onCheckedChange,
            )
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
        KettuSwitch(checked = checked, enabled = enabled, onCheckedChange = onCheckedChange, decorative = true)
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
