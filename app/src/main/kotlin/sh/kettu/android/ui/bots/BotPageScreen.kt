package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.ui.common.ModelWithOrigin
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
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
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.CompositionLocalProvider
import androidx.compose.runtime.DisposableEffect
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
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import kotlinx.serialization.json.JsonObject
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.ModelLabel
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.modelLabel
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuDialogTextField
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.bottomSafeInsetPadding
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.client.memoryEntries
import sh.kettu.kit.client.memoryOverview
import sh.kettu.kit.client.queryMemory
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotPausedCall
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotTaskSections
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.HostAdminEvent
import sh.kettu.kit.model.KettuThemeBackgroundRegion
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryLayer
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import java.util.UUID

/**
 * Bot A·V Hub matching Desktop 12-08 A·V and iOS PR #222 (`BotPage.swift`):
 * - Clean top bar: circular Back button, `•••` menu (`New chat`, `Quick dispatch…`, `Work record`, `Pause/Resume`) + Settings gear
 * - Centered `BotAVProfileHeader` (64dp avatar, name + `@handle`, live status + host, ROLE.md first sentence)
 * - Offline & paused banners (with Resume and `BotPausedCallsSheet`)
 * - Segmented `Tasks | Memory | Files` switcher (`BotAVSegmentedBar`) + compact preview (`BotAVSegmentPreview`) with `"All ›"`
 * - Conversations list (`Chats · One shared memory`, search bar, Default chat, Your chats, Channels, collapsible Archived chats)
 * - Floating bottom bar (`New chat with <Bot>` + default model pill, or Paused / Offline bar variants)
 */
@Composable
fun BotPageScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val context = LocalContext.current
    val haptic = LocalHapticFeedback.current
    val scope = rememberCoroutineScope()
    val dustCoordinator = LocalDustCoordinator.current

    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    val screenUuid = remember(host.id, botId) { UUID.randomUUID() }
    DisposableEffect(host.id, botId) {
        host.botAppear(screenUuid, botId, null)
        onDispose { host.botDisappear(screenUuid) }
    }

    var spaceList by remember(host.id, botId) { mutableStateOf<BotSpaceList?>(null) }
    var memoryOverview by remember(host.id, botId) { mutableStateOf<MemoryOverview?>(null) }
    var memoryEntries by remember(host.id, botId) { mutableStateOf<List<MemoryEntry>>(emptyList()) }
    var selectedSegment by rememberSaveable(host.id, botId) { mutableStateOf(BotPanelSection.Tasks) }

    suspend fun loadBotMemoryPreview() {
        val ov = runCatching { host.client.memoryOverview() }.getOrNull()
        if (ov != null) memoryOverview = ov
        val botLayer = (ov ?: memoryOverview)?.layerStatus(MemoryLayer.BOT)
        if (botLayer?.isDegraded == true) {
            memoryEntries = emptyList()
            return
        }
        val botScope = MemoryScope.Bot(botId)
        val fetched = if (botLayer != null && !botLayer.isBuiltin) {
            runCatching { host.client.queryMemory(botScope, limit = 5).items }.getOrNull()
        } else {
            runCatching { host.client.memoryEntries(botScope) }.getOrNull()
        }
        if (fetched != null) memoryEntries = fetched
    }

    fun reloadMemories() {
        if (!isOnline) return
        scope.launch {
            host.refreshBotMemoryProposals(botId)
            loadBotMemoryPreview()
            host.refreshBot(botId)
        }
    }

    LaunchedEffect(host.id, botId, isOnline) {
        if (isOnline) {
            host.refreshBot(botId)
            host.refreshBotMemoryProposals(botId)
            host.botSpaceList(botId).onSuccess { spaceList = it }
            loadBotMemoryPreview()
        }
    }

    LaunchedEffect(host.id, botId, isOnline) {
        if (!isOnline) return@LaunchedEffect
        host.channel.events.collect { raw ->
            val obj = raw.payload as? JsonObject ?: return@collect
            when (HostAdminEvent.fromJson(obj)) {
                HostAdminEvent.MemoryChanged,
                HostAdminEvent.PluginsChanged,
                -> loadBotMemoryPreview()
                else -> Unit
            }
        }
    }

    var searchQuery by rememberSaveable(host.id, botId) { mutableStateOf("") }
    var archivedExpanded by rememberSaveable(host.id, botId) { mutableStateOf(false) }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var moreMenuOpen by remember { mutableStateOf(false) }
    var showPausedCalls by remember { mutableStateOf(false) }
    var showQuickDispatch by remember { mutableStateOf(false) }
    var creatingChat by remember { mutableStateOf(false) }
    var renamingChat by remember { mutableStateOf<BotChat?>(null) }
    var renameText by remember { mutableStateOf("") }
    var deletingChat by remember { mutableStateOf<BotChat?>(null) }

    if (bot == null) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                Text(
                    text = KettuStrings.t("Bot"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.padding(start = 8.dp),
                )
            }
            BotDetailEmptyStage(
                icon = KettuIcon.Bot,
                title = KettuStrings.t("Bot not found"),
                subtitle = KettuStrings.t("This Bot may have been removed or its computer is offline."),
            )
        }
        return
    }

    val sessionsById = remember(hostState.sessions) { hostState.sessions.associateBy { it.id } }
    val botRequests = remember(hostState.botRequests, botId) {
        hostState.botRequests.filter { it.botId == botId }
    }
    val taskSections = remember(botRequests) { BotTaskSections.build(botRequests) }
    val waitingTasksCount = taskSections.needsYou.size +
        (bot.grantAsks?.size ?: 0) +
        (bot.channelReplies?.size ?: 0)
    val runningTasksCount = taskSections.running.size +
        (bot.handoffs?.count { it.status == sh.kettu.kit.model.BotHandoffStatus.RUNNING } ?: 0)
    val pendingMemoryProposals = hostState.botMemoryProposals[botId].orEmpty()

    val allChats = remember(bot.chats, bot.defaultChatId, bot.mainSessionId) { bot.allChats }
    val defaultChat = remember(bot.chats, bot.defaultChatId, bot.mainSessionId) { bot.defaultChat }
    val activeChats = remember(allChats) { allChats.filterNot { it.archived } }
    val archivedChats = remember(allChats) { allChats.filter { it.archived } }

    val trimmedQuery = searchQuery.trim()
    fun matchesSearch(chat: BotChat): Boolean {
        if (trimmedQuery.isEmpty()) return true
        val title = chatDisplayTitle(chat, bot, sessionsById)
        val preview = chatPreviewText(chat, sessionsById)
        return title.contains(trimmedQuery, ignoreCase = true) ||
            preview.contains(trimmedQuery, ignoreCase = true) ||
            (chat.channel?.chatTitle?.contains(trimmedQuery, ignoreCase = true) == true)
    }

    val visibleDefault = remember(defaultChat, trimmedQuery, sessionsById) {
        defaultChat?.takeIf { !it.archived && matchesSearch(it) }
    }
    val visibleUserChats = remember(activeChats, defaultChat, trimmedQuery, sessionsById) {
        activeChats
            .filter { it.id != defaultChat?.id && it.kind != BotChatKind.CHANNEL }
            .filter(::matchesSearch)
            .sortedByDescending { it.updatedAt }
    }
    val visibleChannelChats = remember(activeChats, trimmedQuery, sessionsById) {
        activeChats
            .filter { it.kind == BotChatKind.CHANNEL }
            .filter(::matchesSearch)
            .sortedByDescending { it.updatedAt }
    }
    val visibleArchivedChats = remember(archivedChats, trimmedQuery, sessionsById) {
        archivedChats.filter(::matchesSearch).sortedByDescending { it.updatedAt }
    }

    val isSoleEmptyChat = activeChats.size == 1 && activeChats.first().sessionId == null
    fun canDismissChat(chat: BotChat): Boolean = !chat.archived && !(isSoleEmptyChat && chat.id == activeChats.first().id)
    fun canDeleteChat(chat: BotChat): Boolean = !(isSoleEmptyChat && chat.id == activeChats.first().id)

    fun archiveWithUndo(chat: BotChat) {
        scope.launch {
            host.archiveBotChat(bot.id, chat.id)
                .onSuccess {
                    val label = if (chat.kind == BotChatKind.CHANNEL) {
                        KettuStrings.t("Chat closed")
                    } else {
                        KettuStrings.t("Chat archived")
                    }
                    app.showAsyncToast(
                        message = label,
                        actionLabel = KettuStrings.t("Undo"),
                        onAction = {
                            host.restoreBotChat(bot.id, chat.id)
                                .onFailure { err ->
                                    app.showToast(
                                        err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Undo failed"),
                                    )
                                }
                        },
                    )
                }
                .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
        }
    }

    fun startNewChat() {
        if (!isOnline || creatingChat) return
        creatingChat = true
        scope.launch {
            host.newBotChat(bot.id)
                .onSuccess { res ->
                    creatingChat = false
                    onNavigate(AppRoute.BotChat(host.id, bot.id, res.chatId))
                }
                .onFailure { err ->
                    creatingChat = false
                    app.showToast(err.message ?: KettuStrings.t("Failed to start chat"))
                }
        }
    }

    val defaultModel = remember(bot.agentId, bot.model, hostState) {
        hostState.modelLabel(bot.agentId, bot.model)
            ?: ModelLabel(null, hostState.agents.firstOrNull { it.id == bot.agentId }?.name ?: bot.agentId)
    }

    val hazeState = rememberKettuHazeState()

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
        Box(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app),
        ) {
            // Its own haze source below the list, so the New chat bar blurs the theme image too.
            ThemeBackgroundLayer(
                region = KettuThemeBackgroundRegion.WINDOW,
                modifier = Modifier.kettuHazeSource(hazeState, zIndex = -1f),
            )
            Column(modifier = Modifier.fillMaxSize()) {
                // Clean A·V top bar
                BotPageTopBar(
                    bot = bot,
                    isOnline = isOnline,
                    hasMemoryProposals = pendingMemoryProposals.isNotEmpty(),
                    moreMenuOpen = moreMenuOpen,
                    onMoreMenuChange = { moreMenuOpen = it },
                    onBack = onBack,
                    onOpenSettings = { onNavigate(AppRoute.BotSettings(host.id, bot.id, BotSettingsTab.Brain)) },
                    onNewChat = ::startNewChat,
                    onQuickDispatch = { showQuickDispatch = true },
                    onOpenWorkRecord = { onNavigate(AppRoute.BotWorkRecord(host.id, bot.id)) },
                    onTogglePause = { host.setBotPaused(bot.id, !bot.paused) },
                )

                Box(
                    modifier = Modifier
                        .weight(1f)
                        .fillMaxWidth(),
                ) {
                    LazyColumn(
                        modifier = Modifier
                            .fillMaxSize()
                            .kettuHazeSource(hazeState),
                        contentPadding = PaddingValues(top = 12.dp, bottom = 104.dp),
                        verticalArrangement = Arrangement.spacedBy(12.dp),
                    ) {
                    // Centered Desktop A·V Profile Header
                    item(key = "bot_av_profile") {
                        BotAVProfileHeader(
                            bot = bot,
                            host = host,
                            hostName = hostState.name,
                            online = isOnline,
                            waitingCount = waitingTasksCount,
                            activeCount = runningTasksCount + taskSections.queued.size,
                        )
                    }

                    // Offline banner
                    if (!isOnline) {
                        item(key = "bot_offline") {
                            BotStatusBannerCard(
                                icon = KettuIcon.WifiOff,
                                title = KettuStrings.tf("%@ is offline", hostState.name),
                                subtitle = KettuStrings.t("Showing cached chats and tasks until reconnected."),
                                toneColor = colors.ink2,
                                bgColor = colors.subtle,
                                actionLabel = KettuStrings.t("Retry"),
                                onAction = { host.remote?.retry() },
                            )
                        }
                    }

                    // Paused banner
                    if (bot.paused) {
                        item(key = "bot_paused") {
                            val heldCalls = bot.pausedCalls.orEmpty()
                            BotStatusBannerCard(
                                icon = KettuIcon.Pause,
                                title = KettuStrings.t("Bot is paused"),
                                subtitle = if (heldCalls.isNotEmpty()) {
                                    KettuStrings.tf("%lld incoming calls held while paused", heldCalls.size.toLong())
                                } else {
                                    KettuStrings.t("Scheduled triggers and incoming channel replies are paused.")
                                },
                                toneColor = colors.att,
                                bgColor = colors.attTint,
                                actionLabel = if (isOnline) KettuStrings.t("Resume") else null,
                                onAction = { host.setBotPaused(bot.id, false) },
                                secondaryLabel = if (heldCalls.isNotEmpty()) KettuStrings.t("Review") else null,
                                onSecondary = { showPausedCalls = true },
                            )
                        }
                    }

                    // Desktop A·V Segmented Bar (Tasks | Memory | Files) + Compact Preview
                    item(key = "bot_av_segments") {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 16.dp),
                            verticalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            BotAVSegmentedBar(
                                selected = selectedSegment,
                                onSelect = { selectedSegment = it },
                                waitingTasksCount = waitingTasksCount,
                                memoryProposalsCount = pendingMemoryProposals.size,
                            )
                            BotAVSegmentPreview(
                                app = app,
                                host = host,
                                bot = bot,
                                selected = selectedSegment,
                                taskSections = taskSections,
                                memoryEntries = memoryEntries,
                                memoryProposals = pendingMemoryProposals,
                                memoryOverview = memoryOverview,
                                spaceList = spaceList,
                                isOnline = isOnline,
                                onNavigate = onNavigate,
                                onOpenFull = { sec -> onNavigate(AppRoute.BotPanel(host.id, bot.id, sec)) },
                                onOpenTask = { reqId -> onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, reqId)) },
                                onOpenChat = { cid -> onNavigate(AppRoute.BotChat(host.id, bot.id, cid)) },
                                onOpenSession = { sid -> onNavigate(AppRoute.Session(SessionRef(host.id, sid))) },
                                onOpenPausedCalls = { showPausedCalls = true },
                                onMemoryChanged = ::reloadMemories,
                            )
                        }
                    }

                    // Conversations header ("Chats · One shared memory" + "+ New")
                    item(key = "bot_chats_header") {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(top = 4.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            HorizontalDivider(
                                thickness = 0.5.dp,
                                color = colors.lineSubtle,
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 20.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = KettuStrings.tf("Chats (%lld)", activeChats.size.toLong()),
                                    style = KettuType.section.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                )
                                Text(
                                    text = KettuStrings.t("One shared memory"),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (isOnline) {
                                    Text(
                                        text = KettuStrings.t("+ New"),
                                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.control,
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(8.dp))
                                            .clickable(enabled = !creatingChat, onClick = ::startNewChat)
                                            .padding(horizontal = 6.dp, vertical = 3.dp),
                                    )
                                }
                            }
                        }
                    }

                    // Search bar (when 2+ chats exist or query non-empty)
                    if (allChats.size >= 2 || searchQuery.isNotEmpty()) {
                        item(key = "bot_chat_search") {
                            BotPageSearchField(
                                value = searchQuery,
                                onValueChange = { searchQuery = it },
                                placeholder = KettuStrings.tf("Search %lld chats", allChats.size.toLong()),
                                modifier = Modifier.padding(horizontal = 16.dp),
                            )
                        }
                    }

                    // Default chat section
                    if (visibleDefault != null) {
                        item(key = "section_default_hdr") {
                            BotChatSectionHeader(KettuStrings.t("Default"))
                        }
                        item(key = "default_chat_${visibleDefault.id}") {
                            BotChatRowItem(
                                bot = bot,
                                host = host,
                                hostState = hostState,
                                chat = visibleDefault,
                                isDefault = true,
                                sessionsById = sessionsById,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                canDismiss = isOnline && canDismissChat(visibleDefault),
                                canDelete = isOnline && canDeleteChat(visibleDefault),
                                isOnline = isOnline,
                                onClick = { onNavigate(AppRoute.BotChat(host.id, bot.id, visibleDefault.id)) },
                                onRename = {
                                    renameText = visibleDefault.title
                                    renamingChat = visibleDefault
                                },
                                onSetDefault = null,
                                onArchive = { archiveWithUndo(visibleDefault) },
                                onRestore = { scope.launch { host.restoreBotChat(bot.id, visibleDefault.id) } },
                                onDelete = { deletingChat = visibleDefault },
                            )
                        }
                    }

                    // Your chats (parallel user chats)
                    if (visibleUserChats.isNotEmpty()) {
                        item(key = "section_user_hdr") {
                            BotChatSectionHeader(KettuStrings.t("Your chats"), count = visibleUserChats.size)
                        }
                        val uniqueUserChats = LazyListKeyUtils.deduplicateByKey(visibleUserChats) { it.id }
                        items(uniqueUserChats, key = { "user_chat_${it.id}" }) { chat ->
                            BotChatRowItem(
                                bot = bot,
                                host = host,
                                hostState = hostState,
                                chat = chat,
                                isDefault = false,
                                sessionsById = sessionsById,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                canDismiss = isOnline && canDismissChat(chat),
                                canDelete = isOnline && canDeleteChat(chat),
                                isOnline = isOnline,
                                onClick = { onNavigate(AppRoute.BotChat(host.id, bot.id, chat.id)) },
                                onRename = {
                                    renameText = chat.title
                                    renamingChat = chat
                                },
                                onSetDefault = if (isOnline && chat.isDefaultCandidate) {
                                    {
                                        scope.launch {
                                            host.setBotDefaultChat(bot.id, chat.id)
                                                .onSuccess { app.showToast(KettuStrings.t("Set as default chat")) }
                                        }
                                    }
                                } else null,
                                onArchive = { archiveWithUndo(chat) },
                                onRestore = { scope.launch { host.restoreBotChat(bot.id, chat.id) } },
                                onDelete = { deletingChat = chat },
                            )
                        }
                    }

                    // Channel chats (1:1 DM & group chats)
                    if (visibleChannelChats.isNotEmpty()) {
                        item(key = "section_channels_hdr") {
                            BotChatSectionHeader(KettuStrings.t("Channels"), count = visibleChannelChats.size)
                        }
                        val uniqueChannelChats = LazyListKeyUtils.deduplicateByKey(visibleChannelChats) { it.id }
                        items(uniqueChannelChats, key = { "channel_chat_${it.id}" }) { chat ->
                            BotChatRowItem(
                                bot = bot,
                                host = host,
                                hostState = hostState,
                                chat = chat,
                                isDefault = false,
                                sessionsById = sessionsById,
                                openedSwipeKey = openedSwipeKey,
                                onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                canDismiss = isOnline && canDismissChat(chat),
                                canDelete = isOnline && canDeleteChat(chat),
                                isOnline = isOnline,
                                onClick = { onNavigate(AppRoute.BotChat(host.id, bot.id, chat.id)) },
                                onRename = {
                                    renameText = chat.title
                                    renamingChat = chat
                                },
                                onSetDefault = null,
                                onArchive = { archiveWithUndo(chat) },
                                onRestore = { scope.launch { host.restoreBotChat(bot.id, chat.id) } },
                                onDelete = { deletingChat = chat },
                            )
                        }
                    }

                    // Collapsible Archived chats section
                    if (visibleArchivedChats.isNotEmpty()) {
                        item(key = "section_archived_toggle") {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { archivedExpanded = !archivedExpanded }
                                    .padding(horizontal = 20.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                KettuIconView(
                                    icon = if (archivedExpanded) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                                    size = 13.dp,
                                    tint = colors.ink3,
                                )
                                Text(
                                    text = KettuStrings.tf("Archived chats (%lld)", visibleArchivedChats.size.toLong()),
                                    style = KettuType.section.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                                    color = colors.ink3,
                                )
                            }
                        }
                        if (archivedExpanded || trimmedQuery.isNotEmpty()) {
                            val uniqueArchivedChats = LazyListKeyUtils.deduplicateByKey(visibleArchivedChats) { it.id }
                            items(uniqueArchivedChats, key = { "archived_chat_${it.id}" }) { chat ->
                                BotChatRowItem(
                                    bot = bot,
                                    host = host,
                                    hostState = hostState,
                                    chat = chat,
                                    isDefault = false,
                                    sessionsById = sessionsById,
                                    openedSwipeKey = openedSwipeKey,
                                    onOpenedSwipeKeyChange = { openedSwipeKey = it },
                                    canDismiss = false,
                                    canDelete = isOnline,
                                    isOnline = isOnline,
                                    onClick = { onNavigate(AppRoute.BotChat(host.id, bot.id, chat.id)) },
                                    onRename = null,
                                    onSetDefault = null,
                                    onArchive = {},
                                    onRestore = {
                                        scope.launch {
                                            host.restoreBotChat(bot.id, chat.id)
                                                .onSuccess { app.showToast(KettuStrings.t("Chat restored")) }
                                        }
                                    },
                                    onDelete = { deletingChat = chat },
                                )
                            }
                        }
                    }

                        if (trimmedQuery.isNotEmpty() &&
                            visibleDefault == null &&
                            visibleUserChats.isEmpty() &&
                            visibleChannelChats.isEmpty() &&
                            visibleArchivedChats.isEmpty()
                        ) {
                            item(key = "no_matches") {
                                BotDetailEmptyStage(
                                    icon = KettuIcon.Search,
                                    title = KettuStrings.t("No matching chats"),
                                    subtitle = KettuStrings.t("Try a different search term."),
                                )
                            }
                        }
                    }

                    // Unified floating Liquid Glass bottom capsule matching ProjectNewSessionBar
                    val newChatEnabled = isOnline && !creatingChat
                    val newChatInteraction = remember { MutableInteractionSource() }
                    val indication = LocalIndication.current
                    Box(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp)
                            .padding(horizontal = 12.dp, vertical = 10.dp)
                            .fillMaxWidth()
                            .alpha(if (isOnline) 1f else 0.5f)
                            .kettuPressScale(
                                pressedScale = 0.97f,
                                enabled = newChatEnabled,
                                interactionSource = newChatInteraction,
                            )
                            .kettuGlass(
                                shape = CircleShape,
                                style = KettuGlassStyle.Tray,
                            )
                            .indication(interactionSource = newChatInteraction, indication = indication)
                            .clickable(
                                interactionSource = newChatInteraction,
                                indication = null,
                                enabled = newChatEnabled,
                                onClick = ::startNewChat,
                            ),
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(54.dp)
                                .padding(start = 18.dp, end = 8.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            if (creatingChat) {
                                DotMatrix(size = 16.dp, color = colors.fox, animated = true)
                            } else {
                                KettuIconView(icon = KettuIcon.NewSession, size = 19.dp, tint = colors.ink2)
                            }
                            Text(
                                text = KettuStrings.tf("New chat with %@", bot.name),
                                style = KettuType.rowTitle.copy(fontSize = 15.5.sp),
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            Row(
                                modifier = Modifier
                                    .height(38.dp)
                                    .clip(CircleShape)
                                    .background(colors.subtle)
                                    .padding(horizontal = 12.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AgentMark(agentId = bot.agentId, size = 15.dp)
                                ModelWithOrigin(
                                    origin = defaultModel.origin,
                                    name = defaultModel.name,
                                    nameStyle = KettuType.buttonSmall,
                                    quietStyle = KettuType.buttonSmall.copy(fontWeight = FontWeight.Normal),
                                    quietColor = colors.ink3,
                                    modifier = Modifier.widthIn(max = 200.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
    }

    // Rename chat dialog
    renamingChat?.let { target ->
        AlertDialog(
            onDismissRequest = { renamingChat = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Rename chat"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                KettuDialogTextField(
                    value = renameText,
                    onValueChange = { renameText = it },
                    placeholder = KettuStrings.t("Chat title"),
                    singleLine = true,
                )
            },
            dismissButton = {
                TextButton(onClick = { renamingChat = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val clean = renameText.trim()
                        renamingChat = null
                        if (clean.isNotEmpty()) {
                            scope.launch {
                                host.renameBotChat(bot.id, target.id, clean)
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Rename failed")) }
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Save"), color = colors.control)
                }
            },
        )
    }

    // Delete chat confirmation with RowDust dissolve
    deletingChat?.let { target ->
        val displayTitle = chatDisplayTitle(target, bot, sessionsById)
        AlertDialog(
            onDismissRequest = { deletingChat = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete chat?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("This permanently deletes “%@”.", displayTitle),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { deletingChat = null }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val cid = target.id
                        deletingChat = null
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        if (dustCoordinator != null) {
                            dustCoordinator.deleteBotChat(
                                host = host,
                                botId = bot.id,
                                chatId = cid,
                                context = context,
                                onError = { app.showToast(it) },
                            )
                        } else {
                            app.launchPersistentAction {
                                host.deleteBotChat(bot.id, cid)
                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Delete failed")) }
                            }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
        )
    }

    if (showPausedCalls) {
        BotPausedCallsSheet(
            bot = bot,
            isOnline = isOnline,
            onResume = {
                showPausedCalls = false
                host.setBotPaused(bot.id, false)
            },
            onDismiss = { showPausedCalls = false },
        )
    }

    if (showQuickDispatch) {
        BotQuickDispatchSheet(
            app = app,
            host = host,
            bot = bot,
            onDispatched = { req ->
                showQuickDispatch = false
                app.showToast(KettuStrings.tf("Dispatched “%@”", req.title.ifBlank { KettuStrings.t("Bot task") }))
                onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id))
            },
            onDismiss = { showQuickDispatch = false },
        )
    }
}

@Composable
private fun BotPageTopBar(
    bot: BotView,
    isOnline: Boolean,
    hasMemoryProposals: Boolean,
    moreMenuOpen: Boolean,
    onMoreMenuChange: (Boolean) -> Unit,
    onBack: () -> Unit,
    onOpenSettings: () -> Unit,
    onNewChat: () -> Unit,
    onQuickDispatch: () -> Unit,
    onOpenWorkRecord: () -> Unit,
    onTogglePause: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .topSafeInsetPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(52.dp)
                .padding(horizontal = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            SessionBackButton(otherWaitingCount = 0, onClick = onBack)

            Spacer(Modifier.weight(1f))

            Box {
                KettuGlassIconButton(
                    icon = KettuIcon.More,
                    contentDescription = KettuStrings.t("More"),
                    onClick = { onMoreMenuChange(true) },
                    tint = colors.ink2,
                    hazeState = null,
                )
                DropdownMenu(
                    expanded = moreMenuOpen,
                    onDismissRequest = { onMoreMenuChange(false) },
                    containerColor = colors.raised,
                ) {
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("New chat"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.NewSession, size = 16.dp, tint = colors.ink) },
                        enabled = isOnline,
                        onClick = {
                            onMoreMenuChange(false)
                            onNewChat()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Quick dispatch…"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Bolt, size = 16.dp, tint = colors.ink) },
                        enabled = isOnline,
                        onClick = {
                            onMoreMenuChange(false)
                            onQuickDispatch()
                        },
                    )
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Work record"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.History, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            onMoreMenuChange(false)
                            onOpenWorkRecord()
                        },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = if (bot.paused) KettuStrings.tf("Resume %@", bot.name) else KettuStrings.tf("Pause %@", bot.name),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                        },
                        leadingIcon = {
                            KettuIconView(
                                icon = if (bot.paused) KettuIcon.Play else KettuIcon.Pause,
                                size = 16.dp,
                                tint = colors.ink,
                            )
                        },
                        enabled = isOnline,
                        onClick = {
                            onMoreMenuChange(false)
                            onTogglePause()
                        },
                    )
                }
            }

            Box {
                KettuGlassIconButton(
                    icon = KettuIcon.Settings,
                    contentDescription = KettuStrings.t("Settings"),
                    onClick = onOpenSettings,
                    tint = colors.ink2,
                    hazeState = null,
                )
                if (hasMemoryProposals) {
                    Box(
                        modifier = Modifier
                            .align(Alignment.TopEnd)
                            .padding(top = 6.dp, end = 6.dp)
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(colors.attDot),
                    )
                }
            }
        }
    }
}

@Composable
private fun BotStatusBannerCard(
    icon: KettuIcon,
    title: String,
    subtitle: String,
    toneColor: Color,
    bgColor: Color,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
    secondaryLabel: String? = null,
    onSecondary: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp),
        shape = RoundedCornerShape(14.dp),
        color = bgColor,
        border = BorderStroke(0.5.dp, colors.lineSubtle),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = icon, size = 16.dp, tint = toneColor)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = title,
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                )
                Text(
                    text = subtitle,
                    style = KettuType.tag,
                    color = colors.ink2,
                )
            }
            if (secondaryLabel != null && onSecondary != null) {
                Text(
                    text = secondaryLabel,
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.card)
                        .clickable(onClick = onSecondary)
                        .padding(horizontal = 9.dp, vertical = 5.dp),
                )
            }
            if (actionLabel != null && onAction != null) {
                Text(
                    text = actionLabel,
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.card)
                        .clickable(onClick = onAction)
                        .padding(horizontal = 9.dp, vertical = 5.dp),
                )
            }
        }
    }
}

@Composable
private fun BotChatSectionHeader(
    title: String,
    count: Int? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp)
            .padding(top = 6.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = title,
            style = KettuType.section.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink3,
        )
        if (count != null && count > 0) {
            Text(text = count.toString(), style = KettuType.tag, color = colors.faint)
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun BotChatRowItem(
    bot: BotView,
    host: HostModel,
    hostState: HostUiState,
    chat: BotChat,
    isDefault: Boolean,
    sessionsById: Map<String, SessionSummary>,
    openedSwipeKey: String?,
    onOpenedSwipeKeyChange: (String?) -> Unit,
    canDismiss: Boolean,
    canDelete: Boolean,
    isOnline: Boolean,
    onClick: () -> Unit,
    onRename: (() -> Unit)?,
    onSetDefault: (() -> Unit)?,
    onArchive: () -> Unit,
    onRestore: () -> Unit,
    onDelete: () -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    var menuOpen by remember(chat.id) { mutableStateOf(false) }

    val session = chat.sessionId?.let { sessionsById[it] }
    val isRunning = session?.status?.isRunning == true
    val isWaiting = session != null && (session.attention == SessionAttention.PERMISSION || session.permissionCount > 0)
    val isUnread = chat.unread == true || session?.attention == SessionAttention.UNREAD
    val title = chatDisplayTitle(chat, bot, sessionsById)
    val preview = chatPreviewText(chat, sessionsById)
    val timeText = BotV2Labels.formatRelativeTime(
        (session?.updatedAt ?: chat.updatedAt).takeIf { it > 0.0 },
    )
    val channelBadge = remember(chat.channel, hostState.botChannels) {
        val chKey = chat.channel?.channelKey ?: return@remember null
        val chView = hostState.botChannels.firstOrNull { it.channelKey == chKey }
        chView?.displayShortLabel ?: chKey.substringAfterLast(':')
    }

    val trailingActions = buildList {
        if (chat.archived && isOnline) {
            add(
                SwipeRowAction(
                    icon = KettuIcon.Undo,
                    label = KettuStrings.t("Restore"),
                    backgroundColor = colors.control,
                    onClick = onRestore,
                ),
            )
        } else if (canDismiss) {
            add(
                SwipeRowAction(
                    icon = KettuIcon.Archive,
                    label = if (chat.kind == BotChatKind.CHANNEL) KettuStrings.t("Close") else KettuStrings.t("Archive"),
                    backgroundColor = colors.info,
                    onClick = onArchive,
                ),
            )
        }
        if (canDelete) {
            add(
                SwipeRowAction(
                    icon = KettuIcon.Trash,
                    label = KettuStrings.t("Delete"),
                    backgroundColor = colors.danger,
                    onClick = onDelete,
                ),
            )
        }
    }

    val dustKey = DustKey.botChat(host.id, bot.id, chat.id)
    val rowShape = RoundedCornerShape(14.dp)

    Box(modifier = Modifier.padding(horizontal = 16.dp)) {
        SwipeRevealRow(
            itemKey = "botchat_${chat.id}",
            openedKey = openedSwipeKey,
            onOpenedKeyChange = onOpenedSwipeKeyChange,
            trailingActions = trailingActions,
            contentBackground = colors.card,
            idleBackground = Color.Transparent,
            modifier = Modifier
                .clip(rowShape)
                .dustAnchor(key = dustKey, part = DustPart.Primary, background = colors.app),
        ) { isRevealed, close ->
            Box {
                Surface(
                    shape = rowShape,
                    color = colors.card,
                    border = BorderStroke(0.5.dp, colors.line),
                    modifier = Modifier
                        .fillMaxWidth()
                        .swipeRevealSemantics()
                        .combinedClickable(
                            onClick = {
                                if (isRevealed) close() else onClick()
                            },
                            onLongClick = {
                                haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                                menuOpen = true
                            },
                        ),
                ) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .alpha(if (chat.archived) 0.72f else 1f)
                            .padding(horizontal = 13.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        Box(modifier = Modifier.size(22.dp), contentAlignment = Alignment.Center) {
                            when {
                                isRunning -> DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                                isWaiting -> Box(
                                    modifier = Modifier
                                        .size(9.dp)
                                        .clip(CircleShape)
                                        .background(colors.attDot),
                                )
                                isUnread -> Box(
                                    modifier = Modifier
                                        .size(9.dp)
                                        .clip(CircleShape)
                                        .background(colors.control),
                                )
                                chat.kind == BotChatKind.CHANNEL -> KettuIconView(
                                    icon = if (chat.isOutsideGroup) KettuIcon.Users else KettuIcon.Plug,
                                    size = 16.dp,
                                    tint = colors.ink3,
                                )
                                else -> KettuIconView(
                                    icon = KettuIcon.Chat,
                                    size = 16.dp,
                                    tint = if (isDefault) colors.control else colors.ink3,
                                )
                            }
                        }

                        Column(
                            modifier = Modifier.weight(1f),
                            verticalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = title,
                                    style = KettuType.rowTitle.copy(
                                        fontSize = 15.sp,
                                        fontWeight = if (isUnread || isWaiting) FontWeight.SemiBold else FontWeight.Medium,
                                    ),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                if (channelBadge != null) {
                                    BotMiniTag(
                                        text = channelBadge,
                                        fg = colors.info,
                                        bg = colors.infoTint,
                                    )
                                }
                                if (chat.isOutsideGroup) {
                                    BotMiniTag(
                                        text = KettuStrings.t("Group"),
                                        fg = colors.ink2,
                                        bg = colors.subtle,
                                    )
                                }
                            }
                            if (preview.isNotBlank()) {
                                Text(
                                    text = preview,
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }

                        Column(
                            horizontalAlignment = Alignment.End,
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            if (timeText.isNotBlank()) {
                                Text(text = timeText, style = KettuType.tag.tabular, color = colors.faint)
                            }
                            if (isWaiting) {
                                Text(
                                    text = KettuStrings.t("Needs you"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.att,
                                )
                            }
                        }
                    }
                }

                DropdownMenu(
                    expanded = menuOpen,
                    onDismissRequest = { menuOpen = false },
                    containerColor = colors.raised,
                ) {
                    if (onRename != null && isOnline) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Rename"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Edit, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onRename()
                            },
                        )
                    }
                    if (onSetDefault != null) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Set as default chat"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Home, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onSetDefault()
                            },
                        )
                    }
                    if (chat.archived && isOnline) {
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Restore"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Undo, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onRestore()
                            },
                        )
                    } else if (canDismiss) {
                        DropdownMenuItem(
                            text = {
                                Text(
                                    text = if (chat.kind == BotChatKind.CHANNEL) KettuStrings.t("Close chat") else KettuStrings.t("Archive"),
                                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                    color = colors.ink,
                                )
                            },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Archive, size = 16.dp, tint = colors.ink) },
                            onClick = {
                                menuOpen = false
                                onArchive()
                            },
                        )
                    }
                    if (canDelete) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                        DropdownMenuItem(
                            text = { Text(KettuStrings.t("Delete"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.dangerStrong) },
                            leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong) },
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
}

@Composable
private fun BotPageSearchField(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .height(40.dp)
            .clip(shape)
            .background(colors.card)
            .border(0.5.dp, colors.line, shape)
            .padding(horizontal = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty()) {
                Text(placeholder, style = KettuType.facts.copy(fontSize = 14.5.sp), color = colors.faint)
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                singleLine = true,
                textStyle = KettuType.facts.copy(fontSize = 14.5.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (value.isNotEmpty()) {
            KettuIconView(
                icon = KettuIcon.XCircle,
                size = 15.dp,
                tint = colors.faint,
                modifier = Modifier.clickable { onValueChange("") },
            )
        }
    }
}

/** Modal sheet listing incoming external calls held while a Bot is paused. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotPausedCallsSheet(
    bot: BotView,
    isOnline: Boolean,
    onResume: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val calls = bot.pausedCalls.orEmpty()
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
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Held while paused"),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Done"), color = colors.control)
                }
            }
            if (calls.isEmpty()) {
                Text(
                    text = KettuStrings.t("No calls were held while paused."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            } else {
                BotFormSectionCard {
                    calls.forEachIndexed { idx, call ->
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 11.dp),
                            verticalArrangement = Arrangement.spacedBy(4.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                BotMiniTag(
                                    text = if (call.source == BotPausedCall.Source.WEBHOOK) {
                                        KettuStrings.t("Webhook")
                                    } else {
                                        KettuStrings.t("Channel")
                                    },
                                    fg = colors.info,
                                    bg = colors.infoTint,
                                )
                                Text(
                                    text = call.chatTitle?.takeIf { it.isNotBlank() } ?: call.title.ifBlank { bot.name },
                                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = BotV2Labels.formatRelativeTime(call.at),
                                    style = KettuType.tag.tabular,
                                    color = colors.faint,
                                )
                            }
                            if (call.text.isNotBlank()) {
                                Text(
                                    text = call.text,
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                    maxLines = 3,
                                    overflow = TextOverflow.Ellipsis,
                                )
                            }
                        }
                        if (idx < calls.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
            if (isOnline && bot.paused) {
                KettuButton(
                    text = KettuStrings.t("Resume Bot"),
                    icon = KettuIcon.Play,
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = onResume,
                )
            }
        }
    }
}

internal fun chatDisplayTitle(
    chat: BotChat,
    bot: BotView,
    sessionsById: Map<String, SessionSummary>,
): String {
    chat.title.trim().takeIf { it.isNotEmpty() }?.let { return it }
    chat.channel?.chatTitle?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
    chat.sessionId?.let { sid ->
        sessionsById[sid]?.title?.trim()?.takeIf { it.isNotEmpty() }?.let { return it }
    }
    return if (bot.isDefaultChat(chat)) {
        KettuStrings.tf("Chat with %@", bot.name)
    } else {
        KettuStrings.t("New chat")
    }
}

internal fun chatPreviewText(
    chat: BotChat,
    sessionsById: Map<String, SessionSummary>,
): String {
    val session = chat.sessionId?.let { sessionsById[it] }
    if (session != null) {
        if (session.attention == SessionAttention.PERMISSION || session.permissionCount > 0) {
            return KettuStrings.t("Waiting for your approval")
        }
        BackgroundWords.of(session)?.let { return it }
        if (session.status.isRunning) return KettuStrings.t("Working…")
        val sessionTitle = session.title?.trim().orEmpty()
        if (sessionTitle.isNotEmpty() && sessionTitle != chat.title) return sessionTitle
    }
    return if (chat.sessionId == null) {
        KettuStrings.t("Start a conversation")
    } else {
        ""
    }
}
