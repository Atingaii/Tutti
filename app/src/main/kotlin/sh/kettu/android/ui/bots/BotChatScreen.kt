package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.AnnounceItemByItself
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.AnswerPauseScope
import cn.sparkon.tutti.ui.common.AnswerableItem
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectHorizontalDragGestures
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.LazyListState
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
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
import androidx.compose.runtime.SideEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.key
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.focus.FocusRequester
import androidx.compose.ui.focus.focusRequester
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.input.key.Key
import androidx.compose.ui.input.key.KeyEventType
import androidx.compose.ui.input.key.isAltPressed
import androidx.compose.ui.input.key.isCtrlPressed
import androidx.compose.ui.input.key.isMetaPressed
import androidx.compose.ui.input.key.isShiftPressed
import androidx.compose.ui.input.key.key
import androidx.compose.ui.input.key.onPreviewKeyEvent
import androidx.compose.ui.input.key.type
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.SubcomposeLayout
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.TextFieldValue
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.RequestAnswerer
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.shouldApplyDeferredNavigation
import java.util.concurrent.atomic.AtomicBoolean
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.app.botEffortPicks
import cn.sparkon.tutti.app.draftWithQuote
import cn.sparkon.tutti.app.failureWords
import cn.sparkon.tutti.app.modelOrigin
import cn.sparkon.tutti.app.resolveBotActiveModelLabel
import cn.sparkon.tutti.app.resolveBotComposerOptions
import cn.sparkon.tutti.app.resolveBotModeOption
import cn.sparkon.tutti.app.resolvePendingSwitchOptions
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.view
import cn.sparkon.tutti.ui.composer.ComposerActionControls
import cn.sparkon.tutti.ui.composer.ComposerFooterMetric
import cn.sparkon.tutti.ui.composer.ComposerFooterMetricsRow
import cn.sparkon.tutti.ui.composer.ComposerFooterMetricsTier
import cn.sparkon.tutti.ui.composer.ComposerModeAndModel
import cn.sparkon.tutti.ui.composer.ComposerModeIconButton
import cn.sparkon.tutti.ui.composer.ComposerPlusButton
import cn.sparkon.tutti.ui.composer.HostSystemIconWithSignal
import cn.sparkon.tutti.ui.composer.ModeSwitchBanner
import cn.sparkon.tutti.ui.composer.PermissionModeSheet
import cn.sparkon.tutti.ui.composer.SessionInfoSheet
import cn.sparkon.tutti.ui.composer.SuggestionInlineOverlay
import cn.sparkon.tutti.ui.composer.SwitchAgentBanner
import cn.sparkon.tutti.ui.composer.TrayConnectionBadge
import cn.sparkon.tutti.ui.composer.TwoPartTrayPlaceLayout
import cn.sparkon.tutti.ui.composer.buildComposerFooterModel
import cn.sparkon.tutti.ui.composer.buildPromptCacheFooterIndicator
import cn.sparkon.tutti.ui.composer.formatPendingSwitchConfigSummary
import cn.sparkon.tutti.ui.composer.nextPromptCacheTickDelayMs
import cn.sparkon.tutti.ui.composer.programmaticDraftValue
import cn.sparkon.tutti.ui.composer.reconcileComposerDraft
import cn.sparkon.tutti.ui.composer.resolveComposerActionControls
import cn.sparkon.tutti.ui.composer.resolveComposerFooterTierPlan
import cn.sparkon.tutti.ui.composer.resolveComposerTightestLimitWindow
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.BotPermissionMode
import sh.kettu.kit.model.BotTargetMode
import sh.kettu.kit.model.ComposerTrayFoldPolicy
import sh.kettu.kit.model.ModelOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.resolvePromptCacheSnapshot
import java.util.UUID
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AttentionCountBadge
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuDialogTextField
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LinkTapDecision
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.ProjectFolderMark
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.collectKeyedHostStates
import cn.sparkon.tutti.ui.common.createRemoteMediaViewerImage
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.rememberBottomRowHorizontalPadding
import cn.sparkon.tutti.ui.common.rememberImeVisibleState
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.common.routeLinkTap
import cn.sparkon.tutti.ui.common.shareImage
import cn.sparkon.tutti.ui.composer.AttachmentPickMode
import cn.sparkon.tutti.ui.composer.ComposerAttachmentCardsStrip
import cn.sparkon.tutti.ui.composer.ComposerBottomBackdrop
import cn.sparkon.tutti.ui.composer.ComposerContextChips
import cn.sparkon.tutti.ui.composer.KettuGlassComposerTray
import cn.sparkon.tutti.ui.composer.ModelComposerPill
import cn.sparkon.tutti.ui.composer.ModelPickerSheet
import cn.sparkon.tutti.ui.composer.PlusSheetActionRow
import cn.sparkon.tutti.ui.composer.QueuedPromptsStrip
import cn.sparkon.tutti.ui.composer.UnsentMessagesStrip
import cn.sparkon.tutti.ui.composer.UnsureSendNotice
import cn.sparkon.tutti.ui.composer.readUriAttachment
import cn.sparkon.tutti.ui.composer.rememberMultiAttachmentPickers
import cn.sparkon.tutti.ui.genui.GenUiTimelineCard
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.system.ApkInstaller
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import cn.sparkon.tutti.ui.requests.DecisionCompareSheet
import cn.sparkon.tutti.ui.requests.DecisionThreadCard
import cn.sparkon.tutti.ui.requests.InlineQuestionsThreadCard
import cn.sparkon.tutti.ui.requests.PendingDeliveryDock
import cn.sparkon.tutti.ui.requests.RequestDock
import cn.sparkon.tutti.ui.requests.RequestInteractiveContent
import cn.sparkon.tutti.ui.requests.partitionBottomDockRequests
import cn.sparkon.tutti.ui.requests.reconcileDeliveryDockState
import cn.sparkon.tutti.ui.requests.rememberProblemReportCardController
import cn.sparkon.tutti.ui.routines.RoutineChangeTimelineCard
import cn.sparkon.tutti.ui.session.AgentReplyBlock
import cn.sparkon.tutti.ui.session.ArtifactRow
import cn.sparkon.tutti.ui.session.CompactionCard
import cn.sparkon.tutti.ui.session.ControlNoteRow
import cn.sparkon.tutti.ui.session.ConversationImage
import cn.sparkon.tutti.ui.session.ChangesCard
import cn.sparkon.tutti.ui.session.FileAccessTimelineRow
import cn.sparkon.tutti.ui.session.GitEventRow
import cn.sparkon.tutti.ui.session.KettuDividerRow
import cn.sparkon.tutti.ui.session.KettuEventLine
import cn.sparkon.tutti.ui.session.McpChangeTimelineItem
import cn.sparkon.tutti.ui.session.NoticeCard
import cn.sparkon.tutti.ui.session.NoticeCardActions
import cn.sparkon.tutti.ui.session.PluginDenialCard
import cn.sparkon.tutti.ui.session.ReaderScroll
import cn.sparkon.tutti.ui.session.RemoteDelegationRow
import cn.sparkon.tutti.ui.session.RemoteMediaPlayerDialog
import cn.sparkon.tutti.ui.session.SessionJumpButton
import cn.sparkon.tutti.ui.session.ThreadJumpControl
import cn.sparkon.tutti.ui.session.TranscriptFollowScrollMode
import cn.sparkon.tutti.ui.session.VisibleTranscriptRow
import cn.sparkon.tutti.ui.session.WAITING_CARD_HIGHLIGHT_DURATION_MS
import cn.sparkon.tutti.ui.session.WaitingBelowChip
import cn.sparkon.tutti.ui.session.WaitingCardHighlightFrame
import cn.sparkon.tutti.ui.session.WorkingFooterRow
import cn.sparkon.tutti.ui.session.activeWorkGroupSpinnerStepId
import cn.sparkon.tutti.ui.session.answerableCards
import cn.sparkon.tutti.ui.session.distanceToEnd
import cn.sparkon.tutti.ui.session.findFirstWaitingCardTarget
import cn.sparkon.tutti.ui.session.findTranscriptIndexForEntry
import cn.sparkon.tutti.ui.session.followTailDeltaSync
import cn.sparkon.tutti.ui.session.rememberActiveTurnSpinnerOwner
import cn.sparkon.tutti.ui.session.resolveHistoryScrollAnchor
import cn.sparkon.tutti.ui.session.resolveNoticeCardActionsMap
import cn.sparkon.tutti.ui.session.resolveThreadJumpControl
import cn.sparkon.tutti.ui.session.resolveTranscriptFollowAction
import cn.sparkon.tutti.ui.session.scrollToEnd
import cn.sparkon.tutti.ui.session.scrollToWaitingCard
import cn.sparkon.tutti.ui.session.settleToBottom
import cn.sparkon.tutti.ui.session.shouldAutoLoadOlder
import cn.sparkon.tutti.ui.session.showsAgentReplySpinner
import cn.sparkon.tutti.ui.session.showsWorkingFooter
import cn.sparkon.tutti.ui.session.timelineItemMatchesEntryId
import cn.sparkon.tutti.ui.session.waitingCardViewportPosition
import cn.sparkon.tutti.ui.session.SessionTimelineItem
import cn.sparkon.tutti.ui.session.SshAccessTimelineItem
import cn.sparkon.tutti.ui.session.SshAlertCard
import cn.sparkon.tutti.ui.session.SshExecTimelineItem
import cn.sparkon.tutti.ui.session.SubagentCard
import cn.sparkon.tutti.ui.session.TakeoverDivider
import cn.sparkon.tutti.ui.session.TaskDeliveryCard
import cn.sparkon.tutti.ui.session.ThreadRequestTimelineCard
import cn.sparkon.tutti.ui.session.TurnEndRow
import cn.sparkon.tutti.ui.session.EmptyReplyUnderTurn
import cn.sparkon.tutti.ui.session.TurnFooterRow
import cn.sparkon.tutti.ui.session.UnsupportedRow
import cn.sparkon.tutti.ui.session.UserMessageBubble
import cn.sparkon.tutti.ui.session.WorkGroupRow
import cn.sparkon.tutti.ui.session.WorkflowSuggestionTimelineCard
import cn.sparkon.tutti.ui.session.buildViewerGallery
import cn.sparkon.tutti.ui.session.groupSessionTimeline
import cn.sparkon.tutti.ui.session.loadConversationImageBytes
import cn.sparkon.tutti.ui.session.relativeToProject
import sh.kettu.kit.client.dismissFileAccessFallback
import sh.kettu.kit.client.downloadMediaToDir
import sh.kettu.kit.client.undoMemory
import sh.kettu.kit.client.undoSettingsChange
import sh.kettu.kit.model.ActiveSpeed
import sh.kettu.kit.model.AgentProviderRouting
import sh.kettu.kit.model.Attachment
import sh.kettu.kit.model.SessionProviderArg
import sh.kettu.kit.model.SessionProviderView
import sh.kettu.kit.model.BotChannelView
import sh.kettu.kit.model.BotDispatchEntry
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestSourceKind
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotStatus
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.ConfigValue
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.KettuLink
import sh.kettu.kit.model.LocalFileLink
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.ProjectIcon
import java.io.File
import sh.kettu.kit.model.PromptSuggestion
import sh.kettu.kit.model.QueuePresentationState
import sh.kettu.kit.model.QueuedPrompt
import sh.kettu.kit.model.ReturnKeyAction
import sh.kettu.kit.model.ReturnKeyModifiers
import sh.kettu.kit.model.ReturnKeyPolicy
import sh.kettu.kit.model.RunningSendMode
import sh.kettu.kit.model.SshExecPhase
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UnsentMessage
import sh.kettu.kit.model.activeSpeed
import sh.kettu.kit.model.shownEffortLabel
import sh.kettu.kit.model.switches

/**
 * Contact-style Bot coordinator chat screen:
 * - Top bar with 32dp Squircle avatar, live status + connected channel pills, work ledger button, and Pause/Resume.
 * - Reuses the host's main session thread when created (or clean prompt state before first message).
 * - Renders `bot_dispatch` entries as compact 2-line Dispatch Cards with tap-to-open and detach options.
 * - Floats a thumb-zone Approval Dock above the composer whenever any active `bot_work` request awaits approval.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotChatScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    chatId: String = "main",
    draftQuote: String? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
) {
    @Suppress("UNUSED_VARIABLE")
    val langVersion = LocalLanguageVersion.current
    val colors = Palette.colors
    val context = LocalContext.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()

    val appState by app.state.collectAsState()
    val hostState by host.state.collectAsState()
    val bot = remember(hostState.bots, botId) { hostState.bots.firstOrNull { it.id == botId } }

    if (bot == null) {
        BotMissingView(onBack = onBack)
        return
    }

    val hostChannels = hostState.botChannels
    val botRequests = remember(hostState.botRequests, bot.id) {
        hostState.botRequests.filter { it.botId == bot.id && it.archivedAt == null }
    }
    val sessionsById = remember(hostState.sessions) { hostState.sessions.associateBy { it.id } }

    // Active conversation ID (supports in-place switching via the title chat switcher).
    var selectedChatId by rememberSaveable(host.id, botId, chatId) { mutableStateOf(chatId) }
    val screenActive = remember { AtomicBoolean(true) }
    DisposableEffect(Unit) {
        onDispose { screenActive.set(false) }
    }
    LaunchedEffect(chatId) {
        selectedChatId = chatId
    }

    // Resolve target conversation (default, parallel user chat, channel DM/group, or blank chat).
    val currentChat: BotChat? = remember(bot, selectedChatId) {
        bot.chat(selectedChatId) ?: bot.defaultChat ?: bot.allChats.firstOrNull()
    }
    val activeChatId = currentChat?.id ?: selectedChatId
    val isDefaultChat = bot.isDefaultChat(currentChat)
    val isOutsideGroup = currentChat?.isOutsideGroup == true
    val activeChats = remember(bot.chats, bot.defaultChatId, bot.mainSessionId) {
        bot.allChats.filterNot { it.archived }
    }
    val isSoleEmptyChat = activeChats.size == 1 && activeChats.first().sessionId == null
    val canDismissCurrentChat = currentChat != null && !currentChat.archived &&
        !(isSoleEmptyChat && currentChat.id == activeChats.first().id)
    val canDeleteCurrentChat = currentChat != null &&
        !(isSoleEmptyChat && currentChat.id == activeChats.first().id)
    val chatTitle = currentChat?.let { chatDisplayTitle(it, bot, sessionsById) } ?: bot.name

    // Resolve backing session model lazily once the chat has its sessionId.
    val mainSessionId = currentChat?.sessionId ?: if (bot.chats.isNullOrEmpty()) bot.mainSessionId else null

    // Visibility tracking: clears unread optimistically and re-registers once a blank chat creates its session.
    val screenUuid = remember(host.id, botId, activeChatId) { UUID.randomUUID() }
    DisposableEffect(host.id, botId, mainSessionId) {
        host.botAppear(screenUuid, botId, mainSessionId)
        onDispose { host.botDisappear(screenUuid) }
    }

    val sessionModel = remember(host.id, mainSessionId) {
        mainSessionId?.let { host.sessionModel(it) }
    }
    if (sessionModel != null) {
        DisposableEffect(host.id, mainSessionId) {
            sessionModel.open()
            onDispose { sessionModel.close() }
        }
    }
    val sessionState = sessionModel?.state?.collectAsState()?.value

    // Resolve all paired hosts so cross-computer dispatches and approvals can target remote hosts.
    val allHostPairs = collectKeyedHostStates(appState.hosts)
    fun resolveTargetHost(targetHostId: String?): HostModel? =
        if (targetHostId.isNullOrBlank()) host else app.hostById(targetHostId)

    fun resolveProjectIcon(targetHostId: String?, projectPath: String?): ProjectIcon? {
        if (projectPath.isNullOrBlank()) return null
        val targetHost = resolveTargetHost(targetHostId)
        val matchedState = allHostPairs.firstOrNull { it.first.id == targetHost?.id }?.second
            ?: targetHost?.state?.value
            ?: hostState
        return matchedState.projectIcon(projectPath)
    }

    val mainPendingRequests = sessionState?.pendingRequestsWith(hostState.botRequests).orEmpty()
    val mainDockPartition = remember(mainPendingRequests) {
        partitionBottomDockRequests(mainPendingRequests)
    }
    val dockMainPendingRequests = mainDockPartition.blockingRequests
    val pendingDeliveries = mainDockPartition.deliveries
    val cardsPause = remember(host.id, mainSessionId) { AnswerPause() }
    cardsPause.watch(answerableCards(mainPendingRequests, host.answers, mainSessionId.orEmpty()))
    val cardsPauseView = cardsPause.view()
    val dockPause = remember(host.id, mainSessionId) { AnswerPause() }
    val deliveryPause = remember(host.id, bot.id, activeChatId, mainSessionId) { AnswerPause() }
    val showsRequestDock = dockMainPendingRequests.isNotEmpty() && sessionState?.replyInsteadMode == false
    if (!showsRequestDock && sessionState?.sessionView != null) {
        dockPause.composer(
            draft = sessionState.draft,
            opening = sessionsById[mainSessionId]?.status == SessionStatus.AWAITING_PERMISSION,
        )
    }
    val decisionSelections = remember(host.id, botId, mainSessionId) { mutableStateMapOf<String, String>() }
    var comparingDecision by remember(host.id, botId, mainSessionId) { mutableStateOf<DecisionEntry?>(null) }
    val hostOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val botMainSessionId = bot.mainSessionId?.takeIf { it.isNotBlank() }
    val isViewingBotMainChat = isDefaultChat || (botMainSessionId != null && mainSessionId == botMainSessionId)

    // 收集当前 Bot 下全部 waiting_user 工作项，供底部审批停靠区与主对话同步使用
    val waitingWorkApprovals = remember(botRequests, allHostPairs, bot.id) {
        val out = mutableListOf<BotWorkApprovalItem>()
        val seenSessions = mutableSetOf<String>()
        for (req in botRequests) {
            if (req.status != BotRequestStatus.WaitingUser) continue
            val targetHost = resolveTargetHost(req.targetHostId)
            val sid = req.sessionId
            if (sid != null) seenSessions.add("${targetHost?.id ?: req.targetHostId ?: host.id}/$sid")
            out.add(
                BotWorkApprovalItem(
                    key = "req:${req.id}",
                    title = req.waitingTitle?.takeIf { it.isNotBlank() }
                        ?: req.title.ifBlank { req.projectName.ifBlank { KettuStrings.t("Waiting for approval") } },
                    projectName = req.projectName.ifBlank { req.projectPath.substringAfterLast('/') },
                    hostName = req.targetHostName.ifBlank { targetHost?.state?.value?.name ?: hostState.name },
                    targetHost = targetHost,
                    workSessionId = sid,
                    escalatedEntryId = req.escalatedEntryId,
                    escalatedSessionId = req.escalatedSessionId,
                    workRequest = req,
                    sourceKind = req.source.kind,
                    sourceLabel = req.source.badgeLabel,
                    summary = req.summary,
                ),
            )
        }
        // 同时收集已配对主机上存在未决权限的活跃 bot_work 会话
        for ((h, st) in allHostPairs) {
            for (s in st.sessions) {
                if (!s.isBotWork || s.bot?.botId != bot.id) continue
                if (s.prepared != null || st.isSessionArchived(s.id)) continue
                if (s.permissionCount <= 0) continue
                val key = "${h.id}/${s.id}"
                if (!seenSessions.add(key)) continue
                val proj = st.projects.firstOrNull { it.path == s.projectPath }?.name
                    ?: s.projectPath.substringAfterLast('/')
                out.add(
                    BotWorkApprovalItem(
                        key = "sess:$key",
                        title = s.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Waiting for approval"),
                        projectName = proj,
                        hostName = st.name,
                        targetHost = h,
                        workSessionId = s.id,
                        workRequest = findBotWorkRequest(botRequests, s.id, s.bot?.requestId),
                        sourceKind = s.bot?.sourceKind,
                        sourceLabel = s.bot?.let { resolveBotSessionSourceLabel(it, hostState.botRequests) },
                        summary = null,
                    ),
                )
            }
        }
        out
    }

    // What each work waits for, from what the app already read of its session or of the Bot's chats.
    val requestSnapshot by app.requests.state.collectAsState()
    val approvalHosts = (listOf(host) + waitingWorkApprovals.mapNotNull { it.targetHost }).distinctBy { it.id }
    val approvalAnswers = approvalHosts.associate { h ->
        h.id to key(h.id) { h.answers.state.collectAsState().value }
    }
    val refusedAnswers = remember(bot.id) { mutableStateMapOf<String, Boolean>() }
    val refused = refusedAnswers.keys.toSet()
    val workAsks = remember(
        waitingWorkApprovals,
        requestSnapshot.asksByKey,
        hostState.botRequests,
        hostOnline,
        botMainSessionId,
        refused,
    ) {
        waitingWorkApprovals.mapNotNull { item ->
            findBotWorkAsk(
                item = item,
                botHostId = host.id,
                botHostOnline = hostOnline,
                botMainSessionId = botMainSessionId,
                totalApprovalCount = waitingWorkApprovals.size,
                isRefused = { it.answerKey in refused },
                waitingIn = { hostId, sessionId ->
                    requestSnapshot.waitingRequestsFor(hostId, sessionId, botRequests = hostState.botRequests)
                },
            )?.let { item.key to it }
        }.toMap()
    }
    var approvalLoading by remember(bot.id, botMainSessionId) { mutableStateOf(false) }
    var approvalReadError by remember(bot.id, botMainSessionId) { mutableStateOf<String?>(null) }
    var approvalRefreshNonce by remember(bot.id, botMainSessionId) { mutableIntStateOf(0) }

    val dockWorkApprovals = remember(
        waitingWorkApprovals,
        mainPendingRequests,
        isViewingBotMainChat,
        sessionState?.replyInsteadMode,
        workAsks,
        approvalAnswers,
    ) {
        filterDockWorkApprovals(
            waitingWorkApprovals = waitingWorkApprovals,
            mainPendingRequests = mainPendingRequests,
            isViewingBotMainChat = isViewingBotMainChat,
            replyInsteadMode = sessionState?.replyInsteadMode == true,
            isAnswered = { item ->
                workAsks[item.key]?.let { approvalAnswers[it.hostId]?.get(it.sessionId)?.hides(it.request) } == true
            },
        )
    }

    val workPause = remember(host.id, bot.id, activeChatId) { AnswerPause() }
    if (dockWorkApprovals.isEmpty()) {
        workPause.composer(
            draft = sessionState?.draft.orEmpty(),
        )
    }

    // Reads only what is missing: the chats a request may have been passed on to, and the work itself.
    val unreadApprovals = dockWorkApprovals.filter { it.key !in workAsks }
    val unreadKey = unreadApprovals.joinToString(";") {
        "${it.key}/${it.workSessionId}/${it.escalatedSessionId}/${it.escalatedEntryId}/${it.targetHost?.isOnline}"
    }
    LaunchedEffect(bot.id, botMainSessionId, hostOnline, unreadKey, approvalRefreshNonce) {
        approvalReadError = null
        if (unreadApprovals.isEmpty()) {
            approvalLoading = false
            return@LaunchedEffect
        }
        approvalLoading = true
        try {
            // 主对话 ID 尚未同步到本地状态时，主动刷新一次 Bot 视图以获取最新 mainSessionId
            if (botMainSessionId == null && hostOnline) host.refreshBot(bot.id)
            val sessions = unreadApprovals.flatMap { item ->
                listOf(host to item.escalatedSessionId, host to botMainSessionId, item.targetHost to item.workSessionId)
            }.distinctBy { (h, sid) -> h?.id to sid }
            for ((from, sessionId) in sessions) {
                if (from == null || sessionId.isNullOrBlank() || !from.isOnline) continue
                try {
                    app.requests.readSession(from, sessionId)
                } catch (e: CancellationException) {
                    throw e
                } catch (e: Throwable) {
                    approvalReadError = failureWords(e, from.state.value.name)
                }
            }
        } finally {
            approvalLoading = false
        }
    }

    var approvalIndex by remember(bot.id) { mutableIntStateOf(0) }
    var showPlusSheet by remember(bot.id) { mutableStateOf(false) }
    var showModelPicker by remember(bot.id) { mutableStateOf(false) }
    var showModePicker by remember(bot.id) { mutableStateOf(false) }
    var showSessionInfo by remember(bot.id, mainSessionId) { mutableStateOf(false) }
    var showProjectsSheet by remember(bot.id) { mutableStateOf(false) }
    var showPausedCalls by remember(bot.id) { mutableStateOf(false) }
    var showChatSwitcher by remember(bot.id) { mutableStateOf(false) }
    var showBotColumn by remember(bot.id) { mutableStateOf(false) }
    var showQuickDispatch by remember(bot.id) { mutableStateOf(false) }
    var creatingChat by remember(bot.id) { mutableStateOf(false) }
    var renamingOpen by remember(bot.id, activeChatId) { mutableStateOf(false) }
    var renameText by remember(bot.id, activeChatId) { mutableStateOf(currentChat?.title.orEmpty()) }
    var deleteChatConfirm by remember(bot.id, activeChatId) { mutableStateOf(false) }
    var loadingModelOptions by remember(bot.id) { mutableStateOf(false) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var viewingImages by remember { mutableStateOf<Pair<List<ViewerImage>, Int>?>(null) }
    var playingMediaFile by remember { mutableStateOf<Triple<File, MediaKind, Pair<String, String>>?>(null) }
    var appliedQuote by rememberSaveable(host.id, bot.id, chatId, draftQuote) { mutableStateOf(false) }

    fun handleBotLink(url: String) {
        val botProjectPath = sessionState?.sessionView?.projectPath.orEmpty()
        when (val decision = routeLinkTap(rawUrl = url, projectPath = botProjectPath, allowOutOfProjectMedia = true)) {
            is LinkTapDecision.OpenProjectFile -> {
                if (botProjectPath.isNotBlank()) {
                    onNavigate(AppRoute.FileViewer(host.id, botProjectPath, decision.relativePath, decision.line))
                } else {
                    app.showToast(KettuStrings.t("Can't open this file link."))
                }
            }
            is LinkTapDecision.OpenMediaImage -> {
                val viewerImage = createRemoteMediaViewerImage(
                    host = host,
                    projectPath = botProjectPath,
                    path = decision.path,
                    title = decision.title,
                    sessionId = mainSessionId,
                )
                viewingImages = listOf(viewerImage) to 0
            }
            is LinkTapDecision.OpenMediaFile -> {
                scope.launch {
                    app.showToast(KettuStrings.t("Downloading…"))
                    runCatching {
                        host.client.downloadMediaToDir(
                            cacheRoot = File(context.cacheDir, "remote-media"),
                            projectPath = botProjectPath,
                            path = decision.path,
                            sessionId = mainSessionId,
                        )
                    }.onSuccess { (file, media) ->
                        val mime = media.mimeType.ifBlank {
                            when (decision.kind) {
                                MediaKind.VIDEO -> "video/mp4"
                                MediaKind.AUDIO -> "audio/mpeg"
                                MediaKind.DOCUMENT -> "application/pdf"
                                else -> "application/octet-stream"
                            }
                        }
                        if (decision.kind == MediaKind.VIDEO || decision.kind == MediaKind.AUDIO) {
                            playingMediaFile = Triple(file, decision.kind, decision.title to mime)
                        } else if (ApkInstaller.isApkFile(file.name, mime)) {
                            app.apkInstaller.presentDownloadedApk(file, displayName = decision.title, mimeType = mime)
                        } else {
                            shareOrOpenExportedFile(context, file, mime, preferOpen = true)
                        }
                    }.onFailure { err ->
                        app.showToast(err.message ?: KettuStrings.t("Media file is not accessible"))
                    }
                }
            }
            is LinkTapDecision.OpenKettuUri -> app.handleIncomingUri(Uri.parse(decision.uri), preferredHostId = host.id)
            is LinkTapDecision.ConfirmExternalUrl -> pendingExternalUrl = decision.url
            is LinkTapDecision.ShowNotice -> app.showToast(KettuStrings.t(decision.messageKey))
            LinkTapDecision.Ignore -> Unit
        }
    }

    // Pre-session composer controller (used before the chat has a backing sessionId).
    // It belongs to the computer's model, so what it holds is still there on the next visit.
    val botComposer = remember(host, bot.id, activeChatId) { host.botComposer(bot.id, activeChatId) }
    LaunchedEffect(botComposer, host.isOnline) {
        botComposer.checkRestoredAttachments()
        botComposer.checkPendingSends()
    }
    val preSessionState by botComposer.state.collectAsState()

    // Put the incoming draftQuote (from "Tell <Bot>" on a read-only work session) in the chat it was
    // brought to, once.
    val quoteChatId = (bot.chat(chatId) ?: bot.defaultChat ?: bot.allChats.firstOrNull())?.id ?: chatId
    LaunchedEffect(draftQuote, sessionModel, botComposer) {
        val quote = draftQuote?.takeIf { it.isNotBlank() } ?: return@LaunchedEffect
        if (activeChatId != quoteChatId || appliedQuote) return@LaunchedEffect
        if (sessionModel == null) {
            botComposer.updateDraft(draftWithQuote(botComposer.state.value.draft, quote))
        } else {
            sessionModel.updateDraft(draftWithQuote(sessionModel.state.value.draft, quote))
        }
        appliedQuote = true
    }

    // Migrate any pre-session draft, attachments, or failed unsent items once a backing session
    // appears (e.g. if a host update arrives before the first-message RPC settles or another
    // device starts the chat).
    LaunchedEffect(
        sessionModel,
        preSessionState.draft,
        preSessionState.attachments,
        preSessionState.uploading,
        preSessionState.unsent,
        preSessionState.sending,
    ) {
        val model = sessionModel ?: return@LaunchedEffect
        if (preSessionState.hasPicks) botComposer.clearPicks()
        if (
            preSessionState.draft.isNotEmpty() ||
            preSessionState.attachments.isNotEmpty() ||
            preSessionState.uploading > 0 ||
            preSessionState.unsent.isNotEmpty()
        ) {
            botComposer.migrateDraftTo(model, armUploadHandoff = true)
        }
    }

    val hasMainSession = sessionModel != null && sessionState != null
    val activeDraft = if (hasMainSession) sessionState!!.draft else preSessionState.draft
    val activeAttachments = if (hasMainSession) sessionState!!.attachments else preSessionState.attachments
    val activeUploading = if (hasMainSession) sessionState!!.uploading + preSessionState.uploading else preSessionState.uploading
    val activeAttachmentErrors = if (hasMainSession) sessionState!!.attachmentErrors else preSessionState.attachmentErrors
    val activePendingSend = if (hasMainSession) sessionState!!.pendingSend else preSessionState.pendingSend
    val activeUnsent = if (hasMainSession) sessionState!!.unsent else preSessionState.unsent
    val hasDraftPayload = if (hasMainSession) sessionState!!.hasDraftPayload else preSessionState.hasPayload

    // Session's current agent (for timeline cards, cache, steering) vs composer's effective agent
    // (follows pending agent switch in active chats, or pre-session agent override before first message).
    val sessionAgentId = sessionState?.sessionView?.agentId ?: sessionState?.summary?.agentId ?: bot.agentId
    val switchTargetId = if (hasMainSession) sessionState?.pendingSwitchAgentId?.takeIf { it.isNotBlank() } else null
    val preSessionAgentId = if (!hasMainSession) preSessionState.effectiveAgentId(bot) else null
    val composerAgentId = switchTargetId ?: preSessionAgentId ?: sessionAgentId
    val activeAgentId = sessionAgentId

    // Ensure agent options are loaded for pre-session overrides and staged target agent switches.
    LaunchedEffect(host.id, composerAgentId, host.isOnline, hostState.agentOptions) {
        if (host.isOnline && hostState.agentOptions.none { it.agentId == composerAgentId }) {
            loadingModelOptions = true
            host.refreshAgentOptions()
            loadingModelOptions = false
        } else {
            loadingModelOptions = false
        }
    }

    val composerAgentDisplayName = remember(composerAgentId, hostState.agents) {
        hostState.agents.firstOrNull { it.id == composerAgentId }?.name
    }
    val pendingSwitchConfig = remember(
        switchTargetId,
        sessionState?.pendingSwitchOptions,
        hostState.agentOptions,
    ) {
        if (switchTargetId != null) {
            resolvePendingSwitchOptions(
                targetAgentId = switchTargetId,
                pendingPicks = sessionState?.pendingSwitchOptions.orEmpty(),
                agentOptions = hostState.agentOptions,
            )
        } else {
            emptyList()
        }
    }
    val ownModelOptions = remember(
        bot,
        switchTargetId,
        pendingSwitchConfig,
        sessionState?.configOptions,
        hostState.providers,
        hostState.agentOptions,
        preSessionState.agentId,
        preSessionState.preSessionPicks,
    ) {
        if (switchTargetId != null) {
            pendingSwitchConfig.filterNot { it.category == ConfigOption.Category.MODE }
        } else if (sessionState != null) {
            sessionState.resolvedConfigOptions(hostState.providers, hostState.agentOptions)
                .filterNot { it.category == ConfigOption.Category.MODE }
        } else {
            resolveBotComposerOptions(
                bot = bot,
                sessionOptions = emptyList(),
                agentOptions = hostState.agentOptions,
                preSessionPicks = preSessionState.preSessionPicks,
                preSessionAgentId = preSessionState.agentId,
            )
        }
    }
    val composerOfficialDisabled = hostState.isOfficialDisabled(composerAgentId)
    val activeBotProvider = remember(
        hasMainSession,
        sessionState?.effectiveProvider,
        preSessionState.provider,
        composerAgentId,
        composerOfficialDisabled,
        bot.agentId,
        bot.model,
        hostState.providers,
        hostState.agentProviders,
    ) {
        if (hasMainSession) {
            sessionState?.effectiveProvider
        } else {
            val effectivePreProv = preSessionState.provider?.takeUnless {
                it is SessionProviderArg.Official && composerOfficialDisabled
            }
            when {
                effectivePreProv != null -> effectivePreProv.viewOrNull
                composerAgentId == bot.agentId -> {
                    val decoded = bot.model?.let(AgentProviderRouting::decodeProviderModelChoice)
                    if (decoded != null) {
                        val (provId, modelId) = decoded
                        val record = hostState.providers.firstOrNull { it.id == provId }
                        SessionProviderView(
                            providerId = provId,
                            model = modelId,
                            protocol = AgentProviderRouting.resolveProtocol(composerAgentId, null, record),
                        )
                    } else if (!bot.model.isNullOrBlank() && !composerOfficialDisabled) {
                        null
                    } else {
                        hostState.defaultProviderView(composerAgentId)
                    }
                }
                else -> hostState.defaultProviderView(composerAgentId)
            }
        }
    }
    val activeBotProviderRecord = remember(activeBotProvider, hostState.providers) {
        activeBotProvider?.let { ap -> hostState.providers.firstOrNull { it.id == ap.providerId } }
    }
    val resolvedModelOptions = remember(
        ownModelOptions,
        activeBotProvider,
        composerAgentId,
        switchTargetId,
        hasMainSession,
        bot,
        preSessionState.preSessionPicks,
        sessionState?.pendingSwitchOptions,
        hostState.providers,
        hostState.agentOptions,
    ) {
        when {
            switchTargetId != null -> hostState.served(
                options = ownModelOptions,
                provider = activeBotProvider,
                agentId = composerAgentId,
                picks = sessionState?.pendingSwitchOptions.orEmpty(),
            )
            // A session resolves its own.
            hasMainSession -> ownModelOptions
            else -> hostState.served(
                options = ownModelOptions,
                provider = activeBotProvider,
                agentId = composerAgentId,
                picks = botEffortPicks(bot, composerAgentId, preSessionState.preSessionPicks),
            )
        }
    }
    val activeBotProviderModelName = remember(activeBotProvider, activeBotProviderRecord) {
        activeBotProvider?.let { ap ->
            AgentProviderRouting.displayModelName(
                ap.model,
                activeBotProviderRecord?.models?.firstOrNull { it.id == ap.model }?.name,
            )
        }
    }
    val hideOfficialBotModelLabel = composerOfficialDisabled &&
        activeBotProvider == null &&
        !(hasMainSession && switchTargetId == null && sessionState?.baseProvider == null && sessionState?.hasTurns == true)
    val activeModelOrigin = remember(hostState, composerAgentId, activeBotProvider, resolvedModelOptions) {
        hostState.modelOrigin(composerAgentId, activeBotProvider, resolvedModelOptions)
    }.takeUnless { hideOfficialBotModelLabel }
    val activeModelLabel = remember(
        bot,
        resolvedModelOptions,
        composerAgentDisplayName,
        composerAgentId,
        activeBotProviderModelName,
        hideOfficialBotModelLabel,
    ) {
        activeBotProviderModelName
            ?: if (hideOfficialBotModelLabel) {
                KettuStrings.t("No sources")
            } else {
                resolveBotActiveModelLabel(
                    bot = bot,
                    options = resolvedModelOptions,
                    agentDisplayName = composerAgentDisplayName,
                    effectiveAgentId = composerAgentId,
                )
            }
    }
    val activeSpeed = remember(resolvedModelOptions, activeBotProvider, hideOfficialBotModelLabel) {
        if (activeBotProvider != null || hideOfficialBotModelLabel) null else resolvedModelOptions.activeSpeed()
    }
    val effortOption = remember(resolvedModelOptions, hideOfficialBotModelLabel) {
        if (hideOfficialBotModelLabel) {
            null
        } else {
            resolvedModelOptions.firstOrNull { it.category == ConfigOption.Category.THOUGHT_LEVEL && !it.isBoolean }
        }
    }
    val ultracodeOn = remember(resolvedModelOptions, hideOfficialBotModelLabel) {
        if (hideOfficialBotModelLabel) {
            false
        } else {
            resolvedModelOptions.switches().any {
                it.id.contains("ultra", ignoreCase = true) && it.isBooleanOn
            }
        }
    }
    val resolvedModeOption = remember(
        bot,
        currentChat,
        switchTargetId,
        sessionState?.configOptions,
        sessionState?.pendingSwitchOptions,
        hostState.agentOptions,
        preSessionState.agentId,
        preSessionState.preSessionPicks,
    ) {
        if (switchTargetId != null) {
            resolveBotModeOption(
                bot = bot,
                chat = currentChat,
                sessionOptions = emptyList(),
                agentOptions = hostState.agentOptions,
                preSessionPicks = sessionState?.pendingSwitchOptions.orEmpty(),
                preSessionAgentId = switchTargetId,
            )
        } else {
            resolveBotModeOption(
                bot = bot,
                chat = currentChat,
                sessionOptions = sessionState?.configOptions.orEmpty(),
                agentOptions = hostState.agentOptions,
                preSessionPicks = preSessionState.preSessionPicks,
                preSessionAgentId = preSessionState.agentId,
            )
        }
    }
    val effortLabel = if (ultracodeOn) null else effortOption?.let(::shownEffortLabel)

    var queuePresentation by remember(bot.id, mainSessionId) {
        mutableStateOf(QueuePresentationState(expanded = false))
    }
    LaunchedEffect(sessionState?.queuedPrompts?.size ?: 0) {
        queuePresentation = queuePresentation.onQueueSizeChanged(sessionState?.queuedPrompts?.size ?: 0)
    }

    fun uploadPickedUris(uris: List<Uri>, mode: AttachmentPickMode) {
        if (uris.isEmpty()) return
        val appContext = context.applicationContext
        val loads: List<suspend () -> Triple<ByteArray, String, String>> = uris.map { uri ->
            suspend {
                withContext(Dispatchers.IO) { readUriAttachment(appContext, uri, mode) }
            }
        }
        val onAdded = { haptics.contextClick() }
        if (sessionModel != null) {
            sessionModel.attachBatch(loads = loads, onAdded = onAdded)
        } else {
            botComposer.attachBatch(loads = loads, onAdded = onAdded)
        }
    }

    val attachmentPickers = rememberMultiAttachmentPickers(
        onImagesPicked = { uris -> uploadPickedUris(uris, AttachmentPickMode.IMAGE) },
        onFilesPicked = { uris -> uploadPickedUris(uris, AttachmentPickMode.FILE) },
        onLauncherUnavailable = { msg -> app.showToast(msg) },
    )

    val expandedTools = remember(host.id, mainSessionId) { mutableStateMapOf<String, ToolEntry>() }
    var loadingToolIds by remember(host.id, mainSessionId) { mutableStateOf<Set<String>>(emptySet()) }

    val timelineItems = remember(sessionState?.entries, sessionState?.suggestions, sessionState?.turnRunState) {
        if (sessionState == null) {
            emptyList()
        } else {
            groupSessionTimeline(
                entries = sessionState.entries,
                suggestions = sessionState.suggestions,
                lastTurnRunState = sessionState.turnRunState,
            )
        }
    }

    val density = LocalDensity.current
    val scrollStateKey = "${host.id}:${bot.id}:${mainSessionId ?: activeChatId}"
    val listState = rememberSaveable(scrollStateKey, saver = LazyListState.Saver) { LazyListState() }
    var initialScrollDone by rememberSaveable(scrollStateKey) { mutableStateOf(false) }
    var followBottom by rememberSaveable(scrollStateKey) { mutableStateOf(true) }
    var hasNewBelow by remember(scrollStateKey) { mutableStateOf(false) }
    var scrollJob by remember(scrollStateKey) { mutableStateOf<Job?>(null) }
    var followScrollJob by remember(scrollStateKey) { mutableStateOf<Job?>(null) }
    var pageAsked by remember(scrollStateKey) { mutableStateOf<Int?>(null) }
    var highlightedWaitingEntryId by remember(scrollStateKey) { mutableStateOf<String?>(null) }
    var highlightedWaitingNonce by remember(scrollStateKey) { mutableIntStateOf(0) }

    LaunchedEffect(highlightedWaitingEntryId, highlightedWaitingNonce) {
        if (highlightedWaitingEntryId != null) {
            delay(WAITING_CARD_HIGHLIGHT_DURATION_MS)
            highlightedWaitingEntryId = null
        }
    }

    val followSlop = with(density) { 24.dp.toPx() }
    val waitingEdgeTolerancePx = with(density) { 24.dp.roundToPx() }
    val readerScroll = remember(scrollStateKey) { ReaderScroll() }

    val isNearBottom by remember(listState, followSlop) {
        derivedStateOf {
            val info = listState.layoutInfo
            val total = info.totalItemsCount
            if (total == 0) return@derivedStateOf true
            info.distanceToEnd() <= followSlop * 2f
        }
    }

    fun detachFromBottom() {
        scrollJob?.cancel()
        scrollJob = null
        followScrollJob?.cancel()
        followScrollJob = null
        readerScroll.clear()
        followBottom = false
    }

    fun jumpToTimelineIndex(index: Int, animated: Boolean = true) {
        if (index < 0) return
        detachFromBottom()
        scrollJob = scope.launch {
            if (animated) {
                listState.animateScrollToItem(index)
            } else {
                listState.scrollToItem(index)
            }
        }
    }

    fun jumpToWaitingCard(lazyIndex: Int, entryId: String, animated: Boolean = true) {
        if (lazyIndex < 0) return
        detachFromBottom()
        highlightedWaitingEntryId = entryId
        highlightedWaitingNonce += 1
        scrollJob = scope.launch {
            listState.scrollToWaitingCard(
                targetIndex = lazyIndex,
                readerScroll = readerScroll,
                animated = animated,
            )
        }
    }

    fun jumpToBottom(animated: Boolean = true) {
        scrollJob?.cancel()
        followScrollJob?.cancel()
        followScrollJob = null
        readerScroll.clear()
        followBottom = true
        hasNewBelow = false
        scrollJob = scope.launch {
            listState.settleToBottom(
                readerScroll = readerScroll,
                animated = animated,
                onCancelled = { followBottom = false },
            )
        }
    }

    // Scroll to the tail once on initial entry; preserved via rememberSaveable when returning from
    // pushed routes (work sessions, panels, artifacts).
    LaunchedEffect(scrollStateKey, timelineItems.isNotEmpty()) {
        if (timelineItems.isEmpty() || initialScrollDone) return@LaunchedEffect
        val targetIndex = listState.layoutInfo.totalItemsCount.let { if (it > 0) it - 1 else timelineItems.lastIndex }
        listState.scrollToItem(targetIndex.coerceAtLeast(0))
        listState.scrollToEnd()
        initialScrollDone = true
        followBottom = true
    }

    LaunchedEffect(sessionState?.threadRevision) {
        if (initialScrollDone && !followBottom && !isNearBottom && pageAsked == null && timelineItems.isNotEmpty()) {
            hasNewBelow = true
        }
    }

    // Follow new messages only while latched to bottom; never snap back after top history paging.
    LaunchedEffect(listState, scrollStateKey) {
        snapshotFlow { listState.layoutInfo to listState.isScrollInProgress }.collect { (info, scrolling) ->
            val update = resolveTranscriptFollowAction(
                followBottom = followBottom,
                userScroll = readerScroll.take(),
                isScrollInProgress = scrolling,
                isLoadingOlderAnchorPending = pageAsked != null,
                distanceToEndPx = info.distanceToEnd(),
                followSlopPx = followSlop,
            )
            if (update.cancelActiveScroll) {
                scrollJob?.cancel()
                scrollJob = null
                followScrollJob?.cancel()
                followScrollJob = null
            }
            followBottom = update.nextFollowBottom
            if (update.clearHasNewBelow) hasNewBelow = false
            when (update.scrollMode) {
                TranscriptFollowScrollMode.NONE -> Unit
                TranscriptFollowScrollMode.RAW_DELTA -> {
                    if (scrollJob?.isActive != true && followScrollJob?.isActive != true) {
                        if (listState.followTailDeltaSync(update.rawDeltaPx)) {
                            followScrollJob = launch { listState.scrollToEnd() }
                        }
                    }
                }
                TranscriptFollowScrollMode.JUMP_TO_END -> {
                    if (scrollJob?.isActive != true && followScrollJob?.isActive != true) {
                        followScrollJob = launch { listState.scrollToEnd() }
                    }
                }
            }
        }
    }

    fun loadOlder() {
        val model = sessionModel ?: return
        val before = model.state.value.olderCursor ?: return
        detachFromBottom()
        pageAsked = before
        val loading = model.loadOlderPage()
        if (loading == null) {
            pageAsked = null
            return
        }
        scope.launch {
            loading.join()
            if (model.state.value.olderCursor == before) pageAsked = null
        }
    }

    val nearTopForAutoLoad by remember(listState, scrollStateKey) {
        derivedStateOf {
            shouldAutoLoadOlder(
                firstVisibleItemIndex = listState.firstVisibleItemIndex,
                canScrollBackward = listState.canScrollBackward,
                followBottom = followBottom,
                initialScrollDone = initialScrollDone,
                hasOlder = true,
            )
        }
    }
    LaunchedEffect(scrollStateKey, nearTopForAutoLoad, sessionState?.olderCursor) {
        if (nearTopForAutoLoad && sessionState?.hasOlder == true) loadOlder()
    }

    // Keep the reader's visible row anchored in place when older messages prepend above it.
    val asked = pageAsked
    if (asked != null && sessionState != null && sessionState.olderCursor != asked) {
        val items = timelineItems
        val headerCount = if (sessionState.hasOlder) 1 else 0
        SideEffect {
            val visibleRows = listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
                val key = info.key as? String ?: return@mapNotNull null
                VisibleTranscriptRow(key = key, offsetPx = info.offset)
            }
            val anchor = resolveHistoryScrollAnchor(
                visibleRows = visibleRows,
                newItems = items,
                headerCount = headerCount,
            )
            if (anchor != null) {
                listState.requestScrollToItem(anchor.lazyListIndex, anchor.scrollOffsetPx)
            }
            pageAsked = null
        }
    }

    val botHeaderCount = if (sessionState?.hasOlder == true) 1 else 0
    fun findTimelineIndexForEntry(entryId: String): Int =
        findTranscriptIndexForEntry(
            items = timelineItems,
            entryId = entryId,
            headerCount = botHeaderCount,
        )

    fun openWorkSession(targetHostId: String?, workSessionId: String?) {
        if (workSessionId.isNullOrBlank()) return
        val targetHost = resolveTargetHost(targetHostId)
        if (targetHost != null) {
            onNavigate(AppRoute.Session(SessionRef(targetHost.id, workSessionId)))
        } else {
            app.showToast(KettuStrings.t("Target computer is not paired on this device."))
        }
    }

    fun sendBotMessage(steerNow: Boolean = false) {
        if (!hasDraftPayload || activeUploading > 0 || preSessionState.sending) return
        if (sessionModel != null) {
            haptics.confirm()
            sessionModel.send(steerNow = steerNow)
            jumpToBottom(animated = true)
        } else {
            botComposer.sendFirstChatMessage(
                bot = bot,
                chatId = activeChatId,
                agentOptions = hostState.agentOptions,
                onSuccess = {
                    haptics.confirm()
                },
                onFailure = { msg ->
                    haptics.reject()
                    app.showToast(msg)
                },
            )
        }
    }

    fun openModelPicker() {
        showModelPicker = true
        if (resolvedModelOptions.isEmpty() && host.isOnline && !loadingModelOptions) {
            loadingModelOptions = true
            scope.launch {
                host.refreshAgentOptions()
                loadingModelOptions = false
            }
        }
    }

    fun openModePicker() {
        showModePicker = true
        if (resolvedModeOption == null && host.isOnline) {
            scope.launch { host.refreshAgentOptions() }
        }
    }

    val problemReportController = rememberProblemReportCardController(
        app = app,
        host = host,
        hostState = hostState,
        sessionId = mainSessionId,
        sessionModel = sessionModel,
        agentId = activeAgentId,
        isOnline = hostOnline,
        localMode = appState.localMode,
        pendingRequests = mainPendingRequests,
        onOpenUrl = { url -> pendingExternalUrl = url },
    )
    val isMainRunning = sessionState?.isRunning == true || preSessionState.sending
    val turnSpinnerOwner = rememberActiveTurnSpinnerOwner(
        sessionKey = scrollStateKey,
        timelineItems = timelineItems,
        entries = sessionState?.entries.orEmpty(),
        isRunning = isMainRunning,
        hasPendingRequests = mainPendingRequests.isNotEmpty(),
    )
    val waitingCapsuleCount = waitingWorkApprovals.size +
        (bot.grantAsks?.size ?: 0) +
        (bot.channelReplies?.size ?: 0)
    val activeCapsuleCount = maxOf(
        bot.activeCount,
        botRequests.count {
            it.status == BotRequestStatus.Running ||
                it.status == BotRequestStatus.Queued ||
                it.status == BotRequestStatus.Received
        },
    )
    val hazeState = rememberKettuHazeState()
    var bottomTrayHeightPx by remember(bot.id, activeChatId) { mutableIntStateOf(0) }
    val threadBottomPadding = with(density) { bottomTrayHeightPx.toDp() } + 10.dp

    val activeAgent = remember(activeAgentId, hostState.agents) {
        hostState.agents.firstOrNull { it.id == activeAgentId }
    }
    val sessionModelOption = remember(sessionState?.configOptions) {
        sessionState?.configOptions?.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    }
    val activeModelOption = remember(resolvedModelOptions) {
        resolvedModelOptions.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    }
    val promptCacheSnapshot = remember(
        sessionState?.sessionView,
        sessionState?.summary,
        activeAgent?.account,
        hostState.clockOffsetMs,
    ) {
        resolvePromptCacheSnapshot(
            session = sessionState?.sessionView,
            summary = sessionState?.summary,
            account = activeAgent?.account,
            clockOffsetMs = hostState.clockOffsetMs,
        )
    }
    var cacheNowMs by remember(promptCacheSnapshot.expiry) {
        mutableLongStateOf(System.currentTimeMillis())
    }
    LaunchedEffect(promptCacheSnapshot.expiry) {
        val expiry = promptCacheSnapshot.expiry ?: return@LaunchedEffect
        while (true) {
            val now = System.currentTimeMillis()
            cacheNowMs = now
            val waitMs = nextPromptCacheTickDelayMs(expiry, now) ?: break
            delay(waitMs)
        }
    }
    val limitPendingAgentId = switchTargetId ?: preSessionAgentId?.takeIf { it != bot.agentId }
    val pendingModelOption = if (limitPendingAgentId != null) activeModelOption else null
    val tightestLimitWindow = remember(
        activeAgentId,
        limitPendingAgentId,
        hostState.agents,
        sessionModelOption,
        activeModelOption,
        pendingModelOption,
        sessionState?.summary?.model,
        hostState.agentOptions,
        cacheNowMs,
    ) {
        resolveComposerTightestLimitWindow(
            sessionAgentId = activeAgentId,
            pendingSwitchAgentId = limitPendingAgentId,
            agents = hostState.agents,
            sessionModelOption = if (hasMainSession) sessionModelOption else activeModelOption,
            summaryModel = sessionState?.summary?.model,
            agentOptions = hostState.agentOptions,
            nowMs = cacheNowMs.toDouble(),
            pendingModelOption = pendingModelOption,
        )
    }
    val promptCacheIndicator = remember(
        promptCacheSnapshot,
        isMainRunning,
        cacheNowMs,
        KettuStrings.currentLocale,
    ) {
        buildPromptCacheFooterIndicator(
            snapshot = promptCacheSnapshot,
            running = isMainRunning,
            nowMs = cacheNowMs,
        )
    }
    val botFooterMetrics = remember(
        tightestLimitWindow,
        appState.planLimitDisplayMode,
        sessionState?.sessionUsage,
        promptCacheIndicator,
        KettuStrings.currentLocale,
    ) {
        buildComposerFooterModel(
            hostName = hostState.name,
            projectFolder = "",
            tightestLimit = tightestLimitWindow,
            planDisplayMode = appState.planLimitDisplayMode,
            usage = sessionState?.sessionUsage,
            promptCache = promptCacheIndicator,
        ).metrics
    }
    val botProjectsLabel = remember(bot, KettuStrings.currentLocale) {
        botProjectsChipText(bot)
    }

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // 1. Desktop A·V top bar: tappable chat title switcher + top-right status capsule
        BotChatTopBarV2(
            bot = bot,
            host = host,
            hostName = hostState.name,
            chatTitle = chatTitle,
            isOnline = host.isOnline,
            waitingCount = waitingCapsuleCount,
            activeCount = activeCapsuleCount,
            onBack = onBack,
            onOpenChatSwitcher = { showChatSwitcher = true },
            onOpenStatusColumn = { showBotColumn = true },
        )

        // Offline banner
        if (!host.isOnline) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle)
                    .padding(horizontal = 16.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.WifiOff, size = 14.dp, tint = colors.ink3)
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.tf("%@ is offline", hostState.name),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
                Text(
                    text = KettuStrings.t("Retry"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .clickable { host.remote?.retry() }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }

        // Paused banner with Resume & held calls review
        if (bot.paused) {
            val heldCount = bot.pausedCalls?.size ?: 0
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.warningTint)
                    .padding(horizontal = 16.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Pause, size = 14.dp, tint = colors.warning)
                SelectionContainer(modifier = Modifier.weight(1f)) {
                    Text(
                        text = if (heldCount > 0) {
                            KettuStrings.tf("Paused · %lld calls held", heldCount.toLong())
                        } else {
                            KettuStrings.t("This Bot is paused and won't dispatch new work.")
                        },
                        style = KettuType.facts,
                        color = colors.warning,
                        maxLines = 2,
                    )
                }
                if (heldCount > 0) {
                    Text(
                        text = KettuStrings.t("Review"),
                        style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable { showPausedCalls = true }
                            .padding(horizontal = 6.dp, vertical = 4.dp),
                    )
                }
                Text(
                    text = KettuStrings.t("Resume"),
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable(enabled = host.isOnline) { host.setBotPaused(bot.id, false) }
                        .padding(horizontal = 8.dp, vertical = 4.dp),
                )
            }
        }

        // 2. Main conversation thread (Haze source) + floating glass docks & composer overlay
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .imePadding()
                    .kettuHazeSource(hazeState),
            ) {
                when {
                    mainSessionId == null -> {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(bottom = threadBottomPadding),
                        ) {
                            BotEmptyChatView(
                                bot = bot,
                                host = host,
                                hostName = hostState.name,
                                hostChannels = hostChannels,
                                isDefaultChat = isDefaultChat,
                                isSoleEmptyChat = isSoleEmptyChat,
                                isOnline = host.isOnline,
                                sending = preSessionState.sending,
                                onPickSuggestion = { promptText ->
                                    botComposer.updateDraft(promptText)
                                    botComposer.sendFirstChatMessage(
                                        bot = bot,
                                        chatId = activeChatId,
                                        agentOptions = hostState.agentOptions,
                                        onSuccess = { haptics.confirm() },
                                        onFailure = { msg ->
                                            haptics.reject()
                                            app.showToast(msg)
                                        },
                                    )
                                },
                                onAttachPhotos = { attachmentPickers.pickImages() },
                                onAttachFiles = { attachmentPickers.pickFiles() },
                            )
                        }
                    }
                    sessionState == null || (sessionState.thread == null && sessionState.error == null) -> {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(bottom = threadBottomPadding),
                            contentAlignment = Alignment.Center,
                        ) {
                            Column(
                                horizontalAlignment = Alignment.CenterHorizontally,
                                verticalArrangement = Arrangement.spacedBy(10.dp),
                            ) {
                                DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                                Text(
                                    text = KettuStrings.t("Opening conversation…"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                    }
                    timelineItems.isEmpty() -> {
                        Box(
                            modifier = Modifier
                                .fillMaxSize()
                                .padding(bottom = threadBottomPadding),
                        ) {
                            BotEmptyChatView(
                                bot = bot,
                                host = host,
                                hostName = hostState.name,
                                hostChannels = hostChannels,
                                isDefaultChat = isDefaultChat,
                                isSoleEmptyChat = isSoleEmptyChat,
                                isOnline = host.isOnline,
                                sending = isMainRunning,
                                onPickSuggestion = { promptText ->
                                    sessionModel.updateDraft(promptText)
                                    haptics.confirm()
                                    sessionModel.send(steerNow = false)
                                },
                                onAttachPhotos = { attachmentPickers.pickImages() },
                                onAttachFiles = { attachmentPickers.pickFiles() },
                            )
                        }
                    }
                    else -> {
                        val activeSid = mainSessionId
                        val botSessionStatus = sessionState.sessionView?.status ?: sessionState.summary?.status
                        val botSessionOrigin = sessionState.sessionView?.origin ?: sessionState.summary?.origin
                        val botNoticeActionsById = remember(
                            sessionState.entries,
                            sessionState.hasOlder,
                            botSessionStatus,
                            botSessionOrigin,
                            hostOnline,
                        ) {
                            resolveNoticeCardActionsMap(
                                entries = sessionState.entries,
                                hasOlder = sessionState.hasOlder,
                                status = botSessionStatus,
                                origin = botSessionOrigin,
                                isOnline = hostOnline,
                                isArchived = false,
                            )
                        }
                        val botMediaProjectPath = sessionState.sessionView?.projectPath.orEmpty()
                        val openImage: (ConversationImage, ByteArray?) -> Unit = { picked, preloadedBytes ->
                            viewingImages = buildViewerGallery(
                                entries = sessionState.entries,
                                expandedTools = expandedTools,
                                picked = picked,
                                preloadedFullBytes = preloadedBytes,
                                loadBytes = { item ->
                                    loadConversationImageBytes(
                                        host = host,
                                        sessionId = activeSid,
                                        image = item,
                                        projectPath = botMediaProjectPath,
                                    )
                                },
                            )
                        }
                        LazyColumn(
                            state = listState,
                            modifier = Modifier.fillMaxSize().nestedScroll(readerScroll),
                            contentPadding = PaddingValues(top = 8.dp, bottom = threadBottomPadding),
                        ) {
                        if (sessionState.hasOlder) {
                            item(key = "bot_load_older", contentType = "load_older") {
                                Box(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(vertical = 8.dp),
                                    contentAlignment = Alignment.Center,
                                ) {
                                    Row(
                                        modifier = Modifier
                                            .clip(RoundedCornerShape(999.dp))
                                            .background(colors.subtle)
                                            .clickable(enabled = !sessionState.loadingOlder) {
                                                loadOlder()
                                            }
                                            .padding(horizontal = 14.dp, vertical = 6.dp),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                    ) {
                                        if (sessionState.loadingOlder) {
                                            DotMatrix(size = 10.dp, color = colors.fox, animated = true)
                                            Text(
                                                text = KettuStrings.t("Loading earlier\u2026"),
                                                style = KettuType.tag,
                                                color = colors.ink3,
                                            )
                                        } else {
                                            KettuIconView(icon = KettuIcon.ArrowUp, size = 12.dp, tint = colors.ink2)
                                            Text(
                                                text = KettuStrings.t("Load earlier messages"),
                                                style = KettuType.tag,
                                                color = colors.ink2,
                                            )
                                        }
                                    }
                                }
                            }
                        }

                        items(
                            items = timelineItems,
                            key = { it.stableKey },
                            contentType = { it.contentType },
                        ) { item ->
                            val isWaitingHighlighted = highlightedWaitingEntryId != null &&
                                timelineItemMatchesEntryId(item, highlightedWaitingEntryId!!)
                            WaitingCardHighlightFrame(
                                highlighted = isWaitingHighlighted,
                                pauseView = cardsPauseView.takeIf {
                                    mainPendingRequests.any { timelineItemMatchesEntryId(item, it.id) }
                                },
                            ) {
                            when (item) {
                                is SessionTimelineItem.WorkGroup -> WorkGroupRow(
                                    group = item,
                                    sessionId = activeSid,
                                    projectFolder = "",
                                    host = host,
                                    expandedTools = expandedTools,
                                    loadingToolIds = loadingToolIds,
                                    onFetchFullTool = { entryId ->
                                        if (entryId !in loadingToolIds && host.isOnline) {
                                            loadingToolIds = loadingToolIds + entryId
                                            scope.launch {
                                                runCatching {
                                                    val json = host.client.entry(activeSid, entryId)
                                                    (ThreadEntry.fromJson(json) as? ThreadEntry.Tool)?.entry
                                                }.onSuccess { full ->
                                                    if (full != null) expandedTools[entryId] = full
                                                }
                                                loadingToolIds = loadingToolIds - entryId
                                            }
                                        }
                                    },
                                    onOpenFile = { _, _ -> },
                                    onOpenImage = openImage,
                                    onUndoMemory = { memId ->
                                        scope.launch {
                                            runCatching { host.client.undoMemory(activeSid, memId) }
                                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                        }
                                    },
                                    onOpenBotMemory = {
                                        onNavigate(AppRoute.BotPanel(host.id, bot.id, BotPanelSection.Memory))
                                    },
                                    disclosures = sessionModel.disclosures,
                                    activeSpinnerStepId = turnSpinnerOwner.activeWorkGroupSpinnerStepId(item.id),
                                )

                                is SessionTimelineItem.Changes -> ChangesCard(
                                    item = item,
                                    projectFolder = "",
                                    disclosures = sessionModel.disclosures,
                                    expandedTools = expandedTools,
                                    loadingToolIds = loadingToolIds,
                                    onFetchFullTool = { entryId ->
                                        if (entryId !in loadingToolIds && host.isOnline) {
                                            loadingToolIds = loadingToolIds + entryId
                                            scope.launch {
                                                runCatching {
                                                    val json = host.client.entry(activeSid, entryId)
                                                    (ThreadEntry.fromJson(json) as? ThreadEntry.Tool)?.entry
                                                }.onSuccess { full ->
                                                    if (full != null) expandedTools[entryId] = full
                                                }
                                                loadingToolIds = loadingToolIds - entryId
                                            }
                                        }
                                    },
                                    onOpenFile = { _, _ -> },
                                )

                                is SessionTimelineItem.WorkflowCard -> WorkflowSuggestionTimelineCard(
                                    suggestion = item.suggestion,
                                    host = host,
                                    onJumpToPendingRequest = {},
                                    onNavigate = onNavigate,
                                )

                                is SessionTimelineItem.TurnFooter -> TurnFooterRow(
                                    item = item,
                                    onCopied = { app.showToast(KettuStrings.t("Copied")) },
                                )

                                is SessionTimelineItem.Entry -> {
                                    when (val entry = item.entry) {
                                        is ThreadEntry.User -> {
                                            val kettuEv = entry.entry.kettuEvent
                                            if (kettuEv?.isKettuDivider == true) {
                                                KettuDividerRow(entry = entry.entry)
                                            } else if (kettuEv != null) {
                                                KettuEventLine(
                                                    entry = entry.entry,
                                                    onOpenSession = { targetSid ->
                                                        onNavigate(AppRoute.Session(SessionRef(host.id, targetSid)))
                                                    },
                                                )
                                            } else {
                                                UserMessageBubble(
                                                    entry = entry.entry,
                                                    sessionId = activeSid,
                                                    host = host,
                                                    highlightQuery = "",
                                                    onOpenFile = {},
                                                    onOpenImage = openImage,
                                                    onLinkClick = ::handleBotLink,
                                                    onOpenSession = { targetSid ->
                                                        onNavigate(AppRoute.Session(SessionRef(host.id, targetSid)))
                                                    },
                                                    onCopied = { app.showToast(KettuStrings.t("Copied")) },
                                                )
                                            }
                                        }

                                        is ThreadEntry.Agent -> AgentReplyBlock(
                                            entry = entry.entry,
                                            sessionId = activeSid,
                                            sessionModel = sessionModel,
                                            host = host,
                                            highlightQuery = "",
                                            onLinkClick = ::handleBotLink,
                                            onShellCommand = sessionModel::shellCommand,
                                            onOpenFile = {},
                                            onOpenImage = openImage,
                                            onAnnotated = { app.showToast(KettuStrings.t("Added to composer")) },
                                            // A Bot chat has no side chat, as on the desktop.
                                            onAskSideChat = null,
                                            showStreamingSpinner = turnSpinnerOwner.showsAgentReplySpinner(entry.id),
                                            projectPath = botMediaProjectPath,
                                        )

                                        is ThreadEntry.BotDispatch -> BotDispatchCard(
                                            entry = entry.entry,
                                            projectIcon = resolveProjectIcon(
                                                entry.entry.targetHostId,
                                                entry.entry.projectPath,
                                            ),
                                            onOpenSession = entry.entry.sessionId?.let { sid ->
                                                { openWorkSession(entry.entry.targetHostId, sid) }
                                            },
                                            onDetachSession = entry.entry.sessionId?.let { sid ->
                                                {
                                                    val targetHost = resolveTargetHost(entry.entry.targetHostId) ?: host
                                                    targetHost.detachBotSession(sid) {
                                                        app.showToast(KettuStrings.t("Detached to normal session"))
                                                    }
                                                }
                                            },
                                            onRetry = { host.retryPendingBotRequest(entry.entry.requestId) },
                                            onCancel = { host.cancelBotRequest(entry.entry.requestId) },
                                        )

                                        is ThreadEntry.BotHandoff -> BotHandoffRow(
                                            entry = entry.entry,
                                            onOpenBot = {
                                                onNavigate(AppRoute.BotPage(host.id, entry.entry.botId))
                                            },
                                        )

                                        is ThreadEntry.BotChange -> BotChangeTimelineCard(
                                            entry = entry.entry,
                                            sessionId = activeSid,
                                            onEditFirst = { prefill ->
                                                onNavigate(AppRoute.NewBot(host.id, prefill))
                                            },
                                            onJumpToPending = if (entry.entry.outcome == null) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                        )

                                        is ThreadEntry.BotReceipt -> BotReceiptCard(
                                            entry = entry.entry,
                                            host = host,
                                            hostState = hostState,
                                            onOpenWorkSession = { thid, sid -> openWorkSession(thid, sid) },
                                            onOpenTask = { bid, rid ->
                                                onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                            },
                                        )

                                        is ThreadEntry.BotDelivery -> BotDeliveryCard(
                                            entry = entry.entry,
                                            host = host,
                                            hostState = hostState,
                                            onOpenWorkSession = { thid, sid -> openWorkSession(thid, sid) },
                                            onOpenTask = { bid, rid ->
                                                onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                            },
                                        )

                                        is ThreadEntry.BotNotice -> BotNoticeCard(
                                            entry = entry.entry,
                                            hostState = hostState,
                                            onOpenWorkSession = { thid, sid -> openWorkSession(thid, sid) },
                                            onOpenTask = { bid, rid ->
                                                onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                            },
                                        )

                                        is ThreadEntry.BotEvent -> BotEventLine(entry = entry.entry)

                                        is ThreadEntry.BotTargetAccess -> BotTargetAccessCard(
                                            entry = entry.entry,
                                            sessionId = activeSid,
                                            host = host,
                                        )

                                        is ThreadEntry.BotSshAccess -> BotSshAccessCard(
                                            entry = entry.entry,
                                            sessionId = activeSid,
                                            host = host,
                                        )

                                        is ThreadEntry.BotChannelReply -> BotChannelReplyCard(
                                            entry = entry.entry,
                                            host = host,
                                        )

                                        is ThreadEntry.BotWorkRequest -> BotWorkRequestCard(
                                            entry = entry.entry,
                                            app = app,
                                            host = host,
                                            sessionId = activeSid,
                                            onOpenWorkSession = { thid, sid -> openWorkSession(thid, sid) },
                                            onAnswer = { decision, payload ->
                                                sessionModel.answerRequest(
                                                    ThreadRequest.BotWorkRequest(entry.entry),
                                                    decision,
                                                    payload,
                                                )
                                            },
                                            onFocusPending = if (entry.entry.waits) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                        )

                                        is ThreadEntry.RoutineChange -> RoutineChangeTimelineCard(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                            hostName = hostState.name,
                                            onJumpToPending = if (entry.entry.outcome == null) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                            onOpenRoutine = { routineId ->
                                                onNavigate(AppRoute.RoutineDetail(host.id, routineId))
                                            },
                                        )

                                        is ThreadEntry.McpChange -> McpChangeTimelineItem(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                            hostState = hostState,
                                            connected = host.isOnline,
                                            answersInDock = true,
                                            onJumpToPending = if (entry.entry.outcome == null) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                            onUndo = { sessionModel.undoMcpChange(entry.id) },
                                            onOpenMarketplace = {
                                                onNavigate(AppRoute.Marketplace(host.id, MarketTabKind.Installed))
                                            },
                                        )

                                        is ThreadEntry.Subagent -> SubagentCard(
                                            entry = entry.entry,
                                            host = host,
                                            sessions = hostState.sessions,
                                            onNavigate = onNavigate,
                                        )

                                        is ThreadEntry.Takeover -> TakeoverDivider(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == entry.entry.agentId }?.name
                                                ?: entry.entry.agentId,
                                        )

                                        is ThreadEntry.Compaction -> CompactionCard(entry.entry)

                                        is ThreadEntry.Notice -> NoticeCard(
                                            entry = entry.entry,
                                            actions = botNoticeActionsById[entry.entry.id] ?: NoticeCardActions(),
                                            actionBusy = sessionState.noticeActionBusy,
                                            onRetry = { sessionModel?.retryTurn() },
                                            onResume = { sessionModel?.resumeTurn() },
                                            onOpenUsage = { onNavigate(AppRoute.Usage(host.id)) },
                                            onLinkClick = { url -> handleBotLink(url) },
                                        )

                                        is ThreadEntry.ControlNote -> ControlNoteRow(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                        )

                                        is ThreadEntry.Git -> GitEventRow(
                                            entry = entry.entry,
                                            onOpenUrl = { url -> pendingExternalUrl = url },
                                        )

                                        is ThreadEntry.Artifact -> ArtifactRow(
                                            entry = entry.entry,
                                            host = host,
                                            onNavigate = onNavigate,
                                        )

                                        is ThreadEntry.TaskDelivery -> TaskDeliveryCard(
                                            entry = entry.entry,
                                            host = host,
                                            projectFolder = hostState.tasks
                                                .firstOrNull { it.id == entry.entry.taskId }
                                                ?.projectPath
                                                .orEmpty(),
                                            onNavigate = onNavigate,
                                            onOpenUrl = { url -> pendingExternalUrl = url },
                                            onToast = { app.showToast(it) },
                                        )

                                        is ThreadEntry.PluginDenial -> PluginDenialCard(entry.entry)
                                        is ThreadEntry.GenUi -> GenUiTimelineCard(
                                            entry = entry.entry,
                                            sessionId = activeSid,
                                            host = host,
                                            isOnline = host.isOnline,
                                            onOpenArtifact = { artifactId ->
                                                onNavigate(AppRoute.Artifact(host.id, artifactId))
                                            },
                                            onToast = { app.showToast(it) },
                                        )

                                        is ThreadEntry.SshAccess -> SshAccessTimelineItem(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                            hostName = hostState.name,
                                            connected = host.isOnline,
                                            activeLeaseIds = hostState.activeSshLeaseIds,
                                            answersInDock = true,
                                            onJumpToPending = if (entry.entry.outcome == null) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                            onRevokeLease = { leaseId -> host.revokeSshLease(leaseId = leaseId) },
                                            onToast = { app.showToast(it) },
                                        )

                                        is ThreadEntry.SshExec -> SshExecTimelineItem(
                                            entry = entry.entry,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                            hostName = hostState.name,
                                            connected = host.isOnline,
                                            answersInDock = true,
                                            onJumpToPending = if (
                                                entry.entry.phase == SshExecPhase.PENDING_EXEC ||
                                                entry.entry.phase == SshExecPhase.PENDING_ROLLOUT
                                            ) {
                                                {
                                                    val idx = mainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                            onToast = { app.showToast(it) },
                                        )

                                        is ThreadEntry.SshAlert -> SshAlertCard(
                                            entry = entry.entry,
                                            hostName = hostState.name,
                                        )
                                        is ThreadEntry.SwarmReceipt -> Unit

                                        is ThreadEntry.Decision -> {
                                            val d = entry.entry
                                            val selectedId = decisionSelections[d.id] ?: d.defaultOptionId.orEmpty()
                                            val activeAgentDisplay = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId
                                            DecisionThreadCard(
                                                entry = d,
                                                sessionId = activeSid,
                                                agentId = activeAgentId,
                                                agentName = activeAgentDisplay,
                                                host = host,
                                                selectedOptionId = selectedId,
                                                onSelectOption = { optId -> decisionSelections[d.id] = optId },
                                                onOpenCompare = { comparingDecision = d },
                                                onJumpToDock = if (d.isWaiting && d.blocking) {
                                                    {
                                                        val idx = dockMainPendingRequests.indexOfFirst { it.id == d.id }
                                                        if (idx >= 0) {
                                                            sessionModel.setActiveRequestIndex(idx)
                                                            sessionModel.setReplyInstead(false)
                                                        }
                                                    }
                                                } else {
                                                    null
                                                },
                                                onPick = if (d.isWaiting && !d.blocking) {
                                                    { optId ->
                                                        sessionModel.answerRequest(
                                                            ThreadRequest.Decision(d),
                                                            "pick",
                                                            mapOf("optionId" to optId),
                                                        )
                                                    }
                                                } else {
                                                    null
                                                },
                                                onToast = { app.showToast(it) },
                                            )
                                        }

                                        is ThreadEntry.RemoteDelegation -> RemoteDelegationRow(
                                            entry = entry.entry,
                                            app = app,
                                            currentHost = host,
                                            allEntries = sessionState.entries,
                                            onOpenSession = { targetHostId, targetSessionId ->
                                                onNavigate(AppRoute.Session(SessionRef(targetHostId, targetSessionId)))
                                            },
                                        )

                                        is ThreadEntry.FileAccess -> FileAccessTimelineRow(
                                            entry = entry.entry,
                                            allEntries = sessionState.entries,
                                            agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                ?: activeAgentId,
                                            hostName = hostState.name,
                                            isOnline = host.isOnline,
                                            onDecline = {
                                                sessionModel.answerRequest(
                                                    ThreadRequest.FileAccess(entry.entry),
                                                    "decline",
                                                    emptyMap(),
                                                )
                                            },
                                            onDismissFallback = {
                                                scope.launch {
                                                    runCatching {
                                                        host.client.dismissFileAccessFallback(activeSid, entry.entry.id)
                                                    }.onFailure { err ->
                                                        app.showToast(err.message ?: KettuStrings.t("Dismiss failed"))
                                                    }
                                                }
                                            },
                                            onJumpToPending = if (entry.entry.isWaiting) {
                                                {
                                                    val idx = dockMainPendingRequests.indexOfFirst { it.id == entry.id }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                }
                                            } else {
                                                null
                                            },
                                        )

                                        is ThreadEntry.TurnEnd -> Column {
                                            EmptyReplyUnderTurn(
                                                endId = entry.id,
                                                state = sessionState,
                                                archived = false,
                                                isOnline = hostOnline,
                                                onRetry = { sessionModel?.retryEmptyReply(it) },
                                            )
                                            TurnEndRow(entry.entry)
                                        }
                                        is ThreadEntry.Unsupported -> UnsupportedRow(
                                            kind = entry.kind,
                                            computerName = hostState.name,
                                        )

                                        is ThreadEntry.Tool -> {
                                            val inlineQuestions = entry.toPendingRequest() as? ThreadRequest.Questions
                                            if (inlineQuestions != null) {
                                                InlineQuestionsThreadCard(
                                                    request = inlineQuestions,
                                                    agentId = activeAgentId,
                                                    agentName = hostState.agents.firstOrNull { it.id == activeAgentId }?.name
                                                        ?: activeAgentId,
                                                    failure = sessionState.answers.failure(inlineQuestions),
                                                    onAnswer = { decision, payload ->
                                                        sessionModel.answerRequest(inlineQuestions, decision, payload)
                                                    },
                                                )
                                            } else {
                                                ThreadRequestTimelineCard(
                                                    entry = entry,
                                                    onJumpToPendingRequest = { reqId ->
                                                        val idx = dockMainPendingRequests.indexOfFirst { it.id == reqId }
                                                        if (idx >= 0) {
                                                            sessionModel.setActiveRequestIndex(idx)
                                                            sessionModel.setReplyInstead(false)
                                                        }
                                                    },
                                                    onUndoMemory = { memId ->
                                                        scope.launch {
                                                            runCatching { host.client.undoMemory(activeSid, memId) }
                                                        }
                                                    },
                                                    onUndoSettings = { entryId ->
                                                        scope.launch {
                                                            runCatching { host.client.undoSettingsChange(activeSid, entryId) }
                                                        }
                                                    },
                                                )
                                            }
                                        }

                                        is ThreadEntry.DeviceAccess,
                                        is ThreadEntry.ProjectMcp,
                                        is ThreadEntry.HostRequest,
                                        is ThreadEntry.Memory,
                                        is ThreadEntry.ControlAsk,
                                        is ThreadEntry.ProjectHooks,
                                        is ThreadEntry.ProblemReport,
                                        is ThreadEntry.MarketPublish,
                                        is ThreadEntry.SettingsChange,
                                        is ThreadEntry.SurfaceAccess,
                                        -> ThreadRequestTimelineCard(
                                            entry = entry,
                                            onJumpToPendingRequest = { reqId ->
                                                val idx = dockMainPendingRequests.indexOfFirst { it.id == reqId }
                                                if (idx >= 0) {
                                                    sessionModel.setActiveRequestIndex(idx)
                                                    sessionModel.setReplyInstead(false)
                                                }
                                            },
                                            onUndoMemory = { memId ->
                                                scope.launch {
                                                    runCatching { host.client.undoMemory(activeSid, memId) }
                                                }
                                            },
                                            onUndoSettings = { entryId ->
                                                scope.launch {
                                                    runCatching { host.client.undoSettingsChange(activeSid, entryId) }
                                                }
                                            },
                                        )

                                        is ThreadEntry.Thought,
                                        is ThreadEntry.Plan,
                                        -> Unit
                                    }
                                }
                            }
                            }
                        }

                        if (turnSpinnerOwner.showsWorkingFooter()) {
                            item(key = "bot_working_footer", contentType = "working_footer") {
                                WorkingFooterRow()
                            }
                        }
                        }
                    }
                }
            }

            // Floating bottom overlay: JumpButton / WaitingBelowChip + measured work approval dock & composer tray
            val firstWaitingTarget = remember(timelineItems, mainPendingRequests, botHeaderCount) {
                findFirstWaitingCardTarget(
                    items = timelineItems,
                    pendingRequests = mainPendingRequests,
                    headerCount = botHeaderCount,
                )
            }
            val waitingTargetPosition by remember(
                listState,
                firstWaitingTarget?.lazyListIndex,
                waitingEdgeTolerancePx,
            ) {
                derivedStateOf {
                    val targetIdx = firstWaitingTarget?.lazyListIndex ?: return@derivedStateOf null
                    listState.layoutInfo.waitingCardViewportPosition(
                        targetLazyIndex = targetIdx,
                        edgeTolerancePx = waitingEdgeTolerancePx,
                    )
                }
            }
            var deliveryExpanded by rememberSaveable(scrollStateKey) { mutableStateOf(false) }
            var selectedDeliveryId by rememberSaveable(scrollStateKey) { mutableStateOf<String?>(null) }
            val deliveryDock = reconcileDeliveryDockState(
                deliveries = if (sessionModel != null && sessionState != null) pendingDeliveries else emptyList(),
                hasBlockingApproval = dockMainPendingRequests.isNotEmpty() || dockWorkApprovals.isNotEmpty(),
                expanded = deliveryExpanded,
                selectedId = selectedDeliveryId,
            )
            LaunchedEffect(deliveryDock.expanded, deliveryDock.selectedId) {
                if (deliveryExpanded != deliveryDock.expanded) deliveryExpanded = deliveryDock.expanded
                if (selectedDeliveryId != deliveryDock.selectedId) selectedDeliveryId = deliveryDock.selectedId
            }
            if (!deliveryDock.visible) {
                deliveryPause.composer(draft = activeDraft)
            }
            BackHandler(enabled = deliveryDock.visible && deliveryDock.expanded) {
                deliveryExpanded = false
            }

            val isFirstWaitingDockedAtBottom = firstWaitingTarget?.request?.let { req ->
                req in dockMainPendingRequests || (deliveryDock.visible && req in pendingDeliveries)
            } ?: false
            val botJumpControl = resolveThreadJumpControl(
                hasTimelineItems = timelineItems.isNotEmpty(),
                isNearBottom = isNearBottom || (followBottom && mainPendingRequests.isEmpty()),
                replyInsteadMode = sessionState?.replyInsteadMode == true,
                hasPendingRequests = mainPendingRequests.isNotEmpty(),
                firstWaitingTarget = firstWaitingTarget,
                targetViewportPosition = waitingTargetPosition,
                isFirstWaitingDockedAtBottom = isFirstWaitingDockedAtBottom,
                lastTurnFailed = false,
                isRunning = isMainRunning,
                hasNewBelow = hasNewBelow,
            )
            var lastVisibleBotJumpControl by remember(scrollStateKey) {
                mutableStateOf<ThreadJumpControl>(ThreadJumpControl.Hidden)
            }
            if (botJumpControl !is ThreadJumpControl.Hidden) {
                lastVisibleBotJumpControl = botJumpControl
            }
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .imePadding(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                AnimatedVisibility(
                    visible = botJumpControl !is ThreadJumpControl.Hidden,
                    enter = fadeIn(tween(180)) + scaleIn(initialScale = 0.8f, animationSpec = tween(180)),
                    exit = fadeOut(tween(150)) + scaleOut(targetScale = 0.8f, animationSpec = tween(150)),
                    modifier = Modifier.padding(bottom = 12.dp),
                ) {
                    when (val active = if (botJumpControl !is ThreadJumpControl.Hidden) botJumpControl else lastVisibleBotJumpControl) {
                        is ThreadJumpControl.WaitingPill -> {
                            WaitingBelowChip(
                                direction = active.direction,
                                onClick = {
                                    val target = active.target
                                    if (target != null) {
                                        val dockIdx = dockMainPendingRequests.indexOfFirst { it.id == target.entryId }
                                        if (dockIdx >= 0) {
                                            sessionModel?.setActiveRequestIndex(dockIdx)
                                        }
                                        jumpToWaitingCard(
                                            lazyIndex = target.lazyListIndex,
                                            entryId = target.entryId,
                                            animated = true,
                                        )
                                    } else {
                                        jumpToBottom(animated = true)
                                    }
                                },
                            )
                        }
                        is ThreadJumpControl.ScrollToLatest -> {
                            SessionJumpButton(
                                state = active.state,
                                onClick = { jumpToBottom(animated = true) },
                            )
                        }
                        ThreadJumpControl.Hidden -> Unit
                    }
                }

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .onSizeChanged { bottomTrayHeightPx = it.height },
                ) {
                // 3. 底部工作审批停靠区：仅展示尚未被主对话 RequestDock 覆盖的待审批项，且直接在主对话协议通道完成审批
                AnimatedVisibility(
                    visible = dockWorkApprovals.isNotEmpty(),
                    enter = expandVertically() + fadeIn(),
                    exit = shrinkVertically() + fadeOut(),
                ) {
                    if (dockWorkApprovals.isNotEmpty()) {
                        val safeIdx = approvalIndex.coerceIn(0, dockWorkApprovals.lastIndex)
                        val currentItem = dockWorkApprovals[safeIdx]
                        val currentAsk = workAsks[currentItem.key]
                        fun approvalHost(id: String): HostModel? = approvalHosts.firstOrNull { it.id == id } ?: app.hostById(id)
                        val answeringHost = when (val route = currentAsk?.route) {
                            is BotWorkApprovalRoute.Direct -> approvalHost(route.targetHostId)
                            else -> null
                        }
                        val dockMode = resolveBotWorkDockMode(
                            isOnline = answeringHost?.isOnline ?: (hostOnline || currentItem.targetHost?.isOnline == true),
                            isViewingBotMainChat = isViewingBotMainChat,
                            bot = bot,
                            ask = currentAsk,
                            isLoading = approvalLoading,
                            fetchError = approvalReadError,
                        )
                        val askedHost = currentAsk?.let { approvalHost(it.hostId) } ?: host
                        BotWorkApprovalDock(
                            items = dockWorkApprovals,
                            pause = workPause,
                            opening = transition.isRunning,
                            waitingIds = dockWorkApprovals.map { item ->
                                "${item.key}/${workAsks[item.key]?.request?.answerKey.orEmpty()}"
                            },
                            answers = askedHost.answers,
                            activeIndex = safeIdx,
                            mode = dockMode,
                            hostState = allHostPairs.firstOrNull { it.first.id == askedHost.id }?.second ?: hostState,
                            failure = (dockMode as? BotWorkDockMode.DirectAnswer)?.ask
                                ?.let { approvalAnswers[it.hostId]?.get(it.sessionId)?.failure(it.request) },
                            onSelectIndex = { approvalIndex = it },
                            onAnswer = { ask, decision, payload ->
                                val route = ask.route as? BotWorkApprovalRoute.Direct
                                val target = route?.let { approvalHost(it.targetHostId) }
                                if (route != null && target != null) {
                                    val fallback = route.fallbackHostId?.let { approvalHost(it) }
                                    askedHost.answers.answerWithFallback(
                                        trackingSessionId = ask.sessionId,
                                        targetSessionId = route.targetSessionId,
                                        targetClient = target.client,
                                        request = ask.request,
                                        decision = decision,
                                        payload = payload,
                                        fallbackClient = fallback?.client,
                                        fallbackSessionId = route.fallbackSessionId,
                                        onRestrictedFailure = { refusedAnswers[ask.request.answerKey] = true },
                                        onAnswered = {
                                            app.requests.rereadSession(target, route.targetSessionId)
                                            if (fallback != null && route.fallbackSessionId != null) {
                                                app.requests.rereadSession(fallback, route.fallbackSessionId)
                                            }
                                            if (target.id != host.id) target.scheduleRefresh()
                                            scope.launch { host.refreshBot(bot.id) }
                                        },
                                    )
                                }
                            },
                            onSwitchToMainChat = { targetChatId ->
                                onNavigate(
                                    AppRoute.BotChat(
                                        hostId = host.id,
                                        botId = bot.id,
                                        chatId = targetChatId,
                                    ),
                                )
                            },
                            onRetry = {
                                approvalRefreshNonce += 1
                                scope.launch { host.refreshBot(bot.id) }
                            },
                            onOpenWorkSession = if (!currentItem.workSessionId.isNullOrBlank()) {
                                { openWorkSession(currentItem.targetHost?.id, currentItem.workSessionId) }
                            } else {
                                null
                            },
                        )
                    }
                }

                // 4. Main-thread pending RequestDock or Liquid Glass BotComposerBar
                if (showsRequestDock && sessionModel != null && sessionState != null) {
                    ComposerBottomBackdrop(
                        fadeHeight = 14.dp,
                        surfaceColor = colors.app,
                        applyBottomInsets = true,
                    ) {
                        RequestDock(
                            requests = dockMainPendingRequests,
                            pause = dockPause,
                            activeIndex = sessionState.activeRequestIndex.coerceIn(0, dockMainPendingRequests.lastIndex),
                            onSelectIndex = { sessionModel.setActiveRequestIndex(it) },
                            replyInstead = sessionState.replyInsteadMode,
                            onToggleReplyInstead = { sessionModel.setReplyInstead(it) },
                            onAnswer = { req, decision, payload ->
                                sessionModel.answerRequest(req, decision, payload)
                            },
                            failure = { req ->
                                sessionState.answers.failure(req)
                                    ?: problemReportController.failureFor(req)
                            },
                            problemReportSaveOnly = problemReportController.saveOnly,
                            problemReportBusy = problemReportController.busy,
                            onProblemReportSend = { problemReportController.send(it) },
                            onProblemReportSave = { problemReportController.save(it) },
                            onProblemReportEdit = { problemReportController.openEdit(it) },
                            onJumpToEntry = { entryId ->
                                val target = findTimelineIndexForEntry(entryId)
                                if (target >= 0) {
                                    jumpToWaitingCard(target, entryId)
                                } else if (sessionState.hasOlder) {
                                    loadOlder()
                                    app.showToast(KettuStrings.t("Loading earlier messages\u2026"))
                                }
                            },
                            hostState = hostState,
                            onOpenRoutine = { routineId ->
                                onNavigate(AppRoute.RoutineDetail(host.id, routineId))
                            },
                            onEditBotChange = { prefill ->
                                onNavigate(AppRoute.NewBot(host.id, prefill))
                            },
                            sessionId = mainSessionId,
                            host = host,
                            selectedDecisionOptionId = { entryId -> decisionSelections[entryId] },
                            onSelectDecisionOption = { entryId, optId -> decisionSelections[entryId] = optId },
                            onOpenDecisionCompare = { entry -> comparingDecision = entry },
                            onOpenWorkSession = { thid, sid -> openWorkSession(thid, sid) },
                        )
                    }
                } else {
                    val switchTargetName = remember(switchTargetId, hostState.agents) {
                        switchTargetId?.let { tid ->
                            hostState.agents.firstOrNull { it.id == tid }?.name ?: tid
                        }
                    }
                    val switchModelSummary = remember(pendingSwitchConfig, activeModelOrigin, activeBotProviderModelName) {
                        formatPendingSwitchConfigSummary(pendingSwitchConfig, activeModelOrigin?.text, activeBotProviderModelName)
                    }
                    BotComposerBar(
                        composerKey = "${host.id}:${bot.id}:$activeChatId:$mainSessionId",
                        botName = bot.name,
                        hostName = hostState.name,
                        hostPlatform = hostState.platform,
                        linkVisual = hostState.linkVisual,
                        botProjectsLabel = botProjectsLabel,
                        footerMetrics = botFooterMetrics,
                        onOpenSessionInfo = if (sessionModel != null) ({ showSessionInfo = true }) else null,
                        onOpenBotProjects = if (host.isOnline) ({ showProjectsSheet = true }) else null,
                        agentId = composerAgentId,
                        modeOption = resolvedModeOption,
                        modePickerOpen = showModePicker,
                        onOpenModePicker = ::openModePicker,
                        onCancelPendingMode = if (sessionModel != null && resolvedModeOption?.pending != null) {
                            { sessionModel.setConfigOption(resolvedModeOption.id, resolvedModeOption.value) }
                        } else {
                            null
                        },
                        modelLabel = activeModelLabel,
                        modelOrigin = activeModelOrigin,
                        modelPickerOpen = showModelPicker,
                        activeSpeed = activeSpeed,
                        effortLabel = effortLabel,
                        ultracodeOn = ultracodeOn,
                        text = activeDraft,
                        latestModelDraft = {
                            if (sessionModel != null) {
                                sessionModel.state.value.draft
                            } else {
                                botComposer.state.value.draft
                            }
                        },
                        onTextChange = { incoming ->
                            if (sessionModel != null) {
                                sessionModel.updateDraft(incoming)
                            } else {
                                botComposer.updateDraft(incoming)
                            }
                        },
                        activeSuggestion = sessionState?.activeSuggestion,
                        suggestionHoldingSend = sessionState?.suggestionHoldingSend == true,
                        isHeldOut = sessionState?.sessionView?.heldOutside == true,
                        isRewound = sessionState?.rewound != null,
                        isChatArchived = currentChat?.archived == true,
                        hasBlockingPendingRequests = dockMainPendingRequests.isNotEmpty() && sessionState?.replyInsteadMode != true,
                        onSendSuggestion = { raw ->
                            sessionModel?.sendSuggestion(raw, runningMode = appState.runningSendMode)
                            jumpToBottom(animated = true)
                        },
                        onDismissSuggestion = { sessionModel?.dismissSuggestion() },
                        pendingSwitchAgentId = switchTargetId,
                        pendingSwitchAgentName = switchTargetName,
                        pendingSwitchModelSummary = switchModelSummary,
                        loadingSwitchOptions = switchTargetId != null && loadingModelOptions,
                        summarizeBeforeSwitch = sessionState?.summarizeBeforeSwitch ?: true,
                        onToggleSummarizeSwitch = { sessionModel?.setSummarizeBeforeSwitch(it) },
                        onCancelAgentSwitch = { sessionModel?.cancelAgentSwitch() },
                        attachments = activeAttachments,
                        contextChips = if (sessionModel != null && sessionState?.hasContextChips == true) {
                            { ComposerContextChips(sessionState = sessionState, sessionModel = sessionModel) }
                        } else {
                            null
                        },
                        uploadingCount = activeUploading,
                        attachmentErrors = activeAttachmentErrors,
                        unsureSendWords = if (activePendingSend != null) host.unsureWords else null,
                        onRemoveAttachment = { attId ->
                            if (sessionModel != null) {
                                sessionModel.removeAttachment(attId)
                            } else {
                                botComposer.removeAttachment(attId)
                            }
                        },
                        onDismissAttachmentErrors = {
                            if (sessionModel != null) {
                                sessionModel.dismissAttachmentErrors()
                            } else {
                                botComposer.dismissAttachmentErrors()
                            }
                        },
                        hasMainSession = hasMainSession,
                        hasDraftPayload = hasDraftPayload,
                        sending = preSessionState.sending,
                        isRunning = isMainRunning,
                        isOnline = host.isOnline,
                        replyInsteadBanner = sessionState?.replyInsteadMode == true && dockMainPendingRequests.isNotEmpty(),
                        onBackToRequestCard = { sessionModel?.setReplyInstead(false) },
                        unsentMessages = activeUnsent,
                        onSendUnsentNow = {
                            if (sessionModel != null) {
                                sessionModel.flushOfflineOutbox()
                            } else {
                                botComposer.retryNextUnsent(
                                    onSuccess = { haptics.confirm() },
                                    onFailure = { msg ->
                                        haptics.reject()
                                        app.showToast(msg)
                                    },
                                )
                            }
                        },
                        onRetryUnsent = { unsentId ->
                            if (sessionModel != null) {
                                sessionModel.retryUnsent(unsentId)
                            } else {
                                botComposer.retryUnsent(
                                    id = unsentId,
                                    onSuccess = { haptics.confirm() },
                                    onFailure = { msg ->
                                        haptics.reject()
                                        app.showToast(msg)
                                    },
                                )
                            }
                        },
                        onEditUnsent = { unsentId ->
                            if (sessionModel != null) {
                                sessionModel.editUnsent(unsentId)
                            } else {
                                botComposer.editUnsent(unsentId)
                            }
                        },
                        onRemoveUnsent = { unsentId ->
                            if (sessionModel != null) {
                                sessionModel.removeUnsent(unsentId)
                            } else {
                                botComposer.removeUnsent(unsentId)
                            }
                        },
                        queuedPrompts = sessionState?.queuedPrompts.orEmpty(),
                        queuePaused = sessionState?.sessionView?.queuePaused == true,
                        queueExpanded = queuePresentation.expanded,
                        sendingQueuedPromptId = sessionState?.sendingQueuedPromptId,
                        ownDeviceName = hostState.deviceName,
                        sessionTitleLookup = { sid -> host.sessionSummary(sid)?.title },
                        onToggleQueueExpanded = { queuePresentation = queuePresentation.toggle() },
                        onCollapseQueue = { queuePresentation = queuePresentation.collapse() },
                        onResumeQueue = { sessionModel?.resumeQueue() },
                        onSendQueuedNow = { sessionModel?.sendQueuedNow(it) },
                        onEditQueuedPrompt = { sessionModel?.editQueuedPrompt(it) },
                        onRemoveQueuedPrompt = { sessionModel?.removeQueuedPrompt(it) },
                        onOpenAttachMenu = {
                            if (!host.isOnline) {
                                app.showToast(KettuStrings.t("Computer is offline"))
                            } else {
                                haptics.contextClick()
                                showPlusSheet = true
                            }
                        },
                        onOpenModelPicker = ::openModelPicker,
                        returnToSend = appState.returnToSend,
                        runningSendMode = appState.runningSendMode,
                        supportsSteering = hostState.agents.firstOrNull { it.id == activeAgentId }?.capabilities?.steering == true,
                        onSend = { steerNow -> sendBotMessage(steerNow = steerNow) },
                        onStop = {
                            if (sessionModel != null) {
                                sessionModel.stopTurn()
                            } else {
                                mainSessionId?.let { sid ->
                                    scope.launch { runCatching { host.client.cancel(sid) } }
                                }
                            }
                        },
                        applyBottomInsets = true,
                        topStrip = if (deliveryDock.visible && sessionModel != null && sessionState != null) {
                            {
                                PendingDeliveryDock(
                                    deliveries = pendingDeliveries,
                                    pause = deliveryPause,
                                    expanded = deliveryDock.expanded,
                                    activeIndex = deliveryDock.activeIndex,
                                    draft = activeDraft,
                                    onToggleExpanded = { deliveryExpanded = it },
                                    onSelectIndex = { idx ->
                                        selectedDeliveryId = pendingDeliveries.getOrNull(idx)?.id
                                    },
                                    onAnswer = { req, decision, payload ->
                                        sessionModel.answerRequest(req, decision, payload)
                                    },
                                    failure = { req -> sessionState.answers.failure(req) },
                                    hostState = hostState,
                                    sessionId = mainSessionId,
                                    host = host,
                                )
                            }
                        } else {
                            null
                        },
                    )
                }
                }
            }
        }
    }
    }

    // Attachment plus sheet (Photos, Files, Quick dispatch)
    if (showPlusSheet) {
        BotAttachmentPlusSheet(
            onPickImages = {
                showPlusSheet = false
                attachmentPickers.pickImages()
            },
            onPickFiles = {
                showPlusSheet = false
                attachmentPickers.pickFiles()
            },
            onQuickDispatch = {
                showPlusSheet = false
                showQuickDispatch = true
            },
            onDismiss = { showPlusSheet = false },
        )
    }

    // Model picker sheet (scoped to this Bot conversation; never mutates global Bot settings)
    if (showModelPicker) {
        ModelPickerSheet(
            agentId = composerAgentId,
            host = host,
            options = resolvedModelOptions,
            running = if (switchTargetId != null || !hasMainSession) false else isMainRunning,
            isOnline = host.isOnline,
            loading = loadingModelOptions,
            footerNote = KettuStrings.t("Applies to this conversation only"),
            activeSwitchSourceAgentId = if (switchTargetId != null) sessionAgentId else null,
            switchAgentFooterNote = if (!hasMainSession) KettuStrings.t("Applies to this conversation only") else null,
            activeProvider = activeBotProvider,
            baseProvider = if (sessionModel != null) sessionState?.baseProvider else activeBotProvider,
            hasTurns = if (sessionModel != null && switchTargetId == null) sessionState?.hasTurns == true else false,
            onPickProvider = { selection ->
                if (sessionModel != null) {
                    sessionModel.selectProvider(selection)
                } else {
                    botComposer.pickPreSessionProvider(
                        selection = selection,
                        agentId = composerAgentId,
                        agentOptions = hostState.agentOptions,
                    )
                }
            },
            onSetOption = { optId, value ->
                when {
                    sessionModel != null && switchTargetId != null ->
                        sessionModel.setPendingSwitchOption(optId, value)
                    sessionModel != null ->
                        sessionModel.setConfigOption(optId, value)
                    else ->
                        botComposer.pickPreSessionOption(
                            optionId = optId,
                            value = value,
                            agentId = composerAgentId,
                            agentOptions = hostState.agentOptions,
                        )
                }
            },
            onSwitchAgent = { targetId ->
                if (sessionModel != null) {
                    sessionModel.stageAgentSwitch(targetId)
                } else {
                    botComposer.selectPreSessionAgent(
                        targetAgentId = targetId,
                        bot = bot,
                        agentOptions = hostState.agentOptions,
                    )
                }
            },
            onDismiss = { showModelPicker = false },
        )
    }

    // Native Permission Mode picker (personal chats: any mode; outside group chats: capped at bot.chatCeiling)
    if (showModePicker && resolvedModeOption != null) {
        val ceiling = bot.chatCeiling(currentChat)
        val isOutsideCapped = isOutsideGroup && ceiling != BotGrantLevel.FULL
        PermissionModeSheet(
            option = resolvedModeOption,
            running = if (switchTargetId != null || !hasMainSession) false else isMainRunning,
            isAllowed = if (isOutsideCapped) {
                { mode -> BotPermissionMode.isAllowed(composerAgentId, mode, ceiling) }
            } else {
                null
            },
            footerNote = if (isOutsideCapped) {
                KettuStrings.tf(
                    "Outside group chats cap at %@. Adjust this channel’s max level in Entries.",
                    BotV2Labels.grantLevelLabel(ceiling),
                )
            } else {
                KettuStrings.t("Applies to this chat only. Resources and grants stay capped by Settings › Access.")
            },
            footerActionLabel = if (isOutsideCapped) {
                KettuStrings.t("Open Settings › Triggers")
            } else {
                KettuStrings.t("Open Settings › Access")
            },
            onFooterAction = {
                onNavigate(
                    AppRoute.BotSettings(
                        hostId = host.id,
                        botId = bot.id,
                        tab = if (isOutsideCapped) BotSettingsTab.Triggers else BotSettingsTab.Access,
                    ),
                )
            },
            onSelect = { chosen ->
                when {
                    sessionModel != null && switchTargetId != null ->
                        sessionModel.setPendingSwitchOption(resolvedModeOption.id, ConfigValue.Text(chosen))
                    sessionModel != null ->
                        sessionModel.setConfigOption(resolvedModeOption.id, ConfigValue.Text(chosen))
                    else ->
                        botComposer.pickPreSessionOption(
                            optionId = resolvedModeOption.id,
                            value = ConfigValue.Text(chosen),
                            agentId = composerAgentId,
                            agentOptions = hostState.agentOptions,
                        )
                }
            },
            onDismiss = { showModePicker = false },
        )
    }

    val compareEntry = comparingDecision
    if (compareEntry != null && mainSessionId != null && sessionModel != null) {
        val selectedId = decisionSelections[compareEntry.id] ?: compareEntry.defaultOptionId.orEmpty()
        DecisionCompareSheet(
            entry = compareEntry,
            sessionId = mainSessionId,
            host = host,
            selectedOptionId = selectedId,
            onSelectOption = { optId -> decisionSelections[compareEntry.id] = optId },
            onPick = { optId ->
                sessionModel.answerRequest(
                    ThreadRequest.Decision(compareEntry),
                    "pick",
                    mapOf("optionId" to optId),
                )
            },
            onOpenArtifact = { artifactId -> onNavigate(AppRoute.Artifact(host.id, artifactId)) },
            onDismiss = { comparingDecision = null },
        )
    }

    // Rename chat dialog
    if (renamingOpen && currentChat != null) {
        AlertDialog(
            onDismissRequest = { renamingOpen = false },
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
                TextButton(onClick = { renamingOpen = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val clean = renameText.trim()
                        renamingOpen = false
                        if (clean.isNotEmpty()) {
                            scope.launch {
                                host.renameBotChat(bot.id, currentChat.id, clean)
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

    // Delete chat confirmation
    if (deleteChatConfirm && currentChat != null) {
        AlertDialog(
            onDismissRequest = { deleteChatConfirm = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete chat?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.tf("This permanently deletes “%@”.", chatTitle),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(onClick = { deleteChatConfirm = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        val cid = currentChat.id
                        val originPlace = app.currentNavigationPlace()
                        deleteChatConfirm = false
                        app.launchPersistentAction {
                            host.deleteBotChat(bot.id, cid)
                                .onSuccess {
                                    app.showToast(KettuStrings.t("Chat deleted"))
                                    if (
                                        shouldApplyDeferredNavigation(
                                            origin = originPlace,
                                            current = app.currentNavigationPlace(),
                                            originStillShowing = screenActive.get() && selectedChatId == cid,
                                        )
                                    ) {
                                        onBack()
                                    }
                                }
                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Delete failed")) }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
        )
    }

    if (showSessionInfo && sessionModel != null) {
        SessionInfoSheet(
            sessionModel = sessionModel,
            host = host,
            onNavigate = onNavigate,
            onDismiss = { showSessionInfo = false },
        )
    }

    if (showProjectsSheet) {
        BotProjectsSheet(
            app = app,
            host = host,
            mode = BotProjectsSheetMode.Live(bot = bot),
            onDismiss = { showProjectsSheet = false },
        )
    }

    if (showPausedCalls) {
        BotPausedCallsSheet(
            bot = bot,
            isOnline = host.isOnline,
            onResume = {
                showPausedCalls = false
                host.setBotPaused(bot.id, false)
            },
            onDismiss = { showPausedCalls = false },
        )
    }

    if (showChatSwitcher) {
        BotChatSwitcherSheet(
            host = host,
            bot = bot,
            currentChatId = activeChatId,
            sessionsById = sessionsById,
            isOnline = host.isOnline,
            isDefaultChat = isDefaultChat,
            canDismissCurrent = canDismissCurrentChat,
            canDeleteCurrent = canDeleteCurrentChat,
            isEmptyCurrent = mainSessionId == null,
            onSelectChat = { nextId ->
                selectedChatId = nextId
            },
            onNewChat = {
                if (!host.isOnline || creatingChat) return@BotChatSwitcherSheet
                creatingChat = true
                scope.launch {
                    host.newBotChat(bot.id)
                        .onSuccess { res ->
                            creatingChat = false
                            selectedChatId = res.chatId
                        }
                        .onFailure { err ->
                            creatingChat = false
                            app.showToast(err.message ?: KettuStrings.t("Failed to start chat"))
                        }
                }
            },
            onOpenBotPage = { onNavigate(AppRoute.BotPage(host.id, bot.id)) },
            onRenameCurrent = {
                renameText = currentChat?.title.orEmpty()
                renamingOpen = true
            },
            onSetDefaultCurrent = {
                val cid = currentChat?.id ?: return@BotChatSwitcherSheet
                scope.launch {
                    host.setBotDefaultChat(bot.id, cid)
                        .onSuccess { app.showToast(KettuStrings.t("Set as default chat")) }
                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                }
            },
            onArchiveCurrent = {
                val cid = currentChat?.id ?: return@BotChatSwitcherSheet
                scope.launch {
                    host.archiveBotChat(bot.id, cid)
                        .onSuccess {
                            app.showAsyncToast(
                                message = if (currentChat.kind == BotChatKind.CHANNEL) {
                                    KettuStrings.t("Chat closed")
                                } else {
                                    KettuStrings.t("Chat archived")
                                },
                                actionLabel = KettuStrings.t("Undo"),
                                onAction = {
                                    host.restoreBotChat(bot.id, cid)
                                        .onFailure { err ->
                                            app.showToast(
                                                err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Undo failed"),
                                            )
                                        }
                                },
                            )
                            onBack()
                        }
                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                }
            },
            onRestoreCurrent = {
                val cid = currentChat?.id ?: return@BotChatSwitcherSheet
                scope.launch {
                    host.restoreBotChat(bot.id, cid)
                        .onSuccess { app.showToast(KettuStrings.t("Chat restored")) }
                }
            },
            onDeleteCurrent = { deleteChatConfirm = true },
            onDismiss = { showChatSwitcher = false },
        )
    }

    if (showBotColumn) {
        BotColumnSheet(
            app = app,
            host = host,
            botId = bot.id,
            waitingCount = waitingCapsuleCount,
            activeCount = activeCapsuleCount,
            onOpenSettings = { onNavigate(AppRoute.BotSettings(host.id, bot.id, BotSettingsTab.Brain)) },
            onOpenPanel = { sec -> onNavigate(AppRoute.BotPanel(host.id, bot.id, sec)) },
            // Not shown when the computer keeps its terminals from this device, or is too old to say.
            onOpenTerminal = mainSessionId?.takeIf { hostState.terminalAllowed }?.let { sid ->
                { onNavigate(AppRoute.SessionPanel(SessionRef(host.id, sid), SessionPanelKind.Terminal)) }
            },
            onOpenWorkRecord = { onNavigate(AppRoute.BotWorkRecord(host.id, bot.id)) },
            onOpenTask = { reqId -> onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, reqId)) },
            onOpenChat = { cid -> selectedChatId = cid },
            onOpenSession = { sid -> onNavigate(AppRoute.Session(SessionRef(host.id, sid))) },
            onOpenPausedCalls = { showPausedCalls = true },
            onNavigate = onNavigate,
            onDismiss = { showBotColumn = false },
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

    problemReportController.EditSheetHost()

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(url)))
                }.onFailure {
                    app.showToast(KettuStrings.t("Cannot open link"))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }

    viewingImages?.let { (gallery, startIdx) ->
        ImageViewerDialog(
            images = gallery,
            startIndex = startIdx,
            title = KettuStrings.t("Image"),
            onShare = { bytes, mimeType ->
                scope.launch { shareImage(context, bytes, mimeType) }
            },
            onDismiss = { viewingImages = null },
        )
    }

    playingMediaFile?.let { (file, kind, meta) ->
        RemoteMediaPlayerDialog(
            file = file,
            kind = kind,
            title = meta.first,
            mimeType = meta.second,
            onDismiss = { playingMediaFile = null },
        )
    }
}

@Composable
private fun BotChatTopBarV2(
    bot: BotView,
    host: HostModel,
    hostName: String,
    chatTitle: String,
    isOnline: Boolean,
    waitingCount: Int,
    activeCount: Int,
    onBack: () -> Unit,
    onOpenChatSwitcher: () -> Unit,
    onOpenStatusColumn: () -> Unit,
) {
    val colors = Palette.colors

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
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            KettuGlassIconButton(
                icon = KettuIcon.Back,
                contentDescription = KettuStrings.t("Back"),
                onClick = onBack,
                hazeState = null,
            )

            // Tappable chat title + chevron opening BotChatSwitcherSheet
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(RoundedCornerShape(10.dp))
                    .clickable(onClick = onOpenChatSwitcher)
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 32.dp,
                    botId = bot.id,
                    host = host,
                    status = bot.effectiveStatus,
                    showStatusDot = true,
                    isPrivate = bot.isPrivate,
                    offline = !isOnline,
                )

                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(1.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = chatTitle,
                            style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        KettuIconView(icon = KettuIcon.ChevronDown, size = 12.dp, tint = colors.ink3)
                    }
                    Text(
                        text = listOfNotNull(
                            bot.name.takeIf { it.isNotBlank() },
                            hostName.takeIf { it.isNotBlank() },
                        ).joinToString(" · "),
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            // Desktop A·V top-right status capsule opening BotColumnSheet
            BotStatusCapsuleButton(
                online = isOnline,
                paused = bot.paused,
                waitingCount = waitingCount,
                activeCount = activeCount,
                onClick = onOpenStatusColumn,
            )
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun BotEmptyChatView(
    bot: BotView,
    host: HostModel,
    hostName: String,
    hostChannels: List<BotChannelView>,
    isDefaultChat: Boolean,
    isSoleEmptyChat: Boolean,
    isOnline: Boolean,
    sending: Boolean,
    onPickSuggestion: (String) -> Unit,
    onAttachPhotos: () -> Unit,
    onAttachFiles: () -> Unit,
) {
    val colors = Palette.colors
    val channels = remember(bot, hostChannels) { resolvedBotChannels(bot, hostChannels) }
    val locale = if (KettuStrings.isChinese()) "zh-CN" else "en"
    val suggestions = remember(bot, hostName, channels, isDefaultChat, locale) {
        if (isDefaultChat) {
            val firstProject = bot.targets.firstOrNull()?.let { target ->
                target.projectName?.takeIf { it.isNotBlank() }
                    ?: target.projectPath?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
            }
            val firstChannel = channels.firstOrNull()?.localizedTitle(locale)
            val first = if (!firstProject.isNullOrBlank()) {
                KettuStrings.tf("Triage open issues and recent changes in %@", firstProject)
            } else {
                KettuStrings.tf("Summarize active work across %@", hostName)
            }
            val second = if (!firstProject.isNullOrBlank()) {
                KettuStrings.tf("Run tests on %@ on %@ & report", firstProject, hostName)
            } else {
                KettuStrings.tf("Check build health across my projects on %@", hostName)
            }
            val third = if (!firstChannel.isNullOrBlank()) {
                KettuStrings.tf("Summarize today's %@ tasks", firstChannel)
            } else {
                KettuStrings.t("Review what is pending and suggest next steps")
            }
            listOf(
                KettuIcon.Sparkles to first,
                KettuIcon.Bolt to second,
                KettuIcon.Plug to third,
            )
        } else {
            listOf(
                KettuIcon.TaskDaily to KettuStrings.t("Summarize open work across my projects"),
                KettuIcon.Note to KettuStrings.t("Draft a weekly engineering recap"),
            )
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .verticalScroll(rememberScrollState())
            .padding(horizontal = 24.dp, vertical = 28.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Spacer(Modifier.height(12.dp))
        BotAvatarView(
            avatar = bot.avatar,
            name = bot.name,
            size = 64.dp,
            botId = bot.id,
            host = host,
            status = bot.effectiveStatus,
            showStatusDot = true,
            isPrivate = bot.isPrivate,
            offline = !isOnline,
        )
        Text(
            text = if (isSoleEmptyChat) bot.name else KettuStrings.tf("New chat with %@", bot.name),
            style = KettuType.navTitle.copy(fontSize = 19.sp, fontWeight = FontWeight.SemiBold),
            color = colors.ink,
            textAlign = TextAlign.Center,
        )
        Text(
            text = KettuStrings.tf("Shares %@’s memory, workspace and grants from a clean context.", bot.name),
            style = KettuType.facts.copy(lineHeight = 19.sp),
            color = colors.ink2,
            textAlign = TextAlign.Center,
            modifier = Modifier.widthIn(max = 305.dp),
        )
        if (channels.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                channels.forEach { channel ->
                    BotChannelPill(
                        shortLabel = channel.displayShortLabel,
                        connectionState = channel.state,
                        showStateDot = true,
                    )
                }
            }
        }
        Spacer(Modifier.height(6.dp))
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            suggestions.forEach { (icon, promptText) ->
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(14.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(14.dp))
                        .clickable(enabled = isOnline && !sending) { onPickSuggestion(promptText) }
                        .padding(horizontal = 13.dp, vertical = 11.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(9.dp),
                ) {
                    KettuIconView(icon = icon, size = 15.dp, tint = colors.ink3)
                    Text(
                        text = promptText,
                        style = KettuType.facts,
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                }
            }
        }
        // Quick initial-chat attachment shortcuts (work before first message is sent)
        Row(
            modifier = Modifier.padding(top = 4.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            Surface(
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = isOnline && !sending, onClick = onAttachPhotos),
                shape = CircleShape,
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Image, size = 14.dp, tint = colors.ink2)
                    Text(
                        text = KettuStrings.t("Photo library"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                    )
                }
            }
            Surface(
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = isOnline && !sending, onClick = onAttachFiles),
                shape = CircleShape,
                color = colors.card,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 12.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Attach, size = 14.dp, tint = colors.ink2)
                    Text(
                        text = KettuStrings.t("Choose files"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                    )
                }
            }
        }
    }
}

/**
 * Bot 对话页底部悬浮工作审批停靠区：
 * - 就绪时直接复用 [RequestInteractiveContent] 原地作答，提交路由与其他入口一致（[resolveBotWorkApprovalRoute]）；
 * - 位于非主对话需要完整交互时一键切到 Bot 主对话；
 * - 加载中或待同步时明确提示并支持刷新重试；仅当主机拒绝在此作答时，才提供打开工作会话。
 */
@Composable
private fun BotWorkApprovalDock(
    items: List<BotWorkApprovalItem>,
    pause: AnswerPause,
    /** Whether the dock is still opening above the composer. */
    opening: Boolean,
    /** Tells each of [items] apart by the request it waits on as well. */
    waitingIds: List<String>,
    answers: RequestAnswerer,
    activeIndex: Int,
    mode: BotWorkDockMode,
    hostState: HostUiState,
    failure: String?,
    onSelectIndex: (Int) -> Unit,
    onAnswer: (ask: BotWorkAsk, decision: String, payload: Map<String, Any?>) -> Unit,
    onSwitchToMainChat: (mainChatId: String) -> Unit,
    onRetry: () -> Unit,
    onOpenWorkSession: (() -> Unit)?,
) {
    val colors = Palette.colors
    val item = items[activeIndex.coerceIn(0, items.lastIndex)]

    val direct = mode as? BotWorkDockMode.DirectAnswer
    val density = androidx.compose.ui.platform.LocalDensity.current
    val imeBottomPx = WindowInsets.ime.getBottom(density)
    pause.show(
        item = AnswerableItem(id = waitingIds[activeIndex], group = item.key, loading = direct == null) {
            direct != null && answers.answeredHere(direct.ask.sessionId, direct.ask.request)
        },
        waiting = waitingIds,
        keyboardUp = imeBottomPx > 0,
    )
    pause.settle(moving = opening, place = imeBottomPx)
    val pauseView = pause.view()
    AnnounceItemByItself(pauseView, item.title)

    val dockShape = RoundedCornerShape(30.dp)
    val screenHeightDp = androidx.compose.ui.platform.LocalConfiguration.current.screenHeightDp
    val imeBottomDp = with(density) { imeBottomPx.toDp().value }
    val visibleBudgetDp = (screenHeightDp - imeBottomDp - 140f).coerceAtLeast(200f)
    val preferredMaxHeight = minOf(
        cn.sparkon.tutti.ui.requests.resolveRequestDockMaxHeightDp(screenHeightDp),
        visibleBudgetDp,
    ).dp
    val bodyScrollState = rememberScrollState()
    LaunchedEffect(item.key, mode) {
        bodyScrollState.scrollTo(0)
    }

    BoxWithConstraints(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 8.dp, vertical = 4.dp),
    ) {
        val resolvedMaxHeight = if (constraints.hasBoundedHeight && maxHeight > 0.dp) {
            minOf(maxHeight, preferredMaxHeight)
        } else {
            preferredMaxHeight
        }
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = resolvedMaxHeight)
                .kettuGlass(
                    shape = dockShape,
                    style = KettuGlassStyle.Tray,
                    borderColor = colors.attRing,
                    borderWidth = 1.dp,
                ),
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                // 顶部状态行：提醒圆点 + 主机/项目信息 + 外部来源标 + 次要日志入口 + 多项翻页
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    AttentionDot(size = 8.dp)
                    Text(
                        text = listOfNotNull(
                            KettuStrings.t("Waiting for approval"),
                            item.hostName.takeIf { it.isNotBlank() },
                            item.projectName.takeIf { it.isNotBlank() },
                        ).joinToString(" · "),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.att,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    item.sourceKind?.takeIf { it.isExternal }?.let { src ->
                        BotSourceTag(kind = src, label = item.sourceLabel)
                    }
                    if (onOpenWorkSession != null) {
                        Text(
                            text = KettuStrings.t("Open"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(7.dp))
                                .background(colors.controlTint)
                                .clickable(onClick = onOpenWorkSession)
                                .padding(horizontal = 7.dp, vertical = 3.dp),
                        )
                    }
                    if (items.size > 1) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(22.dp)
                                    .clip(CircleShape)
                                    .clickable { onSelectIndex((activeIndex - 1 + items.size) % items.size) },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.ChevronLeft, size = 13.dp, tint = colors.ink2)
                            }
                            Text(
                                text = "${activeIndex + 1}/${items.size}",
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                            Box(
                                modifier = Modifier
                                    .size(22.dp)
                                    .clip(CircleShape)
                                    .clickable { onSelectIndex((activeIndex + 1) % items.size) },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.ink2)
                            }
                        }
                    }
                }

                Text(
                    text = item.title,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    softWrap = true,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .dropsPausedTaps(pause)
                        .verticalScroll(bodyScrollState),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    when (mode) {
                        is BotWorkDockMode.DirectAnswer -> {
                            AnswerPauseScope(pauseView) {
                                RequestInteractiveContent(
                                    request = mode.ask.request,
                                    compact = true,
                                    onAnswer = { decision, payload -> onAnswer(mode.ask, decision, payload) },
                                    onOpenSession = onOpenWorkSession.takeIf {
                                        when (val request = mode.ask.request) {
                                            is ThreadRequest.BotWorkRequest -> botWorkPermission(request.entry) != null
                                            else -> request is ThreadRequest.Permission
                                        }
                                    },
                                    hostState = hostState,
                                )
                            }
                            if (!failure.isNullOrBlank()) {
                                HostBanner(text = failure)
                            }
                        }
                        is BotWorkDockMode.SwitchToMainChat -> {
                            Text(
                                text = KettuStrings.t("Respond to this request in the Bot's chat."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            KettuButton(
                                text = KettuStrings.t("Open main chat"),
                                icon = KettuIcon.Chat,
                                style = KettuButtonStyle.Primary,
                                maxLines = Int.MAX_VALUE,
                                onClick = { onSwitchToMainChat(mode.mainChatId) },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 44.dp),
                            )
                        }
                        BotWorkDockMode.OpenWorkSession -> {
                            Text(
                                text = KettuStrings.t("This computer doesn’t take the answer from here. Open the session to answer it there."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            if (onOpenWorkSession != null) {
                                KettuButton(
                                    text = KettuStrings.t("Open session"),
                                    style = KettuButtonStyle.Primary,
                                    maxLines = Int.MAX_VALUE,
                                    onClick = onOpenWorkSession,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                            }
                        }
                        BotWorkDockMode.Loading -> {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                                Text(
                                    text = KettuStrings.t("Loading approval…"),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                )
                            }
                        }
                        is BotWorkDockMode.RetryInMainChat -> {
                            if (!mode.error.isNullOrBlank()) {
                                HostBanner(text = mode.error)
                            } else {
                                Text(
                                    text = KettuStrings.t("Approval details haven't synced yet. Refresh to retry."),
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                            }
                            KettuButton(
                                text = KettuStrings.t("Refresh"),
                                icon = KettuIcon.Refresh,
                                style = KettuButtonStyle.Primary,
                                maxLines = Int.MAX_VALUE,
                                onClick = onRetry,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 44.dp),
                            )
                        }
                        BotWorkDockMode.Offline -> {
                            HostBanner(text = KettuStrings.t("Computer is offline"))
                        }
                    }
                }
            }
        }
    }
}

/** Compact managed scope summary shown in the Bot composer tray row. */
internal fun botProjectsChipText(bot: BotView): String {
    val auth = bot.authorizedHosts
    if (auth != null) {
        if (auth.isEmpty()) return KettuStrings.t("0 computers")
        if (auth.size == 1 && auth[0].hostId == null && auth[0].projectMode == BotHostProjectMode.ALL_PROJECTS) {
            return KettuStrings.t("This computer")
        }
        if (auth.any { it.projectMode == BotHostProjectMode.ALL_PROJECTS }) {
            return KettuStrings.tf("%lld computers", auth.size)
        }
        val totalProjects = auth.sumOf { it.projects.size }
        return when (totalProjects) {
            0 -> KettuStrings.t("0 projects")
            1 -> KettuStrings.t("1 project")
            else -> KettuStrings.tf("%lld projects", totalProjects)
        }
    }
    if (bot.targetMode == BotTargetMode.Local) {
        return KettuStrings.t("This computer")
    }
    if (bot.targetMode == BotTargetMode.Selected && bot.targets.isEmpty()) {
        return KettuStrings.t("0 projects")
    }
    val count = bot.targets.size
    return when (count) {
        0 -> KettuStrings.t("Any project")
        1 -> KettuStrings.t("1 project")
        else -> KettuStrings.tf("%lld projects", count)
    }
}

@Composable
private fun BotComposerBar(
    composerKey: String,
    botName: String,
    hostName: String,
    hostPlatform: String?,
    linkVisual: HostLinkVisual,
    botProjectsLabel: String,
    footerMetrics: List<ComposerFooterMetric>,
    onOpenSessionInfo: (() -> Unit)?,
    onOpenBotProjects: (() -> Unit)?,
    agentId: String,
    modeOption: ConfigOption?,
    modePickerOpen: Boolean,
    onOpenModePicker: () -> Unit,
    onCancelPendingMode: (() -> Unit)? = null,
    modelLabel: String,
    modelOrigin: ModelOrigin? = null,
    modelPickerOpen: Boolean,
    activeSpeed: ActiveSpeed?,
    effortLabel: String?,
    ultracodeOn: Boolean,
    text: String,
    latestModelDraft: () -> String,
    onTextChange: (String) -> Unit,
    activeSuggestion: String?,
    suggestionHoldingSend: Boolean,
    isHeldOut: Boolean,
    isRewound: Boolean,
    isChatArchived: Boolean,
    hasBlockingPendingRequests: Boolean,
    onSendSuggestion: (String) -> Unit,
    onDismissSuggestion: () -> Unit,
    pendingSwitchAgentId: String?,
    pendingSwitchAgentName: String?,
    pendingSwitchModelSummary: String?,
    loadingSwitchOptions: Boolean,
    summarizeBeforeSwitch: Boolean,
    onToggleSummarizeSwitch: (Boolean) -> Unit,
    onCancelAgentSwitch: () -> Unit,
    attachments: List<Attachment>,
    contextChips: (@Composable () -> Unit)?,
    uploadingCount: Int,
    attachmentErrors: List<String>,
    unsureSendWords: String?,
    onRemoveAttachment: (String) -> Unit,
    onDismissAttachmentErrors: () -> Unit,
    hasMainSession: Boolean,
    hasDraftPayload: Boolean,
    sending: Boolean,
    isRunning: Boolean,
    isOnline: Boolean,
    replyInsteadBanner: Boolean,
    onBackToRequestCard: () -> Unit,
    unsentMessages: List<UnsentMessage>,
    onSendUnsentNow: () -> Unit,
    onRetryUnsent: (String) -> Unit,
    onEditUnsent: (String) -> Unit,
    onRemoveUnsent: (String) -> Unit,
    queuedPrompts: List<QueuedPrompt>,
    queuePaused: Boolean,
    queueExpanded: Boolean,
    sendingQueuedPromptId: String?,
    ownDeviceName: String?,
    sessionTitleLookup: (String) -> String?,
    onToggleQueueExpanded: () -> Unit,
    onCollapseQueue: () -> Unit,
    onResumeQueue: () -> Unit,
    onSendQueuedNow: (String) -> Unit,
    onEditQueuedPrompt: (QueuedPrompt) -> Unit,
    onRemoveQueuedPrompt: (QueuedPrompt) -> Unit,
    onOpenAttachMenu: () -> Unit,
    onOpenModelPicker: () -> Unit,
    returnToSend: Boolean = false,
    runningSendMode: RunningSendMode = RunningSendMode.QUEUE,
    supportsSteering: Boolean = false,
    onSend: (steerNow: Boolean) -> Unit,
    onStop: () -> Unit,
    applyBottomInsets: Boolean = true,
    topStrip: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val density = LocalDensity.current
    val imeVisible by rememberImeVisibleState()
    // 底行仅在屏幕底部圆角安全区展示，固定使用收起态水平圆角安全距，防止退场动画期间水平横跳
    val footerHorizontalPadding = rememberBottomRowHorizontalPadding(
        minBottomWhenNoNavBar = 14.dp,
        baseHorizontal = 18.dp,
        imeVisible = false,
    )
    val trayFooterHorizontalPadding = (footerHorizontalPadding - 8.dp).coerceAtLeast(14.dp)
    val foldFooterForSoftIme = ComposerTrayFoldPolicy.shouldFoldFooter(softImeVisible = imeVisible)

    val editorFocusRequester = remember { FocusRequester() }
    var textFieldValue by remember(composerKey) {
        mutableStateOf(programmaticDraftValue(text))
    }
    val draftSync = reconcileComposerDraft(
        current = textFieldValue,
        composedDraft = text,
        latestModelDraft = latestModelDraft(),
    )
    val effectiveTextFieldValue = draftSync.value
    if (draftSync.shouldCommit) {
        SideEffect {
            textFieldValue = draftSync.value
        }
    }
    val draft = effectiveTextFieldValue.text

    fun applyProgrammaticDraft(nextText: String, requestFocus: Boolean = false) {
        textFieldValue = programmaticDraftValue(nextText)
        onTextChange(nextText)
        if (requestFocus) {
            runCatching { editorFocusRequester.requestFocus() }
        }
    }

    val uploading = uploadingCount > 0
    val canSendIdle = hasDraftPayload && !uploading && !sending && (isOnline || hasMainSession)
    val effectiveRunningMode = runningSendMode.effectiveMode(supportsSteering = supportsSteering)
    val steersByDefault = effectiveRunningMode == RunningSendMode.STEER
    val canReturnSubmit = if (isRunning) {
        hasDraftPayload && !uploading && !sending && hasMainSession
    } else {
        canSendIdle
    }

    ComposerBottomBackdrop(
        modifier = Modifier.fillMaxWidth(),
        fadeHeight = 16.dp,
        surfaceColor = colors.app,
        applyBottomInsets = applyBottomInsets,
    ) {

        // 1. Reply-instead banner to jump back to an active main-thread request card
        AnimatedVisibility(
            visible = replyInsteadBanner,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.attTint)
                    .clickable(onClick = onBackToRequestCard)
                    .padding(horizontal = 14.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Reply, size = 14.dp, tint = colors.att)
                Text(
                    text = KettuStrings.t("Replying instead of answering request"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.att,
                    modifier = Modifier.weight(1f),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = KettuStrings.t("Back to card"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                )
            }
        }

        // 2. Offline and failed-send unsent outbox strip
        AnimatedVisibility(
            visible = unsentMessages.isNotEmpty(),
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            UnsentMessagesStrip(
                messages = unsentMessages,
                isOnline = isOnline,
                onSendNow = onSendUnsentNow,
                onRetry = onRetryUnsent,
                onEdit = onEditUnsent,
                onRemove = onRemoveUnsent,
            )
        }

        // 3. Running turn queue strip (when backing main session has queued prompts)
        AnimatedVisibility(
            visible = queuedPrompts.isNotEmpty(),
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            QueuedPromptsStrip(
                prompts = queuedPrompts,
                paused = queuePaused,
                isRunning = isRunning,
                expanded = queueExpanded,
                imeVisible = imeVisible,
                sendingPromptId = sendingQueuedPromptId,
                ownDeviceName = ownDeviceName,
                sessionTitleLookup = sessionTitleLookup,
                onToggleExpanded = onToggleQueueExpanded,
                onCollapse = onCollapseQueue,
                onResumeQueue = onResumeQueue,
                onSendNow = onSendQueuedNow,
                onEditPrompt = onEditQueuedPrompt,
                onRemovePrompt = onRemoveQueuedPrompt,
            )
        }

        // 3.5. Pending agent switch banner for active Bot chats (with tappable target model/effort)
        AnimatedVisibility(
            visible = pendingSwitchAgentId != null,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            if (pendingSwitchAgentId != null) {
                SwitchAgentBanner(
                    targetAgentId = pendingSwitchAgentId,
                    targetAgentName = pendingSwitchAgentName ?: pendingSwitchAgentId,
                    modelSummary = pendingSwitchModelSummary,
                    loadingOptions = loadingSwitchOptions,
                    summarize = summarizeBeforeSwitch,
                    onPickModel = {
                        haptics.contextClick()
                        onOpenModelPicker()
                    },
                    onToggleSummarize = onToggleSummarizeSwitch,
                    onCancel = onCancelAgentSwitch,
                )
            }
        }

        // 3.6. Pending permission mode switch banner (matches Desktop ModeSwitchStrip)
        val pendingMode = if (pendingSwitchAgentId == null) modeOption?.pending else null
        AnimatedVisibility(
            visible = pendingMode != null,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            if (pendingMode != null && modeOption != null) {
                ModeSwitchBanner(
                    pending = pendingMode,
                    modeName = modeOption.pendingValueName ?: pendingMode.value,
                    onCancel = if (pendingMode.wait != ConfigOption.PendingWait.RESTARTING && onCancelPendingMode != null) {
                        {
                            haptics.contextClick()
                            onCancelPendingMode()
                        }
                    } else {
                        null
                    },
                )
            }
        }

        topStrip?.invoke()

        // 4. Concentric 30dp / 25dp Liquid Glass composer tray with Bot bottom tray row
        KettuGlassComposerTray(
            modifier = Modifier.padding(top = 4.dp),
            folded = foldFooterForSoftIme,
            footer = {
                BotComposerFooterRow(
                    hostName = hostName,
                    hostPlatform = hostPlatform,
                    linkVisual = linkVisual,
                    isOnline = isOnline,
                    projectsLabel = botProjectsLabel,
                    metrics = footerMetrics,
                    horizontalPadding = trayFooterHorizontalPadding,
                    onOpenSessionInfo = onOpenSessionInfo,
                    onOpenProjects = onOpenBotProjects,
                )
            },
        ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 8.dp, end = 8.dp, top = 12.dp, bottom = 5.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            // 4.1 Selected image thumbnails, file cards, upload progress, and validation errors
            ComposerAttachmentCardsStrip(
                attachments = attachments,
                uploadingCount = uploadingCount,
                errors = attachmentErrors,
                onRemoveAttachment = onRemoveAttachment,
                onDismissErrors = onDismissAttachmentErrors,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
            if (unsureSendWords != null) {
                UnsureSendNotice(words = unsureSendWords, modifier = Modifier.padding(horizontal = 4.dp))
            }

            // 4.1b Notes on replies, long pastes, files, mentions and pages the draft holds
            contextChips?.invoke()

            // 4.2 Adaptive multi-line text field with Plan B1 inline next-message suggestion (`→|`)
            val visibleSuggestion = remember(
                hasMainSession,
                activeSuggestion,
                draft,
                attachments.size,
                contextChips != null,
                isRunning,
                isChatArchived,
                isOnline,
                hasBlockingPendingRequests,
                isHeldOut,
                pendingSwitchAgentId,
                isRewound,
                suggestionHoldingSend,
                effectiveTextFieldValue.composition,
            ) {
                if (!hasMainSession) return@remember null
                val input = PromptSuggestion.VisibilityInput(
                    suggestion = activeSuggestion,
                    draftText = draft,
                    hasAttachments = attachments.isNotEmpty() || contextChips != null,
                    isRunning = isRunning,
                    isDisabled = isChatArchived || !isOnline,
                    hasPendingRequests = hasBlockingPendingRequests,
                    isHeldOut = isHeldOut,
                    isSwitchingAgent = pendingSwitchAgentId != null,
                    isRewound = isRewound,
                    isInFlightSend = suggestionHoldingSend,
                    isComposingMarkedText = effectiveTextFieldValue.composition != null,
                )
                if (PromptSuggestion.canDisplay(input)) activeSuggestion else null
            }

            fun acceptVisibleSuggestion() {
                val accepted = PromptSuggestion.acceptedText(visibleSuggestion) ?: return
                applyProgrammaticDraft(accepted, requestFocus = true)
            }

            val swipeAcceptThresholdPx = with(density) { 36.dp.toPx() }
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 6.dp)
                    .heightIn(min = 26.dp, max = 148.dp)
                    .then(
                        if (visibleSuggestion != null) {
                            Modifier.pointerInput(visibleSuggestion, swipeAcceptThresholdPx) {
                                var totalDragX = 0f
                                var triggered = false
                                detectHorizontalDragGestures(
                                    onDragStart = {
                                        totalDragX = 0f
                                        triggered = false
                                    },
                                    onHorizontalDrag = { _, dragAmount ->
                                        totalDragX += dragAmount
                                        if (!triggered && totalDragX >= swipeAcceptThresholdPx) {
                                            triggered = true
                                            haptics.threshold()
                                            acceptVisibleSuggestion()
                                        }
                                    },
                                )
                            }
                        } else {
                            Modifier
                        },
                    ),
                contentAlignment = Alignment.TopStart,
            ) {
                BasicTextField(
                    value = effectiveTextFieldValue,
                    onValueChange = { incomingValue ->
                        textFieldValue = incomingValue
                        if (incomingValue.text != latestModelDraft()) {
                            onTextChange(incomingValue.text)
                        }
                    },
                    textStyle = KettuType.body.copy(color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    maxLines = 6,
                    keyboardOptions = KeyboardOptions(
                        imeAction = if (returnToSend) ImeAction.Send else ImeAction.Default,
                    ),
                    keyboardActions = KeyboardActions(
                        onSend = {
                            if (returnToSend && canReturnSubmit) {
                                onSend(if (isRunning) steersByDefault else false)
                            }
                        },
                    ),
                    modifier = Modifier
                        .fillMaxWidth()
                        .focusRequester(editorFocusRequester)
                        .onPreviewKeyEvent { keyEvent ->
                            if (keyEvent.type != KeyEventType.KeyDown) return@onPreviewKeyEvent false
                            if (
                                keyEvent.key == Key.Tab &&
                                visibleSuggestion != null &&
                                !keyEvent.isShiftPressed &&
                                !keyEvent.isCtrlPressed &&
                                !keyEvent.isMetaPressed &&
                                !keyEvent.isAltPressed
                            ) {
                                haptics.contextClick()
                                acceptVisibleSuggestion()
                                return@onPreviewKeyEvent true
                            }
                            if (keyEvent.key != Key.Enter && keyEvent.key != Key.NumPadEnter) {
                                return@onPreviewKeyEvent false
                            }
                            val action = ReturnKeyPolicy.resolveHardwareReturn(
                                returnToSend = returnToSend,
                                hasSubmitHandler = canReturnSubmit,
                                isComposing = effectiveTextFieldValue.composition != null,
                                modifiers = ReturnKeyModifiers(
                                    shift = keyEvent.isShiftPressed,
                                    alt = keyEvent.isAltPressed,
                                    meta = keyEvent.isMetaPressed,
                                    ctrl = keyEvent.isCtrlPressed,
                                ),
                            )
                            if (action == ReturnKeyAction.SUBMIT) {
                                onSend(if (isRunning) steersByDefault else false)
                                true
                            } else {
                                false
                            }
                        },
                )

                if (visibleSuggestion != null) {
                    SuggestionInlineOverlay(
                        rawSuggestion = visibleSuggestion,
                        textStyle = KettuType.body,
                        onAccept = { acceptVisibleSuggestion() },
                        onSendNow = {
                            haptics.confirm()
                            onSendSuggestion(visibleSuggestion)
                        },
                        onDismiss = {
                            haptics.contextClick()
                            onDismissSuggestion()
                        },
                    )
                } else if (draft.isEmpty()) {
                    val hint = when {
                        !isOnline && hasMainSession -> KettuStrings.t("Offline — messages queue until reconnected")
                        !isOnline -> KettuStrings.t("Computer is offline")
                        pendingSwitchAgentId != null -> KettuStrings.t("Message for new agent…")
                        isRunning && hasMainSession && steersByDefault -> KettuStrings.t("Send into this turn…")
                        isRunning && hasMainSession -> KettuStrings.t("Queue a follow-up…")
                        else -> KettuStrings.tf("Message %@…", botName)
                    }
                    Text(
                        text = hint,
                        style = KettuType.body,
                        color = colors.faint,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            // 4.3 Control row: bare +, bare icon-only mode, right-aligned bare model chip, trailing actions
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                ComposerPlusButton(
                    contentDescription = KettuStrings.t("Add attachments"),
                    enabled = isOnline,
                    onClick = onOpenAttachMenu,
                )

                ComposerModeAndModel(
                    modifier = Modifier.weight(1f),
                    mode = { showLabel ->
                        if (modeOption != null) {
                            val modeValue = (modeOption.value as? ConfigValue.Text)?.value.orEmpty()
                            val modeName = modeOption.valueName
                            ComposerModeIconButton(
                                modeValue = modeValue,
                                modeName = modeName,
                                pending = modeOption.pending,
                                pendingModeName = modeOption.pendingValueName,
                                open = modePickerOpen,
                                enabled = isOnline,
                                showShortLabel = showLabel,
                                onClick = onOpenModePicker,
                            )
                        }
                    },
                    model = { compact ->
                        ModelComposerPill(
                            agentId = agentId,
                            modelName = modelLabel,
                            origin = modelOrigin,
                            activeSpeed = activeSpeed,
                            effortLabel = effortLabel,
                            ultracodeOn = ultracodeOn,
                            compactSpeed = compact,
                            online = isOnline,
                            open = modelPickerOpen,
                            enabled = isOnline,
                            onClick = onOpenModelPicker,
                        )
                    },
                )

                if (sending) {
                    Box(
                        modifier = Modifier.size(width = 40.dp, height = 40.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Box(
                            modifier = Modifier
                                .size(34.dp)
                                .clip(CircleShape)
                                .background(colors.inkFill),
                            contentAlignment = Alignment.Center,
                        ) {
                            DotMatrix(
                                size = 14.dp,
                                color = colors.onFill,
                                animated = true,
                            )
                        }
                    }
                } else {
                    val canSendPayload = if (isRunning) {
                        !uploading && hasMainSession
                    } else {
                        canSendIdle
                    }
                    val actionState = resolveComposerActionControls(
                        isRunning = isRunning,
                        hasPayload = hasDraftPayload,
                        canSendPayload = canSendPayload,
                        steersByDefault = steersByDefault,
                    )
                    ComposerActionControls(
                        state = actionState,
                        steersByDefault = steersByDefault,
                        onSendDefault = { onSend(if (isRunning) steersByDefault else false) },
                        onSendExplicit = { steerNow -> onSend(steerNow) },
                        onStop = {
                            haptics.reject()
                            onStop()
                        },
                    )
                }
            }
        }
        }
    }
}

@Composable
private fun BotComposerFooterRow(
    hostName: String,
    hostPlatform: String?,
    linkVisual: HostLinkVisual,
    isOnline: Boolean,
    projectsLabel: String,
    metrics: List<ComposerFooterMetric>,
    horizontalPadding: Dp,
    onOpenSessionInfo: (() -> Unit)?,
    onOpenProjects: (() -> Unit)?,
) {
    val colors = Palette.colors
    val trayTextStyle = KettuType.facts.copy(fontSize = 12.5.sp, lineHeight = 16.sp)
    val isConnectingOrReconnecting = linkVisual == HostLinkVisual.Connecting || linkVisual == HostLinkVisual.Reconnecting
    val projectDimmed = !isOnline && !isConnectingOrReconnecting

    SubcomposeLayout(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 34.dp)
            .padding(horizontal = horizontalPadding),
    ) { constraints ->
        val gapPx = 8.dp.roundToPx()
        val minLeadingPx = 110.dp.roundToPx()
        val minRowHeightPx = 34.dp.roundToPx()
        val unconstrained = Constraints(
            minWidth = 0,
            maxWidth = Constraints.Infinity,
            minHeight = 0,
            maxHeight = constraints.maxHeight,
        )

        val hasCacheAlert = metrics.any { it is ComposerFooterMetric.Cache }
        val hasLimit = metrics.any { it is ComposerFooterMetric.Limit }

        val chosenTrailing: List<androidx.compose.ui.layout.Placeable>
        val plan: cn.sparkon.tutti.ui.composer.ComposerFooterTierPlan
        val totalWidth: Int

        if (!isOnline) {
            val badgePlaceables = subcompose("bot_trailing_offline") {
                TrayConnectionBadge(signal = linkVisual)
            }.map { it.measure(unconstrained) }
            val badgeWidth = badgePlaceables.maxOfOrNull { it.width } ?: 0
            totalWidth = if (constraints.hasBoundedWidth) {
                constraints.maxWidth
            } else {
                (badgeWidth + gapPx + minLeadingPx).coerceAtLeast(constraints.minWidth)
            }
            plan = resolveComposerFooterTierPlan(
                totalWidthPx = totalWidth,
                gapPx = gapPx,
                minLeadingWidthPx = minLeadingPx,
                tierWidthsPx = listOf(ComposerFooterMetricsTier.FULL to badgeWidth),
            )
            chosenTrailing = badgePlaceables
        } else if (metrics.isEmpty()) {
            totalWidth = if (constraints.hasBoundedWidth) {
                constraints.maxWidth
            } else {
                minLeadingPx.coerceAtLeast(constraints.minWidth)
            }
            plan = cn.sparkon.tutti.ui.composer.ComposerFooterTierPlan(
                tier = ComposerFooterMetricsTier.FULL,
                leadingWidthPx = totalWidth,
                trailingWidthPx = 0,
                leadingX = 0,
                trailingX = totalWidth,
            )
            chosenTrailing = emptyList()
        } else {
            val fullShowsLimitName = !hasCacheAlert
            val fullPlaceables = subcompose("bot_trailing_full") {
                Box(
                    modifier = Modifier
                        .heightIn(min = 34.dp)
                        .then(if (onOpenSessionInfo != null) Modifier.clickable(onClick = onOpenSessionInfo) else Modifier),
                    contentAlignment = Alignment.CenterEnd,
                ) {
                    ComposerFooterMetricsRow(metrics = metrics, showLimitWindowName = fullShowsLimitName)
                }
            }.map { it.measure(unconstrained) }
            val fullWidth = fullPlaceables.maxOfOrNull { it.width } ?: 0
            totalWidth = if (constraints.hasBoundedWidth) {
                constraints.maxWidth
            } else {
                (fullWidth + gapPx + minLeadingPx).coerceAtLeast(constraints.minWidth)
            }

            val measuredByTier = LinkedHashMap<ComposerFooterMetricsTier, List<androidx.compose.ui.layout.Placeable>>()
            val tierWidths = ArrayList<Pair<ComposerFooterMetricsTier, Int>>(2)
            measuredByTier[ComposerFooterMetricsTier.FULL] = fullPlaceables
            tierWidths.add(ComposerFooterMetricsTier.FULL to fullWidth)

            if (hasLimit && fullShowsLimitName && fullWidth + gapPx + minLeadingPx > totalWidth) {
                val compactPlaceables = subcompose("bot_trailing_compact") {
                    Box(
                        modifier = Modifier
                            .heightIn(min = 34.dp)
                            .then(if (onOpenSessionInfo != null) Modifier.clickable(onClick = onOpenSessionInfo) else Modifier),
                        contentAlignment = Alignment.CenterEnd,
                    ) {
                        ComposerFooterMetricsRow(metrics = metrics, showLimitWindowName = false)
                    }
                }.map { it.measure(unconstrained) }
                val compactWidth = compactPlaceables.maxOfOrNull { it.width } ?: 0
                measuredByTier[ComposerFooterMetricsTier.COMPACT_LIMIT] = compactPlaceables
                tierWidths.add(ComposerFooterMetricsTier.COMPACT_LIMIT to compactWidth)
            }

            plan = resolveComposerFooterTierPlan(
                totalWidthPx = totalWidth,
                gapPx = gapPx,
                minLeadingWidthPx = minLeadingPx,
                tierWidthsPx = tierWidths,
            )
            chosenTrailing = measuredByTier[plan.tier] ?: fullPlaceables
        }

        val leadingPlaceables = if (plan.leadingWidthPx > 0) {
            subcompose("bot_leading_place") {
                TwoPartTrayPlaceLayout(gap = 10.dp) {
                    Row(
                        modifier = Modifier
                            .heightIn(min = 34.dp)
                            .then(if (onOpenSessionInfo != null) Modifier.clickable(onClick = onOpenSessionInfo) else Modifier),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        HostSystemIconWithSignal(
                            platform = hostPlatform,
                            signal = linkVisual,
                        )
                        Text(
                            text = hostName,
                            style = trayTextStyle,
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                    val projectsA11y = KettuStrings.tf("Managed projects, %@", projectsLabel)
                    Row(
                        modifier = Modifier
                            .heightIn(min = 34.dp)
                            .semantics { contentDescription = projectsA11y }
                            .then(if (onOpenProjects != null) Modifier.clickable(onClick = onOpenProjects) else Modifier),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        ProjectFolderMark(
                            size = 15.dp,
                            modifier = Modifier.alpha(if (projectDimmed) 0.5f else 1f),
                        )
                        Text(
                            text = projectsLabel,
                            style = trayTextStyle,
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }.map {
                it.measure(
                    Constraints(
                        minWidth = 0,
                        maxWidth = plan.leadingWidthPx,
                        minHeight = 0,
                        maxHeight = constraints.maxHeight,
                    ),
                )
            }
        } else {
            emptyList()
        }

        val height = maxOf(
            minRowHeightPx,
            leadingPlaceables.maxOfOrNull { it.height } ?: 0,
            chosenTrailing.maxOfOrNull { it.height } ?: 0,
            constraints.minHeight,
        )

        layout(totalWidth, height) {
            leadingPlaceables.forEach { p ->
                p.placeRelative(plan.leadingX, (height - p.height) / 2)
            }
            chosenTrailing.forEach { p ->
                val x = (totalWidth - p.width).coerceAtLeast(0)
                p.placeRelative(x, (height - p.height) / 2)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotAttachmentPlusSheet(
    onPickImages: () -> Unit,
    onPickFiles: () -> Unit,
    onQuickDispatch: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Text(
                text = KettuStrings.t("Add to message"),
                style = KettuType.section,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
            )
            PlusSheetActionRow(
                icon = KettuIcon.Image,
                title = KettuStrings.t("Photo library"),
                subtitle = KettuStrings.t("Attach photos from this device"),
                onClick = onPickImages,
            )
            PlusSheetActionRow(
                icon = KettuIcon.Attach,
                title = KettuStrings.t("Choose files"),
                subtitle = KettuStrings.t("Upload files to the host"),
                onClick = onPickFiles,
            )
            HorizontalDivider(
                thickness = 0.5.dp,
                color = colors.lineSubtle,
                modifier = Modifier.padding(vertical = 4.dp),
            )
            PlusSheetActionRow(
                icon = KettuIcon.Bolt,
                title = KettuStrings.t("Quick dispatch…"),
                subtitle = KettuStrings.t("Run a task on a project or computer"),
                onClick = onQuickDispatch,
            )
        }
    }
}

@Composable
private fun BotMissingView(onBack: () -> Unit) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        cn.sparkon.tutti.ui.settings.SettingsTopBar(
            title = KettuStrings.t("Bot"),
            onBack = onBack,
        )
        Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                KettuIconView(icon = KettuIcon.Bot, size = 32.dp, tint = colors.ink3)
                Text(
                    text = KettuStrings.t("This Bot is no longer available."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
                KettuButton(
                    text = KettuStrings.t("Back"),
                    style = KettuButtonStyle.Subtle,
                    onClick = onBack,
                )
            }
        }
    }
}
