package cn.sparkon.tutti.ui.overview

import android.net.Uri
import androidx.activity.compose.BackHandler
import androidx.browser.customtabs.CustomTabsIntent
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.DoneBlockingRecord
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.NeedItem
import cn.sparkon.tutti.app.RequestStore
import cn.sparkon.tutti.app.SessionAnswers
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.TaskRef
import cn.sparkon.tutti.app.work
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.findBotWorkRequest
import cn.sparkon.tutti.ui.bots.resolveBotWorkApprovalRoute
import cn.sparkon.tutti.ui.bots.resolveBotWorkMainAnswerSession
import cn.sparkon.tutti.ui.common.AnnounceItemByItself
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.LinkConfirmationDialog
import cn.sparkon.tutti.ui.common.LocalAnswerPause
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import cn.sparkon.tutti.ui.common.entersByItself
import cn.sparkon.tutti.ui.common.topSafeInsetPadding
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.requests.RequestInteractiveContent
import cn.sparkon.tutti.ui.requests.PermissionRequestDetails
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.formatCompactRelativeMs
import cn.sparkon.tutti.ui.requests.permissionKindLabelKey
import sh.kettu.kit.client.retryStep
import sh.kettu.kit.client.reviewRound
import sh.kettu.kit.model.AgentInboxAnswer
import sh.kettu.kit.model.AgentInboxArtifact
import sh.kettu.kit.model.AgentInboxFact
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.AgentInboxKind
import sh.kettu.kit.model.AgentInboxOption
import sh.kettu.kit.model.AgentInboxPrimaryAction
import sh.kettu.kit.model.AgentInboxPrimaryNudge
import sh.kettu.kit.model.AgentInboxSentFeedback
import sh.kettu.kit.model.AgentInboxViewMode
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.SessionOutputs
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.agentInboxViewModeOf
import sh.kettu.kit.model.isSafeAgentInboxUrl
import sh.kettu.kit.model.resolveAgentInboxPrimary
import sh.kettu.kit.model.resolveAgentInboxSentFeedback
import sh.kettu.kit.model.resolvePermissionRisk
import java.net.URI
import java.util.concurrent.atomic.AtomicBoolean
import cn.sparkon.tutti.ui.requests.AllowStep
import cn.sparkon.tutti.ui.requests.allowStep

/**
 * Single-layer Decision Desk detail stage covering all review item types:
 * - Safe, risky, and destructive (red hairline callout) permissions
 * - Plan approvals, visual decisions, questions, file access, workflow & task needs
 * - Bot worktree pending deliveries (direct Merge / Push & PR / Discard / Continue)
 * - Non-blocking `agentInbox` items (`hand_off`, `default_chosen`, `report`, `failed`)
 *
 * Used both as a full-screen phone page (with BackHandler + top progress bar) and as the
 * embedded right-hand stage in tablet / foldable dual-pane split view.
 */
@Composable
internal fun OverviewDecisionStage(
    app: AppModel,
    item: OverviewReviewItem,
    currentIndex: Int,
    totalCount: Int,
    embeddedInSplit: Boolean,
    allHostStates: Map<String, HostUiState>,
    outputsByHost: Map<String, Map<String, SessionOutputs>>,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    requestSnapshot: RequestStore.Snapshot,
    nowMs: Long,
    onBack: () -> Unit,
    onStep: (delta: Int) -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onShowToast: (message: String, undoLabel: String?, onUndo: (suspend () -> Unit)?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val context = LocalContext.current
    val itemActive = remember(item.key) { AtomicBoolean(true) }
    DisposableEffect(item.key) {
        itemActive.set(true)
        onDispose { itemActive.set(false) }
    }

    if (!embeddedInSplit) {
        BackHandler(onBack = onBack)
    }

    // Mark unread non-blocking inbox messages as read once opened in the stage.
    val itemOnline = (item as? OverviewReviewItem.Blocking)
        ?.let { allHostStates[it.host.id]?.linkVisual == HostLinkVisual.Online }
    LaunchedEffect(item.key, itemOnline) {
        if (item is OverviewReviewItem.InboxMessage && item.item.unread) {
            app.agentInbox.markRead(item.host, item.item.id, unread = false)
        }
        if (item is OverviewReviewItem.Blocking && item.entry.request is ThreadRequest.Permission) {
            val sid = item.entry.sessionId
            if (sid != null) {
                app.requests.ensureLastAgentText(item.host, sid, item.entry.askedAt)
            }
        }
    }

    var contextSheetTab by remember(item.key) { mutableStateOf<OverviewContextTab?>(null) }
    var contextSheetArtifactId by remember(item.key) { mutableStateOf<String?>(null) }
    var pendingExternalUrl by remember { mutableStateOf<String?>(null) }

    // Draft state reset per item key
    var draftNote by remember(item.key) { mutableStateOf("") }
    var selectedOptionId by remember(item.key) {
        mutableStateOf(
            if (item is OverviewReviewItem.InboxMessage && item.item.kind == AgentInboxKind.DEFAULT_CHOSEN) {
                item.item.options?.firstOrNull { it.recommended == true }?.id
            } else {
                null
            },
        )
    }
    var busy by remember(item.key) { mutableStateOf(false) }
    var inlineError by remember(item.key) { mutableStateOf<String?>(null) }

    val row = remember(item, allHostStates, requestSnapshot, answersByHost) {
        buildReviewRowPresentation(
            item = item,
            allHostStates = allHostStates,
            snapshot = requestSnapshot,
            answersByHost = answersByHost,
            showHost = allHostStates.size > 1,
        )
    }

    // Resolve session/task/outputs/artifacts context for Context Chips & ModalBottomSheet.
    val sessionId: String? = when (item) {
        is OverviewReviewItem.Blocking -> item.entry.sessionId
        is OverviewReviewItem.BotWorktreeDelivery -> item.request.sessionId
        is OverviewReviewItem.InboxMessage -> item.item.sessionId.takeIf { it.isNotBlank() }
    }
    val taskId: String? = when (item) {
        is OverviewReviewItem.Blocking -> (item.entry.needItem.kind as? NeedItem.Kind.Task)?.task?.id
            ?: (item.entry.needItem.kind as? NeedItem.Kind.Session)?.summary?.task?.taskId
        is OverviewReviewItem.BotWorktreeDelivery -> null
        is OverviewReviewItem.InboxMessage -> item.item.taskId
    }
    val projectPath: String = when (item) {
        is OverviewReviewItem.Blocking -> item.entry.needItem.folder.orEmpty()
        is OverviewReviewItem.BotWorktreeDelivery -> item.request.projectPath
        is OverviewReviewItem.InboxMessage -> item.item.projectPath.orEmpty()
    }
    val sessionOutputs: SessionOutputs? = sessionId?.let { outputsByHost[item.host.id]?.get(it) }
    val cachedTaskView: TaskView? = taskId?.let { requestSnapshot.taskViewFor(item.host.id, it) }

    val contextArtifacts: List<AgentInboxArtifact> = remember(item, sessionOutputs, cachedTaskView) {
        val map = LinkedHashMap<String, AgentInboxArtifact>()
        if (item is OverviewReviewItem.InboxMessage) {
            item.item.artifacts?.forEach { map[it.id] = it }
        }
        cachedTaskView?.rounds?.forEach { round ->
            round.document?.let { doc ->
                map.putIfAbsent(doc.artifactId, AgentInboxArtifact(id = doc.artifactId, title = doc.title))
            }
        }
        sessionOutputs?.artifacts?.forEach { art ->
            map.putIfAbsent(art.id, AgentInboxArtifact(id = art.id, title = art.title))
        }
        map.values.toList()
    }
    val deliveryInfo = (item as? OverviewReviewItem.BotWorktreeDelivery)?.request?.delivery
    val blockingDiffs = ((item as? OverviewReviewItem.Blocking)?.entry?.request as? ThreadRequest.Permission)
        ?.tool?.content?.filterIsInstance<ToolContent.Diff>().orEmpty()
    val diffFileCount = when {
        blockingDiffs.isNotEmpty() -> blockingDiffs.size
        deliveryInfo != null && (deliveryInfo.files ?: 0) > 0 -> deliveryInfo.files ?: 0
        else -> 0
    }
    val diffAdded = when {
        blockingDiffs.isNotEmpty() -> blockingDiffs.sumOf { it.computeLineDiff(context = 2).insertions }
        deliveryInfo != null -> deliveryInfo.added ?: 0
        else -> 0
    }
    val diffRemoved = when {
        blockingDiffs.isNotEmpty() -> blockingDiffs.sumOf { it.computeLineDiff(context = 2).deletions }
        deliveryInfo != null -> deliveryInfo.removed ?: 0
        else -> 0
    }
    val hasThread = sessionId != null || taskId != null

    val contextSubject = remember(item, sessionId, taskId, projectPath, contextArtifacts, deliveryInfo) {
        OverviewContextSubject(
            host = item.host,
            hostState = item.hostState,
            sessionId = sessionId,
            taskId = taskId,
            projectPath = projectPath,
            extraArtifacts = contextArtifacts,
            delivery = deliveryInfo,
            focusEntryId = (item as? OverviewReviewItem.Blocking)?.entry?.request?.id,
        )
    }

    val openSourceLabelAndAction: Pair<String, () -> Unit> = remember(item, allHostStates, requestSnapshot) {
        when (item) {
            is OverviewReviewItem.Blocking -> {
                val taskKind = item.entry.needItem.kind as? NeedItem.Kind.Task
                val taskView = taskKind?.let { requestSnapshot.taskViewFor(item.host.id, it.task.id) }
                val route = item.entry.needItem.openRoute(allHostStates, taskView)
                val label = when (item.entry.needItem.kind) {
                    is NeedItem.Kind.Task -> {
                        val isQuestionReply = route is AppRoute.Session
                        if (isQuestionReply) KettuStrings.t("Open session to reply") else KettuStrings.t("Open task")
                    }
                    is NeedItem.Kind.BotMain -> KettuStrings.t("Open Bot")
                    else -> if (item.entry.needItem.bot(allHostStates) != null) {
                        KettuStrings.t("Open Bot")
                    } else {
                        KettuStrings.t("Open session")
                    }
                }
                label to { onNavigate(route) }
            }
            is OverviewReviewItem.BotWorktreeDelivery -> {
                val req = item.request
                val sid = req.sessionId
                val route = if (sid != null) {
                    AppRoute.Session(SessionRef(item.host.id, sid))
                } else {
                    AppRoute.BotPage(item.host.id, req.botId)
                }
                val label = if (sid != null) KettuStrings.t("Open session") else KettuStrings.t("Open Bot")
                label to { onNavigate(route) }
            }
            is OverviewReviewItem.InboxMessage -> {
                val msg = item.item
                val msgTaskId = msg.taskId
                val msgBotId = msg.botId
                val route = when {
                    !msgTaskId.isNullOrBlank() -> AppRoute.Task(TaskRef(item.host.id, msgTaskId))
                    msg.sessionId.isNotBlank() -> AppRoute.Session(SessionRef(item.host.id, msg.sessionId))
                    !msgBotId.isNullOrBlank() -> AppRoute.BotPage(item.host.id, msgBotId)
                    else -> null
                }
                val label = when {
                    !msgTaskId.isNullOrBlank() -> KettuStrings.t("Open task")
                    else -> KettuStrings.t("Open session")
                }
                label to { route?.let(onNavigate) }
            }
        }
    }

    fun recordBlockingResolved(
        title: String,
        answerLabel: String,
        declined: Boolean,
        note: String? = null,
    ) {
        val botId = when (item) {
            is OverviewReviewItem.Blocking -> item.entry.needItem.bot(allHostStates)?.botId
            is OverviewReviewItem.BotWorktreeDelivery -> item.request.botId
            is OverviewReviewItem.InboxMessage -> item.item.botId
        }
        val agentId = when (item) {
            is OverviewReviewItem.Blocking -> item.entry.needItem.agentIds.firstOrNull()
            is OverviewReviewItem.BotWorktreeDelivery -> item.request.agentId
            is OverviewReviewItem.InboxMessage -> item.item.agentId
        }
        app.agentInbox.recordDoneBlocking(
            DoneBlockingRecord(
                key = "${item.key}@${System.currentTimeMillis()}",
                hostId = item.host.id,
                sessionId = sessionId,
                taskId = taskId,
                botId = botId,
                agentId = agentId,
                projectPath = projectPath.takeIf { it.isNotBlank() },
                title = title,
                answerLabel = answerLabel,
                declined = declined,
                note = note?.trim()?.takeIf { it.isNotEmpty() },
                answeredAtMs = System.currentTimeMillis(),
            ),
        )
    }

    val connected = item.hostState.linkVisual == HostLinkVisual.Online

    Column(
        modifier = modifier
            .fillMaxSize()
            .background(colors.app)
            .imePadding(),
    ) {
        // Stage top bar with progress counter, ↑/↓ continuous step buttons, and Open session link
        StageTopBar(
            embeddedInSplit = embeddedInSplit,
            currentIndex = currentIndex,
            totalCount = totalCount,
            openSourceLabel = openSourceLabelAndAction.first,
            onBack = onBack,
            onPrev = { onStep(-1) },
            onNext = { onStep(1) },
            onOpenSource = openSourceLabelAndAction.second,
        )

        // Single flat scrollable reading surface
        Column(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth()
                .dropsPausedTaps()
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 18.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            // Unified Header
            StageItemHeader(
                item = item,
                row = row,
                allHostStates = allHostStates,
                nowMs = nowMs,
            )

            // Type-specific single-layer content
            when (item) {
                is OverviewReviewItem.Blocking -> BlockingStageBody(
                    app = app,
                    item = item,
                    allHostStates = allHostStates,
                    answersByHost = answersByHost,
                    requestSnapshot = requestSnapshot,
                    connected = connected,
                    busy = busy,
                    onBusyChange = { busy = it },
                    onError = { inlineError = it },
                    onOpenSource = openSourceLabelAndAction.second,
                    onNavigate = onNavigate,
                    onResolved = { label, declined, undoSid ->
                        val targetHost = item.host
                        val targetActive = itemActive
                        val shouldAutoBack = !embeddedInSplit && totalCount <= 1
                        recordBlockingResolved(row.title, label, declined)
                        if (shouldAutoBack && targetActive.get()) onBack()
                        val onUndo: (suspend () -> Unit)? = undoSid?.let { sid ->
                            {
                                sendOverviewUndoHoldOff(
                                    host = targetHost,
                                    sessionId = sid,
                                    onShowFeedback = { msg -> onShowToast(msg, null, null) },
                                )
                            }
                        }
                        onShowToast(
                            label,
                            if (onUndo != null) KettuStrings.t("Undo") else null,
                            onUndo,
                        )
                    },
                )
                is OverviewReviewItem.BotWorktreeDelivery -> BotWorktreeDeliveryStageBody(
                    item = item,
                )
                is OverviewReviewItem.InboxMessage -> AgentInboxStageBody(
                    item = item.item,
                    selectedOptionId = selectedOptionId,
                    onPickOption = { selectedOptionId = it },
                    onPickSuggestion = { draftNote = it },
                    onOpenLink = { url ->
                        if (isSafeAgentInboxUrl(url)) pendingExternalUrl = url
                    },
                )
            }

            if (!inlineError.isNullOrBlank()) {
                HostBanner(text = inlineError!!)
            }

            // Context chips row (Changes diff / Artifacts / Recent thread)
            ReviewContextChipsRow(
                diffFileCount = diffFileCount,
                diffAdded = diffAdded,
                diffRemoved = diffRemoved,
                artifacts = contextArtifacts,
                hasThread = hasThread,
                onOpenDiff = { contextSheetTab = OverviewContextTab.Diff },
                onOpenArtifact = { artId ->
                    contextSheetArtifactId = artId
                    contextSheetTab = OverviewContextTab.Artifact
                },
                onOpenThread = { contextSheetTab = OverviewContextTab.Thread },
            )

            Spacer(Modifier.height(8.dp))
        }

        // Sticky unified bottom action dock
        when (item) {
            is OverviewReviewItem.Blocking -> {
                val req = item.entry.request
                when (req) {
                    is ThreadRequest.Permission -> PermissionStickyDock(
                        request = req,
                        onOpenSession = openSourceLabelAndAction.second,
                        connected = connected,
                        busy = busy,
                        note = draftNote,
                        onNoteChange = { draftNote = it },
                        onLater = {
                            app.agentInbox.deferBlocking(item.key)
                            onShowToast(KettuStrings.t("Moved to the end of the list"), null, null)
                            if (totalCount > 1) onStep(1) else if (!embeddedInSplit) onBack()
                        },
                        onAnswerPermission = { decision, payload, answerLabel, declined ->
                            val sid = item.entry.sessionId ?: return@PermissionStickyDock
                            val targetHost = item.host
                            val targetTitle = row.title
                            val targetActive = itemActive
                            val noteSnapshot = draftNote
                            val shouldAutoBack = !embeddedInSplit && totalCount <= 1
                            val fullPayload = if (noteSnapshot.isNotBlank()) {
                                payload + ("note" to noteSnapshot.trim())
                            } else {
                                payload
                            }
                            targetHost.answers.answer(
                                sessionId = sid,
                                request = req,
                                decision = decision,
                                payload = fullPayload,
                                onAnswered = {
                                    app.requests.invalidateSession(targetHost.id, sid)
                                    targetHost.scheduleRefresh()
                                    recordBlockingResolved(targetTitle, answerLabel, declined, noteSnapshot)
                                    if (targetActive.get()) {
                                        draftNote = ""
                                        if (shouldAutoBack) onBack()
                                    }
                                    val onUndo: (suspend () -> Unit)? = if (!declined) {
                                        {
                                            sendOverviewUndoHoldOff(
                                                host = targetHost,
                                                sessionId = sid,
                                                onShowFeedback = { msg -> onShowToast(msg, null, null) },
                                            )
                                        }
                                    } else {
                                        null
                                    }
                                    onShowToast(
                                        answerLabel,
                                        if (onUndo != null) KettuStrings.t("Undo") else null,
                                        onUndo,
                                    )
                                },
                            )
                        },
                    )
                    is ThreadRequest.PlanApproval -> PlanApprovalStickyDock(
                        connected = connected,
                        busy = busy,
                        note = draftNote,
                        onNoteChange = { draftNote = it },
                        onLater = {
                            app.agentInbox.deferBlocking(item.key)
                            onShowToast(KettuStrings.t("Moved to the end of the list"), null, null)
                            if (totalCount > 1) onStep(1) else if (!embeddedInSplit) onBack()
                        },
                        onApprove = {
                            val sid = item.entry.sessionId ?: return@PlanApprovalStickyDock
                            val targetHost = item.host
                            val targetTitle = row.title
                            val targetActive = itemActive
                            val shouldAutoBack = !embeddedInSplit && totalCount <= 1
                            val noteText = draftNote.trim().takeIf { it.isNotEmpty() }
                            val payload = if (noteText != null) mapOf<String, Any?>("note" to noteText) else emptyMap()
                            targetHost.answers.answer(
                                sessionId = sid,
                                request = req,
                                decision = "approve",
                                payload = payload,
                                onAnswered = {
                                    app.requests.invalidateSession(targetHost.id, sid)
                                    targetHost.scheduleRefresh()
                                    val label = KettuStrings.t("Approve plan")
                                    recordBlockingResolved(targetTitle, label, declined = false, note = noteText)
                                    if (targetActive.get()) {
                                        draftNote = ""
                                        if (shouldAutoBack) onBack()
                                    }
                                    onShowToast(label, KettuStrings.t("Undo")) {
                                        sendOverviewUndoHoldOff(
                                            host = targetHost,
                                            sessionId = sid,
                                            onShowFeedback = { msg -> onShowToast(msg, null, null) },
                                        )
                                    }
                                },
                            )
                        },
                        onRequestChanges = {
                            val sid = item.entry.sessionId ?: return@PlanApprovalStickyDock
                            val targetHost = item.host
                            val targetTitle = row.title
                            val targetActive = itemActive
                            val shouldAutoBack = !embeddedInSplit && totalCount <= 1
                            val noteText = draftNote.trim().takeIf { it.isNotEmpty() }
                            val payload = if (noteText != null) mapOf<String, Any?>("note" to noteText) else emptyMap()
                            targetHost.answers.answer(
                                sessionId = sid,
                                request = req,
                                decision = "revise",
                                payload = payload,
                                onAnswered = {
                                    app.requests.invalidateSession(targetHost.id, sid)
                                    targetHost.scheduleRefresh()
                                    val label = KettuStrings.t("Request changes")
                                    recordBlockingResolved(targetTitle, label, declined = true, note = noteText)
                                    if (targetActive.get()) {
                                        draftNote = ""
                                        if (shouldAutoBack) onBack()
                                    }
                                    onShowToast(label, null, null)
                                },
                            )
                        },
                    )
                    else -> {
                        // Other blocking types render their own inline controls inside BlockingStageBody;
                        // provide a clean slim footer with Later + Open session.
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .background(colors.card)
                                .dropsPausedTaps()
                                .navigationBarsPadding(),
                        ) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                            AnswerRow(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 16.dp, vertical = 10.dp),
                            ) {
                                KettuButton(
                                    text = KettuStrings.t("Later (overview)"),
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = {
                                        app.agentInbox.deferBlocking(item.key)
                                        onShowToast(KettuStrings.t("Moved to the end of the list"), null, null)
                                        if (totalCount > 1) onStep(1) else if (!embeddedInSplit) onBack()
                                    },
                                )
                                KettuButton(
                                    text = openSourceLabelAndAction.first,
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Subtle,
                                    compact = true,
                                    onClick = openSourceLabelAndAction.second,
                                )
                            }
                        }
                    }
                }
            }
            is OverviewReviewItem.BotWorktreeDelivery -> BotWorktreeDeliveryStickyDock(
                item = item,
                connected = connected,
                busy = busy,
                onAction = { action, label ->
                    if (busy || !connected) return@BotWorktreeDeliveryStickyDock
                    busy = true
                    inlineError = null
                    scope.launch {
                        val targetActive = itemActive
                        val answered = {
                            recordBlockingResolved(
                                title = row.title,
                                answerLabel = label,
                                declined = action == BotDeliveryAction.DISCARD,
                            )
                            onShowToast(KettuStrings.t("Delivery action submitted"), null, null)
                            if (targetActive.get() && !embeddedInSplit && totalCount <= 1) onBack()
                        }
                        val res = app.worktreeQuestions.answerDelivery(item.request.work(item.host), action, done = answered)
                        busy = false
                        // Null while it asks about what a discard loses.
                        res.onSuccess { if (it != null) answered() }.onFailure { err ->
                            inlineError = err.message ?: KettuStrings.t("Delivery failed")
                        }
                    }
                },
            )
            is OverviewReviewItem.InboxMessage -> AgentInboxStickyDock(
                item = item.item,
                selectedOptionId = selectedOptionId,
                draftText = draftNote,
                onDraftTextChange = { draftNote = it },
                connected = connected,
                busy = busy,
                onLater = {
                    if (busy || !connected) return@AgentInboxStickyDock
                    busy = true
                    inlineError = null
                    scope.launch {
                        val res = item.host.answers.givenHere(item.key) { app.agentInbox.later(item.host, item.item.id) }
                        busy = false
                        res.onSuccess {
                            onShowToast(KettuStrings.t("Moved to the end of the list"), null, null)
                            if (totalCount > 1) onStep(1) else if (!embeddedInSplit) onBack()
                        }.onFailure { err ->
                            inlineError = err.message
                        }
                    }
                },
                onArchive = {
                    if (busy || !connected) return@AgentInboxStickyDock
                    busy = true
                    inlineError = null
                    val targetHost = item.host
                    val targetItemId = item.item.id
                    val targetKey = item.key
                    val targetActive = itemActive
                    launchOverviewInboxDecision(
                        launchAction = app::launchPersistentAction,
                        perform = { targetHost.answers.givenHere(targetKey) { app.agentInbox.archive(targetHost, targetItemId) } },
                        reopen = { app.agentInbox.reopen(targetHost, targetItemId) },
                        successMessage = KettuStrings.t("Archived"),
                        shouldAutoBack = !embeddedInSplit && totalCount <= 1,
                        isStageStillActive = { targetActive.get() },
                        onSettled = { busy = false },
                        onAutoBack = onBack,
                        onInlineError = { inlineError = it },
                        onShowToast = onShowToast,
                    )
                },
                onDecline = {
                    if (busy || !connected) return@AgentInboxStickyDock
                    busy = true
                    inlineError = null
                    val targetHost = item.host
                    val targetItemId = item.item.id
                    val targetKey = item.key
                    val targetActive = itemActive
                    launchOverviewInboxDecision(
                        launchAction = app::launchPersistentAction,
                        perform = {
                            targetHost.answers.givenHere(targetKey) {
                                app.agentInbox.answer(targetHost, targetItemId, AgentInboxAnswer.Decline)
                            }
                        },
                        reopen = { app.agentInbox.reopen(targetHost, targetItemId) },
                        successMessage = KettuStrings.t("Declined"),
                        shouldAutoBack = !embeddedInSplit && totalCount <= 1,
                        isStageStillActive = { targetActive.get() },
                        onSettled = { busy = false },
                        onAutoBack = onBack,
                        onInlineError = { inlineError = it },
                        onShowToast = onShowToast,
                    )
                },
                onPrimary = {
                    val resolution = resolveAgentInboxPrimary(item.item, selectedOptionId, draftNote)
                    val answer = resolution.answer
                    if (!resolution.ready || answer == null) {
                        val nudgeMsg = when (resolution.nudge) {
                            AgentInboxPrimaryNudge.WRITE_ANSWER -> KettuStrings.t("Write an answer first")
                            AgentInboxPrimaryNudge.PICK_OPTION, null -> KettuStrings.t("Pick an option first")
                        }
                        onShowToast(nudgeMsg, null, null)
                        return@AgentInboxStickyDock
                    }
                    if (busy || !connected) return@AgentInboxStickyDock
                    busy = true
                    inlineError = null
                    val targetHost = item.host
                    val targetItem = item.item
                    val targetKey = item.key
                    val targetActive = itemActive
                    val feedback = resolveAgentInboxSentFeedback(targetItem, answer)
                    val toastText = when (feedback) {
                        AgentInboxSentFeedback.SENT -> KettuStrings.t("Sent — it'll take it from here")
                        AgentInboxSentFeedback.ARCHIVED -> KettuStrings.t("Archived")
                        AgentInboxSentFeedback.KEPT_DEFAULT -> KettuStrings.t("Kept the default")
                        AgentInboxSentFeedback.DECLINED -> KettuStrings.t("Declined")
                    }
                    launchOverviewInboxDecision(
                        launchAction = app::launchPersistentAction,
                        perform = {
                            targetHost.answers.givenHere(targetKey) {
                                if (answer is AgentInboxAnswer.Archive) {
                                    app.agentInbox.archive(targetHost, targetItem.id)
                                } else {
                                    app.agentInbox.answer(targetHost, targetItem.id, answer)
                                }
                            }
                        },
                        reopen = { app.agentInbox.reopen(targetHost, targetItem.id) },
                        successMessage = toastText,
                        shouldAutoBack = !embeddedInSplit && totalCount <= 1,
                        isStageStillActive = { targetActive.get() },
                        onSettled = { busy = false },
                        onSuccessLocalCleanup = { draftNote = "" },
                        onAutoBack = onBack,
                        onInlineError = { inlineError = it },
                        onShowToast = onShowToast,
                    )
                },
            )
        }
    }

    // Half-screen native ModalBottomSheet context preview
    val activeSheetTab = contextSheetTab
    if (activeSheetTab != null) {
        OverviewContextBottomSheet(
            subject = contextSubject,
            initialTab = activeSheetTab,
            initialArtifactId = contextSheetArtifactId,
            sessionOutputs = sessionOutputs,
            cachedTaskView = cachedTaskView,
            onDismiss = { contextSheetTab = null },
            onNavigate = onNavigate,
        )
    }

    pendingExternalUrl?.let { url ->
        LinkConfirmationDialog(
            url = url,
            onConfirm = {
                pendingExternalUrl = null
                runCatching {
                    CustomTabsIntent.Builder().build().launchUrl(context, Uri.parse(url))
                }
            },
            onDismiss = { pendingExternalUrl = null },
        )
    }
}

@Composable
private fun StageTopBar(
    embeddedInSplit: Boolean,
    currentIndex: Int,
    totalCount: Int,
    openSourceLabel: String,
    onBack: () -> Unit,
    onPrev: () -> Unit,
    onNext: () -> Unit,
    onOpenSource: () -> Unit,
) {
    val colors = Palette.colors
    val canStep = totalCount > 1
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.app)
            .then(if (!embeddedInSplit) Modifier.topSafeInsetPadding() else Modifier),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .height(50.dp)
                .padding(horizontal = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (!embeddedInSplit) {
                KettuGlassIconButton(
                    icon = KettuIcon.Back,
                    contentDescription = KettuStrings.t("Back"),
                    onClick = onBack,
                    hazeState = null,
                )
            }
            if (totalCount > 0) {
                Text(
                    text = "${currentIndex + 1} / $totalCount",
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold).tabular,
                    color = colors.ink2,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
            if (canStep) {
                StepIconChip(
                    icon = KettuIcon.ArrowUp,
                    enabled = currentIndex > 0,
                    onClick = onPrev,
                )
                StepIconChip(
                    icon = KettuIcon.ArrowDown,
                    enabled = currentIndex < totalCount - 1,
                    onClick = onNext,
                )
            }
            Spacer(Modifier.weight(1f))
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(8.dp))
                    .background(colors.subtle)
                    .border(0.5.dp, colors.line, RoundedCornerShape(8.dp))
                    .clickable(onClick = onOpenSource)
                    .padding(horizontal = 9.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = openSourceLabel,
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                )
                KettuIconView(icon = KettuIcon.External, size = 12.dp, tint = colors.ink2)
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
    }
}

@Composable
private fun StepIconChip(
    icon: KettuIcon,
    enabled: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .size(30.dp)
            .alpha(if (enabled) 1f else 0.35f)
            .clip(RoundedCornerShape(8.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.line, RoundedCornerShape(8.dp))
            .clickable(enabled = enabled, onClick = onClick),
        contentAlignment = Alignment.Center,
    ) {
        KettuIconView(icon = icon, size = 14.dp, tint = colors.ink)
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun StageItemHeader(
    item: OverviewReviewItem,
    row: OverviewReviewRowPresentation,
    allHostStates: Map<String, HostUiState>,
    nowMs: Long,
) {
    val colors = Palette.colors
    val (tagFg, tagBg) = when (row.kindTone) {
        InboxKindTone.Destructive -> colors.danger to colors.dangerTint
        InboxKindTone.Risky -> colors.warning to colors.warningTint
        InboxKindTone.Info -> colors.info to colors.infoTint
        InboxKindTone.Normal -> colors.ink2 to colors.subtle
    }

    LocalAnswerPause.current?.let { AnnounceItemByItself(it, row.title) }
    Column(
        modifier = Modifier.entersByItself(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        // The computer goes on to a row of its own where large text leaves it no room.
        FlowRow(
            modifier = Modifier.fillMaxWidth(),
            horizontalArrangement = Arrangement.SpaceBetween,
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.align(Alignment.CenterVertically),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                ReviewItemLeadMark(item = item, allHostStates = allHostStates)
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .background(tagBg)
                        .padding(horizontal = 7.dp, vertical = 3.dp),
                ) {
                    Text(
                        text = row.kindLabel,
                        style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.SemiBold),
                        color = tagFg,
                    )
                }
                Text(
                    text = formatCompactRelativeMs(row.timestampMs, nowMs),
                    style = KettuType.tag.tabular,
                    color = colors.ink3,
                )
            }
            if (row.showHost) {
                Row(
                    modifier = Modifier.align(Alignment.CenterVertically),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    HostSystemIcon(system = row.hostPlatform, size = 11.dp, tint = colors.faint)
                    Text(
                        row.hostName,
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        Text(
            text = row.title,
            style = if (row.isTitleMono) {
                KettuType.mono.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold)
            } else {
                KettuType.navTitle.copy(fontSize = 18.sp, lineHeight = 24.sp, fontWeight = FontWeight.SemiBold)
            },
            color = colors.ink,
        )

        val meta = buildList {
            if (row.sourceLabel.isNotBlank()) add(row.sourceLabel)
            if (!row.projectLabel.isNullOrBlank()) add(row.projectLabel)
        }.joinToString(" · ")
        if (meta.isNotEmpty()) {
            Text(
                text = meta,
                style = KettuType.facts,
                color = colors.ink3,
            )
        }
    }
}

@Composable
private fun BlockingStageBody(
    app: AppModel,
    item: OverviewReviewItem.Blocking,
    allHostStates: Map<String, HostUiState>,
    answersByHost: Map<String, Map<String, SessionAnswers>>,
    requestSnapshot: RequestStore.Snapshot,
    connected: Boolean,
    busy: Boolean,
    onBusyChange: (Boolean) -> Unit,
    onError: (String?) -> Unit,
    onOpenSource: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onResolved: (label: String, declined: Boolean, undoSessionId: String?) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val entry = item.entry
    val req = entry.request
    val needItem = entry.needItem
    val bot = needItem.bot(allHostStates)
    val sessionAnswers = entry.sessionId?.let { answersByHost[item.host.id]?.get(it) } ?: SessionAnswers()

    when (req) {
        is ThreadRequest.Permission -> {
            val risk = remember(req.permission, req.tool.toolKind) {
                resolvePermissionRisk(req.permission, req.tool.toolKind)
            }
            val presentation = remember(req) { buildPermissionRequestPresentation(req) }
            val lastAgentText = entry.sessionId?.let { sid ->
                item.host.cachedLastAgentMessage(sid) ?: requestSnapshot.lastAgentTextFor(item.host.id, sid)
            }

            if (risk == PermissionRisk.DESTRUCTIVE) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.dangerTint)
                        .border(1.dp, colors.dangerBorder, RoundedCornerShape(10.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Alert, size = 15.dp, tint = colors.danger)
                        Text(
                            text = KettuStrings.t("Destructive action"),
                            style = KettuType.rowTitle.copy(fontSize = 13.5.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.danger,
                        )
                    }
                    Text(
                        text = KettuStrings.t("This action cannot be undone and cannot be batch-allowed. Review the command and target carefully before approving."),
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
            }

            PermissionRequestDetails(presentation = presentation, maxLines = 12)

            val facts = buildList {
                needItem.folder?.takeIf { it.isNotBlank() }?.let { dir ->
                    add(AgentInboxFact(label = KettuStrings.t("Directory"), value = dir, mono = true))
                }
                add(AgentInboxFact(label = KettuStrings.t("Computer"), value = item.hostState.name))
            }
            StageFactsTable(facts = facts)

            if (!lastAgentText.isNullOrBlank()) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp))
                        .padding(12.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = KettuStrings.t("What it just said"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink3,
                    )
                    Text(
                        text = lastAgentText.take(500),
                        style = KettuType.body.copy(fontSize = 13.5.sp),
                        color = colors.ink2,
                    )
                }
            }

            sessionAnswers.failure(req)?.let { err ->
                HostBanner(text = err)
            }
        }
        is ThreadRequest.PlanApproval -> {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.planPaper)
                    .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                    .padding(14.dp),
            ) {
                KettuMarkdown(markdown = req.plan.markdown)
            }
            sessionAnswers.failure(req)?.let { err ->
                HostBanner(text = err)
            }
        }
        else -> {
            val sid = entry.sessionId
            when {
                req != null && sid != null -> {
                    val sessionSummary = (needItem.kind as? NeedItem.Kind.Session)?.summary
                    val isBotWorkSession = sessionSummary?.isBotWork == true
                    val botMainTarget = resolveBotWorkMainAnswerSession(
                        isBotWorkSession = isBotWorkSession,
                        request = req,
                        needBot = bot,
                    )
                    val botHomeHost = (bot?.hostId ?: botMainTarget?.first)?.let { app.hostById(it) }
                    val botHomeState = botHomeHost?.state?.collectAsState()?.value
                    val matchingWorkReq = if (isBotWorkSession) {
                        findBotWorkRequest(
                            requests = botHomeState?.botRequests ?: item.hostState.botRequests,
                            workSessionId = sid,
                            explicitRequestId = sessionSummary?.bot?.requestId,
                        )
                    } else {
                        null
                    }
                    var directRestricted by remember(item.key) { mutableStateOf(false) }
                    val route = resolveBotWorkApprovalRoute(
                        isBotWorkSession = isBotWorkSession,
                        request = req,
                        workHostId = item.host.id,
                        workSessionId = sid,
                        workRequest = matchingWorkReq,
                        botHomeHostId = bot?.hostId ?: botMainTarget?.first,
                        botHomeHostOnline = botHomeHost?.isOnline == true,
                        botMainSessionId = botMainTarget?.second ?: bot?.bot?.mainSessionId,
                        directRestrictedByHost = directRestricted,
                    )
                    if (route is BotWorkApprovalRoute.FallbackBanner) {
                        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                            Text(
                                text = KettuStrings.t("Respond to this request in the Bot's chat."),
                                style = KettuType.facts,
                                color = colors.ink2,
                            )
                            KettuButton(
                                text = KettuStrings.t("Open Bot chat"),
                                icon = KettuIcon.Chat,
                                style = KettuButtonStyle.Primary,
                                onClick = onOpenSource,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        }
                    } else {
                        val directRoute = route as BotWorkApprovalRoute.Direct
                        val targetHost = if (botHomeHost != null && directRoute.targetHostId == botHomeHost.id) {
                            botHomeHost
                        } else {
                            item.host
                        }
                        val fallbackHost = directRoute.fallbackHostId?.let { fhid ->
                            if (fhid == botHomeHost?.id) botHomeHost else app.hostById(fhid)
                        }
                        val targetConnected = if (targetHost.id != item.host.id) targetHost.isOnline else connected
                        RequestInteractiveContent(
                            request = req,
                            compact = false,
                            hostState = item.hostState,
                            host = targetHost,
                            sessionId = directRoute.targetSessionId,
                            onOpenSession = onOpenSource,
                            onOpenRoutine = { rid -> onNavigate(AppRoute.RoutineDetail(item.host.id, rid)) },
                            onAnswer = { decision, payload ->
                                if (!targetConnected) return@RequestInteractiveContent
                                item.host.answers.answerWithFallback(
                                    trackingSessionId = sid,
                                    targetSessionId = directRoute.targetSessionId,
                                    targetClient = targetHost.client,
                                    request = req,
                                    decision = decision,
                                    payload = payload,
                                    fallbackClient = fallbackHost?.client,
                                    fallbackSessionId = directRoute.fallbackSessionId,
                                    onRestrictedFailure = { directRestricted = true },
                                    onAnswered = {
                                        app.requests.invalidateSession(item.host.id, sid)
                                        item.host.scheduleRefresh()
                                        val isDeclined = decision.contains("deny", true) ||
                                            decision.contains("reject", true) ||
                                            decision.contains("decline", true) ||
                                            decision == "discard"
                                        onResolved(
                                            if (isDeclined) KettuStrings.t("Declined") else KettuStrings.t("Answered"),
                                            isDeclined,
                                            if (!isDeclined) sid else null,
                                        )
                                    },
                                )
                            },
                        )
                    }
                }
                needItem.kind is NeedItem.Kind.Task -> {
                    val kind = needItem.kind
                    val view = requestSnapshot.taskViewFor(item.host.id, kind.task.id)
                    val need = needItem.taskNeed(view)
                    val askingQuestion = (need as? TaskNeed.Asking)?.question?.takeIf { it.isNotBlank() }
                        ?: if (need == null) kind.task.askingQuestionStep?.question?.takeIf { it.isNotBlank() } else null
                    val askingStepName = when {
                        need is TaskNeed.Asking -> {
                            val localeKey = if (KettuStrings.isChinese()) "zh-CN" else "en"
                            view?.workflow?.stepName(need.stepId, localeKey)
                                ?: kind.task.steps.firstOrNull { it.id == need.stepId }?.name
                                ?: need.stepId
                        }
                        askingQuestion != null -> kind.task.askingQuestionStep?.name.orEmpty()
                        else -> ""
                    }
                    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
                        if (askingQuestion != null) {
                            Text(
                                text = if (askingStepName.isNotBlank()) {
                                    KettuStrings.tf("Waiting for you · %@ (step)", askingStepName)
                                } else {
                                    KettuStrings.t("Waiting for you (step)")
                                },
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                            )
                            KettuMarkdown(
                                markdown = askingQuestion,
                                modifier = Modifier.fillMaxWidth(),
                            )
                            KettuButton(
                                text = KettuStrings.t("Open session to reply"),
                                icon = KettuIcon.Chat,
                                style = KettuButtonStyle.Primary,
                                maxLines = Int.MAX_VALUE,
                                onClick = onOpenSource,
                                modifier = Modifier.fillMaxWidth(),
                            )
                        } else {
                            Text(
                                text = view?.text?.takeIf { it.isNotBlank() } ?: kind.task.title,
                                style = KettuType.body,
                                color = colors.ink2,
                            )
                            when (need) {
                                is TaskNeed.Review -> {
                                    AnswerRow {
                                        KettuButton(
                                            text = KettuStrings.t("Approve"),
                                            style = KettuButtonStyle.Primary,
                                            enabled = connected && !busy,
                                            onClick = {
                                                onBusyChange(true)
                                                onError(null)
                                                scope.launch {
                                                    item.host.answers.givenHere(entry.id) {
                                                        runCatching {
                                                            item.host.client.reviewRound(kind.task.id, need.roundId, approve = true, note = null)
                                                        }
                                                    }.onSuccess {
                                                        item.host.scheduleRefresh()
                                                        onResolved(KettuStrings.t("Approved"), false, null)
                                                    }.onFailure {
                                                        onError(it.message)
                                                    }
                                                    onBusyChange(false)
                                                }
                                            },
                                            modifier = Modifier.mainAnswer().weight(1f),
                                        )
                                        KettuButton(
                                            text = KettuStrings.t("Open task"),
                                            style = KettuButtonStyle.Subtle,
                                            onClick = onOpenSource,
                                            modifier = Modifier.weight(1f),
                                        )
                                    }
                                }
                                is TaskNeed.Stuck -> {
                                    KettuButton(
                                        text = KettuStrings.t("Retry step"),
                                        style = KettuButtonStyle.Primary,
                                        enabled = connected && !busy,
                                        onClick = {
                                            onBusyChange(true)
                                            onError(null)
                                            scope.launch {
                                                item.host.answers.givenHere(entry.id) {
                                                    runCatching {
                                                        item.host.client.retryStep(kind.task.id, need.stepId, note = null)
                                                    }
                                                }.onSuccess {
                                                    item.host.scheduleRefresh()
                                                    onResolved(KettuStrings.t("Retry step"), false, null)
                                                }.onFailure {
                                                    onError(it.message)
                                                }
                                                onBusyChange(false)
                                            }
                                        },
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                                else -> {
                                    KettuButton(
                                        text = KettuStrings.t("Open task"),
                                        icon = KettuIcon.External,
                                        style = KettuButtonStyle.Primary,
                                        onClick = onOpenSource,
                                        modifier = Modifier.fillMaxWidth(),
                                    )
                                }
                            }
                        }
                    }
                }
                else -> {
                    KettuButton(
                        text = openSourceLabel(needItem, allHostStates),
                        icon = KettuIcon.External,
                        style = KettuButtonStyle.Primary,
                        onClick = onOpenSource,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }
}

private fun openSourceLabel(needItem: NeedItem, allHostStates: Map<String, HostUiState>): String = when (needItem.kind) {
    is NeedItem.Kind.Task -> KettuStrings.t("Open task")
    is NeedItem.Kind.BotMain -> KettuStrings.t("Open Bot")
    else -> if (needItem.bot(allHostStates) != null) KettuStrings.t("Open Bot") else KettuStrings.t("Open session")
}

@Composable
private fun BotWorktreeDeliveryStageBody(
    item: OverviewReviewItem.BotWorktreeDelivery,
) {
    val colors = Palette.colors
    val req = item.request
    val delivery = req.delivery
    val isHeld = delivery?.held == true
    val stuck = delivery?.stuck

    val explanation = when {
        isHeld -> KettuStrings.t("Held before merging. Continue to merge or pick another delivery option.")
        stuck != null -> KettuStrings.tf("%@ delivery stopped short", req.projectName.ifBlank { item.hostState.projectName(req.projectPath) })
        else -> KettuStrings.t("No automatic delivery rule is configured for this project. Choose how to deliver the worktree changes.")
    }

    Text(
        text = explanation,
        style = KettuType.body,
        color = colors.ink2,
    )

    if (!delivery?.checks.isNullOrEmpty()) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            delivery!!.checks.forEach { chk ->
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .background(if (chk.ok) colors.successTint else colors.dangerTint)
                        .border(0.5.dp, if (chk.ok) colors.successEdge else colors.dangerBorder, RoundedCornerShape(8.dp))
                        .padding(horizontal = 8.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(
                        icon = if (chk.ok) KettuIcon.Check else KettuIcon.Close,
                        size = 11.dp,
                        tint = if (chk.ok) colors.success else colors.danger,
                    )
                    Text(
                        text = if (chk.count != null) "${chk.name} (${chk.count})" else chk.name,
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium).tabular,
                        color = if (chk.ok) colors.success else colors.danger,
                    )
                }
            }
        }
    }

    val facts = buildList {
        delivery?.base?.takeIf { it.isNotBlank() }?.let { base ->
            add(AgentInboxFact(label = KettuStrings.t("Base branch"), value = base, mono = true))
        }
        val files = delivery?.files
        val added = delivery?.added
        val removed = delivery?.removed
        if (files != null || added != null || removed != null) {
            val scale = buildList {
                if (added != null || removed != null) add("+${added ?: 0} −${removed ?: 0}")
                if (files != null) add(KettuStrings.tf("%lld files (overview)", files.toLong()))
            }.joinToString(" · ")
            add(AgentInboxFact(label = KettuStrings.t("Changes scale"), value = scale, mono = true))
        }
        req.branch?.takeIf { it.isNotBlank() }?.let { branch ->
            add(AgentInboxFact(label = KettuStrings.t("Branch"), value = branch, mono = true))
        }
    }
    StageFactsTable(facts = facts)
}

@Composable
private fun AgentInboxStageBody(
    item: AgentInboxItem,
    selectedOptionId: String?,
    onPickOption: (String) -> Unit,
    onPickSuggestion: (String) -> Unit,
    onOpenLink: (String) -> Unit,
) {
    val colors = Palette.colors

    val itemContext = item.context
    if (!itemContext.isNullOrBlank()) {
        KettuMarkdown(markdown = itemContext)
    }

    if (item.kind == AgentInboxKind.DEFAULT_CHOSEN) {
        Text(
            text = KettuStrings.t("The agent already continued with the recommended default. Leave it as is, or pick another option to redirect it."),
            style = KettuType.facts,
            color = colors.ink2,
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.subtle)
                .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp))
                .padding(10.dp),
        )
    }

    item.link?.takeIf { isSafeAgentInboxUrl(it.url) }?.let { link ->
        val hostLabel = remember(link.url) {
            runCatching { URI(link.url).host ?: link.url }.getOrDefault(link.url)
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.subtle)
                .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                .clickable { onOpenLink(link.url) }
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Link, size = 15.dp, tint = colors.ink2)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = link.label,
                    style = KettuType.rowTitle.copy(fontSize = 13.5.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = link.subtitle?.takeIf { it.isNotBlank() } ?: hostLabel,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            KettuIconView(icon = KettuIcon.External, size = 13.dp, tint = colors.ink3)
        }
    }

    val itemOptions = item.options
    if (!itemOptions.isNullOrEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            itemOptions.forEachIndexed { idx, opt ->
                InboxOptionCard(
                    index = idx,
                    option = opt,
                    selected = selectedOptionId == opt.id,
                    onClick = { onPickOption(opt.id) },
                )
            }
        }
    }

    val itemFacts = item.facts
    if (!itemFacts.isNullOrEmpty()) {
        StageFactsTable(facts = itemFacts)
    }

    val itemSuggestions = item.suggestions
    if (!itemSuggestions.isNullOrEmpty()) {
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            Text(
                text = KettuStrings.t("Suggestions"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
            )
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                itemSuggestions.forEach { sug ->
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
                            .clickable { onPickSuggestion(sug) }
                            .padding(horizontal = 11.dp, vertical = 6.dp),
                    ) {
                        Text(
                            text = sug,
                            style = KettuType.facts.copy(fontSize = 12.5.sp),
                            color = colors.ink,
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun InboxOptionCard(
    index: Int,
    option: AgentInboxOption,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(if (selected) colors.selected else colors.card)
            .border(if (selected) 1.dp else 0.5.dp, if (selected) colors.ink else colors.line, shape)
            .clickable(onClick = onClick)
            .padding(12.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(22.dp)
                .clip(CircleShape)
                .background(if (selected) colors.inkFill else colors.subtle),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = "${index + 1}",
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                color = if (selected) colors.onFill else colors.ink2,
            )
        }
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = option.title,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    modifier = Modifier.weight(1f, fill = false),
                )
                if (option.recommended == true) {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(5.dp))
                            .background(colors.primaryBg)
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Recommended"),
                            style = KettuType.tag.copy(fontSize = 10.5.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                        )
                    }
                }
            }
            val optSummary = option.summary
            if (!optSummary.isNullOrBlank()) {
                Text(
                    text = optSummary,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }
            option.pros?.take(3)?.forEach { pro ->
                Text(
                    text = "+ $pro",
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.success,
                )
            }
            option.cons?.take(3)?.forEach { con ->
                Text(
                    text = "– $con",
                    style = KettuType.facts.copy(fontSize = 12.sp),
                    color = colors.danger,
                )
            }
        }
    }
}

@Composable
private fun StageFactsTable(facts: List<AgentInboxFact>) {
    if (facts.isEmpty()) return
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp)),
    ) {
        facts.forEachIndexed { idx, fact ->
            if (idx > 0) {
                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    text = fact.label,
                    style = KettuType.tag,
                    color = colors.ink3,
                    modifier = Modifier.width(84.dp),
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = fact.value,
                    style = if (fact.mono == true) KettuType.code else KettuType.facts,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

// ============================================================================
// Sticky Unified Bottom Action Docks
// ============================================================================

@Composable
private fun StageNoteInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(9.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.line, RoundedCornerShape(9.dp))
            .padding(horizontal = 11.dp, vertical = 9.dp),
    ) {
        if (value.isEmpty()) {
            Text(
                text = placeholder,
                style = KettuType.body.copy(fontSize = 13.5.sp),
                color = colors.faint,
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            textStyle = KettuType.body.copy(fontSize = 13.5.sp, color = colors.ink),
            cursorBrush = SolidColor(colors.ink),
            maxLines = 3,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun PermissionStickyDock(
    request: ThreadRequest.Permission,
    onOpenSession: () -> Unit,
    connected: Boolean,
    busy: Boolean,
    note: String,
    onNoteChange: (String) -> Unit,
    onLater: () -> Unit,
    onAnswerPermission: (decision: String, payload: Map<String, Any?>, label: String, declined: Boolean) -> Unit,
) {
    val colors = Palette.colors
    val options = request.permission.options
    val allowOnceOpt = options.firstOrNull { it.kind == PermissionKind.ALLOW_ONCE } ?: options.firstOrNull { it.kind.allows }
    val opens = remember(request) {
        allowStep(buildPermissionRequestPresentation(request), inOwnSession = false) == AllowStep.OPEN
    }
    val allowAlwaysOpt = options.firstOrNull { it.kind == PermissionKind.ALLOW_ALWAYS }.takeIf { !opens }
    val denyOpt = options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE } ?: options.firstOrNull { !it.kind.allows }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.card)
            .dropsPausedTaps()
            .navigationBarsPadding(),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            StageNoteInput(
                value = note,
                onValueChange = onNoteChange,
                placeholder = KettuStrings.t("Optional note or revision feedback…"),
            )
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Later (overview)"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    onClick = onLater,
                )
                KettuButton(
                    text = KettuStrings.t(permissionKindLabelKey(denyOpt?.kind ?: PermissionKind.REJECT_ONCE)),
                    style = KettuButtonStyle.Danger,
                    compact = true,
                    enabled = connected && !busy,
                    onClick = {
                        val decision = denyOpt?.kind?.rawValue ?: "reject_once"
                        val payload = if (denyOpt != null) mapOf<String, Any?>("optionId" to denyOpt.id) else emptyMap()
                        onAnswerPermission(decision, payload, KettuStrings.t("Denied"), true)
                    },
                )
                if (allowAlwaysOpt != null) {
                    KettuButton(
                        text = KettuStrings.t("Always allow"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = connected && !busy,
                        onClick = {
                            onAnswerPermission(
                                allowAlwaysOpt.kind.rawValue,
                                mapOf("optionId" to allowAlwaysOpt.id),
                                KettuStrings.t("Always allow"),
                                false,
                            )
                        },
                    )
                }
                KettuButton(
                    text = KettuStrings.t(if (opens) "Open session" else "Allow once"),
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = opens || (connected && !busy),
                    onClick = {
                        if (opens) {
                            onOpenSession()
                            return@KettuButton
                        }
                        val decision = allowOnceOpt?.kind?.rawValue ?: "allow_once"
                        val payload = if (allowOnceOpt != null) mapOf<String, Any?>("optionId" to allowOnceOpt.id) else emptyMap()
                        onAnswerPermission(decision, payload, KettuStrings.t("Allow once"), false)
                    },
                )
            }
        }
    }
}

@Composable
private fun PlanApprovalStickyDock(
    connected: Boolean,
    busy: Boolean,
    note: String,
    onNoteChange: (String) -> Unit,
    onLater: () -> Unit,
    onApprove: () -> Unit,
    onRequestChanges: () -> Unit,
) {
    val colors = Palette.colors
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.card)
            .dropsPausedTaps()
            .navigationBarsPadding(),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            StageNoteInput(
                value = note,
                onValueChange = onNoteChange,
                placeholder = KettuStrings.t("Optional note or revision feedback…"),
            )
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Later (overview)"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    onClick = onLater,
                )
                KettuButton(
                    text = KettuStrings.t("Request changes"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = connected && !busy,
                    onClick = onRequestChanges,
                )
                KettuButton(
                    text = KettuStrings.t("Approve plan"),
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = connected && !busy,
                    onClick = onApprove,
                )
            }
        }
    }
}

@Composable
private fun BotWorktreeDeliveryStickyDock(
    item: OverviewReviewItem.BotWorktreeDelivery,
    connected: Boolean,
    busy: Boolean,
    onAction: (BotDeliveryAction, String) -> Unit,
) {
    val colors = Palette.colors
    val delivery = item.request.delivery
    val isHeld = delivery?.held == true
    val mergeLabel = delivery?.base?.takeIf { it.isNotBlank() }?.let {
        KettuStrings.tf("Merge into %@", it)
    } ?: KettuStrings.t("Direct merge")

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.card)
            .dropsPausedTaps()
            .navigationBarsPadding(),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        AnswerRow(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
        ) {
            KettuButton(
                text = KettuStrings.t("Discard worktree"),
                style = KettuButtonStyle.Danger,
                compact = true,
                enabled = connected && !busy,
                onClick = { onAction(BotDeliveryAction.DISCARD, KettuStrings.t("Discard worktree")) },
            )
            if (delivery?.hasPr != true) {
                KettuButton(
                    text = KettuStrings.t("Push & open PR"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = connected && !busy,
                    onClick = { onAction(BotDeliveryAction.PUSH_PR, KettuStrings.t("Push & open PR")) },
                )
            }
            if (isHeld) {
                KettuButton(
                    text = KettuStrings.t("Continue merge"),
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = connected && !busy,
                    loading = busy,
                    onClick = { onAction(BotDeliveryAction.CONTINUE, KettuStrings.t("Continue merge")) },
                )
            } else {
                KettuButton(
                    text = mergeLabel,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = connected && !busy,
                    loading = busy,
                    onClick = { onAction(BotDeliveryAction.MERGE, mergeLabel) },
                )
            }
        }
    }
}

@Composable
private fun AgentInboxStickyDock(
    item: AgentInboxItem,
    selectedOptionId: String?,
    draftText: String,
    onDraftTextChange: (String) -> Unit,
    connected: Boolean,
    busy: Boolean,
    onLater: () -> Unit,
    onArchive: () -> Unit,
    onDecline: () -> Unit,
    onPrimary: () -> Unit,
) {
    val colors = Palette.colors
    val mode = remember(item) { agentInboxViewModeOf(item) }
    val primary = remember(item, selectedOptionId, draftText) {
        resolveAgentInboxPrimary(item, selectedOptionId, draftText)
    }
    val primaryLabel = when (primary.action) {
        AgentInboxPrimaryAction.ARCHIVE -> KettuStrings.t("Archive")
        AgentInboxPrimaryAction.APPROVE -> KettuStrings.t("Approve")
        AgentInboxPrimaryAction.KEEP_DEFAULT -> KettuStrings.t("Keep default")
        AgentInboxPrimaryAction.SEND -> KettuStrings.t("Send")
    }
    val placeholder = if (mode == AgentInboxViewMode.QUESTION) {
        KettuStrings.t("Write your answer…")
    } else {
        KettuStrings.t("Optional note or revision feedback…")
    }
    val showDecline = mode == AgentInboxViewMode.APPROVAL || item.kind == AgentInboxKind.DEFAULT_CHOSEN

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.card)
            .dropsPausedTaps()
            .navigationBarsPadding(),
    ) {
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            StageNoteInput(
                value = draftText,
                onValueChange = onDraftTextChange,
                placeholder = placeholder,
            )
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Later (overview)"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = connected && !busy,
                    onClick = onLater,
                )
                if (showDecline) {
                    KettuButton(
                        text = KettuStrings.t("Decline"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = connected && !busy,
                        onClick = onDecline,
                    )
                } else if (primary.action != AgentInboxPrimaryAction.ARCHIVE) {
                    KettuButton(
                        text = KettuStrings.t("Archive"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = connected && !busy,
                        onClick = onArchive,
                    )
                }
                KettuButton(
                    text = primaryLabel,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = connected && !busy,
                    loading = busy,
                    onClick = onPrimary,
                )
            }
        }
    }
}
