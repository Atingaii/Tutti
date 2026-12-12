package cn.sparkon.tutti.ui.bots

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
import androidx.compose.foundation.layout.statusBarsPadding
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
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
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
import cn.sparkon.tutti.ui.common.LocalDustCoordinator
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.DustKey
import cn.sparkon.tutti.ui.common.DustPart
import cn.sparkon.tutti.ui.common.bottomSafeInsetPadding
import cn.sparkon.tutti.ui.common.dustAnchor
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotPausedCall
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotTaskSections
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionSummary
import java.util.UUID

/**
 * Bot v3 Multi-Chat Hub matching iOS `BotPage.swift`:
 * - Top bar: circular Back button, Bot origami avatar + name + handle/host, Settings gear (with memory proposal dot) + `…` menu
 * - Offline & paused banners (with Resume and `BotPausedCallsSheet`)
 * - Bot v3 overview header: 2 dynamic work tiles (`Tasks`, `Workspace`) + dedicated single-row `Bot memory` entry card
 * - Search bar (`Search N chats`), `Default` chat section, `Your chats`, `Channels`, collapsible `Archived chats`
 * - Swipe actions (Archive/Close/Restore), context menus (Rename, Set as default, Archive, Delete with dust dissolve)
 * - Floating bottom bar (`New chat with <Bot>` + default model pill)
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
    LaunchedEffect(host.id, botId, isOnline) {
        if (isOnline) {
            host.refreshBot(botId)
            host.refreshBotMemoryProposals(botId)
            host.botSpaceList(botId).onSuccess { spaceList = it }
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
                .statusBarsPadding(),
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
                    app.showToast(
                        message = label,
                        actionLabel = KettuStrings.t("Undo"),
                        onAction = {
                            scope.launch { host.restoreBotChat(bot.id, chat.id) }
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

    val defaultModelLabel = remember(bot.agentId, bot.model, hostState.agents) {
        bot.model?.takeIf { it.isNotBlank() }
            ?: hostState.agents.firstOrNull { it.id == bot.agentId }?.name
            ?: bot.agentId
    }

    val hazeState = rememberKettuHazeState()

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
        Column(
            modifier = Modifier
                .fillMaxSize()
                .background(colors.app),
        ) {
            // Top bar
            BotPageTopBar(
                bot = bot,
                host = host,
                hostName = hostState.name,
                isOnline = isOnline,
                hasMemoryProposals = pendingMemoryProposals.isNotEmpty(),
                moreMenuOpen = moreMenuOpen,
                onMoreMenuChange = { moreMenuOpen = it },
                onBack = onBack,
                onOpenSettings = { onNavigate(AppRoute.BotSettings(host.id, bot.id, BotSettingsTab.Brain)) },
                onNewChat = ::startNewChat,
                onQuickDispatch = { showQuickDispatch = true },
                onOpenTasks = { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Tasks)) },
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
                    contentPadding = PaddingValues(top = 10.dp, bottom = 104.dp),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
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

                // Bot v3 overview header: 2 dynamic work tiles (Tasks + Workspace) + single-row Bot memory entry
                item(key = "bot_v3_overview") {
                    BotOverviewHeader(
                        waitingTasksCount = waitingTasksCount,
                        activeTasksCount = runningTasksCount + taskSections.queued.size,
                        spaceCount = spaceList?.totalFileCount,
                        spaceBytes = spaceList?.totalBytes,
                        memoryCount = bot.memoryCount,
                        memoryProposals = pendingMemoryProposals,
                        onOpenTasks = { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Tasks)) },
                        onOpenWorkspace = { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Space)) },
                        onOpenMemory = { onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Memory)) },
                        modifier = Modifier.padding(horizontal = 16.dp),
                    )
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
                    item(key = "chat_${visibleDefault.id}") {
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
                    items(visibleUserChats, key = { "chat_${it.id}" }) { chat ->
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
                    items(visibleChannelChats, key = { "chat_${it.id}" }) { chat ->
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
                        items(visibleArchivedChats, key = { "archived_${it.id}" }) { chat ->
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
                            Text(
                                text = defaultModelLabel,
                                style = KettuType.buttonSmall,
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.widthIn(max = 120.dp),
                            )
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
                            scope.launch {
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
    host: HostModel,
    hostName: String,
    isOnline: Boolean,
    hasMemoryProposals: Boolean,
    moreMenuOpen: Boolean,
    onMoreMenuChange: (Boolean) -> Unit,
    onBack: () -> Unit,
    onOpenSettings: () -> Unit,
    onNewChat: () -> Unit,
    onQuickDispatch: () -> Unit,
    onOpenTasks: () -> Unit,
    onTogglePause: () -> Unit,
) {
    val colors = Palette.colors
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
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            SessionBackButton(otherWaitingCount = 0, onClick = onBack)

            BotAvatarView(
                avatar = bot.avatar,
                name = bot.name,
                size = 34.dp,
                botId = bot.id,
                host = host,
                status = bot.effectiveStatus,
                showStatusDot = true,
                unread = bot.unread,
                isPrivate = bot.isPrivate,
                offline = !isOnline,
                ground = colors.app,
            )

            Column(
                modifier = Modifier
                    .weight(1f)
                    .padding(horizontal = 4.dp),
                verticalArrangement = Arrangement.spacedBy(1.dp),
            ) {
                Text(
                    text = bot.name,
                    style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                val subtitle = buildList {
                    if (bot.handle.isNotBlank()) add("@${bot.handle}")
                    if (hostName.isNotBlank()) add(hostName)
                }.joinToString(" · ")
                if (subtitle.isNotBlank()) {
                    Text(
                        text = subtitle,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            // Unified circular Liquid Glass Settings & More buttons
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
                        text = { Text(KettuStrings.t("Tasks"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.TaskDaily, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            onMoreMenuChange(false)
                            onOpenTasks()
                        },
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    DropdownMenuItem(
                        text = {
                            Text(
                                text = if (bot.paused) KettuStrings.t("Resume Bot") else KettuStrings.t("Pause Bot"),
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
                    DropdownMenuItem(
                        text = { Text(KettuStrings.t("Bot settings"), style = KettuType.rowTitle.copy(fontSize = 14.5.sp), color = colors.ink) },
                        leadingIcon = { KettuIconView(icon = KettuIcon.Settings, size = 16.dp, tint = colors.ink) },
                        onClick = {
                            onMoreMenuChange(false)
                            onOpenSettings()
                        },
                    )
                }
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
    }
}

@Composable
private fun BotOverviewHeader(
    waitingTasksCount: Int,
    activeTasksCount: Int,
    spaceCount: Int?,
    spaceBytes: Long?,
    memoryCount: Int,
    memoryProposals: List<BotMemoryProposal>,
    onOpenTasks: () -> Unit,
    onOpenWorkspace: () -> Unit,
    onOpenMemory: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val tasksWaiting = waitingTasksCount > 0
    val tasksRunning = !tasksWaiting && activeTasksCount > 0
    val totalActive = waitingTasksCount + activeTasksCount
    val tasksFigure = when {
        totalActive > 0 -> totalActive.toString()
        else -> "0"
    }
    val tasksSubtitle = when {
        tasksWaiting && activeTasksCount > 0 ->
            KettuStrings.tf("%lld waiting · %lld active", waitingTasksCount.toLong(), activeTasksCount.toLong())
        tasksWaiting -> KettuStrings.t("Needs your attention")
        tasksRunning -> KettuStrings.t("In progress")
        else -> KettuStrings.t("Idle")
    }
    val workspaceSubtitle = if (spaceBytes != null && spaceBytes > 0L) {
        BotV2Labels.formatBytes(spaceBytes)
    } else {
        KettuStrings.t("notes / inbox")
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            BotWorkTile(
                icon = KettuIcon.TaskDaily,
                iconTint = if (tasksRunning) colors.online else colors.ink2,
                title = KettuStrings.t("Tasks"),
                subtitle = tasksSubtitle,
                figure = tasksFigure,
                figureMuted = !tasksWaiting && !tasksRunning,
                attention = tasksWaiting,
                running = tasksRunning,
                onClick = onOpenTasks,
                modifier = Modifier.weight(1f),
            )
            BotWorkTile(
                icon = KettuIcon.Folder,
                iconTint = colors.folder,
                title = KettuStrings.t("Workspace"),
                subtitle = workspaceSubtitle,
                figure = spaceCount?.toString() ?: "—",
                figureMuted = (spaceCount ?: 0) == 0,
                attention = false,
                running = false,
                onClick = onOpenWorkspace,
                modifier = Modifier.weight(1f),
            )
        }

        BotMemoryEntryRow(
            memoryCount = memoryCount,
            memoryProposals = memoryProposals,
            onClick = onOpenMemory,
        )
    }
}

@Composable
private fun BotWorkTile(
    icon: KettuIcon,
    iconTint: Color,
    title: String,
    subtitle: String,
    figure: String,
    figureMuted: Boolean,
    attention: Boolean,
    running: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(16.dp)
    Surface(
        modifier = modifier
            .clip(shape)
            .clickable(onClick = onClick),
        shape = shape,
        color = if (attention) colors.attTint else colors.subtle,
        border = BorderStroke(0.5.dp, if (attention) colors.attRing else colors.lineSubtle),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(9.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Box(
                    modifier = Modifier
                        .size(30.dp)
                        .clip(CircleShape)
                        .background(
                            when {
                                attention -> colors.attDot
                                colors.isDark -> Color.White.copy(alpha = 0.09f)
                                else -> colors.card
                            },
                        )
                        .border(
                            width = 0.5.dp,
                            color = when {
                                attention -> Color.Transparent
                                colors.isDark -> Color.White.copy(alpha = 0.08f)
                                else -> colors.lineSubtle
                            },
                            shape = CircleShape,
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = icon,
                        size = 15.dp,
                        tint = if (attention) Color.White else iconTint,
                    )
                }
                Text(
                    text = figure,
                    style = KettuType.navTitle.copy(
                        fontSize = 22.sp,
                        fontWeight = if (figureMuted) FontWeight.SemiBold else FontWeight.Bold,
                    ).tabular,
                    color = when {
                        attention -> colors.att
                        figureMuted -> colors.ink3
                        else -> colors.ink
                    },
                    maxLines = 1,
                )
            }

            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = title,
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = if (attention) colors.att else colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    if (running) {
                        DotMatrix(size = 9.dp, color = colors.online, animated = true)
                    }
                }
                Text(
                    text = subtitle,
                    style = KettuType.tag.copy(
                        fontSize = 11.5.sp,
                        fontWeight = if (attention) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = if (attention) colors.att else colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

@Composable
private fun BotMemoryEntryRow(
    memoryCount: Int,
    memoryProposals: List<BotMemoryProposal>,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val proposalCount = memoryProposals.size
    val hasProposals = proposalCount > 0
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .clickable(onClick = onClick),
        shape = shape,
        color = colors.subtle,
        border = BorderStroke(0.5.dp, if (hasProposals) colors.attRing else colors.lineSubtle),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(RoundedCornerShape(9.dp))
                    .background(if (hasProposals) colors.attTint else colors.primaryBg),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Idea,
                    size = 15.dp,
                    tint = if (hasProposals) colors.att else colors.primaryInk,
                )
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
                        text = KettuStrings.t("Bot memory"),
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Surface(
                        shape = CircleShape,
                        color = colors.card,
                        border = BorderStroke(0.5.dp, colors.lineSubtle),
                    ) {
                        Text(
                            text = KettuStrings.tf("^[%lld entry](inflect: true)", memoryCount.toLong()),
                            style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium).tabular,
                            color = colors.ink2,
                            modifier = Modifier.padding(horizontal = 6.5.dp, vertical = 2.dp),
                            maxLines = 1,
                        )
                    }
                }
                val subtitle = if (hasProposals) {
                    val firstTitle = memoryProposals.firstOrNull()?.title.orEmpty()
                    if (firstTitle.isBlank()) {
                        KettuStrings.tf("^[%lld proposal](inflect: true) waiting for your review", proposalCount.toLong())
                    } else {
                        KettuStrings.tf("%lld waiting · %@", proposalCount.toLong(), firstTitle)
                    }
                } else {
                    KettuStrings.t("Shared across every chat")
                }
                Text(
                    text = subtitle,
                    style = KettuType.tag.copy(
                        fontSize = 12.sp,
                        fontWeight = if (hasProposals) FontWeight.Medium else FontWeight.Normal,
                    ),
                    color = if (hasProposals) colors.att else colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (hasProposals) {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(colors.attDot),
                )
            }
            KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.faint)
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
            idleBackground = colors.app,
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
