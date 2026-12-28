package cn.sparkon.tutti.ui.session

import android.content.Intent
import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.core.Animatable
import androidx.compose.animation.core.animateFloatAsState
import androidx.compose.animation.core.spring
import androidx.compose.animation.core.tween
import androidx.compose.animation.expandVertically
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.scaleIn
import androidx.compose.animation.scaleOut
import androidx.compose.animation.shrinkVertically
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.gestures.detectVerticalDragGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.indication
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxHeight
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.offset
import androidx.compose.foundation.layout.navigationBarsPadding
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
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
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
import androidx.compose.runtime.Stable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.derivedStateOf
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.rememberUpdatedState
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.runtime.snapshotFlow
import androidx.compose.runtime.staticCompositionLocalOf
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.TransformOrigin
import androidx.compose.ui.input.nestedscroll.nestedScroll
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.layout.onSizeChanged
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.platform.testTag
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.IntOffset
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import androidx.lifecycle.compose.LifecycleResumeEffect
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import kotlinx.coroutines.withContext
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.MarketTabKind
import cn.sparkon.tutti.app.RoutineRunRef
import cn.sparkon.tutti.app.SessionModel
import cn.sparkon.tutti.app.SessionPanelKind
import cn.sparkon.tutti.app.SessionReadAnchor
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.app.runCatchingActive
import cn.sparkon.tutti.system.Traces
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.ThemeBackgroundLayer
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.LocalThreadRefs
import cn.sparkon.tutti.ui.subagents.SubagentInfoSheet
import cn.sparkon.tutti.ui.subagents.SubagentPageBar
import sh.kettu.kit.model.KettuThemeBackgroundRegion
import sh.kettu.kit.model.PinMenuSpec
import sh.kettu.kit.model.PinPlace
import sh.kettu.kit.model.PinPlaceOption
import sh.kettu.kit.model.PinTargetKind
import sh.kettu.kit.model.ReplyCard
import sh.kettu.kit.model.buildPinMenuSpec
import cn.sparkon.tutti.ui.bots.BotChangeTimelineCard
import cn.sparkon.tutti.ui.bots.BotDispatchCard
import cn.sparkon.tutti.ui.bots.BotHandoffRow
import cn.sparkon.tutti.ui.bots.BotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.BotWorkAttributionChip
import cn.sparkon.tutti.ui.bots.findBotWorkRequest
import cn.sparkon.tutti.ui.bots.isBotWorkHostRestricted
import cn.sparkon.tutti.ui.bots.resolveBotSessionSourceLabel
import cn.sparkon.tutti.ui.bots.resolveBotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.resolveBotWorkExecutionLevel
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AttentionCountBadge
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.ConnectionStatusDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.ImageViewerDialog
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.kettuShadow
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.KettuDialogTextField
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LinkTapDecision
import cn.sparkon.tutti.ui.common.LocalKettuHazeState
import cn.sparkon.tutti.ui.common.collectSessionProjectRoots
import cn.sparkon.tutti.ui.common.collectSliceAsState
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.PinActionRunner
import cn.sparkon.tutti.ui.common.PinPlacesBottomSheet
import cn.sparkon.tutti.ui.common.PinSheetRequest
import cn.sparkon.tutti.ui.common.PlanProgressRing
import cn.sparkon.tutti.ui.common.ReplyGalleryMedia
import cn.sparkon.tutti.ui.common.showsComputerPinPlace
import cn.sparkon.tutti.ui.common.SessionIdCopyActions
import cn.sparkon.tutti.ui.common.ViewerImage
import cn.sparkon.tutti.ui.common.bottomSafeWithImePadding
import cn.sparkon.tutti.ui.common.createRemoteMediaViewerImage
import cn.sparkon.tutti.ui.common.findProjectForPath
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.kettuHazeSource
import cn.sparkon.tutti.ui.common.kettuPressScale
import cn.sparkon.tutti.ui.common.rememberClosedBottomSafeClearanceDp
import cn.sparkon.tutti.ui.common.rememberImeVisibleState
import cn.sparkon.tutti.ui.common.rememberKettuHazeState
import cn.sparkon.tutti.ui.common.routeLinkTap
import cn.sparkon.tutti.ui.common.routeSessionFileTap
import cn.sparkon.tutti.ui.common.shareImage
import cn.sparkon.tutti.ui.common.view
import cn.sparkon.tutti.ui.composer.ComposerBottomBackdrop
import cn.sparkon.tutti.ui.composer.ComposerTray
import cn.sparkon.tutti.ui.composer.SessionInfoSheet
import cn.sparkon.tutti.ui.composer.resolveComposerTightestLimitWindow
import cn.sparkon.tutti.ui.genui.GenUiTimelineCard
import cn.sparkon.tutti.ui.main.QuickSessionAndDeviceSwitcherSheet
import cn.sparkon.tutti.ui.hosts.shareOrOpenExportedFile
import cn.sparkon.tutti.system.ApkInstaller
import cn.sparkon.tutti.ui.main.LocalTabletWorkbenchState
import cn.sparkon.tutti.ui.requests.DecisionCompareSheet
import cn.sparkon.tutti.ui.requests.DecisionThreadCard
import cn.sparkon.tutti.ui.requests.InlineQuestionsThreadCard
import cn.sparkon.tutti.ui.requests.PendingDeliveryDock
import cn.sparkon.tutti.ui.requests.RequestDock
import cn.sparkon.tutti.ui.requests.partitionBottomDockRequests
import cn.sparkon.tutti.ui.requests.reconcileDeliveryDockState
import cn.sparkon.tutti.ui.requests.rememberProblemReportCardController
import cn.sparkon.tutti.ui.requests.requestHeadline
import cn.sparkon.tutti.ui.routines.RoutineChangeTimelineCard
import sh.kettu.kit.client.branches
import sh.kettu.kit.client.cancelContinue
import sh.kettu.kit.client.dismissFileAccessFallback
import sh.kettu.kit.client.dismissInterrupted
import sh.kettu.kit.client.downloadMediaToDir
import sh.kettu.kit.client.find
import sh.kettu.kit.client.outline
import sh.kettu.kit.client.resumeInterrupted
import sh.kettu.kit.client.retryWorktreeSetup
import sh.kettu.kit.client.sessionContinuesAt
import sh.kettu.kit.client.sideAgents
import sh.kettu.kit.client.skipWorktreeSetup
import sh.kettu.kit.client.task
import sh.kettu.kit.client.undoMemory
import sh.kettu.kit.client.undoSettingsChange
import sh.kettu.kit.client.worktreeSetupLog
import sh.kettu.kit.model.ConfigOption
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.EditFromFacts
import sh.kettu.kit.model.MediaKind
import sh.kettu.kit.model.NoticeEntry
import sh.kettu.kit.model.OutlineEntry
import cn.sparkon.tutti.ui.swarm.SwarmHeaderChip
import cn.sparkon.tutti.ui.swarm.SwarmThreadApprovalRows
import cn.sparkon.tutti.ui.swarm.SwarmUiCoordinator
import cn.sparkon.tutti.ui.swarm.rememberSwarmContext
import sh.kettu.kit.model.SessionBranchesResult
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.StopReason
import sh.kettu.kit.model.PermissionScope
import sh.kettu.kit.model.OwningWorkflowTaskViewTracker
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.SideChatAgent
import sh.kettu.kit.model.SideChatEntry
import sh.kettu.kit.model.SideChatView
import sh.kettu.kit.model.SshAccessOutcome
import sh.kettu.kit.model.SshExecPhase
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.WorkflowHostCapabilities
import sh.kettu.kit.model.WorkflowInterruptionKind
import sh.kettu.kit.model.findOwningWorkflowTask
import sh.kettu.kit.model.resolveSessionInterruptedBanner
import sh.kettu.kit.model.resolveWorkflowTaskInterruption
import sh.kettu.kit.model.shouldFetchOwningWorkflowTaskView
import sh.kettu.kit.model.computeEditFromFacts
import sh.kettu.kit.model.editableUserEntryIds
import sh.kettu.kit.model.knownPromptCacheExpiry
import sh.kettu.kit.model.lastUserEntryId
import sh.kettu.kit.model.plainText
import sh.kettu.kit.model.sessionTitle
import sh.kettu.kit.model.visibleUserText
import java.io.File
import kotlin.math.roundToInt

// ============================================================================
// Kettu 原生会话主屏幕（1:1 复刻 iOS SessionScreen / SessionBar / PlanStrip / SideChatSheet）
// ============================================================================

/**
 * Bridge connecting the active [SessionScreen] to shell-level Workbench actions (Phone
 * `SessionWorkbenchSheet`, Tablet Column 3 `SessionWorkbenchPane`) and Tablet keyboard shortcuts.
 */
@Stable
class SessionActionBridge {
    var openSideChat: (() -> Unit)? = null
    var openOutline: (() -> Unit)? = null
    var openFind: (() -> Unit)? = null
    var openSessionInfo: (() -> Unit)? = null
    var stopTurn: (() -> Unit)? = null
}

/** Optional shell-scoped [SessionActionBridge] observed by [SessionScreen]. */
val LocalSessionActionBridge = staticCompositionLocalOf<SessionActionBridge?> { null }

/**
 * 核心会话详情页顶层入口。
 *
 * 负责接入 `SessionModel` 生命周期、顶部导航栏与菜单/面板弹窗、Plan 进度条与会话内搜索、
 * 高性能流式消息 `LazyColumn`、右侧大纲快速定位滑块、底部 `RequestDock` / `ComposerTray` 切换，
 * 以及侧聊 `SideChatSheet`。
 */
@Composable
fun SessionScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    routineRun: RoutineRunRef? = null,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onOpenWorkbench: (() -> Unit)? = null,
    onOpenSwarm: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val context = LocalContext.current
    val clipboard = LocalClipboardManager.current
    val haptics = rememberKettuHaptics()
    val scope = rememberCoroutineScope()

    val sessionModel = remember(host.id, sessionRef.sessionId) { host.sessionModel(sessionRef.sessionId) }
    // 仅订阅本页真正使用的 localMode 切片，避免无关全局状态变化引发 3600 行 SessionScreen 全量重组
    val localMode by app.state.collectSliceAsState { it.localMode }
    val sessionState by sessionModel.state.collectAsState()
    val hostState by host.state.collectAsState()

    // 生命周期接入：进页面打开并监听补丁，离开页面关闭监听
    DisposableEffect(sessionRef) {
        sessionModel.open()
        onDispose { sessionModel.close() }
    }

    // A session seen on screen no longer needs its notification.
    LifecycleResumeEffect(sessionRef) {
        app.notifications.cancelForSession(sessionRef.hostId, sessionRef.sessionId)
        onPauseOrDispose { }
    }

    // System Back closes the find bar, then Reply instead, before it leaves the session.
    BackHandler(enabled = sessionState.replyInsteadMode) { sessionModel.setReplyInstead(false) }
    BackHandler(enabled = sessionState.findOpen) { sessionModel.toggleFind(false) }

    // 监听主机动作报错并统一弹出 Toast
    LaunchedEffect(hostState.actionError) {
        val err = hostState.actionError
        if (!err.isNullOrBlank()) {
            app.showToast(err)
            host.clearActionError()
        }
    }

    val summary = sessionState.summary ?: host.sessionSummary(sessionRef.sessionId)
    val view = sessionState.sessionView
    LaunchedEffect(view?.id, summary?.id) {
        if (view != null || summary != null) {
            app.backfillExternalSessionIfNeeded(
                hostId = host.id,
                sessionId = sessionRef.sessionId,
                view = view,
            )
        }
    }
    val agentId = view?.agentId ?: summary?.agentId ?: "claude-code"
    val projectFolder = summary?.folder ?: view?.projectPath ?: ""
    val title = sessionTitle(summary, view)?.takeIf { it.isNotBlank() } ?: KettuStrings.t("New session")
    val isArchived = summary?.archivedAt != null || hostState.isSessionArchived(sessionRef.sessionId)
    val isOnline = host.isOnline
    // 当会话存在已授予且未撤销的托管 SSH 租约条目时，按需拉取主机活跃租约以驱动「撤销」按钮显示
    val hasGrantedSshAccess = remember(sessionState.entries) {
        sessionState.entries.any { entry ->
            val outcome = (entry as? ThreadEntry.SshAccess)?.entry?.outcome
            outcome is SshAccessOutcome.Granted && outcome.revoked != true
        }
    }
    LaunchedEffect(sessionRef, isOnline, hasGrantedSshAccess) {
        if (isOnline && hasGrantedSshAccess) {
            host.refreshSshLeases(sessionRef.sessionId)
        }
    }
    val currentAgent = remember(hostState.agents, agentId) {
        hostState.agents.firstOrNull { it.id == agentId }
    }
    val editableEntryIds = remember(sessionState.entries, view, currentAgent, isArchived, isOnline) {
        if (!isOnline) emptySet()
        else editableUserEntryIds(
            entries = sessionState.entries,
            session = view,
            agent = currentAgent,
            archived = isArchived,
        )
    }
    val sessionStatus = view?.status ?: summary?.status
    val sessionOrigin = view?.origin ?: summary?.origin
    val localeKey = if (KettuStrings.isChinese()) "zh-CN" else "en"

    // Workflow task interruption tracking (for both "Started here" origin sessions and step sessions).
    val owningWorkflowTask = remember(hostState.tasks, sessionRef.sessionId, summary?.task) {
        findOwningWorkflowTask(
            tasks = hostState.tasks,
            sessionId = sessionRef.sessionId,
            sessionTaskRef = summary?.task,
        )
    }
    val dismissedStoppedWorkflows by app.stoppedWorkflowBanners.dismissedKeys.collectAsState()
    val owningTaskTracker = remember(host.id, owningWorkflowTask?.id) {
        OwningWorkflowTaskViewTracker(fetchTask = { id -> host.client.task(id) })
    }
    var owningTaskView by remember(host.id, owningWorkflowTask?.id) { mutableStateOf<TaskView?>(null) }
    var workflowContinueBusy by remember(host.id, owningWorkflowTask?.id) { mutableStateOf(false) }
    var workflowContinueError by remember(host.id, owningWorkflowTask?.id) { mutableStateOf<String?>(null) }
    val shouldLoadOwningTaskView = shouldFetchOwningWorkflowTaskView(
        task = owningWorkflowTask,
        isOnline = isOnline,
        isArchived = isArchived,
    )
    LaunchedEffect(
        host.id,
        owningWorkflowTask?.id,
        owningWorkflowTask?.status,
        owningWorkflowTask?.error,
        owningWorkflowTask?.needsYou,
        owningWorkflowTask?.updatedAt,
        shouldLoadOwningTaskView,
    ) {
        if (!shouldLoadOwningTaskView) {
            owningTaskTracker.clear()
            owningTaskView = null
            workflowContinueError = null
            return@LaunchedEffect
        }
        val synced = owningTaskTracker.sync(
            task = owningWorkflowTask,
            isOnline = isOnline,
            isArchived = isArchived,
        )
        owningTaskView = synced
        if (synced != null) workflowContinueError = null
    }
    val workflowInterruption = remember(
        owningWorkflowTask,
        owningTaskView,
        shouldLoadOwningTaskView,
        hostState.effectiveVersion,
        localeKey,
        hostState.unsupportedTaskMethods,
        isArchived,
    ) {
        val taskSummary = owningWorkflowTask
        if (taskSummary == null || isArchived) {
            null
        } else {
            val freshView = owningTaskView?.takeIf { shouldLoadOwningTaskView && it.id == taskSummary.id }
            resolveWorkflowTaskInterruption(
                summary = taskSummary,
                view = freshView,
                hostVersion = hostState.effectiveVersion,
                localeKey = localeKey,
                unsupportedMethods = hostState.unsupportedTaskMethods,
            )
        }
    }

    // Standalone interrupted-by-restart session banner (desktop `InterruptedRow` parity).
    var sessionInterruptedDismissed by remember(host.id, sessionRef.sessionId) { mutableStateOf(false) }
    var sessionInterruptedBusy by remember(host.id, sessionRef.sessionId) { mutableStateOf(false) }
    var sessionInterruptedError by remember(host.id, sessionRef.sessionId) { mutableStateOf<String?>(null) }
    val sessionInterrupted = view?.interrupted ?: summary?.interrupted
    LaunchedEffect(sessionInterrupted) {
        if (sessionInterrupted == null) {
            sessionInterruptedDismissed = false
            sessionInterruptedError = null
        }
    }
    val sessionInterruptedBanner = remember(
        sessionOrigin,
        sessionInterrupted,
        sessionStatus,
        summary?.worktree?.state,
        isArchived,
        isOnline,
        sessionState.isRunning,
        hostState.unsupportedTaskMethods,
        sessionInterruptedDismissed,
    ) {
        if (sessionInterruptedDismissed) {
            null
        } else {
            resolveSessionInterruptedBanner(
                origin = sessionOrigin,
                interrupted = sessionInterrupted,
                status = sessionStatus,
                worktreeState = summary?.worktree?.state,
                isArchived = isArchived,
                isOnline = isOnline,
                isRunning = sessionState.isRunning,
                unsupportedMethods = hostState.unsupportedTaskMethods,
            )
        }
    }
    val noticeActionsById = remember(
        sessionState.entries,
        sessionState.hasOlder,
        sessionStatus,
        sessionOrigin,
        isOnline,
        isArchived,
    ) {
        resolveNoticeCardActionsMap(
            entries = sessionState.entries,
            hasOlder = sessionState.hasOlder,
            status = sessionStatus,
            origin = sessionOrigin,
            isOnline = isOnline,
            isArchived = isArchived,
        )
    }
    val lastTurnUserId = remember(sessionState.entries) { lastUserEntryId(sessionState.entries) }
    val lastTurnEndId = remember(sessionState.entries) {
        sessionState.entries.lastOrNull { it is ThreadEntry.TurnEnd }?.id
    }
    var pendingEditFacts by remember(sessionRef) { mutableStateOf<EditFromFacts?>(null) }

    fun requestEditFrom(entryId: String) {
        val currentView = sessionState.sessionView ?: return
        val facts = computeEditFromFacts(
            entries = sessionState.entries,
            session = currentView,
            agent = currentAgent,
            entryId = entryId,
        ) ?: return
        if (!facts.needsConfirmation) {
            sessionModel.editFromMessage(entryId)
        } else {
            pendingEditFacts = facts
        }
    }

    val pendingRequests = sessionState.pendingRequestsWith(hostState.botRequests)
    val activeRequestIndex = sessionState.activeRequestIndex.coerceIn(0, (pendingRequests.size - 1).coerceAtLeast(0))
    val cardsPause = remember(sessionRef) { AnswerPause() }
    cardsPause.watch(answerableCards(pendingRequests, host.answers, sessionRef.sessionId))
    val cardsPauseView = cardsPause.view()
    val dockPause = remember(sessionRef) { AnswerPause() }
    val deliveryPause = remember(sessionRef) { AnswerPause() }

    // Track brief "Back online" transition in the top bar subtitle after reconnecting.
    var prevLinkVisual by remember(sessionRef) { mutableStateOf(hostState.linkVisual) }
    var justReconnected by remember(sessionRef) { mutableStateOf(false) }
    LaunchedEffect(hostState.linkVisual) {
        val current = hostState.linkVisual
        if (current == HostLinkVisual.Online &&
            (prevLinkVisual == HostLinkVisual.Connecting || prevLinkVisual == HostLinkVisual.Reconnecting)
        ) {
            justReconnected = true
            prevLinkVisual = current
            delay(1800L)
            justReconnected = false
        } else {
            if (current != HostLinkVisual.Online) justReconnected = false
            prevLinkVisual = current
        }
    }

    val parentId = summary?.parentId ?: view?.parentId
    // Older hosts can retain subagent metadata on a user session after a child reports back.
    val isSubagent = summary?.origin == SessionOrigin.SUBAGENT || view?.origin == SessionOrigin.SUBAGENT
    val parentTitle = remember(parentId, hostState.sessions) {
        parentId?.let { pid -> hostState.session(pid)?.title }
    }
    val sessionViewers = hostState.sessionViewers[sessionRef.sessionId].orEmpty()
    val elsewhereNames = buildList {
        addAll(sessionState.openedElsewhere)
        if (view?.heldOutside == true && isEmpty()) add(KettuStrings.t("another terminal"))
    }
    val openOnCount = if (sessionViewers.isNotEmpty()) sessionViewers.size + 1 else 1
    val projectPath = summary?.projectPath ?: view?.projectPath ?: ""
    val isScratch = summary?.scratch == true
    val resolvedProject = remember(isScratch, projectPath, hostState.projects) {
        if (isScratch) null else findProjectForPath(hostState.projects, projectPath)
    }
    val sessionProjectRoots = remember(projectFolder, projectPath, resolvedProject) {
        collectSessionProjectRoots(
            projectFolder = projectFolder,
            sessionProjectPath = projectPath,
            project = resolvedProject,
        )
    }
    val topBarSubtitle = resolveSessionTitleSubtitle(
        linkVisual = hostState.linkVisual,
        justReconnected = justReconnected,
        isSubagent = isSubagent,
        parentId = parentId,
        parentTitle = parentTitle,
        branch = summary?.branch ?: summary?.worktree?.branch,
        pr = summary?.pr,
        projectIcon = resolvedProject?.icon,
        projectName = if (isScratch) {
            KettuStrings.t("No project")
        } else {
            resolvedProject?.name ?: projectFolder.trimEnd('/', '\\').substringAfterLast('/').substringAfterLast('\\')
        },
        hostName = hostState.name,
        openOn = openOnCount,
        isRepository = resolvedProject?.isRepository == true,
        isScratch = isScratch,
    )

    // Live Swarm state (shared counts with Swarm panel lanes header + teammate pending approvals).
    val swarmCtx = rememberSwarmContext(app = app, host = host, sessionId = sessionRef.sessionId)
    val tabletWorkbench = LocalTabletWorkbenchState.current
    val swarmPaneOpen = tabletWorkbench?.isOpen == true && tabletWorkbench.selectedPanel == SessionPanelKind.Swarm
    val teammateApprovals = remember(swarmCtx.approvals, sessionRef.sessionId) {
        swarmCtx.approvals.filter { it.sessionId != sessionRef.sessionId }
    }

    // Active plan-limit reached check for bottom RateLimitThreadCard.
    val sessionModelOption = remember(sessionState.configOptions) {
        sessionState.configOptions.firstOrNull { it.category == ConfigOption.Category.MODEL && !it.isBoolean }
    }
    val reachedLimitWindow = remember(
        agentId,
        hostState.agents,
        sessionModelOption,
        summary?.model,
        hostState.agentOptions,
        sessionState.isRunning,
        isArchived,
    ) {
        if (sessionState.isRunning || isArchived) {
            null
        } else {
            resolveComposerTightestLimitWindow(
                sessionAgentId = agentId,
                pendingSwitchAgentId = sessionState.pendingSwitchAgentId,
                agents = hostState.agents,
                sessionModelOption = sessionModelOption,
                summaryModel = summary?.model,
                agentOptions = hostState.agentOptions,
                nowMs = System.currentTimeMillis().toDouble(),
            )?.takeIf { it.reached }
        }
    }
    var continuesAtMs by remember(sessionRef) { mutableStateOf<Double?>(null) }
    LaunchedEffect(sessionRef, isOnline, reachedLimitWindow?.limit?.resetsAt) {
        if (isOnline && reachedLimitWindow != null) {
            continuesAtMs = runCatching { host.client.sessionContinuesAt(sessionRef.sessionId) }.getOrNull()
        } else {
            continuesAtMs = null
        }
    }

    // 分组后的对话时间线与本地兜底大纲（按用户轮次增量复用，避免流式期间全表重建）
    val timelineGrouper = remember(sessionRef) { IncrementalTimelineGrouper() }
    val timelineGroupResult = remember(sessionState.entries, sessionState.suggestions, sessionState.turnRunState) {
        Traces.section(Traces.BUILD_ROWS) {
            timelineGrouper.group(
                entries = sessionState.entries,
                suggestions = sessionState.suggestions,
                lastTurnRunState = sessionState.turnRunState,
            )
        }
    }
    val timelineItems = timelineGroupResult.items
    val localOutline = timelineGroupResult.localOutline
    val scrollStateKey = "${sessionRef.hostId}:${sessionRef.sessionId}"
    val turnSpinnerOwner = rememberActiveTurnSpinnerOwner(
        sessionKey = scrollStateKey,
        timelineItems = timelineItems,
        entries = sessionState.entries,
        isRunning = sessionState.isRunning,
        hasPendingRequests = pendingRequests.isNotEmpty(),
    )

    // 按需加载的完整工具条目缓存（针对 isDigested 摘要条目）
    val expandedTools = remember(sessionRef) { mutableStateMapOf<String, ToolEntry>() }
    var loadingToolIds by remember(sessionRef) { mutableStateOf<Set<String>>(emptySet()) }

    fun fetchFullTool(entryId: String) {
        if (entryId in loadingToolIds || !isOnline) return
        loadingToolIds = loadingToolIds + entryId
        scope.launch {
            runCatching {
                val json = host.client.entry(sessionRef.sessionId, entryId)
                (ThreadEntry.fromJson(json) as? ThreadEntry.Tool)?.entry
            }.onSuccess { full ->
                if (full != null) expandedTools[entryId] = full
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Failed to load full content"))
            }
            loadingToolIds = loadingToolIds - entryId
        }
    }

    // Conversation scroll state with deterministic follow-bottom, history anchoring, and
    // saveable state across secondary navigation pushes (e.g. FileViewer / panels).
    val listState = rememberSaveable(scrollStateKey, saver = LazyListState.Saver) { LazyListState() }
    var initialScrollDone by rememberSaveable(scrollStateKey) { mutableStateOf(false) }
    var followBottom by rememberSaveable(scrollStateKey) { mutableStateOf(true) }
    var hasNewBelow by remember(scrollStateKey) { mutableStateOf(false) }
    var scrollJob by remember(scrollStateKey) { mutableStateOf<Job?>(null) }
    var followScrollJob by remember(scrollStateKey) { mutableStateOf<Job?>(null) }
    var pageAsked by remember(scrollStateKey) { mutableStateOf<Int?>(null) }
    var pendingFind by remember(scrollStateKey) { mutableStateOf<Pair<String, String>?>(null) }
    var lastObservedVisibleRows by remember(scrollStateKey) {
        mutableStateOf<List<VisibleTranscriptRow>>(emptyList())
    }
    var lastAnchoredSnapshotRevision by remember(scrollStateKey) {
        mutableStateOf(sessionState.snapshotRevision)
    }
    var highlightedWaitingEntryId by remember(scrollStateKey) { mutableStateOf<String?>(null) }
    var highlightedWaitingNonce by remember(scrollStateKey) { mutableIntStateOf(0) }

    LaunchedEffect(highlightedWaitingEntryId, highlightedWaitingNonce) {
        if (highlightedWaitingEntryId != null) {
            delay(WAITING_CARD_HIGHLIGHT_DURATION_MS)
            highlightedWaitingEntryId = null
        }
    }

    val followSlop = with(LocalDensity.current) { 24.dp.toPx() }
    val waitingEdgeTolerancePx = with(LocalDensity.current) { 24.dp.roundToPx() }
    val readerScroll = remember(scrollStateKey) { ReaderScroll() }

    fun captureVisibleRows(): List<VisibleTranscriptRow> =
        listState.layoutInfo.visibleItemsInfo.mapNotNull { info ->
            val key = info.key as? String ?: return@mapNotNull null
            VisibleTranscriptRow(key = key, offsetPx = info.offset)
        }

    fun persistReadAnchor(followingBottom: Boolean, rows: List<VisibleTranscriptRow>) {
        if (followingBottom) {
            host.clearSessionAnchor(sessionRef.sessionId)
            return
        }
        val preferred = rows.firstOrNull { !it.key.startsWith("work:") } ?: rows.firstOrNull() ?: return
        host.saveSessionAnchor(
            sessionRef.sessionId,
            SessionReadAnchor(
                rowKey = preferred.key,
                offsetPx = preferred.offsetPx,
                followBottom = false,
            ),
        )
    }

    DisposableEffect(scrollStateKey) {
        onDispose {
            if (initialScrollDone) {
                val rows = captureVisibleRows().ifEmpty { lastObservedVisibleRows }
                persistReadAnchor(followingBottom = followBottom, rows = rows)
            }
        }
    }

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

    // Deterministic multi-pass jump-to-bottom: re-latches followBottom, settles across async
    // markdown/diagram re-measurement passes, and cancels immediately on user drag.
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

    // Restore saved reading anchor if the user left this session scrolled up; otherwise jump to tail.
    LaunchedEffect(scrollStateKey, timelineItems.isNotEmpty()) {
        if (timelineItems.isEmpty() || initialScrollDone) return@LaunchedEffect
        val savedAnchor = host.readSessionAnchor(sessionRef.sessionId)
        val headerCount = if (sessionState.hasOlder) 1 else 0
        if (savedAnchor != null && !savedAnchor.followBottom) {
            val restored = resolveHistoryScrollAnchor(
                visibleRows = listOf(VisibleTranscriptRow(savedAnchor.rowKey, savedAnchor.offsetPx)),
                newItems = timelineItems,
                headerCount = headerCount,
            )
            if (restored != null) {
                listState.scrollToItem(restored.lazyListIndex, restored.scrollOffsetPx)
                initialScrollDone = true
                followBottom = false
                lastObservedVisibleRows = listOf(VisibleTranscriptRow(savedAnchor.rowKey, savedAnchor.offsetPx))
                return@LaunchedEffect
            }
        }
        val targetIndex = listState.layoutInfo.totalItemsCount.let { if (it > 0) it - 1 else timelineItems.lastIndex }
        listState.scrollToItem(targetIndex.coerceAtLeast(0))
        listState.scrollToEnd()
        initialScrollDone = true
        followBottom = true
    }

    // Re-anchor the reader's visible row when a reconnect/resync snapshot replaces the thread while scrolled up.
    LaunchedEffect(scrollStateKey, sessionState.snapshotRevision) {
        val rev = sessionState.snapshotRevision
        if (rev == lastAnchoredSnapshotRevision) return@LaunchedEffect
        lastAnchoredSnapshotRevision = rev
        if (!initialScrollDone || followBottom || pageAsked != null || timelineItems.isEmpty()) return@LaunchedEffect
        val anchorRows = lastObservedVisibleRows.ifEmpty {
            host.readSessionAnchor(sessionRef.sessionId)
                ?.takeIf { !it.followBottom }
                ?.let { listOf(VisibleTranscriptRow(it.rowKey, it.offsetPx)) }
                .orEmpty()
        }
        if (anchorRows.isEmpty()) return@LaunchedEffect
        val headerCount = if (sessionState.hasOlder) 1 else 0
        val anchor = resolveHistoryScrollAnchor(
            visibleRows = anchorRows,
            newItems = timelineItems,
            headerCount = headerCount,
        )
        if (anchor != null) {
            listState.requestScrollToItem(anchor.lazyListIndex, anchor.scrollOffsetPx)
        }
    }

    // Mark new unseen tail activity whenever new entries arrive while the reader scrolled up.
    LaunchedEffect(sessionState.threadRevision) {
        if (initialScrollDone && !followBottom && !isNearBottom && pageAsked == null && timelineItems.isNotEmpty()) {
            hasNewBelow = true
        }
    }

    // Follows the end while the reader is latched to bottom, without snapping back after
    // programmatic jumps, short-screen upward drags, or top history pagination.
    LaunchedEffect(listState, scrollStateKey) {
        snapshotFlow { listState.layoutInfo to listState.isScrollInProgress }.collect { (info, scrolling) ->
            val userScroll = readerScroll.take()
            if (userScroll != UserScrollDirection.NONE) pendingFind = null
            val update = resolveTranscriptFollowAction(
                followBottom = followBottom,
                userScroll = userScroll,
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
            if (initialScrollDone) {
                val visibleRows = info.visibleItemsInfo.mapNotNull { item ->
                    val key = item.key as? String ?: return@mapNotNull null
                    VisibleTranscriptRow(key = key, offsetPx = item.offset)
                }
                if (visibleRows.isNotEmpty() && !update.nextFollowBottom) {
                    lastObservedVisibleRows = visibleRows
                    persistReadAnchor(followingBottom = false, rows = visibleRows)
                } else if (update.nextFollowBottom) {
                    lastObservedVisibleRows = emptyList()
                    host.clearSessionAnchor(sessionRef.sessionId)
                }
            }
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

    // Top history pagination: detaches from bottom explicitly and anchors the visible row once
    // the older page lands above it.
    fun loadOlder() {
        if (sessionModel.state.value.loadingOlder) return
        val before = sessionModel.state.value.olderCursor ?: return
        detachFromBottom()
        pageAsked = before
        val loading = sessionModel.loadOlderPage()
        if (loading == null) {
            pendingFind = null
            pageAsked = null
            return
        }
        scope.launch {
            loading.join()
            // A page that did not land leaves nothing to keep in place.
            if (sessionModel.state.value.olderCursor == before && pageAsked == before) {
                pendingFind = null
                pageAsked = null
            }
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
    // Keyed on the page's cursor, so a page that failed is asked again only on coming back to the top.
    LaunchedEffect(scrollStateKey, nearTopForAutoLoad, sessionState.olderCursor) {
        if (nearTopForAutoLoad && sessionState.hasOlder && pendingFind == null) loadOlder()
    }
    // Preserve the reader's exact visual anchor once the older page lands above the viewport.
    val asked = pageAsked
    if (asked != null && sessionState.olderCursor != asked) {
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
            val target = pendingFind?.takeIf {
                sessionState.findOpen && it.first == sessionState.findQuery
            }?.let { findTranscriptIndexForEntry(items, it.second, headerCount) } ?: -1
            if (target >= 0) {
                pendingFind = null
                listState.requestScrollToItem(target)
            } else if (anchor != null) {
                listState.requestScrollToItem(anchor.lazyListIndex, anchor.scrollOffsetPx)
            }
            pageAsked = null
        }
    }

    // 右侧大纲数据：优先调用主机 sessions.outline（仅在首次有内容或用户消息数变化时拉取），离线/空列表时复用增量本地兜底大纲
    var remoteOutline by remember(sessionRef) { mutableStateOf<List<OutlineEntry>>(emptyList()) }
    LaunchedEffect(sessionRef, isOnline, sessionState.entries.isNotEmpty(), localOutline.size) {
        if (isOnline && sessionState.entries.isNotEmpty()) {
            runCatching { host.client.outline(sessionRef.sessionId) }
                .onSuccess { if (it.isNotEmpty()) remoteOutline = it }
        }
    }
    val outlineEntries = remember(remoteOutline, localOutline) {
        remoteOutline.ifEmpty { localOutline }
    }

    // Resolve LazyColumn index for an entry id, including top load-older header offset.
    val topHeaderCount = if (sessionState.hasOlder) 1 else 0
    fun findTimelineIndexForEntry(entryId: String): Int =
        findTranscriptIndexForEntry(
            items = timelineItems,
            entryId = entryId,
            headerCount = topHeaderCount,
        )

    // In-session find state (host sessions.find with offline local fallback).
    var findMatchIds by remember(scrollStateKey) { mutableStateOf<List<String>>(emptyList()) }
    var findMatchIndex by rememberSaveable(scrollStateKey) { mutableIntStateOf(0) }
    var lastAutoJumpedFindQuery by rememberSaveable(scrollStateKey) { mutableStateOf<String?>(null) }
    var findingRemote by remember(scrollStateKey) { mutableStateOf(false) }
    var findUsingLocalFallback by remember(scrollStateKey) { mutableStateOf(false) }

    // Only auto-jump to the first match when the search bar opens or query changes; never jump
    // when older history pages grow entries.size while the user is browsing history.
    LaunchedEffect(scrollStateKey, sessionState.findOpen, sessionState.findQuery, isOnline) {
        val q = sessionState.findQuery.trim()
        if (!sessionState.findOpen || q.isEmpty()) {
            findMatchIds = emptyList()
            findMatchIndex = 0
            lastAutoJumpedFindQuery = null
            findingRemote = false
            findUsingLocalFallback = false
            return@LaunchedEffect
        }
        delay(220)
        findingRemote = true
        val remoteIds = if (isOnline) {
            runCatchingActive { host.client.find(sessionRef.sessionId, q).matches.map { it.entryId } }
                .getOrDefault(emptyList())
        } else {
            emptyList()
        }
        val usingLocal = remoteIds.isEmpty()
        val ids = if (!usingLocal) {
            remoteIds
        } else {
            sessionModel.state.value.entries.filter { entryMatchesQuery(it, q) }.map { it.id }
        }
        findUsingLocalFallback = usingLocal
        findMatchIds = ids
        findingRemote = false
        if (lastAutoJumpedFindQuery != q) {
            lastAutoJumpedFindQuery = q
            findMatchIndex = 0
            ids.firstOrNull()?.let { firstId ->
                val target = findTimelineIndexForEntry(firstId)
                if (target >= 0) jumpToTimelineIndex(target)
            }
        } else {
            findMatchIndex = if (ids.isEmpty()) 0 else findMatchIndex.coerceIn(0, ids.lastIndex)
        }
    }

    // Refresh local fallback match counts when older pages load offline, without scrolling.
    LaunchedEffect(scrollStateKey, sessionState.findOpen, sessionState.findQuery, sessionState.entries.size, findUsingLocalFallback) {
        val q = sessionState.findQuery.trim()
        if (!findUsingLocalFallback || !sessionState.findOpen || q.isEmpty()) return@LaunchedEffect
        val localIds = sessionState.entries.filter { entryMatchesQuery(it, q) }.map { it.id }
        findMatchIndex = resolveLocalFindRefreshIndex(
            previousMatchIds = findMatchIds,
            previousMatchIndex = findMatchIndex,
            nextMatchIds = localIds,
        )
        findMatchIds = localIds
    }

    // A remote match may be several pages back. Continue only for the same explicit jump.
    LaunchedEffect(scrollStateKey, pendingFind, sessionState.findOpen, sessionState.findQuery,
        sessionState.olderCursor, sessionState.loadingOlder, pageAsked, isOnline) {
        val (query, id) = pendingFind ?: return@LaunchedEffect
        if (!sessionState.findOpen || query != sessionState.findQuery || !isOnline) {
            pendingFind = null
            return@LaunchedEffect
        }
        if (pageAsked != null || sessionState.loadingOlder) return@LaunchedEffect
        val index = findTimelineIndexForEntry(id)
        when {
            index >= 0 -> {
                pendingFind = null
                jumpToTimelineIndex(index, animated = false)
            }
            sessionState.hasOlder -> loadOlder()
            else -> pendingFind = null
        }
    }

    fun jumpToFindMatch(nextIndex: Int) {
        if (findMatchIds.isEmpty()) return
        val wrapped = ((nextIndex % findMatchIds.size) + findMatchIds.size) % findMatchIds.size
        findMatchIndex = wrapped
        val entryId = findMatchIds[wrapped]
        val idx = findTimelineIndexForEntry(entryId)
        pendingFind = null
        if (idx >= 0) {
            jumpToTimelineIndex(idx)
        } else if (sessionState.hasOlder && isOnline) {
            detachFromBottom()
            pendingFind = sessionState.findQuery to entryId
            app.showToast(KettuStrings.t("Loading earlier messages\u2026"))
        }
    }

    // 各类菜单、弹窗与状态
    val showComputerPlace by app.state.collectSliceAsState { it.showsComputerPinPlace() }
    var showTitleMenu by remember { mutableStateOf(false) }
    var showQuickSwitcher by remember { mutableStateOf(false) }
    var pinSheetRequest by remember { mutableStateOf<PinSheetRequest?>(null) }
    var showPanelsSheet by remember { mutableStateOf(false) }
    var showOutlineSheet by remember { mutableStateOf(false) }
    var showBranchesSheet by remember { mutableStateOf(false) }
    var showExportSheet by remember { mutableStateOf(false) }
    var showDelegateSheet by remember { mutableStateOf(false) }
    var showViewersSheet by remember { mutableStateOf(false) }
    var forkChoiceTargetEntryId by remember { mutableStateOf<String?>(null) }
    var showForkChoiceSheet by remember { mutableStateOf(false) }
    var branchesResult by remember(sessionRef) { mutableStateOf<SessionBranchesResult?>(null) }
    val decisionSelections = remember(sessionRef) { mutableStateMapOf<String, String>() }
    var comparingDecision by remember(sessionRef) { mutableStateOf<DecisionEntry?>(null) }
    var showRenameDialog by remember { mutableStateOf(false) }
    var showDeleteConfirm by remember { mutableStateOf(false) }
    var showSessionInfo by remember { mutableStateOf(false) }
    var worktreeLogText by remember { mutableStateOf<String?>(null) }
    var worktreeBusy by remember { mutableStateOf(false) }
    var showSideChat by remember { mutableStateOf(false) }
    var sideChatInitialQuote by remember { mutableStateOf<String?>(null) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }
    var viewingImages by remember { mutableStateOf<Pair<List<ViewerImage>, Int>?>(null) }
    var playingMediaFile by remember { mutableStateOf<Triple<File, MediaKind, Pair<String, String>>?>(null) }

    val sessionActionBridge = LocalSessionActionBridge.current
    DisposableEffect(sessionActionBridge, sessionModel) {
        if (sessionActionBridge != null) {
            sessionActionBridge.openSideChat = { showSideChat = true }
            sessionActionBridge.openOutline = { showOutlineSheet = true }
            sessionActionBridge.openFind = { sessionModel.toggleFind(true) }
            sessionActionBridge.openSessionInfo = { showSessionInfo = true }
            sessionActionBridge.stopTurn = {
                if (sessionModel.state.value.isRunning) {
                    sessionModel.stopTurn()
                }
            }
        }
        onDispose {
            if (sessionActionBridge != null) {
                sessionActionBridge.openSideChat = null
                sessionActionBridge.openOutline = null
                sessionActionBridge.openFind = null
                sessionActionBridge.openSessionInfo = null
                sessionActionBridge.stopTurn = null
            }
        }
    }

    LaunchedEffect(sessionRef, isOnline, sessionState.threadRevision) {
        if (isOnline && sessionState.entries.isNotEmpty()) {
            runCatching { host.client.branches(sessionRef.sessionId) }
                .onSuccess { branchesResult = it }
        }
    }

    // 复用共用问题报告卡片控制器（云端可用性、编辑弹窗、发送与本地导出）
    val problemReportController = rememberProblemReportCardController(
        app = app,
        host = host,
        hostState = hostState,
        sessionId = sessionRef.sessionId,
        sessionModel = sessionModel,
        agentId = agentId,
        isOnline = isOnline,
        localMode = localMode,
        pendingRequests = pendingRequests,
        onOpenUrl = { url -> pendingExternalUrl = url },
    )

    // Opens a picture (including sent image attachments and `ui gallery` cards) with the conversation's other pictures to swipe through.
    val openImage: (ConversationImage, ByteArray?) -> Unit = { picked, preloadedBytes ->
        val defaultMediaProject = sessionProjectRoots.firstOrNull() ?: projectFolder
        viewingImages = buildViewerGallery(
            entries = sessionModel.state.value.entries,
            expandedTools = expandedTools,
            picked = picked,
            preloadedFullBytes = preloadedBytes,
            loadBytes = { item ->
                loadConversationImageBytes(
                    host = host,
                    sessionId = sessionRef.sessionId,
                    image = item,
                    projectPath = defaultMediaProject,
                    projectRoots = sessionProjectRoots,
                )
            },
        )
    }

    // Dispatches a validated link/file tap decision across all session project roots:
    // project files open in FileViewer with their matched root, local/session media routes via
    // media.read, out-of-project or invalid paths show an in-app toast, and external links confirm first.
    fun dispatchLinkDecision(decision: LinkTapDecision, closeSideChat: Boolean = false) {
        when (decision) {
            is LinkTapDecision.OpenProjectFile -> {
                val targetProject = decision.projectPath ?: sessionProjectRoots.firstOrNull() ?: projectFolder
                if (targetProject.isBlank()) {
                    app.showToast(KettuStrings.t("Can't open this file link."))
                    return
                }
                if (closeSideChat) {
                    showSideChat = false
                    sideChatInitialQuote = null
                }
                onNavigate(AppRoute.FileViewer(host.id, targetProject, decision.relativePath, decision.line))
            }
            is LinkTapDecision.OpenMediaImage -> {
                val targetProject = decision.projectPath ?: sessionProjectRoots.firstOrNull() ?: projectFolder
                if (targetProject.isBlank()) {
                    app.showToast(KettuStrings.t("Media file is not accessible"))
                    return
                }
                val viewerImage = createRemoteMediaViewerImage(
                    host = host,
                    projectPath = targetProject,
                    path = decision.path,
                    title = decision.title,
                    sessionId = sessionRef.sessionId,
                )
                viewingImages = listOf(viewerImage) to 0
            }
            is LinkTapDecision.OpenMediaFile -> {
                val targetProject = decision.projectPath ?: sessionProjectRoots.firstOrNull() ?: projectFolder
                if (targetProject.isBlank()) {
                    app.showToast(KettuStrings.t("Media file is not accessible"))
                    return
                }
                scope.launch {
                    app.showToast(KettuStrings.t("Downloading…"))
                    runCatching {
                        host.client.downloadMediaToDir(
                            cacheRoot = File(context.cacheDir, "remote-media"),
                            projectPath = targetProject,
                            path = decision.path,
                            sessionId = sessionRef.sessionId,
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
            is LinkTapDecision.OpenKettuUri -> {
                if (closeSideChat) {
                    showSideChat = false
                    sideChatInitialQuote = null
                }
                app.handleIncomingUri(Uri.parse(decision.uri), preferredHostId = host.id)
            }
            is LinkTapDecision.ConfirmExternalUrl -> {
                pendingExternalUrl = decision.url
            }
            is LinkTapDecision.ShowNotice -> {
                app.showToast(KettuStrings.t(decision.messageKey))
            }
            LinkTapDecision.Ignore -> Unit
        }
    }

    fun handleMarkdownLink(url: String, closeSideChat: Boolean = false) {
        val decision = routeLinkTap(
            rawUrl = url,
            projectPath = projectFolder,
            projectRoots = sessionProjectRoots,
        )
        dispatchLinkDecision(decision, closeSideChat = closeSideChat)
    }

    fun handleSessionFileOpen(rawPath: String, line: Int? = null) {
        val decision = routeSessionFileTap(
            rawPath = rawPath,
            projectRoots = sessionProjectRoots,
            line = line,
        )
        dispatchLinkDecision(decision)
    }

    // 子会话计数（用于在面板网格展示徽标）
    val subSessionCount = remember(hostState.sessions, sessionRef.sessionId) {
        hostState.sessions.count {
            it.parentId == sessionRef.sessionId && it.prepared == null && !hostState.isSessionArchived(it.id)
        }
    }

    // Live Haze backdrop source shared across floating PlanStrip, JumpButton, WaitingBelowChip,
    // RequestDock, and concentric Liquid Glass ComposerTray.
    val hazeState = rememberKettuHazeState()
    val density = LocalDensity.current
    var bottomTrayHeightPx by remember(sessionRef) { mutableIntStateOf(0) }
    val bottomTrayHeightDp = with(density) { bottomTrayHeightPx.toDp() }
    val lastTurnFailed = remember(sessionState.entries, sessionState.isRunning) {
        if (sessionState.isRunning) {
            false
        } else {
            when (val tail = sessionState.entries.lastOrNull()) {
                is ThreadEntry.Notice -> tail.entry.severity == NoticeEntry.Severity.ERROR
                is ThreadEntry.TurnEnd -> tail.entry.stopReason == StopReason.REFUSAL
                else -> false
            }
        }
    }

    CompositionLocalProvider(LocalKettuHazeState provides hazeState) {
    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        // 1. Symmetric top navigation bar with corner waiting badge, stable dual-line title & Swarm status chip
        SessionTopBar(
            app = app,
            currentHostId = host.id,
            currentSessionId = sessionRef.sessionId,
            title = title,
            subtitle = topBarSubtitle,
            isSubSession = !parentId.isNullOrBlank(),
            onBack = onBack,
            onTitleClick = { showTitleMenu = true },
            onTitleLongClick = { showQuickSwitcher = true },
            onPanelsClick = {
                if (onOpenWorkbench != null) {
                    onOpenWorkbench()
                } else {
                    showPanelsSheet = true
                }
            },
            swarmChip = if (swarmCtx.hasSwarm && onOpenSwarm != null) {
                {
                    SwarmHeaderChip(
                        activity = swarmCtx.activity,
                        open = swarmPaneOpen,
                        onClick = {
                            if (swarmPaneOpen) {
                                tabletWorkbench?.close()
                            } else {
                                onOpenSwarm()
                            }
                        },
                    )
                }
            } else {
                null
            },
        )

        // 1.5 Routine run context banner when opened from a scheduled routine's run (matches iOS RoutineRunScreen)
        if (routineRun != null) {
            RoutineRunBanner(
                runRef = routineRun,
                onClick = { onNavigate(AppRoute.RoutineDetail(routineRun.hostId, routineRun.routineId)) },
            )
        }

        // 2. Top banners (PlanStrip now floats inside the conversation viewport below)
        val plan = sessionState.plan
        val showFloatingPlanStrip = plan != null && !sessionState.findOpen

        AnimatedVisibility(
            visible = sessionState.findOpen,
            enter = expandVertically() + fadeIn(),
            exit = shrinkVertically() + fadeOut(),
        ) {
            SessionFindBar(
                query = sessionState.findQuery,
                matchIndex = findMatchIndex,
                matchCount = findMatchIds.size,
                searching = findingRemote,
                onQueryChange = { sessionModel.updateFindQuery(it) },
                onPrev = { jumpToFindMatch(findMatchIndex - 1) },
                onNext = { jumpToFindMatch(findMatchIndex + 1) },
                onClose = { sessionModel.toggleFind(false) },
            )
        }

        // Archived sessions show ArchivedBar in place of the bottom composer (matching iOS ArchivedBar.swift).

        // Bot attribution strip (clicking opens BotPage; actions live in BotWorkReadOnlyBar at bottom)
        val botSessionRef = summary?.bot ?: view?.bot
        val isBotWorkSession = summary?.isBotWork == true ||
            view?.origin == sh.kettu.kit.model.SessionOrigin.BOT_WORK
        val botHomeHostId = botSessionRef?.homeHostId ?: host.id
        val pairedBotHomeHost = remember(botHomeHostId, host.id) {
            app.hostById(botHomeHostId)
        }
        val botHomeHost = pairedBotHomeHost ?: host
        val botHomeState by botHomeHost.state.collectAsState()
        val owningBot = remember(botHomeState.bots, botSessionRef?.botId) {
            botSessionRef?.botId?.let { bid -> botHomeState.bot(bid) }
        }
        val matchingBotWorkRequest = remember(
            isBotWorkSession,
            botHomeState.botRequests,
            sessionRef.sessionId,
            botSessionRef?.requestId,
        ) {
            if (isBotWorkSession) {
                findBotWorkRequest(
                    requests = botHomeState.botRequests,
                    workSessionId = sessionRef.sessionId,
                    explicitRequestId = botSessionRef?.requestId,
                )
            } else {
                null
            }
        }
        val botWorkExecutionLevel = remember(agentId, matchingBotWorkRequest, view?.config) {
            if (isBotWorkSession) {
                resolveBotWorkExecutionLevel(
                    agentId = agentId,
                    request = matchingBotWorkRequest,
                    config = view?.config,
                )
            } else {
                null
            }
        }
        // Older hosts predating #4795 reject direct permissions.respond on bot_work with `restricted`.
        // Track per-session fallback state only if direct submit fails with `restricted` and no auto-fallback succeeds.
        var botWorkDirectRestricted by remember(sessionRef.sessionId) { mutableStateOf(false) }
        LaunchedEffect(pendingRequests.isEmpty()) {
            if (pendingRequests.isEmpty()) botWorkDirectRestricted = false
        }
        if (isBotWorkSession && botSessionRef != null) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.subtle)
                    .clickable { onNavigate(AppRoute.BotPage(botHomeHostId, botSessionRef.botId)) }
                    .padding(horizontal = 14.dp, vertical = 7.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                BotWorkAttributionChip(
                    ref = botSessionRef,
                    sourceBadgeLabel = resolveBotSessionSourceLabel(botSessionRef, botHomeState.botRequests),
                )
                Text(
                    text = KettuStrings.t("Bot work session"),
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        val hasMultipleHosts = app.state.collectSliceAsState { it.hosts.size > 1 }.value
        if (!isOnline || elsewhereNames.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.app)
                    .padding(horizontal = 14.dp, vertical = 5.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                if (!isOnline) {
                    val notice = hostState.displayNotice()
                    val stripMessage = when (hostState.linkVisual) {
                        HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
                        HostLinkVisual.Reconnecting ->
                            if (!notice.isNullOrBlank()) {
                                KettuStrings.tf("Reconnecting… · %@", notice)
                            } else {
                                KettuStrings.t("Reconnecting…")
                            }
                        HostLinkVisual.Failed, HostLinkVisual.Offline ->
                            if (!notice.isNullOrBlank()) {
                                KettuStrings.tf("%@ · viewing cached history", notice)
                            } else {
                                KettuStrings.t("Host offline · viewing cached history")
                            }
                        HostLinkVisual.Online -> ""
                    }
                    val showRetry = hostState.canRetry &&
                        host.remote != null &&
                        (hostState.linkVisual == HostLinkVisual.Failed || hostState.linkVisual == HostLinkVisual.Offline)
                    SessionGlassHeaderPill(
                        icon = KettuIcon.WifiOff,
                        text = stripMessage,
                        iconTint = colors.warning,
                        actionLabel = if (showRetry) KettuStrings.t("Retry") else null,
                        onAction = if (showRetry) ({ host.remote?.retry() }) else null,
                    )
                    if (hasMultipleHosts) {
                        SessionGlassHeaderPill(
                            icon = KettuIcon.Swap,
                            text = KettuStrings.t("Continue on another computer…"),
                            iconTint = colors.primaryInk,
                            onClick = { showDelegateSheet = true },
                        )
                    }
                }
                if (elsewhereNames.isNotEmpty()) {
                    SessionGlassHeaderPill(
                        icon = KettuIcon.Eye,
                        text = KettuStrings.tf("Also open on %@", elsewhereNames.joinToString(", ")),
                        iconTint = colors.info,
                        onClick = { showViewersSheet = true },
                    )
                }
            }
        }

        val worktree = summary?.worktree
        if (worktree != null && worktree.state in setOf("setup", "setup-failed", "missing", "gone")) {
            WorktreeStatusCard(
                worktree = worktree,
                busy = worktreeBusy,
                onRetry = {
                    worktreeBusy = true
                    scope.launch {
                        runCatching { host.client.retryWorktreeSetup(sessionRef.sessionId) }
                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Retry failed")) }
                        worktreeBusy = false
                    }
                },
                onSkip = {
                    worktreeBusy = true
                    scope.launch {
                        runCatching { host.client.skipWorktreeSetup(sessionRef.sessionId) }
                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Skip failed")) }
                        worktreeBusy = false
                    }
                },
                onViewLog = {
                    worktreeBusy = true
                    scope.launch {
                        runCatching { host.client.worktreeSetupLog(sessionRef.sessionId) }
                            .onSuccess { log -> worktreeLogText = log.ifBlank { KettuStrings.t("No setup log available.") } }
                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Failed to load log")) }
                        worktreeBusy = false
                    }
                },
            )
        }

        // 3. Conversation viewport + live Haze source + floating PlanStrip, JumpButton & bottom tray
        val openFailure = sessionState.error?.takeIf { sessionState.thread == null }
        val threadBottomPadding = if (openFailure == null) {
            bottomTrayHeightDp + 10.dp
        } else {
            18.dp
        }
        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            // Sibling 1: scrollable thread body marked as the sole Haze source.
            Box(
                modifier = Modifier
                    .fillMaxSize()
                    .imePadding()
                    .kettuHazeSource(hazeState),
            ) {
                ThemeBackgroundLayer(
                    region = KettuThemeBackgroundRegion.THREAD,
                    fallbackRegion = KettuThemeBackgroundRegion.WINDOW,
                )
                // Opening until its thread was read or failed, so it never shows as empty before that.
                if (sessionState.thread == null && openFailure == null) {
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
                            Text(KettuStrings.t("Opening session…"), style = KettuType.facts, color = colors.ink3)
                        }
                    }
                } else if (openFailure != null) {
                    SessionOpenFailure(message = openFailure, onRetry = { sessionModel.open() })
                } else if (timelineItems.isEmpty()) {
                    Box(
                        modifier = Modifier
                            .fillMaxSize()
                            .padding(bottom = threadBottomPadding),
                    ) {
                        EmptySessionPlaceholder(
                            agentId = agentId,
                            agentName = hostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId,
                            projectFolder = projectFolder,
                        )
                    }
                } else {
                    LazyColumn(
                        state = listState,
                        modifier = Modifier.fillMaxSize().nestedScroll(readerScroll).testTag("thread"),
                        contentPadding = PaddingValues(
                            top = if (showFloatingPlanStrip) 50.dp else 8.dp,
                            bottom = threadBottomPadding,
                        ),
                    ) {
                    // 顶部加载更早历史按钮
                    if (sessionState.hasOlder) {
                        item(key = "load_older_header", contentType = "load_older") {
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
                                        .clickable(enabled = !sessionState.loadingOlder) { loadOlder() }
                                        .padding(horizontal = 14.dp, vertical = 6.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    if (sessionState.loadingOlder) {
                                        DotMatrix(size = 10.dp, color = colors.fox, animated = true)
                                        Text(KettuStrings.t("Loading earlier…"), style = KettuType.tag, color = colors.ink3)
                                    } else {
                                        KettuIconView(icon = KettuIcon.ArrowUp, size = 12.dp, tint = colors.ink2)
                                        Text(KettuStrings.t("Load earlier messages"), style = KettuType.tag, color = colors.ink2)
                                    }
                                }
                            }
                        }
                    }

                    // 对话流全部时间线条目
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
                                pendingRequests.any { timelineItemMatchesEntryId(item, it.id) }
                            },
                        ) {
                        when (item) {
                            is SessionTimelineItem.WorkGroup -> {
                                WorkGroupRow(
                                    group = item,
                                    sessionId = sessionRef.sessionId,
                                    projectFolder = projectFolder,
                                    host = host,
                                    expandedTools = expandedTools,
                                    loadingToolIds = loadingToolIds,
                                    onFetchFullTool = ::fetchFullTool,
                                    onOpenFile = { rawPath, line ->
                                        handleSessionFileOpen(rawPath, line)
                                    },
                                    onOpenImage = openImage,
                                    onUndoMemory = { memId ->
                                        scope.launch {
                                            runCatching { host.client.undoMemory(sessionRef.sessionId, memId) }
                                                .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                        }
                                    },
                                    onOpenBotMemory = botSessionRef?.let { ref ->
                                        {
                                            onNavigate(
                                                AppRoute.BotPanel(
                                                    hostId = botHomeHostId,
                                                    botId = ref.botId,
                                                    section = cn.sparkon.tutti.ui.bots.BotPanelSection.Memory,
                                                ),
                                            )
                                        }
                                    },
                                    toolStartMillis = { sessionModel.toolStartMillis(it) },
                                    toolDurationMillis = { sessionModel.toolDurationMillis(it) },
                                    disclosures = sessionModel.disclosures,
                                    projectRoots = sessionProjectRoots,
                                    activeSpinnerStepId = turnSpinnerOwner.activeWorkGroupSpinnerStepId(item.id),
                                )
                            }

                            is SessionTimelineItem.Changes -> {
                                ChangesCard(
                                    item = item,
                                    projectFolder = projectFolder,
                                    disclosures = sessionModel.disclosures,
                                    expandedTools = expandedTools,
                                    loadingToolIds = loadingToolIds,
                                    onFetchFullTool = ::fetchFullTool,
                                    onOpenFile = { rawPath, line ->
                                        handleSessionFileOpen(rawPath, line)
                                    },
                                    projectRoots = sessionProjectRoots,
                                )
                            }

                            is SessionTimelineItem.WorkflowCard -> {
                                WorkflowSuggestionTimelineCard(
                                    suggestion = item.suggestion,
                                    host = host,
                                    onJumpToPendingRequest = { reqId ->
                                        val idx = pendingRequests.indexOfFirst { it.id == reqId }
                                        if (idx >= 0) {
                                            sessionModel.setActiveRequestIndex(idx)
                                            sessionModel.setReplyInstead(false)
                                        }
                                    },
                                    onNavigate = onNavigate,
                                )
                            }

                            is SessionTimelineItem.TurnFooter -> {
                                TurnFooterRow(
                                    item = item,
                                    onCopied = { app.showToast(KettuStrings.t("Copied")) },
                                    onFork = if (isOnline && !isArchived && !isSubagent) {
                                        {
                                            forkChoiceTargetEntryId = item.reply.id
                                            showForkChoiceSheet = true
                                        }
                                    } else {
                                        null
                                    },
                                )
                            }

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
                                                sessionId = sessionRef.sessionId,
                                                host = host,
                                                highlightQuery = if (sessionState.findOpen) sessionState.findQuery else "",
                                                onOpenFile = { path ->
                                                    handleSessionFileOpen(path)
                                                },
                                                onOpenImage = openImage,
                                                onLinkClick = { url -> handleMarkdownLink(url) },
                                                onOpenSession = { targetSid ->
                                                    onNavigate(AppRoute.Session(SessionRef(host.id, targetSid)))
                                                },
                                                onCopied = { app.showToast(KettuStrings.t("Copied")) },
                                                onEditFromHere = if (entry.id in editableEntryIds && !sessionState.rewinding) {
                                                    { requestEditFrom(entry.id) }
                                                } else {
                                                    null
                                                },
                                            )
                                        }
                                    }

                                    is ThreadEntry.Agent -> AgentReplyBlock(
                                        entry = entry.entry,
                                        sessionId = sessionRef.sessionId,
                                        sessionModel = sessionModel,
                                        host = host,
                                        highlightQuery = if (sessionState.findOpen) sessionState.findQuery else "",
                                        onLinkClick = { url -> handleMarkdownLink(url) },
                                        onShellCommand = sessionModel::shellCommand,
                                        onOpenFile = { path ->
                                            handleSessionFileOpen(path)
                                        },
                                        onOpenImage = openImage,
                                        onAnnotated = { app.showToast(KettuStrings.t("Added to composer")) },
                                        onAskSideChat = { quote ->
                                            sideChatInitialQuote = quote
                                            showSideChat = true
                                        },
                                        showStreamingSpinner = turnSpinnerOwner.showsAgentReplySpinner(entry.id),
                                        projectPath = sessionProjectRoots.firstOrNull() ?: projectFolder,
                                        projectRoots = sessionProjectRoots,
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

                                    is ThreadEntry.Notice -> if (entry.entry.configWarning?.let {
                                        it["agent"] == kotlinx.serialization.json.JsonPrimitive("codex") &&
                                            it["impact"] == kotlinx.serialization.json.JsonPrimitive("ignored")
                                    } != true) NoticeCard(
                                        entry = entry.entry,
                                        actions = noticeActionsById[entry.entry.id] ?: NoticeCardActions(),
                                        actionBusy = sessionState.noticeActionBusy,
                                        onRetry = { sessionModel.retryTurn() },
                                        onResume = { sessionModel.resumeTurn() },
                                        onOpenUsage = { onNavigate(AppRoute.Usage(host.id)) },
                                        onLinkClick = { url -> handleMarkdownLink(url) },
                                    )

                                    is ThreadEntry.ControlNote -> ControlNoteRow(
                                        entry = entry.entry,
                                        agentName = currentAgent?.name ?: agentId,
                                    )

                                    is ThreadEntry.Git -> GitEventRow(
                                        entry = entry.entry,
                                        onOpenUrl = { url -> pendingExternalUrl = url },
                                    )

                                    is ThreadEntry.Artifact -> ArtifactRow(
                                        entry = entry.entry,
                                        host = host,
                                        onNavigate = onNavigate,
                                        sessionId = sessionRef.sessionId,
                                    )

                                    is ThreadEntry.SwarmReceipt -> Unit

                                    is ThreadEntry.Decision -> {
                                        val d = entry.entry
                                        val selectedId = decisionSelections[d.id] ?: d.defaultOptionId.orEmpty()
                                        DecisionThreadCard(
                                            entry = d,
                                            sessionId = sessionRef.sessionId,
                                            agentId = agentId,
                                            agentName = currentAgent?.name ?: agentId,
                                            host = host,
                                            selectedOptionId = selectedId,
                                            onSelectOption = { optId -> decisionSelections[d.id] = optId },
                                            onOpenCompare = { comparingDecision = d },
                                            onJumpToDock = if (d.isWaiting && d.blocking) {
                                                {
                                                    val idx = pendingRequests.indexOfFirst { it.id == d.id }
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
                                        agentName = currentAgent?.name ?: agentId,
                                        hostName = hostState.name,
                                        isOnline = isOnline,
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
                                                    host.client.dismissFileAccessFallback(sessionRef.sessionId, entry.entry.id)
                                                }.onFailure { err ->
                                                    app.showToast(err.message ?: KettuStrings.t("Dismiss failed"))
                                                }
                                            }
                                        },
                                        onJumpToPending = if (entry.entry.isWaiting) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
                                                if (idx >= 0) {
                                                    sessionModel.setActiveRequestIndex(idx)
                                                    sessionModel.setReplyInstead(false)
                                                }
                                            }
                                        } else {
                                            null
                                        },
                                    )

                                    is ThreadEntry.TaskDelivery -> TaskDeliveryCard(
                                        entry = entry.entry,
                                        host = host,
                                        projectFolder = projectFolder.ifBlank {
                                            hostState.tasks.firstOrNull { it.id == entry.entry.taskId }?.projectPath.orEmpty()
                                        },
                                        onNavigate = onNavigate,
                                        onOpenUrl = { url -> pendingExternalUrl = url },
                                        onToast = { app.showToast(it) },
                                        projectRoots = sessionProjectRoots,
                                    )

                                    is ThreadEntry.PluginDenial -> PluginDenialCard(entry.entry)

                                    is ThreadEntry.BotDispatch -> {
                                        val dispatchHost = entry.entry.targetHostId
                                            ?.takeIf { it.isNotBlank() }
                                            ?.let { app.hostById(it) }
                                            ?: host
                                        val dispatchHostState = if (dispatchHost.id == host.id) {
                                            hostState
                                        } else {
                                            dispatchHost.state.collectAsState().value
                                        }
                                        BotDispatchCard(
                                            entry = entry.entry,
                                            projectIcon = dispatchHostState.projectIcon(entry.entry.projectPath),
                                            onOpenSession = entry.entry.sessionId?.let { sid ->
                                                {
                                                    val targetHostId = entry.entry.targetHostId?.takeIf { it.isNotBlank() } ?: host.id
                                                    onNavigate(AppRoute.Session(SessionRef(targetHostId, sid)))
                                                }
                                            },
                                            onDetachSession = entry.entry.sessionId?.takeIf { isOnline }?.let { sid ->
                                                {
                                                    dispatchHost.detachBotSession(sid) {
                                                        app.showToast(KettuStrings.t("Detached to normal session"))
                                                    }
                                                }
                                            },
                                            onRetry = if (isOnline) {
                                                { host.retryPendingBotRequest(entry.entry.requestId) }
                                            } else {
                                                null
                                            },
                                            onCancel = if (isOnline) {
                                                { host.cancelBotRequest(entry.entry.requestId) }
                                            } else {
                                                null
                                            },
                                        )
                                    }

                                    is ThreadEntry.BotHandoff -> BotHandoffRow(
                                        entry = entry.entry,
                                        onOpenBot = entry.entry.botId.takeIf { it.isNotBlank() }?.let { bid ->
                                            { onNavigate(AppRoute.BotPage(host.id, bid)) }
                                        },
                                    )

                                    is ThreadEntry.BotChange -> BotChangeTimelineCard(
                                        entry = entry.entry,
                                        sessionId = sessionRef.sessionId,
                                        onEditFirst = { prefill ->
                                            onNavigate(AppRoute.NewBot(host.id, prefill))
                                        },
                                        onJumpToPending = {
                                            val idx = pendingRequests.indexOfFirst { it.id == entry.id }
                                            if (idx >= 0) {
                                                sessionModel.setActiveRequestIndex(idx)
                                                sessionModel.setReplyInstead(false)
                                            }
                                        },
                                    )

                                    is ThreadEntry.BotReceipt -> cn.sparkon.tutti.ui.bots.BotReceiptCard(
                                        entry = entry.entry,
                                        host = host,
                                        hostState = hostState,
                                        onOpenWorkSession = { thid, sid ->
                                            onNavigate(AppRoute.Session(SessionRef(thid ?: host.id, sid)))
                                        },
                                        onOpenTask = { bid, rid ->
                                            onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                        },
                                    )

                                    is ThreadEntry.BotDelivery -> cn.sparkon.tutti.ui.bots.BotDeliveryCard(
                                        entry = entry.entry,
                                        host = host,
                                        hostState = hostState,
                                        onOpenWorkSession = { thid, sid ->
                                            onNavigate(AppRoute.Session(SessionRef(thid ?: host.id, sid)))
                                        },
                                        onOpenTask = { bid, rid ->
                                            onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                        },
                                    )

                                    is ThreadEntry.BotNotice -> cn.sparkon.tutti.ui.bots.BotNoticeCard(
                                        entry = entry.entry,
                                        hostState = hostState,
                                        onOpenWorkSession = { thid, sid ->
                                            onNavigate(AppRoute.Session(SessionRef(thid ?: host.id, sid)))
                                        },
                                        onOpenTask = { bid, rid ->
                                            onNavigate(AppRoute.BotTaskDetail(host.id, bid, rid))
                                        },
                                    )

                                    is ThreadEntry.BotEvent -> cn.sparkon.tutti.ui.bots.BotEventLine(entry = entry.entry)

                                    is ThreadEntry.BotTargetAccess -> cn.sparkon.tutti.ui.bots.BotTargetAccessCard(
                                        entry = entry.entry,
                                        sessionId = sessionRef.sessionId,
                                        host = host,
                                    )

                                    is ThreadEntry.BotSshAccess -> cn.sparkon.tutti.ui.bots.BotSshAccessCard(
                                        entry = entry.entry,
                                        sessionId = sessionRef.sessionId,
                                        host = host,
                                    )

                                    is ThreadEntry.BotChannelReply -> cn.sparkon.tutti.ui.bots.BotChannelReplyCard(
                                        entry = entry.entry,
                                        host = host,
                                    )

                                    is ThreadEntry.BotWorkRequest -> cn.sparkon.tutti.ui.bots.BotWorkRequestCard(
                                        entry = entry.entry,
                                        app = app,
                                        host = host,
                                        sessionId = sessionRef.sessionId,
                                        onOpenWorkSession = { thid, sid ->
                                            onNavigate(AppRoute.Session(SessionRef(thid ?: host.id, sid)))
                                        },
                                        onAnswer = { decision, payload ->
                                            sessionModel.answerRequest(
                                                ThreadRequest.BotWorkRequest(entry.entry),
                                                decision,
                                                payload,
                                            )
                                        },
                                        onFocusPending = if (entry.entry.waits) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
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
                                        agentName = hostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId,
                                        hostName = hostState.name,
                                        onJumpToPending = if (entry.entry.outcome == null) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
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
                                        agentName = hostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId,
                                        hostState = hostState,
                                        connected = isOnline,
                                        answersInDock = true,
                                        onJumpToPending = if (entry.entry.outcome == null) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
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

                                    is ThreadEntry.GenUi -> GenUiTimelineCard(
                                        entry = entry.entry,
                                        sessionId = sessionRef.sessionId,
                                        host = host,
                                        isOnline = isOnline,
                                        onOpenArtifact = { artifactId ->
                                            onNavigate(AppRoute.Artifact(host.id, artifactId))
                                        },
                                        onToast = { app.showToast(it) },
                                    )

                                    is ThreadEntry.SshAccess -> SshAccessTimelineItem(
                                        entry = entry.entry,
                                        agentName = hostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId,
                                        hostName = hostState.name,
                                        connected = isOnline,
                                        activeLeaseIds = hostState.activeSshLeaseIds,
                                        answersInDock = true,
                                        onJumpToPending = if (entry.entry.outcome == null) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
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
                                        agentName = hostState.agents.firstOrNull { it.id == agentId }?.name ?: agentId,
                                        hostName = hostState.name,
                                        connected = isOnline,
                                        answersInDock = true,
                                        onJumpToPending = if (
                                            entry.entry.phase == SshExecPhase.PENDING_EXEC ||
                                            entry.entry.phase == SshExecPhase.PENDING_ROLLOUT
                                        ) {
                                            {
                                                val idx = pendingRequests.indexOfFirst { it.id == entry.id }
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

                                    is ThreadEntry.TurnEnd -> Column {
                                        EmptyReplyUnderTurn(
                                            endId = entry.id,
                                            state = sessionState,
                                            archived = isArchived,
                                            isOnline = isOnline,
                                            onRetry = sessionModel::retryEmptyReply,
                                        )
                                        TurnEndRow(
                                            entry = entry.entry,
                                            onEditCancelledTurn = if (
                                                entry.id == lastTurnEndId &&
                                                lastTurnUserId != null &&
                                                lastTurnUserId in editableEntryIds &&
                                                !sessionState.rewinding
                                            ) {
                                                { requestEditFrom(lastTurnUserId) }
                                            } else {
                                                null
                                            },
                                        )
                                    }

                                    is ThreadEntry.Unsupported -> UnsupportedRow(
                                        kind = entry.kind,
                                        computerName = hostState.name,
                                    )

                                    // Waiting Questions render inline inside the thread card (g5-requests / iOS AskCards);
                                    // all other requests render their timeline receipt / focus card.
                                    is ThreadEntry.Tool -> {
                                        val inlineQuestions = entry.toPendingRequest() as? ThreadRequest.Questions
                                        if (inlineQuestions != null && (!isBotWorkSession || !botWorkDirectRestricted)) {
                                            InlineQuestionsThreadCard(
                                                request = inlineQuestions,
                                                agentId = agentId,
                                                agentName = currentAgent?.name ?: agentId,
                                                failure = sessionState.answers.failure(inlineQuestions),
                                                onAnswer = { decision, payload ->
                                                    sessionModel.answerRequest(inlineQuestions, decision, payload)
                                                },
                                            )
                                        } else {
                                            ThreadRequestTimelineCard(
                                                entry = entry,
                                                onJumpToPendingRequest = { reqId ->
                                                    val idx = pendingRequests.indexOfFirst { it.id == reqId }
                                                    if (idx >= 0) {
                                                        sessionModel.setActiveRequestIndex(idx)
                                                        sessionModel.setReplyInstead(false)
                                                    }
                                                },
                                                onUndoMemory = { memId ->
                                                    scope.launch {
                                                        runCatching { host.client.undoMemory(sessionRef.sessionId, memId) }
                                                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                                    }
                                                },
                                                onUndoSettings = { entryId ->
                                                    scope.launch {
                                                        runCatching { host.client.undoSettingsChange(sessionRef.sessionId, entryId) }
                                                            .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                                    }
                                                },
                                            )
                                        }
                                    }

                                    // 全部请求条目在对话流中的历史回执 / 未回答待办卡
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
                                            val idx = pendingRequests.indexOfFirst { it.id == reqId }
                                            if (idx >= 0) {
                                                sessionModel.setActiveRequestIndex(idx)
                                                sessionModel.setReplyInstead(false)
                                            }
                                        },
                                        onUndoMemory = { memId ->
                                            scope.launch {
                                                runCatching { host.client.undoMemory(sessionRef.sessionId, memId) }
                                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                            }
                                        },
                                        onUndoSettings = { entryId ->
                                            scope.launch {
                                                runCatching { host.client.undoSettingsChange(sessionRef.sessionId, entryId) }
                                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Undo failed")) }
                                            }
                                        },
                                    )

                                    is ThreadEntry.Thought,
                                    is ThreadEntry.Plan,
                                    -> Unit

                                    else -> UnsupportedRow(
                                        kind = entry::class.simpleName ?: "unknown",
                                        computerName = hostState.name,
                                    )
                                }
                            }
                        }
                        }
                    }

                    // Quiet thread-end Swarm approval row when Swarm panel is closed and a teammate needs approval
                    if (!isSubagent && swarmCtx.hasSwarm && !swarmPaneOpen && teammateApprovals.isNotEmpty() && onOpenSwarm != null) {
                        item(key = "swarm_approval_rows", contentType = "swarm_approval_rows") {
                            SwarmThreadApprovalRows(
                                approvals = teammateApprovals,
                                onOpenApproval = { approval ->
                                    SwarmUiCoordinator.requestApprovalOpen(
                                        swarmId = swarmCtx.swarmId,
                                        sessionId = approval.sessionId,
                                        entryId = approval.entryId,
                                    )
                                    onOpenSwarm()
                                },
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                            )
                        }
                    }

                    // Fallback running footer shown only when no tail transcript item owns the turn spinner
                    if (turnSpinnerOwner.showsWorkingFooter()) {
                        item(key = "working_footer", contentType = "working_footer") {
                            WorkingFooterRow()
                        }
                    }
                    }
                }
            }

            // Right-edge message outline scrubber
            if (outlineEntries.size >= 2) {
                MessageOutlineScrubber(
                    entries = outlineEntries,
                    scrolling = listState.isScrollInProgress,
                    pinned = sessionState.findOpen,
                    onJumpToEntry = { outline ->
                        val target = findTimelineIndexForEntry(outline.entryId)
                        if (target >= 0) {
                            jumpToTimelineIndex(target)
                        } else if (sessionState.hasOlder) {
                            loadOlder()
                            app.showToast(KettuStrings.t("Loading earlier messages\u2026"))
                        }
                    },
                    modifier = Modifier
                        .align(Alignment.CenterEnd)
                        .fillMaxHeight(0.72f),
                )
            }

            // Floating centered glass PlanStrip overlaid over the top of the conversation viewport
            if (showFloatingPlanStrip) {
                FloatingPlanStrip(
                    plan = plan.plan,
                    isRunning = plan.running,
                    modifier = Modifier
                        .align(Alignment.TopCenter)
                        .padding(top = 8.dp, start = 16.dp, end = 16.dp),
                )
            }

            // Sibling 2: floating bottom chrome overlay (centered JumpButton / WaitingBelowChip + glass tray)
            val botWorkFallbackRequests = if (isBotWorkSession && botSessionRef != null && botWorkDirectRestricted) {
                pendingRequests.filter { it.isBotWorkHostRestricted }
            } else {
                emptyList()
            }
            // Questions stay inline in the thread; pending deliveries sit in the collapsible bar above the composer.
            val directSource = if (isBotWorkSession && botSessionRef != null && botWorkDirectRestricted) {
                pendingRequests.filterNot { it.isBotWorkHostRestricted }
            } else {
                pendingRequests
            }
            val dockPartition = remember(directSource) {
                partitionBottomDockRequests(directSource)
            }
            val directPendingRequests = dockPartition.blockingRequests
            val pendingDeliveries = dockPartition.deliveries
            val showsRequestDock = directPendingRequests.isNotEmpty() &&
                (isBotWorkSession || !sessionState.replyInsteadMode)
            if (!showsRequestDock && sessionState.sessionView != null) {
                dockPause.composer(
                    draft = sessionState.draft,
                    opening = summary?.status == SessionStatus.AWAITING_PERMISSION,
                )
            }
            var deliveryExpanded by rememberSaveable(scrollStateKey) { mutableStateOf(false) }
            var selectedDeliveryId by rememberSaveable(scrollStateKey) { mutableStateOf<String?>(null) }
            val composerAvailableForDelivery = openFailure == null && !isArchived && !isSubagent && !isBotWorkSession
            val deliveryDock = reconcileDeliveryDockState(
                deliveries = if (composerAvailableForDelivery) pendingDeliveries else emptyList(),
                hasBlockingApproval = directPendingRequests.isNotEmpty() || botWorkFallbackRequests.isNotEmpty(),
                expanded = deliveryExpanded,
                selectedId = selectedDeliveryId,
            )
            LaunchedEffect(deliveryDock.expanded, deliveryDock.selectedId) {
                if (deliveryExpanded != deliveryDock.expanded) deliveryExpanded = deliveryDock.expanded
                if (selectedDeliveryId != deliveryDock.selectedId) selectedDeliveryId = deliveryDock.selectedId
            }
            if (!deliveryDock.visible) {
                deliveryPause.composer(draft = sessionState.draft)
            }
            BackHandler(enabled = deliveryDock.visible && deliveryDock.expanded) {
                deliveryExpanded = false
            }
            val firstWaitingTarget = remember(timelineItems, pendingRequests, topHeaderCount) {
                findFirstWaitingCardTarget(
                    items = timelineItems,
                    pendingRequests = pendingRequests,
                    headerCount = topHeaderCount,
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
            val isFirstWaitingDockedAtBottom = firstWaitingTarget?.request?.let { req ->
                req in directPendingRequests ||
                    (deliveryDock.visible && req in pendingDeliveries) ||
                    (isBotWorkSession && botSessionRef != null && req in botWorkFallbackRequests)
            } ?: false
            val jumpControl = resolveThreadJumpControl(
                hasTimelineItems = timelineItems.isNotEmpty(),
                isNearBottom = isNearBottom || (followBottom && pendingRequests.isEmpty()),
                replyInsteadMode = !isBotWorkSession && sessionState.replyInsteadMode,
                hasPendingRequests = pendingRequests.isNotEmpty(),
                firstWaitingTarget = firstWaitingTarget,
                targetViewportPosition = waitingTargetPosition,
                isFirstWaitingDockedAtBottom = isFirstWaitingDockedAtBottom,
                lastTurnFailed = lastTurnFailed,
                isRunning = sessionState.isRunning,
                hasNewBelow = hasNewBelow,
            )
            var lastVisibleJumpControl by remember(scrollStateKey) {
                mutableStateOf<ThreadJumpControl>(ThreadJumpControl.Hidden)
            }
            if (jumpControl !is ThreadJumpControl.Hidden) {
                lastVisibleJumpControl = jumpControl
            }
            Column(
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .fillMaxWidth()
                    .imePadding(),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                // Jump controls float centered above the bottom tray without feeding back into afterContentPadding.
                androidx.compose.animation.AnimatedVisibility(
                    visible = jumpControl !is ThreadJumpControl.Hidden,
                    enter = fadeIn(tween(180)) + scaleIn(initialScale = 0.8f, animationSpec = tween(180)),
                    exit = fadeOut(tween(150)) + scaleOut(targetScale = 0.8f, animationSpec = tween(150)),
                    modifier = Modifier.padding(bottom = 12.dp),
                ) {
                    when (val active = if (jumpControl !is ThreadJumpControl.Hidden) jumpControl else lastVisibleJumpControl) {
                        is ThreadJumpControl.WaitingPill -> {
                            WaitingBelowChip(
                                direction = active.direction,
                                onClick = {
                                    val target = active.target
                                    if (target != null) {
                                        val dockIdx = directPendingRequests.indexOfFirst { it.id == target.entryId }
                                        if (dockIdx >= 0) {
                                            sessionModel.setActiveRequestIndex(dockIdx)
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

                // Measured bottom stack (rate-limit notice + RequestDock / Composer)
                // so the thread LazyColumn bottom contentPadding clears every pinned tray with zero overlap.
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .onSizeChanged { bottomTrayHeightPx = it.height },
                    horizontalAlignment = Alignment.CenterHorizontally,
                ) {
                    // Workflow interruption / stopped recovery card (states stopped step + Continue + Open step session)
                    val wfInterruption = workflowInterruption
                    val isStoppedBannerDismissed = wfInterruption != null &&
                        wfInterruption.kind == WorkflowInterruptionKind.CANCELLED &&
                        cn.sparkon.tutti.app.StoppedWorkflowBannerStore.key(host.id, wfInterruption.taskId) in dismissedStoppedWorkflows
                    if (wfInterruption != null &&
                        !isStoppedBannerDismissed &&
                        openFailure == null &&
                        !isArchived &&
                        !isSubagent &&
                        !isBotWorkSession &&
                        !showsRequestDock
                    ) {
                        val stepRemoteHostId = wfInterruption.stepHostId?.takeIf { it.isNotBlank() }
                        val stepTargetHostId = if (stepRemoteHostId != null && app.hostById(stepRemoteHostId) != null) {
                            stepRemoteHostId
                        } else {
                            host.id
                        }
                        val canOpenStepSession = !wfInterruption.stepSessionId.isNullOrBlank() &&
                            (stepRemoteHostId == null || app.hostById(stepRemoteHostId) != null)
                        WorkflowInterruptedCard(
                            interruption = wfInterruption,
                            currentSessionId = sessionRef.sessionId,
                            isOnline = isOnline,
                            busy = workflowContinueBusy,
                            error = workflowContinueError,
                            canOpenStepSession = canOpenStepSession,
                            showTaskLink = true,
                            onContinue = {
                                if (workflowContinueBusy) return@WorkflowInterruptedCard
                                workflowContinueBusy = true
                                workflowContinueError = null
                                scope.launch {
                                    when (
                                        val res = executeWorkflowContinue(
                                            host = host,
                                            interruption = wfInterruption,
                                            hostVersion = hostState.effectiveVersion,
                                            localeKey = localeKey,
                                            unsupportedMethods = hostState.unsupportedTaskMethods,
                                        )
                                    ) {
                                        is WorkflowContinueResult.Updated -> {
                                            owningTaskTracker.applyFreshView(res.view)
                                            owningTaskView = res.view
                                            app.stoppedWorkflowBanners.onTaskChanged(host.id, res.view.summary)
                                            app.showToast(KettuStrings.t("Continuing workflow"))
                                        }
                                        is WorkflowContinueResult.AlreadyContinued -> {
                                            owningTaskTracker.applyFreshView(res.view)
                                            owningTaskView = res.view
                                            workflowContinueError = null
                                            if (res.view != null) {
                                                app.stoppedWorkflowBanners.onTaskChanged(host.id, res.view.summary)
                                            }
                                            app.showToast(KettuStrings.t("Already continued"))
                                        }
                                        is WorkflowContinueResult.Failed -> {
                                            workflowContinueError = res.message
                                        }
                                    }
                                    workflowContinueBusy = false
                                }
                            },
                            onOpenStepSession = {
                                val targetSid = wfInterruption.stepSessionId ?: return@WorkflowInterruptedCard
                                onNavigate(AppRoute.Session(SessionRef(stepTargetHostId, targetSid)))
                            },
                            onOpenTask = {
                                onNavigate(AppRoute.Task(TaskRef(host.id, wfInterruption.taskId)))
                            },
                            onDismiss = if (wfInterruption.kind == WorkflowInterruptionKind.CANCELLED) {
                                { app.stoppedWorkflowBanners.dismiss(host.id, wfInterruption.taskId) }
                            } else {
                                null
                            },
                        )
                    }

                    // Interrupted-by-restart banner for standalone user / Bot main sessions
                    val sessBanner = sessionInterruptedBanner
                    if (sessBanner != null && openFailure == null && !isSubagent && !isBotWorkSession && !showsRequestDock) {
                        SessionInterruptedCard(
                            banner = sessBanner,
                            busy = sessionInterruptedBusy,
                            error = sessionInterruptedError,
                            onContinue = {
                                if (sessionInterruptedBusy) return@SessionInterruptedCard
                                sessionInterruptedBusy = true
                                sessionInterruptedError = null
                                scope.launch {
                                    runCatchingActive { host.client.resumeInterrupted(sessionRef.sessionId) }
                                        .onSuccess { resumed ->
                                            if (resumed) {
                                                sessionInterruptedDismissed = true
                                                host.scheduleRefresh()
                                            } else {
                                                host.markTaskMethodUnsupported(WorkflowHostCapabilities.METHOD_RESUME_INTERRUPTED)
                                                sessionInterruptedError = KettuStrings.t("Kettu on that computer is too old for this.")
                                            }
                                        }
                                        .onFailure { err ->
                                            sessionInterruptedError = err.message ?: KettuStrings.t("Something went wrong")
                                        }
                                    sessionInterruptedBusy = false
                                }
                            },
                            onDismiss = {
                                if (sessionInterruptedBusy) return@SessionInterruptedCard
                                sessionInterruptedBusy = true
                                sessionInterruptedError = null
                                scope.launch {
                                    runCatchingActive { host.client.dismissInterrupted(sessionRef.sessionId) }
                                        .onSuccess {
                                            sessionInterruptedDismissed = true
                                            host.scheduleRefresh()
                                        }
                                        .onFailure { err ->
                                            sessionInterruptedError = err.message ?: KettuStrings.t("Something went wrong")
                                        }
                                    sessionInterruptedBusy = false
                                }
                            },
                        )
                    }

                    // Rate limit reached notice card above bottom tray when tightest window is exhausted
                    val limitReached = reachedLimitWindow
                    if (limitReached != null && isOnline && !isSubagent && !isBotWorkSession && pendingRequests.isEmpty()) {
                        RateLimitThreadCard(
                            window = limitReached,
                            accountName = currentAgent?.account?.label,
                            continuesAtMs = continuesAtMs,
                            onCancelContinue = if (continuesAtMs != null) {
                                {
                                    scope.launch {
                                        runCatching { host.client.cancelContinue(sessionRef.sessionId) }
                                            .onSuccess {
                                                continuesAtMs = null
                                                app.showToast(KettuStrings.t("Auto-continue cancelled"))
                                            }
                                            .onFailure { err ->
                                                app.showToast(err.message ?: KettuStrings.t("Failed to cancel"))
                                            }
                                    }
                                }
                            } else {
                                null
                            },
                            onSwitchAgent = {
                                val altAgent = hostState.agents.firstOrNull {
                                    it.id != agentId && it.disabled != true && it.uninstalled != true && it.registered != false
                                }
                                if (altAgent != null) {
                                    sessionModel.stageAgentSwitch(altAgent.id)
                                } else {
                                    showSessionInfo = true
                                }
                            },
                            onOpenUsage = { onNavigate(AppRoute.Usage(host.id)) },
                        )
                    }

                    // Bottom interactive tray: RequestDock (including direct bot_work approval per #4795) vs legacy fallback bar vs Archived vs Subagent read-only vs BotWork watch-only bar vs ComposerTray
                    if (openFailure == null) {
                        val botHomeOnline = botHomeState.effectiveLinkVisual() == HostLinkVisual.Online
                        val subagentBar: @Composable () -> Unit = {
                            SubagentPageBar(
                                sessionModel = sessionModel,
                                host = host,
                                isOnline = isOnline,
                                onOpenInfo = { showSessionInfo = true },
                                onOpenParent = parentId?.let { pid ->
                                    { onNavigate(AppRoute.Session(SessionRef(host.id, pid))) }
                                },
                            )
                        }
                        Box(
                            modifier = Modifier.fillMaxWidth(),
                        ) {
                        if (showsRequestDock) {
                            ComposerBottomBackdrop(
                                fadeHeight = 14.dp,
                                surfaceColor = colors.app,
                                applyBottomInsets = true,
                            ) {
                                RequestDock(
                                    requests = directPendingRequests,
                                    pause = dockPause,
                                    onOpenWorkSession = { thid, sid ->
                                        onNavigate(AppRoute.Session(SessionRef(thid ?: host.id, sid)))
                                    },
                                    activeIndex = activeRequestIndex.coerceIn(0, directPendingRequests.lastIndex),
                                    onSelectIndex = { sessionModel.setActiveRequestIndex(it) },
                                    replyInstead = if (isBotWorkSession) false else sessionState.replyInsteadMode,
                                    allowReplyInstead = !isBotWorkSession,
                                    onToggleReplyInstead = {
                                        if (!isBotWorkSession) sessionModel.setReplyInstead(it)
                                    },
                                    onAnswer = { req, decision, payload ->
                                        if (isBotWorkSession && req.isBotWorkHostRestricted) {
                                            val route = resolveBotWorkApprovalRoute(
                                                isBotWorkSession = true,
                                                request = req,
                                                workHostId = host.id,
                                                workSessionId = sessionRef.sessionId,
                                                workRequest = matchingBotWorkRequest,
                                                botHomeHostId = botHomeHostId,
                                                botHomeHostOnline = botHomeOnline,
                                                botMainSessionId = owningBot?.mainSessionId,
                                                directRestrictedByHost = botWorkDirectRestricted,
                                            )
                                            when (route) {
                                                is BotWorkApprovalRoute.Direct -> {
                                                    val targetHost = if (route.targetHostId == botHomeHost.id) botHomeHost else host
                                                    val fallbackHost = route.fallbackHostId?.let { fhid ->
                                                        if (fhid == botHomeHost.id) botHomeHost else app.hostById(fhid)
                                                    }
                                                    host.answers.answerWithFallback(
                                                        trackingSessionId = sessionRef.sessionId,
                                                        targetSessionId = route.targetSessionId,
                                                        targetClient = targetHost.client,
                                                        request = req,
                                                        decision = decision,
                                                        payload = payload,
                                                        fallbackClient = fallbackHost?.client,
                                                        fallbackSessionId = route.fallbackSessionId,
                                                        onRestrictedFailure = {
                                                            botWorkDirectRestricted = true
                                                        },
                                                        onAnswered = {
                                                            if (botHomeHost.id != host.id || route.fallbackSessionId != null) {
                                                                botHomeHost.scheduleRefresh()
                                                            }
                                                        },
                                                    )
                                                }
                                                BotWorkApprovalRoute.FallbackBanner -> {
                                                    botWorkDirectRestricted = true
                                                }
                                            }
                                        } else {
                                            sessionModel.answerRequest(req, decision, payload)
                                        }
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
                                    sessionId = sessionRef.sessionId,
                                    host = host,
                                    selectedDecisionOptionId = { entryId -> decisionSelections[entryId] },
                                    onSelectDecisionOption = { entryId, optId -> decisionSelections[entryId] = optId },
                                    onOpenDecisionCompare = { entry -> comparingDecision = entry },
                                )
                                // Its bar stays under what it asks, with Stop.
                                if (isSubagent && !isArchived) subagentBar()
                            }
                        } else if (isBotWorkSession && botSessionRef != null && botWorkFallbackRequests.isNotEmpty()) {
                            val firstRestricted = botWorkFallbackRequests.first()
                            ComposerBottomBackdrop(
                                fadeHeight = 14.dp,
                                surfaceColor = colors.app,
                                applyBottomInsets = true,
                            ) {
                                cn.sparkon.tutti.ui.bots.BotWorkEscalatedApprovalBar(
                                    sessionId = sessionRef.sessionId,
                                    botRef = botSessionRef,
                                    bot = owningBot,
                                    homeHostId = botHomeHostId,
                                    homeHost = botHomeHost,
                                    canOpenBotMainChat = pairedBotHomeHost != null,
                                    host = host,
                                    pendingTitle = requestHeadline(firstRestricted, hostState.name),
                                    pendingCount = botWorkFallbackRequests.size,
                                    isRunning = sessionState.isRunning,
                                    isOnline = isOnline,
                                    onStop = { sessionModel.stopTurn() },
                                    onNavigate = onNavigate,
                                    onToast = { app.showToast(it) },
                                    applyBottomInsets = false,
                                )
                            }
                        } else if (isArchived) {
                            ComposerBottomBackdrop(
                                fadeHeight = 14.dp,
                                surfaceColor = colors.app,
                                applyBottomInsets = true,
                            ) {
                                ArchivedSessionBottomBar(
                                    connected = isOnline,
                                    onDelete = { showDeleteConfirm = true },
                                    onRestore = { host.unarchiveSession(sessionRef.sessionId) },
                                )
                            }
                        } else if (isSubagent) {
                            ComposerBottomBackdrop(
                                fadeHeight = 14.dp,
                                surfaceColor = colors.app,
                                applyBottomInsets = true,
                            ) {
                                subagentBar()
                            }
                        } else if (isBotWorkSession && botSessionRef != null) {
                            ComposerBottomBackdrop(
                                fadeHeight = 14.dp,
                                surfaceColor = colors.app,
                                applyBottomInsets = true,
                            ) {
                                cn.sparkon.tutti.ui.bots.BotWorkReadOnlyBar(
                                    sessionId = sessionRef.sessionId,
                                    sessionTitle = title,
                                    sourceChatId = matchingBotWorkRequest?.source?.chatId,
                                    botRef = botSessionRef,
                                    bot = owningBot,
                                    homeHostId = botHomeHostId,
                                    homeHost = botHomeHost,
                                    host = host,
                                    isRunning = sessionState.isRunning,
                                    isOnline = isOnline,
                                    executionLevel = botWorkExecutionLevel,
                                    onStop = { sessionModel.stopTurn() },
                                    onNavigate = onNavigate,
                                    onToast = { app.showToast(it) },
                                    applyBottomInsets = false,
                                )
                            }
                        } else {
                            ComposerTray(
                                sessionModel = sessionModel,
                                host = host,
                                onNavigate = onNavigate,
                                onOpenSideChat = { quote ->
                                    sideChatInitialQuote = quote
                                    showSideChat = true
                                },
                                onOpenLink = { url -> handleMarkdownLink(url) },
                                applyBottomInsets = true,
                                topStrip = if (deliveryDock.visible) {
                                    {
                                        PendingDeliveryDock(
                                            deliveries = pendingDeliveries,
                                            pause = deliveryPause,
                                            expanded = deliveryDock.expanded,
                                            activeIndex = deliveryDock.activeIndex,
                                            draft = sessionState.draft,
                                            onToggleExpanded = { deliveryExpanded = it },
                                            onSelectIndex = { idx ->
                                                selectedDeliveryId = pendingDeliveries.getOrNull(idx)?.id
                                            },
                                            onAnswer = { req, decision, payload ->
                                                sessionModel.answerRequest(req, decision, payload)
                                            },
                                            failure = { req -> sessionState.answers.failure(req) },
                                            hostState = hostState,
                                            sessionId = sessionRef.sessionId,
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
    }
    }

    // ========================================================================
    // 各类菜单、面板网格、Worktree、重命名、删除、侧聊、图片预览与外链确认弹窗
    // ========================================================================

    if (showTitleMenu) {
        val isUnread = summary?.isUnread == true
        val isSubSession = (summary?.parentId ?: view?.parentId) != null
        val canPinSession = !isSubSession &&
            !isSubagent &&
            summary?.isBotWork != true &&
            summary?.isBotMain != true
        val sessionPinSpec = buildPinMenuSpec(
            kind = if (summary?.scratch == true) PinTargetKind.SCRATCH_SESSION else PinTargetKind.SESSION,
            isPinned = summary?.isPinned == true,
            rawScope = summary?.pinScope,
            showComputerPlace = showComputerPlace,
            hostSupportsSidebarPins = hostState.supportsSidebarPins,
        )
        SessionTitleMenuSheet(
            title = title,
            summary = summary,
            agentId = agentId,
            sessionId = sessionRef.sessionId,
            isOnline = isOnline,
            isRunning = sessionState.isRunning,
            lastTurnFailed = lastTurnFailed,
            archived = isArchived,
            subSession = isSubSession,
            isSubagent = isSubagent,
            isUnread = isUnread,
            canPin = canPinSession,
            pinSpec = sessionPinSpec,
            hasOutline = outlineEntries.isNotEmpty(),
            hasBranches = branchesResult?.hasBranches == true,
            branchCount = branchesResult?.branchCount ?: 0,
            onQuickSwitch = {
                showTitleMenu = false
                showQuickSwitcher = true
            },
            onOutline = {
                showTitleMenu = false
                showOutlineSheet = true
            },
            onBranches = {
                showTitleMenu = false
                showBranchesSheet = true
            },
            onRename = {
                showTitleMenu = false
                showRenameDialog = true
            },
            onFork = {
                showTitleMenu = false
                forkChoiceTargetEntryId = null
                showForkChoiceSheet = true
            },
            onNewSubSession = if (!isSubagent && (summary?.parentId ?: view?.parentId) == null) {
                {
                    showTitleMenu = false
                    onNavigate(AppRoute.NewSubSession(sessionRef))
                }
            } else {
                null
            },
            onToggleUnread = {
                showTitleMenu = false
                host.markSessionUnread(sessionRef.sessionId, !isUnread)
                if (!isUnread) {
                    app.showToast(KettuStrings.t("Marked as unread"))
                }
            },
            onOpenPullRequest = summary?.pr?.url?.takeIf { it.isNotBlank() }?.let { prUrl ->
                {
                    showTitleMenu = false
                    pendingExternalUrl = prUrl
                }
            },
            onStop = {
                showTitleMenu = false
                sessionModel.stopTurn()
            },
            onRetry = {
                showTitleMenu = false
                sessionModel.retryTurn()
            },
            onExport = {
                showTitleMenu = false
                showExportSheet = true
            },
            onContinueElsewhere = {
                showTitleMenu = false
                showDelegateSheet = true
            },
            onManageWorktree = {
                showTitleMenu = false
                summary?.let { current ->
                    app.worktreeQuestions.askAboutSession(host, current, title) { said ->
                        said?.let { app.showToast(it) }
                        host.scheduleRefresh()
                    }
                }
            },
            onCopySessionId = {
                showTitleMenu = false
                val targetId = SessionIdCopyActions.sessionIdToCopy(
                    sessionId = sessionRef.sessionId,
                    view = sessionState.sessionView,
                    summary = summary,
                )
                if (targetId != null) {
                    clipboard.setText(AnnotatedString(targetId))
                    app.showToast(KettuStrings.t("Session ID copied"))
                }
            },
            onCopyResumeCommand = {
                showTitleMenu = false
                val resumeCmd = buildCliResumeCommand(agentId, summary?.acpSessionId ?: sessionRef.sessionId)
                clipboard.setText(AnnotatedString(resumeCmd))
                app.showToast(KettuStrings.t("Resume command copied"))
            },
            onFind = {
                showTitleMenu = false
                sessionModel.toggleFind(true)
            },
            onOpenSideChat = {
                showTitleMenu = false
                sideChatInitialQuote = null
                showSideChat = true
            },
            onSessionInfo = {
                showTitleMenu = false
                showSessionInfo = true
            },
            onOpenPinPlaces = {
                showTitleMenu = false
                val placesSpec = when (sessionPinSpec) {
                    is PinMenuSpec.Places -> sessionPinSpec
                    is PinMenuSpec.PlainToggle -> PinMenuSpec.Places(
                        options = listOf(
                            PinPlaceOption(
                                place = sessionPinSpec.targetPlace,
                                selected = sessionPinSpec.isPinned,
                                enabled = true,
                            ),
                        ),
                        showUnpin = sessionPinSpec.isPinned,
                        currentPlace = if (sessionPinSpec.isPinned) sessionPinSpec.targetPlace else null,
                    )
                }
                pinSheetRequest = PinSheetRequest(
                    title = title,
                    hostName = hostState.name,
                    spec = placesSpec,
                    onPickPlace = { place ->
                        PinActionRunner.pinSession(
                            app = app,
                            host = host,
                            sessionId = sessionRef.sessionId,
                            place = place,
                            showComputerPlace = showComputerPlace,
                            alwaysShowToast = true,
                        )
                    },
                    onUnpin = {
                        PinActionRunner.pinSession(
                            app = app,
                            host = host,
                            sessionId = sessionRef.sessionId,
                            place = null,
                            showComputerPlace = showComputerPlace,
                            alwaysShowToast = true,
                        )
                    },
                )
            },
            onPinDirect = { place ->
                showTitleMenu = false
                PinActionRunner.pinSession(
                    app = app,
                    host = host,
                    sessionId = sessionRef.sessionId,
                    place = place,
                    showComputerPlace = showComputerPlace,
                    alwaysShowToast = true,
                )
            },
            onToggleArchive = {
                showTitleMenu = false
                if (isArchived) {
                    host.unarchiveSession(sessionRef.sessionId)
                } else {
                    host.archiveSession(sessionRef.sessionId)
                    onBack()
                }
            },
            onDetachFromBot = if (summary?.isBotWork == true) {
                {
                    showTitleMenu = false
                    host.detachBotSession(sessionRef.sessionId) {
                        app.showToast(KettuStrings.t("Detached to normal session"))
                    }
                }
            } else {
                null
            },
            onDelete = {
                showTitleMenu = false
                showDeleteConfirm = true
            },
            onDismiss = { showTitleMenu = false },
        )
    }

    if (showQuickSwitcher) {
        QuickSessionAndDeviceSwitcherSheet(
            app = app,
            currentSessionRef = sessionRef,
            onSelectSession = { targetRef ->
                if (targetRef != sessionRef) {
                    onNavigate(AppRoute.Session(targetRef))
                }
            },
            onDismiss = { showQuickSwitcher = false },
            onNavigate = onNavigate,
        )
    }

    pinSheetRequest?.let { request ->
        PinPlacesBottomSheet(
            request = request,
            onDismiss = { pinSheetRequest = null },
        )
    }

    if (showOutlineSheet) {
        SessionOutlineSheet(
            entries = outlineEntries,
            onSelect = { target ->
                val idx = findTimelineIndexForEntry(target.entryId)
                if (idx >= 0) {
                    jumpToTimelineIndex(idx)
                } else if (sessionState.hasOlder) {
                    loadOlder()
                    app.showToast(KettuStrings.t("Loading earlier messages…"))
                }
            },
            onCopied = { app.showToast(KettuStrings.t("Copied")) },
            onDismiss = { showOutlineSheet = false },
        )
    }

    if (showBranchesSheet) {
        SessionBranchesSheet(
            host = host,
            sessionId = sessionRef.sessionId,
            isRunning = sessionState.isRunning,
            isOnline = isOnline,
            initialResult = branchesResult,
            onSwitched = {
                sessionModel.reloadSnapshot(preserveHistory = false)
                app.showToast(KettuStrings.t("Switched branch"))
            },
            onDismiss = { showBranchesSheet = false },
        )
    }

    if (showExportSheet) {
        SessionExportSheet(
            sessionId = sessionRef.sessionId,
            title = title,
            hostName = hostState.name,
            agentId = agentId,
            agentName = currentAgent?.name ?: agentId,
            entries = sessionState.entries,
            onToast = { app.showToast(it) },
            onDismiss = { showExportSheet = false },
        )
    }

    if (showDelegateSheet) {
        SessionDelegateSheet(
            app = app,
            originHost = host,
            sessionId = sessionRef.sessionId,
            summary = summary,
            sessionView = view,
            entries = sessionState.entries,
            onOpened = { targetRef -> onNavigate(AppRoute.Session(targetRef)) },
            onDismiss = { showDelegateSheet = false },
        )
    }

    if (showForkChoiceSheet) {
        val projectDisplay = if (isScratch) {
            KettuStrings.t("No project")
        } else {
            resolvedProject?.name ?: projectFolder.trimEnd('/', '\\').substringAfterLast('/').ifBlank { KettuStrings.t("this project") }
        }
        ForkChoiceSheet(
            host = host,
            sessionId = sessionRef.sessionId,
            entryId = forkChoiceTargetEntryId,
            projectName = projectDisplay,
            hostName = hostState.name,
            isOnline = isOnline,
            onForked = { forkedId -> onNavigate(AppRoute.Session(SessionRef(host.id, forkedId))) },
            onDismiss = {
                showForkChoiceSheet = false
                forkChoiceTargetEntryId = null
            },
        )
    }

    if (showViewersSheet) {
        SessionViewersSheet(
            viewers = sessionViewers,
            fallbackNames = elsewhereNames,
            onDismiss = { showViewersSheet = false },
        )
    }

    val compareEntry = comparingDecision
    if (compareEntry != null) {
        val selectedId = decisionSelections[compareEntry.id] ?: compareEntry.defaultOptionId.orEmpty()
        DecisionCompareSheet(
            entry = compareEntry,
            sessionId = sessionRef.sessionId,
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

    if (showPanelsSheet) {
        SessionPanelsGridSheet(
            subSessionCount = subSessionCount,
            pendingRequestCount = pendingRequests.size,
            browserTabCount = hostState.browserTabsBySession[sessionRef.sessionId]?.size ?: 0,
            onSelect = { kind ->
                showPanelsSheet = false
                onNavigate(AppRoute.SessionPanel(sessionRef, kind))
            },
            onDismiss = { showPanelsSheet = false },
        )
    }

    if (showRenameDialog) {
        RenameSessionDialog(
            currentTitle = summary?.title.orEmpty(),
            onConfirm = { next ->
                host.renameSession(sessionRef.sessionId, next)
                showRenameDialog = false
            },
            onDismiss = { showRenameDialog = false },
        )
    }

    val editFacts = pendingEditFacts
    if (editFacts != null) {
        EditFromHereDialog(
            facts = editFacts,
            cacheExpiry = knownPromptCacheExpiry(view, currentAgent?.account)
                ?.onPhoneClock(hostState.clockOffsetMs),
            onDismiss = { pendingEditFacts = null },
            onConfirm = {
                pendingEditFacts = null
                sessionModel.editFromMessage(editFacts.entryId)
            },
        )
    }

    if (showDeleteConfirm) {
        AlertDialog(
            onDismissRequest = { showDeleteConfirm = false },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Delete session?"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Text(
                    text = KettuStrings.t("This permanently deletes the session history on this computer."),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        showDeleteConfirm = false
                        host.deleteSession(sessionRef.sessionId)
                        onBack()
                    },
                ) {
                    Text(KettuStrings.t("Delete"), color = colors.dangerStrong)
                }
            },
            dismissButton = {
                TextButton(onClick = { showDeleteConfirm = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
        )
    }

    if (showSessionInfo && isSubagent) {
        SubagentInfoSheet(sessionModel = sessionModel, host = host, onDismiss = { showSessionInfo = false })
    } else if (showSessionInfo) {
        SessionInfoSheet(
            sessionModel = sessionModel,
            host = host,
            onNavigate = onNavigate,
            onDismiss = { showSessionInfo = false },
        )
    }

    val logContent = worktreeLogText
    if (logContent != null) {
        AlertDialog(
            onDismissRequest = { worktreeLogText = null },
            containerColor = colors.card,
            title = { Text(KettuStrings.t("Worktree setup log"), style = KettuType.navTitle, color = colors.ink) },
            text = {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = 340.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.codeBlock)
                        .verticalScroll(rememberScrollState())
                        .padding(10.dp),
                ) {
                    SelectionContainer {
                        Text(text = logContent, style = KettuType.code, color = colors.threadInk)
                    }
                }
            },
            confirmButton = {
                TextButton(onClick = { worktreeLogText = null }) {
                    Text(KettuStrings.t("Close"), color = colors.control)
                }
            },
        )
    }

    if (showSideChat) {
        val threadRefs = LocalThreadRefs.current
        val sideChatRefs = remember(threadRefs) {
            threadRefs?.opening {
                showSideChat = false
                sideChatInitialQuote = null
            }
        }
        CompositionLocalProvider(LocalThreadRefs provides sideChatRefs) {
            val sideDefaultMediaProject = sessionProjectRoots.firstOrNull() ?: projectFolder
            SideChatSheet(
                sessionModel = sessionModel,
                host = host,
                sessionId = sessionRef.sessionId,
                sideChat = sessionState.sideChat,
                initialQuote = sideChatInitialQuote,
                projectPath = sideDefaultMediaProject,
                projectRoots = sessionProjectRoots,
                isOnline = isOnline,
                onLinkClick = { url -> handleMarkdownLink(url, closeSideChat = true) },
                onOpenImage = { picked, preloadedBytes ->
                    viewingImages = buildSideChatViewerGallery(
                        entries = sessionModel.state.value.sideChat?.entries.orEmpty(),
                        picked = picked,
                        preloadedFullBytes = preloadedBytes,
                        loadBytes = { item ->
                            loadConversationImageBytes(
                                host = host,
                                sessionId = sessionRef.sessionId,
                                image = item,
                                projectPath = sideDefaultMediaProject,
                                projectRoots = sessionProjectRoots,
                            )
                        },
                    )
                },
                onDismiss = {
                    showSideChat = false
                    sideChatInitialQuote = null
                },
            )
        }
    }

    val gallery = viewingImages
    if (gallery != null) {
        ImageViewerDialog(
            images = gallery.first,
            startIndex = gallery.second,
            title = KettuStrings.t("Image"),
            onShare = { bytes, mimeType -> scope.launch { shareImage(context, bytes, mimeType) } },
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

    problemReportController.EditSheetHost()

    val extUrl = pendingExternalUrl
    if (extUrl != null) {
        LinkConfirmationDialog(
            url = extUrl,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(extUrl)))
                }.onFailure {
                    app.showToast(KettuStrings.t("Cannot open link"))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

// ============================================================================
// Top utility strips: SessionFindBar / StatusStripBanner
// ============================================================================

@Composable
private fun SessionFindBar(
    query: String,
    matchIndex: Int,
    matchCount: Int,
    searching: Boolean,
    onQueryChange: (String) -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth().background(colors.subtle)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
            Box(modifier = Modifier.weight(1f)) {
                if (query.isEmpty()) {
                    Text(KettuStrings.t("Find in session…"), style = KettuType.body.copy(fontSize = 15.sp), color = colors.faint)
                }
                BasicTextField(
                    value = query,
                    onValueChange = onQueryChange,
                    singleLine = true,
                    textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
                    cursorBrush = SolidColor(colors.control),
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (query.isNotBlank()) {
                Text(
                    text = when {
                        searching -> "…"
                        matchCount == 0 -> "0/0"
                        else -> "${matchIndex + 1}/$matchCount"
                    },
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            KettuIconView(
                icon = KettuIcon.ChevronUp,
                size = 16.dp,
                tint = if (matchCount > 0) colors.ink else colors.disabled,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = matchCount > 0, onClick = onPrev)
                    .padding(4.dp),
            )
            KettuIconView(
                icon = KettuIcon.ChevronDown,
                size = 16.dp,
                tint = if (matchCount > 0) colors.ink else colors.disabled,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(enabled = matchCount > 0, onClick = onNext)
                    .padding(4.dp),
            )
            KettuIconView(
                icon = KettuIcon.Close,
                size = 16.dp,
                tint = colors.ink2,
                modifier = Modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClose)
                    .padding(4.dp),
            )
        }
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)
    }
}

@Composable
private fun StatusStripBanner(
    icon: KettuIcon,
    message: String,
    bg: Color,
    fg: Color,
    leading: (@Composable () -> Unit)? = null,
    actionLabel: String? = null,
    onAction: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    Column(modifier = Modifier.fillMaxWidth().background(bg)) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (leading != null) {
                leading()
            } else {
                KettuIconView(icon = icon, size = 14.dp, tint = fg)
            }
            SelectionContainer(modifier = Modifier.weight(1f)) {
                Text(
                    text = message,
                    style = KettuType.facts,
                    color = fg,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            if (actionLabel != null && onAction != null) {
                Text(
                    text = actionLabel,
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onAction)
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                )
            }
        }
        HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)
    }
}

@Composable
private fun EmptySessionPlaceholder(
    agentId: String,
    agentName: String,
    projectFolder: String,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxSize()
            .padding(32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            AgentMark(agentId = agentId, size = 40.dp)
            Text(
                text = agentName,
                style = KettuType.navTitle,
                color = colors.ink,
            )
            if (projectFolder.isNotBlank()) {
                Text(
                    text = projectFolder,
                    style = KettuType.code.copy(fontSize = 12.sp),
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/** A session whose thread could not be read, with none kept on this phone: why, and Try again. */
@Composable
private fun SessionOpenFailure(message: String, onRetry: () -> Unit) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxSize()
            .padding(32.dp),
        contentAlignment = Alignment.Center,
    ) {
        Column(
            horizontalAlignment = Alignment.CenterHorizontally,
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Alert, size = 32.dp, tint = colors.faint)
            SelectionContainer {
                Column(
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(text = KettuStrings.t("Can't open this session"), style = KettuType.navTitle, color = colors.ink)
                    Text(text = message, style = KettuType.facts, color = colors.ink3, textAlign = TextAlign.Center)
                }
            }
            Spacer(Modifier.height(4.dp))
            KettuButton(text = KettuStrings.t("Try again"), onClick = onRetry)
        }
    }
}

// ============================================================================
// 右侧消息大纲快速滚动条（支持竖向拖动轻震 + 浮显大纲预览气泡 + 松手平滑定位）
// ============================================================================

@Composable
private fun MessageOutlineScrubber(
    entries: List<OutlineEntry>,
    scrolling: Boolean,
    pinned: Boolean,
    onJumpToEntry: (OutlineEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val density = LocalDensity.current

    var trackHeightPx by remember { mutableIntStateOf(1) }
    var dragging by remember { mutableStateOf(false) }
    var activeIndex by remember { mutableIntStateOf(-1) }
    var shownIndex by remember { mutableIntStateOf(0) }
    var shownEntry by remember { mutableStateOf<OutlineEntry?>(null) }
    var pointerY by remember { mutableIntStateOf(0) }
    var shown by remember { mutableStateOf(false) }

    // 对齐 iOS OutlineScrubber：仅在滑动、搜索或拖动刻度时显现，停止滚动 1.2s 后自动淡出，避免静止阅读时右侧一排杂线
    LaunchedEffect(scrolling, pinned, dragging) {
        if (scrolling || pinned || dragging) {
            shown = true
        } else {
            delay(1200L)
            shown = false
        }
    }
    val visible = shown || pinned || dragging
    val trackAlpha by animateFloatAsState(
        targetValue = if (visible) 1f else 0f,
        animationSpec = tween(durationMillis = if (visible) 120 else 360),
        label = "outline_scrubber_alpha",
    )
    val currentEntries by rememberUpdatedState(entries)
    val currentOnJump by rememberUpdatedState(onJumpToEntry)

    fun indexForY(y: Float): Int {
        val list = currentEntries
        if (list.isEmpty() || trackHeightPx <= 0) return -1
        val fraction = (y / trackHeightPx.toFloat()).coerceIn(0f, 1f)
        return (fraction * (list.size - 1)).roundToInt().coerceIn(0, list.lastIndex)
    }

    Box(modifier = modifier) {
        // Outline preview bubble beside the scrubber with hairline rim, tabular count, and spring entrance
        val activeEntry = entries.getOrNull(activeIndex)
        if (dragging && activeEntry != null) {
            shownIndex = activeIndex
            shownEntry = activeEntry
        }
        val bubbleY = (pointerY - with(density) { 26.dp.roundToPx() })
            .coerceIn(0, (trackHeightPx - with(density) { 52.dp.roundToPx() }).coerceAtLeast(0))
        val bubbleShape = RoundedCornerShape(12.dp)
        AnimatedVisibility(
            visible = dragging && activeEntry != null,
            enter = fadeIn(tween(110)) + scaleIn(
                initialScale = 0.88f,
                transformOrigin = TransformOrigin(1f, 0.5f),
                animationSpec = spring(dampingRatio = 0.78f, stiffness = 580f),
            ),
            exit = fadeOut(tween(110)) + scaleOut(
                targetScale = 0.92f,
                transformOrigin = TransformOrigin(1f, 0.5f),
            ),
            modifier = Modifier
                .align(Alignment.TopEnd)
                .padding(end = 26.dp)
                .offset { IntOffset(0, bubbleY) },
        ) {
            shownEntry?.let { preview ->
                Surface(
                    shape = bubbleShape,
                    color = colors.toast,
                    shadowElevation = 0.dp,
                    border = BorderStroke(0.5.dp, colors.toastInk.copy(alpha = 0.14f)),
                    modifier = Modifier
                        .kettuShadow(
                            elevation = 6.dp,
                            shape = bubbleShape,
                            ambientAlphaLight = 0.08f,
                            spotAlphaLight = 0.16f,
                            ambientAlphaDark = 0.34f,
                            spotAlphaDark = 0.56f,
                        )
                        .widthIn(min = 120.dp, max = 230.dp),
                ) {
                    Column(
                        modifier = Modifier.padding(horizontal = 11.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(2.dp),
                    ) {
                        Text(
                            text = "${shownIndex + 1} / ${entries.size}",
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                            color = colors.fox,
                        )
                        Text(
                            text = preview.title?.takeIf { it.isNotBlank() } ?: preview.text,
                            style = KettuType.facts,
                            color = colors.toastInk,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }
        }

        // 右边缘可拖动的刻度轨道：隐藏态彻底不挂载 pointerInput，避免拦截下方更多按钮/外链箭头/Undo 点击；
        // 拖动期间读取 rememberUpdatedState，并在 finally 复位拖动状态，防止流式新消息打断手势导致气泡卡死。
        val interactiveModifier = if (visible) {
            Modifier
                .pointerInput(Unit) {
                    detectTapGestures { offset ->
                        val idx = indexForY(offset.y)
                        val target = currentEntries.getOrNull(idx)
                        if (target != null) {
                            haptics.segmentTick()
                            currentOnJump(target)
                        }
                    }
                }
                .pointerInput(Unit) {
                    try {
                        detectVerticalDragGestures(
                            onDragStart = { offset ->
                                dragging = true
                                pointerY = offset.y.roundToInt()
                                val idx = indexForY(offset.y)
                                if (idx != activeIndex && idx >= 0) {
                                    activeIndex = idx
                                    haptics.segmentFrequentTick()
                                }
                            },
                            onVerticalDrag = { change, _ ->
                                change.consume()
                                val y = change.position.y
                                pointerY = y.roundToInt()
                                val idx = indexForY(y)
                                if (idx != activeIndex && idx >= 0) {
                                    activeIndex = idx
                                    haptics.segmentFrequentTick()
                                }
                            },
                            onDragEnd = {
                                val chosen = currentEntries.getOrNull(activeIndex)
                                dragging = false
                                activeIndex = -1
                                if (chosen != null) currentOnJump(chosen)
                            },
                            onDragCancel = {
                                dragging = false
                                activeIndex = -1
                            },
                        )
                    } finally {
                        dragging = false
                        activeIndex = -1
                    }
                }
        } else {
            Modifier
        }

        Column(
            modifier = Modifier
                .align(Alignment.CenterEnd)
                .fillMaxHeight()
                .width(24.dp)
                .alpha(trackAlpha)
                .onSizeChanged { trackHeightPx = it.height.coerceAtLeast(1) }
                .then(interactiveModifier)
                .padding(end = 5.dp, top = 12.dp, bottom = 12.dp),
            horizontalAlignment = Alignment.End,
            verticalArrangement = Arrangement.SpaceEvenly,
        ) {
            val shownCount = entries.size.coerceAtMost(28)
            for (i in 0 until shownCount) {
                val mappedIdx = if (shownCount == 1) 0 else (i * (entries.size - 1)) / (shownCount - 1)
                val isHighlighted = dragging && mappedIdx == activeIndex
                Box(
                    modifier = Modifier
                        .width(if (isHighlighted) 14.dp else 7.dp)
                        .height(if (isHighlighted) 3.dp else 2.dp)
                        .clip(CircleShape)
                        .background(if (isHighlighted) colors.control else colors.lineStrong),
                )
            }
        }
    }
}

// ============================================================================
// 标题操作菜单 Sheet / 面板网格 Sheet / Worktree 检视与移除 Sheet / 重命名弹窗
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SessionTitleMenuSheet(
    title: String,
    summary: SessionSummary?,
    agentId: String,
    sessionId: String,
    isOnline: Boolean,
    isRunning: Boolean,
    lastTurnFailed: Boolean,
    archived: Boolean,
    subSession: Boolean,
    isSubagent: Boolean,
    isUnread: Boolean,
    canPin: Boolean,
    pinSpec: PinMenuSpec,
    hasOutline: Boolean,
    hasBranches: Boolean,
    branchCount: Int,
    onQuickSwitch: (() -> Unit)? = null,
    onOutline: () -> Unit,
    onBranches: () -> Unit,
    onRename: () -> Unit,
    onFork: () -> Unit,
    onNewSubSession: (() -> Unit)?,
    onToggleUnread: () -> Unit,
    onOpenPullRequest: (() -> Unit)?,
    onStop: () -> Unit,
    onRetry: () -> Unit,
    onExport: () -> Unit,
    onContinueElsewhere: () -> Unit,
    onManageWorktree: () -> Unit,
    onCopySessionId: () -> Unit,
    onCopyResumeCommand: () -> Unit,
    onFind: () -> Unit,
    onOpenSideChat: () -> Unit,
    onSessionInfo: () -> Unit,
    onOpenPinPlaces: () -> Unit,
    onPinDirect: (PinPlace?) -> Unit,
    onToggleArchive: () -> Unit,
    onDetachFromBot: (() -> Unit)? = null,
    onDelete: () -> Unit,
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
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 14.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                AgentMark(agentId = agentId, size = 24.dp)
                Column(modifier = Modifier.weight(1f)) {
                    Text(title, style = KettuType.navTitle, color = colors.ink, maxLines = 1, overflow = TextOverflow.Ellipsis)
                    Text(sessionId.take(16), style = KettuType.code.copy(fontSize = 11.5.sp), color = colors.faint)
                }
            }
            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 4.dp))

            // Group 1: Navigation & reading
            if (onQuickSwitch != null) {
                MenuSheetRow(
                    icon = KettuIcon.Layers,
                    label = if (KettuStrings.isChinese()) "快速切换设备与会话" else "Switch device or session",
                    onClick = onQuickSwitch,
                )
            }
            if (hasOutline) {
                MenuSheetRow(KettuIcon.Outline, KettuStrings.t("Outline"), onClick = onOutline)
            }
            if (hasBranches) {
                MenuSheetRow(
                    icon = KettuIcon.Branch,
                    label = if (branchCount > 0) {
                        KettuStrings.tf("Branches (%lld)", branchCount)
                    } else {
                        KettuStrings.t("Branches")
                    },
                    enabled = isOnline,
                    onClick = onBranches,
                )
            }
            MenuSheetRow(KettuIcon.Search, KettuStrings.t("Find in session"), onClick = onFind)
            MenuSheetRow(KettuIcon.SideChat, KettuStrings.t("Open side chat"), onClick = onOpenSideChat)
            MenuSheetRow(KettuIcon.Info, KettuStrings.t("Context & session info"), onClick = onSessionInfo)

            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 4.dp))

            // Group 2: Session lifecycle & actions
            if (isRunning) {
                MenuSheetRow(KettuIcon.Stop, KettuStrings.t("Stop"), tint = colors.dangerStrong, enabled = isOnline, onClick = onStop)
            } else if (lastTurnFailed) {
                MenuSheetRow(KettuIcon.Refresh, KettuStrings.t("Retry"), enabled = isOnline, onClick = onRetry)
            }
            MenuSheetRow(KettuIcon.Rename, KettuStrings.t("Rename session"), enabled = isOnline, onClick = onRename)
            if (canPin) {
                when (pinSpec) {
                    is PinMenuSpec.PlainToggle -> {
                        MenuSheetRow(
                            icon = if (pinSpec.isPinned) KettuIcon.Unpin else KettuIcon.Pin,
                            label = if (pinSpec.isPinned) KettuStrings.t("Unpin") else KettuStrings.t("Pin"),
                            enabled = isOnline,
                            onClick = { onPinDirect(if (pinSpec.isPinned) null else pinSpec.targetPlace) },
                        )
                    }
                    is PinMenuSpec.Places -> {
                        MenuSheetRow(
                            icon = KettuIcon.Pin,
                            label = KettuStrings.t("Pin"),
                            enabled = isOnline,
                            trailingIcon = KettuIcon.ChevronRight,
                            onClick = onOpenPinPlaces,
                        )
                    }
                }
            }
            MenuSheetRow(
                icon = if (isUnread) KettuIcon.MailOpen else KettuIcon.Mail,
                label = if (isUnread) KettuStrings.t("Mark as read") else KettuStrings.t("Mark as unread"),
                enabled = isOnline,
                onClick = onToggleUnread,
            )
            if (!isSubagent) {
                MenuSheetRow(KettuIcon.GitFork, KettuStrings.t("Fork session"), enabled = isOnline, onClick = onFork)
            }
            if (onNewSubSession != null) {
                MenuSheetRow(KettuIcon.Subsession, KettuStrings.t("New sub-session"), enabled = isOnline, onClick = onNewSubSession)
            }
            if (onOpenPullRequest != null) {
                val prNum = summary?.pr?.number
                MenuSheetRow(
                    icon = KettuIcon.Pr,
                    label = if (prNum != null) KettuStrings.tf("Pull request #%lld", prNum) else KettuStrings.t("Pull request"),
                    onClick = onOpenPullRequest,
                )
            }

            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 4.dp))

            // Group 3: Export, continue elsewhere, CLI & worktree
            MenuSheetRow(KettuIcon.Share, KettuStrings.t("Export conversation…"), onClick = onExport)
            MenuSheetRow(KettuIcon.Swap, KettuStrings.t("Continue on another computer…"), onClick = onContinueElsewhere)
            MenuSheetRow(KettuIcon.Terminal, KettuStrings.t("Copy CLI resume command"), onClick = onCopyResumeCommand)
            MenuSheetRow(KettuIcon.Copy, KettuStrings.t("Copy session ID"), onClick = onCopySessionId)
            if (summary?.worktree != null) {
                MenuSheetRow(
                    icon = KettuIcon.Branch,
                    label = KettuStrings.tf("Remove worktree · %@", summary.worktree!!.branch),
                    enabled = isOnline,
                    onClick = onManageWorktree,
                )
            }
            if (onDetachFromBot != null) {
                MenuSheetRow(
                    icon = KettuIcon.Unlink,
                    label = KettuStrings.t("Detach to session"),
                    enabled = isOnline,
                    onClick = onDetachFromBot,
                )
            }

            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp, modifier = Modifier.padding(vertical = 4.dp))

            if (!subSession || archived) {
                MenuSheetRow(
                    icon = KettuIcon.Archive,
                    label = if (archived) KettuStrings.t("Unarchive session") else KettuStrings.t("Archive session"),
                    enabled = isOnline,
                    onClick = onToggleArchive,
                )
            }
            MenuSheetRow(
                icon = KettuIcon.Trash,
                label = KettuStrings.t("Delete session"),
                tint = colors.dangerStrong,
                enabled = isOnline,
                onClick = onDelete,
            )
        }
    }
}

@Composable
private fun MenuSheetRow(
    icon: KettuIcon,
    label: String,
    tint: Color = Palette.colors.ink,
    enabled: Boolean = true,
    trailingIcon: KettuIcon? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 18.dp,
            tint = if (enabled) (if (tint == colors.ink) colors.iconInk else tint) else colors.disabled,
        )
        Text(
            text = label,
            style = KettuType.body,
            color = if (enabled) tint else colors.disabled,
            modifier = Modifier.weight(1f),
        )
        if (trailingIcon != null) {
            KettuIconView(
                icon = trailingIcon,
                size = 14.dp,
                tint = if (enabled) colors.faint else colors.disabled,
            )
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SessionPanelsGridSheet(
    subSessionCount: Int,
    pendingRequestCount: Int,
    browserTabCount: Int = 0,
    onSelect: (SessionPanelKind) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    data class PanelTile(val kind: SessionPanelKind, val icon: KettuIcon, val label: String, val badge: Int = 0)
    val tiles = listOf(
        PanelTile(SessionPanelKind.Files, KettuIcon.Folder, KettuStrings.t("Files")),
        PanelTile(SessionPanelKind.Changes, KettuIcon.GitCompare, KettuStrings.t("Changes")),
        PanelTile(SessionPanelKind.Terminal, KettuIcon.Terminal, KettuStrings.t("Terminal"), browserTabCount),
        PanelTile(SessionPanelKind.Devices, KettuIcon.Devices, KettuStrings.t("Devices")),
        PanelTile(SessionPanelKind.Board, KettuIcon.Board, KettuStrings.t("Board")),
        PanelTile(SessionPanelKind.SubSessions, KettuIcon.Subsession, KettuStrings.t("Sub-sessions"), subSessionCount),
        PanelTile(SessionPanelKind.Requests, KettuIcon.List, KettuStrings.t("Requests"), pendingRequestCount),
        PanelTile(SessionPanelKind.Artifacts, KettuIcon.Artifacts, KettuStrings.t("Artifacts")),
    )

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.raised,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp)
                .padding(bottom = 26.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Text(KettuStrings.t("Session panels"), style = KettuType.navTitle, color = colors.ink)
            tiles.chunked(4).forEach { row ->
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    row.forEach { tile ->
                        Column(
                            modifier = Modifier
                                .weight(1f)
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.subtle)
                                .clickable { onSelect(tile.kind) }
                                .padding(vertical = 12.dp, horizontal = 4.dp),
                            horizontalAlignment = Alignment.CenterHorizontally,
                            verticalArrangement = Arrangement.spacedBy(6.dp),
                        ) {
                            Box {
                                KettuIconView(icon = tile.icon, size = 22.dp, tint = colors.ink)
                                if (tile.badge > 0) {
                                    AttentionCountBadge(
                                        count = tile.badge,
                                        modifier = Modifier.align(Alignment.TopEnd).offset(x = 10.dp, y = (-6).dp),
                                    )
                                }
                            }
                            Text(
                                text = tile.label,
                                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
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

@Composable
private fun RenameSessionDialog(
    currentTitle: String,
    onConfirm: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var value by remember { mutableStateOf(currentTitle) }
    AlertDialog(
        onDismissRequest = onDismiss,
        containerColor = colors.card,
        title = { Text(KettuStrings.t("Rename session"), style = KettuType.navTitle, color = colors.ink) },
        text = {
            KettuDialogTextField(
                value = value,
                onValueChange = { value = it },
                placeholder = KettuStrings.t("Leave empty for automatic title"),
                singleLine = true,
            )
        },
        confirmButton = {
            TextButton(onClick = { onConfirm(value.trim()) }) {
                Text(KettuStrings.t("Save"), color = colors.control)
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(KettuStrings.t("Cancel"), color = colors.ink2)
            }
        },
    )
}

// ============================================================================
// 侧聊（Side Chat / `/btw`）半屏弹窗
// ============================================================================

private data class SideChatScrollSnapshot(
    val hasEntries: Boolean,
    val value: Int,
    val maxValue: Int,
    val scrolling: Boolean,
    val followBottom: Boolean,
)

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun SideChatSheet(
    sessionModel: SessionModel,
    host: HostModel,
    sessionId: String,
    sideChat: SideChatView?,
    initialQuote: String?,
    projectPath: String,
    projectRoots: List<String>,
    isOnline: Boolean,
    onLinkClick: (String) -> Unit,
    onOpenImage: (ConversationImage, ByteArray?) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true)
    val latestOnOpenImage by rememberUpdatedState(onOpenImage)
    val galleryMedia = remember(host.id, sessionId, projectPath, projectRoots, isOnline) {
        createSessionGalleryMedia(
            host = host,
            sessionId = sessionId,
            projectPath = projectPath,
            projectRoots = projectRoots,
            isOnline = isOnline,
            onOpenImage = { image, preloadedBytes -> latestOnOpenImage(image, preloadedBytes) },
        )
    }

    var agents by remember(sessionId) { mutableStateOf<List<SideChatAgent>>(emptyList()) }
    var selectedAgentId by remember(sessionId) { mutableStateOf(sideChat?.answerAgent) }
    var quoteText by remember(initialQuote) { mutableStateOf(initialQuote) }
    var inputText by remember { mutableStateOf("") }

    LaunchedEffect(sessionId, host.isOnline) {
        if (host.isOnline) {
            runCatching { host.client.sideAgents(sessionId) }
                .onSuccess { list ->
                    agents = list
                    if (selectedAgentId == null) selectedAgentId = sideChat?.answerAgent ?: list.firstOrNull()?.agentId
                }
        }
    }

    val entries = sideChat?.entries.orEmpty()
    val currentEntries by rememberUpdatedState(entries)
    val answering = entries.any { it.status == SideChatEntry.Status.ANSWERING }
    val scrollState = rememberScrollState()
    val readerScroll = remember(sessionId) { ReaderScroll() }
    var followBottom by remember(sessionId) { mutableStateOf(true) }
    val followSlopPx = with(LocalDensity.current) { 56.dp.toPx() }

    LaunchedEffect(sessionId, scrollState) {
        snapshotFlow {
            SideChatScrollSnapshot(
                hasEntries = currentEntries.isNotEmpty(),
                value = scrollState.value,
                maxValue = scrollState.maxValue,
                scrolling = scrollState.isScrollInProgress,
                followBottom = followBottom,
            )
        }.collect { snap ->
            val action = resolveSideChatScrollAction(
                followBottom = snap.followBottom,
                hasEntries = snap.hasEntries,
                userScroll = readerScroll.take(),
                isScrollInProgress = snap.scrolling,
                scrollValuePx = snap.value,
                maxValuePx = snap.maxValue,
                followSlopPx = followSlopPx,
            )
            followBottom = action.nextFollowBottom
            if (action.scrollToBottom) {
                scrollState.scrollTo(snap.maxValue)
            }
        }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = sheetState,
        containerColor = colors.card,
        shape = RoundedCornerShape(topStart = 22.dp, topEnd = 22.dp),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 340.dp, max = 600.dp)
                .imePadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 18.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // 顶部栏：标题 + 清空/停止按钮
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.SideChat, size = 18.dp, tint = colors.control)
                Text(
                    text = KettuStrings.t("Side chat"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                if (answering) {
                    KettuButton(
                        text = KettuStrings.t("Stop"),
                        onClick = { sessionModel.stopSideChat() },
                        style = KettuButtonStyle.Danger,
                        icon = KettuIcon.Stop,
                        compact = true,
                    )
                } else if (entries.isNotEmpty()) {
                    Text(
                        text = KettuStrings.t("Clear"),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink3,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { sessionModel.clearSideChat() }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }

            // 侧聊 Agent 选择条
            if (agents.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    agents.forEach { agent ->
                        val picked = selectedAgentId == agent.agentId
                        Row(
                            modifier = Modifier
                                .clip(RoundedCornerShape(999.dp))
                                .background(if (picked) colors.primaryBg else colors.subtle)
                                .border(
                                    0.6.dp,
                                    if (picked) colors.control else colors.line,
                                    RoundedCornerShape(999.dp),
                                )
                                .clickable { selectedAgentId = agent.agentId }
                                .padding(horizontal = 9.dp, vertical = 5.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(5.dp),
                        ) {
                            AgentMark(agentId = agent.agentId, size = 13.dp)
                            Text(
                                text = agent.name,
                                style = KettuType.tag.copy(fontWeight = if (picked) FontWeight.SemiBold else FontWeight.Normal),
                                color = if (picked) colors.primaryInk else colors.ink2,
                            )
                        }
                    }
                }
            }

            HorizontalDivider(color = colors.lineSubtle, thickness = 0.5.dp)

            // 多轮侧聊问答列表
            Column(
                modifier = Modifier
                    .weight(1f)
                    .fillMaxWidth()
                    .nestedScroll(readerScroll)
                    .verticalScroll(scrollState),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                if (entries.isEmpty()) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(vertical = 32.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = KettuStrings.t("Ask a quick /btw question without changing the main thread"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                } else {
                    entries.forEach { item ->
                        SideChatTurnCard(
                            entry = item,
                            galleryMedia = galleryMedia,
                            onLinkClick = onLinkClick,
                        )
                    }
                }
            }

            // 附带引用文本芯片
            if (!quoteText.isNullOrBlank()) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.primaryBg)
                        .padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Quote, size = 13.dp, tint = colors.primaryInk)
                    Text(
                        text = quoteText!!.replace("\n", " "),
                        style = KettuType.tag,
                        color = colors.primaryInk,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(
                        icon = KettuIcon.Close,
                        size = 13.dp,
                        tint = colors.primaryInk,
                        modifier = Modifier.clickable { quoteText = null },
                    )
                }
            }

            // 底部独立输入框
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(16.dp))
                    .background(colors.subtle)
                    .border(0.5.dp, colors.line, RoundedCornerShape(16.dp))
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(modifier = Modifier.weight(1f)) {
                    if (inputText.isEmpty()) {
                        Text(
                            text = KettuStrings.t("Ask a side question…"),
                            style = KettuType.body,
                            color = colors.faint,
                        )
                    }
                    BasicTextField(
                        value = inputText,
                        onValueChange = { inputText = it },
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        maxLines = 4,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                val canSend = inputText.isNotBlank() && host.isOnline && !answering
                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(if (canSend) colors.control else colors.lineStrong)
                        .clickable(enabled = canSend) {
                            val q = inputText.trim()
                            val quote = quoteText?.trim()?.takeIf { it.isNotEmpty() }
                            inputText = ""
                            quoteText = null
                            readerScroll.clear()
                            followBottom = true
                            sessionModel.askSideChat(question = q, quote = quote, agentId = selectedAgentId)
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.ArrowUp, size = 16.dp, tint = Color.White)
                }
            }
        }
    }
}

@Composable
private fun SideChatTurnCard(
    entry: SideChatEntry,
    galleryMedia: ReplyGalleryMedia?,
    onLinkClick: (String) -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
        // 提问气泡
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .padding(horizontal = 11.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (!entry.quote.isNullOrBlank()) {
                Text(
                    text = "> ${entry.quote!!.replace("\n", " ")}",
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            Text(text = entry.question, style = KettuType.body.copy(fontWeight = FontWeight.Medium), color = colors.ink)
        }

        // 工具中间步提示
        if (entry.steps.isNotEmpty()) {
            Text(
                text = entry.steps.joinToString(" · ") { it.title },
                style = KettuType.tag,
                color = colors.faint,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }

        // 回答正文
        if (entry.answer.isNotBlank()) {
            KettuMarkdown(
                markdown = entry.answer,
                onLinkClick = onLinkClick,
                streaming = entry.status == SideChatEntry.Status.ANSWERING,
                galleryMedia = galleryMedia,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (entry.status == SideChatEntry.Status.ANSWERING) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                DotMatrix(size = 11.dp, color = colors.fox, animated = true)
                Text(KettuStrings.t("Answering…"), style = KettuType.tag, color = colors.ink3)
            }
        } else if (entry.status == SideChatEntry.Status.FAILED && !entry.error.isNullOrBlank()) {
            SelectionContainer {
                Text(text = entry.error!!, style = KettuType.facts, color = colors.dangerStrong)
            }
        } else if (entry.status == SideChatEntry.Status.STOPPED) {
            Text(text = KettuStrings.t("Stopped"), style = KettuType.tag, color = colors.faint)
        }
    }
}

// ============================================================================
// 辅助函数：本地搜索匹配 & CLI Resume 命令构造
// ============================================================================

private fun entryMatchesQuery(entry: ThreadEntry, query: String): Boolean {
    return when (entry) {
        is ThreadEntry.User -> visibleUserText(entry.entry.content.plainText().trim()).contains(query, ignoreCase = true)
        is ThreadEntry.Agent -> ReplyCard.plain(entry.entry.markdown).contains(query, ignoreCase = true)
        is ThreadEntry.Thought -> entry.entry.markdown.contains(query, ignoreCase = true)
        is ThreadEntry.Tool -> entry.entry.title.contains(query, ignoreCase = true) ||
            (entry.entry.rawInput?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.Notice -> entry.entry.title.contains(query, ignoreCase = true) ||
            (entry.entry.description?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.BotDispatch -> entry.entry.title.contains(query, ignoreCase = true) ||
            entry.entry.projectName.contains(query, ignoreCase = true) ||
            (entry.entry.summary?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.BotHandoff -> entry.entry.botName.contains(query, ignoreCase = true) ||
            entry.entry.prompt.contains(query, ignoreCase = true) ||
            (entry.entry.summary?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.BotChange -> entry.entry.bot.name.contains(query, ignoreCase = true) ||
            entry.entry.bot.handle.contains(query, ignoreCase = true) ||
            entry.entry.bot.description.contains(query, ignoreCase = true)
        is ThreadEntry.BotTargetAccess -> entry.entry.hostName.contains(query, ignoreCase = true) ||
            (entry.entry.requestedProjectName?.contains(query, ignoreCase = true) == true) ||
            entry.entry.reason.contains(query, ignoreCase = true)
        is ThreadEntry.BotSshAccess -> entry.entry.alias.contains(query, ignoreCase = true) ||
            entry.entry.endpoint.contains(query, ignoreCase = true) ||
            entry.entry.reason.contains(query, ignoreCase = true)
        is ThreadEntry.BotWorkRequest -> entry.entry.toolTitle.contains(query, ignoreCase = true) ||
            entry.entry.workSessionTitle.contains(query, ignoreCase = true) ||
            (entry.entry.reason?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.BotChannelReply -> entry.entry.body.contains(query, ignoreCase = true) ||
            entry.entry.channelTitle.contains(query, ignoreCase = true) ||
            (entry.entry.chatTitle?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.BotReceipt -> entry.entry.jobs.any {
            it.title.contains(query, ignoreCase = true) || it.projectName.contains(query, ignoreCase = true)
        }
        is ThreadEntry.BotNotice -> entry.entry.sourceLabel.contains(query, ignoreCase = true) ||
            entry.entry.asked.contains(query, ignoreCase = true) ||
            entry.entry.job.title.contains(query, ignoreCase = true)
        is ThreadEntry.BotEvent -> entry.entry.botName.contains(query, ignoreCase = true)
        is ThreadEntry.BotDelivery -> entry.entry.title.contains(query, ignoreCase = true) ||
            entry.entry.projectName.contains(query, ignoreCase = true) ||
            entry.entry.delivery.summary.contains(query, ignoreCase = true)
        is ThreadEntry.RoutineChange -> entry.entry.routine.name.contains(query, ignoreCase = true) ||
            entry.entry.routine.prompt.contains(query, ignoreCase = true) ||
            (entry.entry.before?.name?.contains(query, ignoreCase = true) == true) ||
            (entry.entry.before?.prompt?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.McpChange -> mcpChangeMatchesQuery(entry.entry, query)
        is ThreadEntry.GenUi -> entry.entry.title.contains(query, ignoreCase = true) ||
            (entry.entry.spec?.subtitle?.contains(query, ignoreCase = true) == true) ||
            (entry.entry.fallbackMarkdown?.contains(query, ignoreCase = true) == true) ||
            (entry.entry.submission?.summary?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.SshAccess -> entry.entry.reason.contains(query, ignoreCase = true) ||
            (entry.entry.groupLabel?.contains(query, ignoreCase = true) == true) ||
            entry.entry.targets.any {
                it.alias.contains(query, ignoreCase = true) || it.endpoint.contains(query, ignoreCase = true)
            }
        is ThreadEntry.SshExec -> entry.entry.command.contains(query, ignoreCase = true) ||
            (entry.entry.cwd?.contains(query, ignoreCase = true) == true) ||
            entry.entry.targets.any {
                it.alias.contains(query, ignoreCase = true) || it.endpoint.contains(query, ignoreCase = true)
            }
        is ThreadEntry.SshAlert -> entry.entry.alias.contains(query, ignoreCase = true) ||
            entry.entry.endpoint.contains(query, ignoreCase = true) ||
            (entry.entry.expectedFingerprint?.contains(query, ignoreCase = true) == true) ||
            (entry.entry.receivedFingerprint?.contains(query, ignoreCase = true) == true)
        is ThreadEntry.Decision -> entry.entry.title.contains(query, ignoreCase = true) ||
            (entry.entry.prompt?.contains(query, ignoreCase = true) == true) ||
            entry.entry.options.any {
                it.label.contains(query, ignoreCase = true) || it.summary.contains(query, ignoreCase = true)
            }
        else -> false
    }
}

private fun buildCliResumeCommand(agentId: String, sessionId: String): String {
    val harness = agentId.substringBefore("~").lowercase()
    return when {
        "claude" in harness -> "claude --resume $sessionId"
        "codex" in harness -> "codex resume $sessionId"
        "opencode" in harness -> "opencode -s $sessionId"
        "gemini" in harness -> "gemini --resume $sessionId"
        else -> "kettu resume $sessionId"
    }
}

/** Compact top capsule identifying the scheduled routine run that owns this session (matches iOS `RoutineRunScreen`). */
@Composable
private fun RoutineRunBanner(
    runRef: RoutineRunRef,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val levelLabel = when (runRef.level) {
        PermissionScope.Level.READ -> KettuStrings.t("Read")
        PermissionScope.Level.EDIT -> KettuStrings.t("Edit")
        PermissionScope.Level.COMMANDS -> KettuStrings.t("Commands")
    }.lowercase(java.util.Locale.getDefault())
    val runWhen = remember(runRef.runTime) {
        runRef.runTime?.let { formatRoutineBannerTime(it) }
    }
    val shape = RoundedCornerShape(999.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .padding(horizontal = 16.dp, vertical = 6.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            modifier = Modifier
                .clip(shape)
                .background(colors.card)
                .border(0.5.dp, colors.line, shape)
                .clickable(onClick = onClick)
                .padding(horizontal = 12.dp, vertical = 7.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = KettuIcon.Repeat, size = 13.dp, tint = colors.ink3)
            Text(
                text = buildAnnotatedString {
                    withStyle(SpanStyle(fontWeight = FontWeight.SemiBold, color = colors.ink)) {
                        append(runRef.routineName.ifBlank { KettuStrings.t("Routine") })
                    }
                    if (runWhen != null) {
                        append(" · ")
                        append(KettuStrings.tf("run of %@", runWhen))
                    }
                    append(" · ")
                    append(levelLabel)
                },
                style = KettuType.facts,
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

private fun formatRoutineBannerTime(epochMs: Double): String {
    val locale = if (KettuStrings.isChinese()) java.util.Locale.SIMPLIFIED_CHINESE else java.util.Locale.getDefault()
    val cal = java.util.Calendar.getInstance().apply { timeInMillis = epochMs.toLong() }
    val now = java.util.Calendar.getInstance()
    val sameDay = cal.get(java.util.Calendar.YEAR) == now.get(java.util.Calendar.YEAR) &&
        cal.get(java.util.Calendar.DAY_OF_YEAR) == now.get(java.util.Calendar.DAY_OF_YEAR)
    val pattern = if (sameDay) "HH:mm" else if (KettuStrings.isChinese()) "M月d日 HH:mm" else "MMM d, HH:mm"
    return java.text.SimpleDateFormat(pattern, locale).format(java.util.Date(epochMs.toLong()))
}

/**
 * Visual states for [SessionJumpButton] when scrolled above the latest entry.
 */
internal enum class JumpButtonState {
    Idle,
    Running,
    Waiting,
    NewBelow,
    Failed,
}

internal fun resolveJumpButtonState(
    hasPendingRequests: Boolean,
    lastTurnFailed: Boolean,
    isRunning: Boolean,
    hasNewBelow: Boolean,
): JumpButtonState = when {
    hasPendingRequests -> JumpButtonState.Waiting
    lastTurnFailed -> JumpButtonState.Failed
    isRunning -> JumpButtonState.Running
    hasNewBelow -> JumpButtonState.NewBelow
    else -> JumpButtonState.Idle
}

/**
 * Circular `40dp` Liquid Glass jump-to-latest disc (`44dp` hit target) with subtle semantic
 * status rings and tactile press scale.
 */
@Composable
internal fun SessionJumpButton(
    state: JumpButtonState,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val interactionSource = remember { MutableInteractionSource() }
    val indication = LocalIndication.current
    val jumpLabel = KettuStrings.t("Jump to the latest")
    val nudgeY = remember { Animatable(0f) }
    val shakeX = remember { Animatable(0f) }

    LaunchedEffect(state) {
        nudgeY.snapTo(0f)
        shakeX.snapTo(0f)
        when (state) {
            JumpButtonState.NewBelow -> {
                nudgeY.animateTo(3f, tween(140))
                nudgeY.animateTo(-1f, tween(140))
                nudgeY.animateTo(0f, tween(140))
            }
            JumpButtonState.Failed -> {
                shakeX.animateTo(-3f, tween(100))
                shakeX.animateTo(3f, tween(100))
                shakeX.animateTo(-2f, tween(100))
                shakeX.animateTo(0f, tween(100))
            }
            else -> Unit
        }
    }

    val ringColor = when (state) {
        JumpButtonState.Waiting -> colors.fox.copy(alpha = 0.55f)
        JumpButtonState.Failed -> colors.dangerStrong.copy(alpha = 0.45f)
        else -> Color.Unspecified
    }
    val ringWidth = if (ringColor != Color.Unspecified) 1.dp else 0.5.dp

    Box(
        modifier = modifier
            .size(44.dp)
            .semantics {
                contentDescription = jumpLabel
                role = Role.Button
            }
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            ),
        contentAlignment = Alignment.Center,
    ) {
        Box(
            modifier = Modifier
                .size(40.dp)
                .kettuPressScale(pressedScale = 0.92f, interactionSource = interactionSource)
                .kettuGlass(
                    shape = CircleShape,
                    style = KettuGlassStyle.Surface,
                    borderColor = ringColor,
                    borderWidth = ringWidth,
                    shadowElevation = 8.dp,
                )
                .indication(interactionSource = interactionSource, indication = indication),
            contentAlignment = Alignment.Center,
        ) {
            AnimatedContent(
                targetState = state,
                transitionSpec = { fadeIn(tween(150)) togetherWith fadeOut(tween(120)) },
                label = "jumpButtonFace",
            ) { current ->
                when (current) {
                    JumpButtonState.Idle -> KettuIconView(
                        icon = KettuIcon.ChevronDown,
                        size = 16.dp,
                        tint = colors.ink,
                    )
                    JumpButtonState.Running -> DotMatrix(
                        size = 14.dp,
                        color = colors.fox,
                        animated = true,
                    )
                    JumpButtonState.Waiting -> AttentionDot(size = 8.dp)
                    JumpButtonState.NewBelow -> KettuIconView(
                        icon = KettuIcon.ChevronDown,
                        size = 16.dp,
                        tint = colors.fox,
                        modifier = Modifier.offset(y = nudgeY.value.dp),
                    )
                    JumpButtonState.Failed -> Text(
                        text = "!",
                        style = KettuType.navTitle.copy(fontSize = 17.sp, fontWeight = FontWeight.Bold),
                        color = colors.dangerStrong,
                        modifier = Modifier.offset(x = shakeX.value.dp),
                    )
                }
            }
        }
    }
}

/**
 * Floating frosted capsule shown above the bottom tray whenever an unanswered waiting card
 * sits outside the current viewport (below or above).
 */
@Composable
internal fun WaitingBelowChip(
    direction: WaitingPillDirection,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val interactionSource = remember { MutableInteractionSource() }
    val indication = LocalIndication.current
    val label = when (direction) {
        WaitingPillDirection.BELOW -> KettuStrings.t("Waiting below")
        WaitingPillDirection.ABOVE -> KettuStrings.t("Waiting above")
    }
    val arrowIcon = when (direction) {
        WaitingPillDirection.BELOW -> KettuIcon.ArrowDown
        WaitingPillDirection.ABOVE -> KettuIcon.ArrowUp
    }

    Box(
        modifier = modifier
            .height(36.dp)
            .semantics(mergeDescendants = true) {
                contentDescription = label
                role = Role.Button
            }
            .kettuPressScale(pressedScale = 0.95f, interactionSource = interactionSource)
            .kettuGlass(
                shape = CircleShape,
                style = KettuGlassStyle.Surface,
                borderColor = colors.attRing,
                borderWidth = 1.dp,
                shadowElevation = 8.dp,
            )
            .indication(interactionSource = interactionSource, indication = indication)
            .clickable(
                interactionSource = interactionSource,
                indication = null,
                onClick = onClick,
            )
            .padding(horizontal = 13.dp),
        contentAlignment = Alignment.Center,
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            AttentionDot(size = 8.dp)
            Text(
                text = label,
                style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                softWrap = false,
            )
            KettuIconView(
                icon = arrowIcon,
                size = 14.dp,
                tint = colors.ink2,
            )
        }
    }
}

/**
 * Read-only floating glass bottom bar shown in place of the composer for archived sessions.
 */
@Composable
private fun ArchivedSessionBottomBar(
    connected: Boolean,
    onDelete: () -> Unit,
    onRestore: () -> Unit,
) {
    val colors = Palette.colors
    val trayShape = RoundedCornerShape(30.dp)
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 8.dp, vertical = 2.dp)
            .kettuGlass(
                shape = trayShape,
                style = KettuGlassStyle.Tray,
            ),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 12.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Archive, size = 15.dp, tint = colors.ink3)
            Text(
                text = KettuStrings.t("Archived · read-only"),
                style = KettuType.facts,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            val trashShape = RoundedCornerShape(9.dp)
            Box(
                modifier = Modifier
                    .size(width = 34.dp, height = 32.dp)
                    .clip(trashShape)
                    .background(colors.dangerTint)
                    .border(0.5.dp, colors.dangerBorder, trashShape)
                    .clickable(enabled = connected, onClick = onDelete)
                    .semantics {
                        contentDescription = KettuStrings.t("Delete")
                        role = Role.Button
                    },
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(
                    icon = KettuIcon.Trash,
                    size = 15.dp,
                    tint = if (connected) colors.danger else colors.danger.copy(alpha = 0.45f),
                )
            }
            KettuButton(
                text = KettuStrings.t("Restore"),
                style = KettuButtonStyle.Primary,
                enabled = connected,
                onClick = onRestore,
            )
        }
    }
}
