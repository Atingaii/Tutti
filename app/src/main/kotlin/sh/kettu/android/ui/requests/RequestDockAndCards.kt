package cn.sparkon.tutti.ui.requests

import android.content.Intent
import android.net.Uri
import androidx.compose.animation.AnimatedContent
import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.animation.togetherWith
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.LocalIndication
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.interaction.MutableInteractionSource
import androidx.compose.foundation.interaction.collectIsPressedAsState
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
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateMapOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.TextStyle
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.KeyboardType
import androidx.compose.ui.text.input.PasswordVisualTransformation
import androidx.compose.ui.text.input.VisualTransformation
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.answerKey
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.bots.botWorkPermission
import cn.sparkon.tutti.ui.bots.resolveBotWorkApprovalSubRequest
import cn.sparkon.tutti.ui.common.AnnounceItemByItself
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.AnswerPauseScope
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.AnswerableItem
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.secretFieldKeyboardOptions
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.kettuSwitchRow
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.LocalAnswerPause
import cn.sparkon.tutti.ui.common.answerPauseAlpha
import cn.sparkon.tutti.ui.common.answersPaused
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import cn.sparkon.tutti.ui.common.isRejectRequestDecision
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.rememberKettuHaptics
import cn.sparkon.tutti.ui.common.view
import cn.sparkon.tutti.ui.hosts.HostBanner
import cn.sparkon.tutti.ui.routines.RoutineChangeRequestBody
import cn.sparkon.tutti.ui.routines.routineChangeActionTitle
import cn.sparkon.tutti.ui.session.McpChangeDock
import cn.sparkon.tutti.ui.session.SshAccessDockBody
import cn.sparkon.tutti.ui.session.SshExecDockBody
import cn.sparkon.tutti.ui.session.SshRolloutDockBody
import cn.sparkon.tutti.ui.session.isSshCanaryFailed
import cn.sparkon.tutti.ui.session.mcpChangeHeadline
import cn.sparkon.tutti.ui.session.sshAccessHeadline
import cn.sparkon.tutti.ui.session.sshExecHeadline
import cn.sparkon.tutti.ui.session.sshRolloutHeadline
import cn.sparkon.tutti.ui.settings.formatByteSize
import sh.kettu.kit.model.BotChangeEntry
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.ControlAskEntry
import sh.kettu.kit.model.ControlSurface
import sh.kettu.kit.model.DecisionEntry
import sh.kettu.kit.model.DeviceAccessEntry
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.FileAccessCategory
import sh.kettu.kit.model.FileAccessEntry
import sh.kettu.kit.model.FileAccessMode
import sh.kettu.kit.model.FormField
import sh.kettu.kit.model.FormValue
import sh.kettu.kit.model.HostRequestEntry
import sh.kettu.kit.model.KETTU_ALLOW_BOT_MCP_OPTION_ID
import sh.kettu.kit.model.KETTU_ALLOW_SESSION_OPTION_ID
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.MarketPublishEntry
import sh.kettu.kit.model.MemoryWriteEntry
import sh.kettu.kit.model.PendingElicitation
import sh.kettu.kit.model.PendingPermission
import sh.kettu.kit.model.PendingQuestion
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionRisk
import sh.kettu.kit.model.PlanDiff
import sh.kettu.kit.model.PlanLine
import sh.kettu.kit.model.ProblemReportEntry
import sh.kettu.kit.model.ProjectHooksEntry
import sh.kettu.kit.model.ProjectMcpEntry
import sh.kettu.kit.model.QuestionAnswer
import sh.kettu.kit.model.SettingsChangeEntry
import sh.kettu.kit.model.SurfaceAccessEntry
import sh.kettu.kit.model.ThreadRequest
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.WorkflowSuggestion
import sh.kettu.kit.model.describeFileAccessPath
import sh.kettu.kit.model.inferFileAccessHomeDir
import sh.kettu.kit.model.resolvePermissionRisk
import kotlin.math.ceil
import cn.sparkon.tutti.ui.common.AlertDialog

// ============================================================================
// 全部 15 种 ThreadRequest 底部回答停靠区（RequestDock）与 Home 卡片（InlinePendingRequestCard）
// 1:1 复刻 iOS RequestDock.swift / RequestCard.swift / WaitingCards.swift
// ============================================================================

/**
 * 会话页底部请求停靠区（代替 Composer 展示）：
 * - 支持多请求 `< 1 / 3 >` 翻页指示与左右切换
 * - 支持 "Reply instead" 临时切换回输入框（用文字回复替代审批）
 * - 完整覆盖全部 15 种 `ThreadRequest` 交互形态
 */
@Composable
internal fun RequestDock(
    requests: List<ThreadRequest>,
    /** Kept by the page, which tells it while the composer stands here instead. */
    pause: AnswerPause,
    activeIndex: Int,
    onSelectIndex: (Int) -> Unit,
    replyInstead: Boolean,
    onToggleReplyInstead: (Boolean) -> Unit,
    onAnswer: (ThreadRequest, String, Map<String, Any?>) -> Unit,
    modifier: Modifier = Modifier,
    allowReplyInstead: Boolean = true,
    failure: (ThreadRequest) -> String? = { null },
    problemReportSaveOnly: Boolean = false,
    problemReportBusy: String? = null,
    onProblemReportSend: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onProblemReportSave: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onProblemReportEdit: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onJumpToEntry: ((String) -> Unit)? = null,
    hostState: HostUiState? = null,
    onOpenRoutine: ((String) -> Unit)? = null,
    onEditBotChange: ((cn.sparkon.tutti.ui.bots.NewBotPrefill) -> Unit)? = null,
    sessionId: String? = null,
    host: HostModel? = null,
    selectedDecisionOptionId: ((String) -> String?)? = null,
    onSelectDecisionOption: ((entryId: String, optionId: String) -> Unit)? = null,
    onOpenDecisionCompare: ((DecisionEntry) -> Unit)? = null,
    onOpenWorkSession: ((hostId: String?, sessionId: String) -> Unit)? = null,
) {
    if (requests.isEmpty()) return
    val colors = Palette.colors
    val haptics = rememberKettuHaptics()
    val safeIndex = activeIndex.coerceIn(0, requests.lastIndex)
    val current = requests[safeIndex]

    val density = LocalDensity.current
    val imeBottomPx = WindowInsets.ime.getBottom(density)
    pause.show(
        item = AnswerableItem(
            id = current.answerKey,
            // Answering one request here opens the way only to the next of the session's own requests.
            mayFollowAnswer = current !is ThreadRequest.BotWorkRequest && current !is ThreadRequest.Decision,
        ) {
            host != null && sessionId != null && host.answers.answeredHere(sessionId, current)
        },
        waiting = requests.map { it.answerKey },
        keyboardUp = imeBottomPx > 0,
    )
    // The keyboard goes with the composer, and the answers come down with it.
    pause.settle(moving = pause.whileWriting && imeBottomPx > 0, place = imeBottomPx)
    val pauseView = pause.view()
    AnnounceItemByItself(pauseView, formatRequestHeaderHeadline(requestHeadline(current, hostState?.name)))

    val dockShape = RoundedCornerShape(30.dp)
    val screenHeightDp = LocalConfiguration.current.screenHeightDp
    val imeBottomDp = with(density) { imeBottomPx.toDp().value }
    val visibleBudgetDp = (screenHeightDp - imeBottomDp - 140f).coerceAtLeast(200f)
    val preferredMaxHeight = minOf(
        resolveRequestDockMaxHeightDp(screenHeightDp),
        visibleBudgetDp,
    ).dp
    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 8.dp, vertical = 2.dp),
    ) {
        val resolvedMaxHeight = if (constraints.hasBoundedHeight && maxHeight > 0.dp) {
            minOf(maxHeight, preferredMaxHeight)
        } else {
            preferredMaxHeight
        }
        val bodyScrollState = rememberScrollState()
        LaunchedEffect(current.answerKey) {
            bodyScrollState.scrollTo(0)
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
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // Header row: icon, clamped 2-line headline, and pager / countdown / Reply instead.
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.Top,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .padding(top = 1.dp)
                            .size(24.dp)
                            .clip(RoundedCornerShape(7.dp))
                            .background(colors.attTint),
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = requestIcon(current),
                            size = 14.dp,
                            tint = colors.attDot,
                        )
                    }
                    Text(
                        text = formatRequestHeaderHeadline(requestHeadline(current, hostState?.name)),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp),
                        color = colors.ink,
                        maxLines = REQUEST_HEADER_MAX_LINES,
                        overflow = TextOverflow.Ellipsis,
                        softWrap = true,
                        modifier = Modifier.weight(1f),
                    )

                    // Multi-request pager control < 1 / 3 >
                    if (requests.size > 1) {
                        RequestPagerBar(
                            index = safeIndex,
                            count = requests.size,
                            onPrev = {
                                haptics.segmentTick()
                                onSelectIndex((safeIndex - 1 + requests.size) % requests.size)
                            },
                            onNext = {
                                haptics.segmentTick()
                                onSelectIndex((safeIndex + 1) % requests.size)
                            },
                        )
                    } else {
                        val expires = requestEndsAt(current, hostState)
                        if (expires != null) {
                            RequestCountdownChip(
                                endsAtMs = expires,
                                isSettings = current is ThreadRequest.SettingsChange ||
                                    current is ThreadRequest.RoutineChange ||
                                    current is ThreadRequest.BotChange ||
                                    current is ThreadRequest.McpChange,
                            )
                        } else if (allowReplyInstead && supportsReplyInstead(current)) {
                            Row(
                                modifier = Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable { onToggleReplyInstead(!replyInstead) }
                                    .padding(horizontal = 6.dp, vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(4.dp),
                            ) {
                                KettuIconView(
                                    icon = KettuIcon.Keyboard,
                                    size = 14.dp,
                                    tint = colors.ink2,
                                )
                                Text(
                                    text = KettuStrings.t("Reply instead"),
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                )
                            }
                        }
                    }
                }

                // Secondary row for countdown / Reply instead when pager occupies the header's trailing slot.
                if (requests.size > 1) {
                    val expires = requestEndsAt(current, hostState)
                    val showReplyToggle = allowReplyInstead && supportsReplyInstead(current)
                    if (expires != null || showReplyToggle) {
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.SpaceBetween,
                        ) {
                            if (expires != null) {
                                RequestCountdownChip(
                                    endsAtMs = expires,
                                    isSettings = current is ThreadRequest.SettingsChange ||
                                        current is ThreadRequest.RoutineChange ||
                                        current is ThreadRequest.BotChange ||
                                        current is ThreadRequest.McpChange,
                                )
                            } else {
                                Spacer(Modifier.width(1.dp))
                            }
                            if (showReplyToggle) {
                                Row(
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(8.dp))
                                        .clickable { onToggleReplyInstead(!replyInstead) }
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                    verticalAlignment = Alignment.CenterVertically,
                                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                                ) {
                                    KettuIconView(icon = KettuIcon.Keyboard, size = 13.dp, tint = colors.ink3)
                                    Text(
                                        text = KettuStrings.t("Reply instead"),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }
                }

                // Scrollable body: hugs short requests tightly while keeping header pinned and
                // actions reachable whenever previews expand or viewport height is constrained.
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .dropsPausedTaps(pause)
                        .verticalScroll(bodyScrollState),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    AnimatedContent(
                        targetState = current,
                        transitionSpec = { fadeIn() togetherWith fadeOut() },
                        contentKey = { it.answerKey },
                        label = "requestDockBody",
                    ) { req ->
                        AnswerPauseScope(pauseView) {
                            RequestInteractiveContent(
                                request = req,
                                compact = false,
                                onAnswer = { decision, payload -> onAnswer(req, decision, payload) },
                                onOpenSession = (req as? ThreadRequest.BotWorkRequest)?.entry
                                    ?.takeIf { it.workSessionId.isNotBlank() && botWorkPermission(it) != null }
                                    ?.let { work ->
                                        onOpenWorkSession?.let { open -> { open(work.workHostId, work.workSessionId) } }
                                    },
                                inOwnSession = true,
                                problemReportSaveOnly = problemReportSaveOnly,
                                problemReportBusy = problemReportBusy,
                                onProblemReportSend = onProblemReportSend,
                                onProblemReportSave = onProblemReportSave,
                                onProblemReportEdit = onProblemReportEdit,
                                onJumpToEntry = onJumpToEntry,
                                hostState = hostState,
                                onOpenRoutine = onOpenRoutine,
                                onEditBotChange = onEditBotChange,
                                sessionId = sessionId,
                                host = host,
                                selectedDecisionOptionId = selectedDecisionOptionId,
                                onSelectDecisionOption = onSelectDecisionOption,
                                onOpenDecisionCompare = onOpenDecisionCompare,
                            )
                        }
                    }

                    failure(current)?.let { HostBanner(text = it) }
                }
            }
        }
    }
}

/**
 * A waiting request on Home's Needs you card, answered with the session dock's own bodies and the
 * request's real options. What needs the whole session to read or answer opens it instead.
 */
@Composable
fun InlinePendingRequestCard(
    request: ThreadRequest,
    failure: String?,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    onOpenSession: () -> Unit,
    modifier: Modifier = Modifier,
    hostState: HostUiState? = null,
    onOpenRoutine: ((String) -> Unit)? = null,
    onEditBotChange: ((cn.sparkon.tutti.ui.bots.NewBotPrefill) -> Unit)? = null,
    sessionId: String? = null,
    host: HostModel? = null,
    selectedDecisionOptionId: ((String) -> String?)? = null,
    onSelectDecisionOption: ((entryId: String, optionId: String) -> Unit)? = null,
    onOpenDecisionCompare: ((DecisionEntry) -> Unit)? = null,
) {
    val colors = Palette.colors
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Row(
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(
                icon = requestIcon(request),
                size = 15.dp,
                tint = colors.attDot,
                modifier = Modifier.padding(top = 2.dp),
            )
            Text(
                text = formatRequestHeaderHeadline(requestHeadline(request, hostState?.name)),
                style = KettuType.buttonSmall,
                color = colors.ink,
                maxLines = REQUEST_HEADER_MAX_LINES,
                overflow = TextOverflow.Ellipsis,
                softWrap = true,
                modifier = Modifier.weight(1f),
            )
        }
        if (answersOnCard(request)) {
            RequestInteractiveContent(
                request = request,
                compact = true,
                onAnswer = onAnswer,
                onOpenSession = onOpenSession,
                hostState = hostState,
                onOpenRoutine = onOpenRoutine,
            )
        } else {
            KettuButton(
                text = KettuStrings.t("Open session"),
                icon = KettuIcon.External,
                style = KettuButtonStyle.Primary,
                compact = true,
                onClick = onOpenSession,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        if (failure != null) HostBanner(text = failure)
    }
}

/** An MCP server's form or page, a publish, a problem report and a workflow suggestion are answered in their session. */
private fun answersOnCard(request: ThreadRequest): Boolean = when (request) {
    is ThreadRequest.Elicitation,
    is ThreadRequest.MarketPublish,
    is ThreadRequest.ProblemReport,
    is ThreadRequest.WorkflowProposal,
    is ThreadRequest.GenUi,
    is ThreadRequest.Decision,
    -> false
    is ThreadRequest.BotWorkRequest -> request.entry.permission?.elicitation == null
    else -> true
}

// ============================================================================
// 全部 15 种请求交互实现分发
// ============================================================================

@Composable
internal fun RequestInteractiveContent(
    request: ThreadRequest,
    compact: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    onOpenSession: (() -> Unit)?,
    problemReportSaveOnly: Boolean = false,
    problemReportBusy: String? = null,
    onProblemReportSend: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onProblemReportSave: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onProblemReportEdit: ((ThreadRequest.ProblemReport) -> Unit)? = null,
    onJumpToEntry: ((String) -> Unit)? = null,
    hostState: HostUiState? = null,
    onOpenRoutine: ((String) -> Unit)? = null,
    onEditBotChange: ((cn.sparkon.tutti.ui.bots.NewBotPrefill) -> Unit)? = null,
    sessionId: String? = null,
    host: HostModel? = null,
    selectedDecisionOptionId: ((String) -> String?)? = null,
    onSelectDecisionOption: ((entryId: String, optionId: String) -> Unit)? = null,
    onOpenDecisionCompare: ((DecisionEntry) -> Unit)? = null,
    inOwnSession: Boolean = false,
) {
    val haptics = rememberKettuHaptics()
    val pause = LocalAnswerPause.current?.pause
    val hapticOnAnswer: (String, Map<String, Any?>) -> Unit = answer@{ decision, payload ->
        // Also for what is not a tap, such as a screen reader's or a keyboard's click.
        if (pause?.active == true) return@answer
        if (isRejectRequestDecision(decision)) {
            haptics.reject()
        } else {
            haptics.confirm()
        }
        onAnswer(decision, payload)
    }
    when (request) {
        is ThreadRequest.Permission ->
            PermissionRequestBody(request, compact, hapticOnAnswer, inOwnSession, onOpenSession)
        is ThreadRequest.Questions -> QuestionsRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.PlanApproval -> PlanApprovalRequestBody(request, compact, hapticOnAnswer, onOpenSession)
        is ThreadRequest.Elicitation -> ElicitationRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.DeviceAccess -> DeviceAccessRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.ProjectMcp -> ProjectMcpRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.HostAccess -> HostAccessRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.MemoryProposal -> MemoryProposalRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.ControlStep -> ControlStepRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.ProjectHooks -> ProjectHooksRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.ProblemReport -> ProblemReportRequestBody(
            request = request,
            compact = compact,
            saveOnly = problemReportSaveOnly,
            busy = problemReportBusy,
            onSend = {
                if (onProblemReportSend != null) onProblemReportSend(request) else onOpenSession?.invoke()
            },
            onSave = {
                if (onProblemReportSave != null) onProblemReportSave(request) else onOpenSession?.invoke()
            },
            onEdit = { onProblemReportEdit?.invoke(request) },
            onDecline = { hapticOnAnswer("skipped", emptyMap()) },
        )
        is ThreadRequest.MarketPublish -> MarketPublishRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.SettingsChange -> SettingsChangeRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.SurfaceAccess -> SurfaceAccessRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.WorkflowProposal -> WorkflowProposalRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.BotChange -> BotChangeRequestBody(
            request = request,
            compact = compact,
            onAnswer = hapticOnAnswer,
            onEditFirst = onEditBotChange,
            sessionId = sessionId,
        )
        is ThreadRequest.BotTargetAccess -> BotTargetAccessRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.BotSshAccess -> BotSshAccessRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.BotChannelReply -> BotChannelReplyRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.BotWorkRequest -> BotWorkRequestBody(request, compact, hapticOnAnswer, onOpenSession)
        is ThreadRequest.BotDelivery -> BotDeliveryRequestBody(request, compact, hapticOnAnswer)
        is ThreadRequest.RoutineChange -> RoutineChangeRequestBody(
            entry = request.entry,
            compact = compact,
            onAnswer = hapticOnAnswer,
            hostState = hostState,
            onOpenRoutine = onOpenRoutine,
        )
        is ThreadRequest.McpChange -> McpChangeDock(
            entry = request.entry,
            hostState = hostState,
            compact = compact,
            onAnswer = hapticOnAnswer,
        )
        is ThreadRequest.GenUi -> GenUiRequestBody(request, hapticOnAnswer, onJumpToEntry, onOpenSession)
        is ThreadRequest.SshAccess -> SshAccessDockBody(
            entry = request.entry,
            hostName = hostState?.name,
            compact = compact,
            onAnswer = hapticOnAnswer,
        )
        is ThreadRequest.SshExec -> SshExecDockBody(
            entry = request.entry,
            hostName = hostState?.name,
            compact = compact,
            onAnswer = hapticOnAnswer,
        )
        is ThreadRequest.SshRollout -> SshRolloutDockBody(
            entry = request.entry,
            compact = compact,
            onAnswer = hapticOnAnswer,
        )
        is ThreadRequest.Decision -> DecisionDockBody(
            request = request,
            compact = compact,
            host = host,
            sessionId = sessionId,
            selectedOptionId = selectedDecisionOptionId?.invoke(request.entry.id),
            onSelectOption = onSelectDecisionOption?.let { cb -> { optId -> cb(request.entry.id, optId) } },
            onOpenCompare = onOpenDecisionCompare?.let { cb -> { cb(request.entry) } },
            onAnswer = hapticOnAnswer,
        )
        is ThreadRequest.FileAccess -> FileAccessRequestBody(
            entry = request.entry,
            compact = compact,
            hostName = hostState?.name,
            onDecline = { hapticOnAnswer("decline", emptyMap()) },
        )
    }
}

// ----------------------------------------------------------------------------
// 1. Permission: readable target command/path/diff preview and full-width options
// ----------------------------------------------------------------------------

@Composable
private fun PermissionRequestBody(
    request: ThreadRequest.Permission,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    inOwnSession: Boolean,
    onOpenSession: (() -> Unit)?,
) {
    val colors = Palette.colors
    val tool = request.tool
    val options = request.permission.options
    var noteMode by remember(request.id) { mutableStateOf(false) }
    var noteText by remember(request.id) { mutableStateOf("") }

    val firstDiff = remember(tool) {
        tool.content.firstOrNull { it is ToolContent.Diff } as? ToolContent.Diff
    }
    val risk = remember(request.permission, tool.toolKind) {
        resolvePermissionRisk(request.permission, tool.toolKind)
    }
    val presentation = remember(request) { buildPermissionRequestPresentation(request) }
    val allowStep = allowStep(presentation, inOwnSession)
    val orderedOptions = remember(options, risk, allowStep) {
        orderPermissionOptions(options, risk).filter { allowStep != AllowStep.OPEN || !it.option.kind.allows }
    }
    var unseenAllow by remember(request.id) { mutableStateOf<Pair<String, Map<String, Any?>>?>(null) }
    val onAllow: (String, Map<String, Any?>) -> Unit = { decision, payload ->
        if (allowStep == AllowStep.CONFIRM) unseenAllow = decision to payload else onAnswer(decision, payload)
    }
    unseenAllow?.let { (decision, payload) ->
        AllowUnseenDialog(
            presentation = presentation,
            onConfirm = {
                unseenAllow = null
                onAnswer(decision, payload)
            },
            onDismiss = { unseenAllow = null },
        )
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // Clarify what kind of permission is being requested above the target preview.
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            KettuTag(
                text = KettuStrings.t(presentation.actionTagKey),
                color = colors.att,
                background = colors.attTint,
            )
            if (firstDiff != null) {
                val diff = remember(firstDiff) { firstDiff.computeLineDiff() }
                if (diff.insertions > 0) {
                    Text("+${diff.insertions}", style = KettuType.code.copy(fontSize = 12.sp), color = colors.added)
                }
                if (diff.deletions > 0) {
                    Text("−${diff.deletions}", style = KettuType.code.copy(fontSize = 12.sp), color = colors.removed)
                }
            }
            if (risk != PermissionRisk.SAFE) {
                Spacer(modifier = Modifier.weight(1f))
                PermissionRiskTag(risk = risk)
            }
        }

        // File diff preview or full wrapped command/path preview box (selectable and expandable).
        if (firstDiff != null) {
            val diff = remember(firstDiff) { firstDiff.computeLineDiff() }
            SelectableAsSent(firstDiff.path) {
                Text(
                    text = visibleRequestText(firstDiff.path),
                    style = KettuType.code.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            CompactDiffPreview(diff = diff, maxLines = if (compact) 6 else 10)
        }
        PermissionRequestDetails(
            presentation = presentation,
            maxLines = if (compact) 4 else 6,
            diffPath = firstDiff?.path,
        )

        // Reject-with-note input flow.
        if (noteMode) {
            RequestTextInputBox(
                value = noteText,
                onValueChange = { noteText = it },
                placeholder = KettuStrings.t("Tell the agent what to do instead…"),
                singleLine = false,
            )
            AdaptiveRequestActionBar(
                compact = compact,
                secondaryText = KettuStrings.t("Back"),
                onSecondaryClick = { noteMode = false },
                primaryText = KettuStrings.t("Send feedback"),
                primaryStyle = KettuButtonStyle.Danger,
                primaryIcon = KettuIcon.Send,
                primaryEnabled = noteText.isNotBlank(),
                onPrimaryClick = {
                    val rejectOpt = options.firstOrNull { it.note == true }
                        ?: options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE }
                        ?: options.firstOrNull { !it.kind.allows }
                    val decision = rejectOpt?.kind?.rawValue ?: "reject_once"
                    val payload = buildMap<String, Any?> {
                        if (rejectOpt != null) put("optionId", rejectOpt.id)
                        put("note", noteText.trim())
                    }
                    onAnswer(decision, payload)
                },
            )
        } else {
            if (allowStep == AllowStep.OPEN && onOpenSession != null) {
                KettuButton(
                    text = KettuStrings.t("Open session"),
                    icon = KettuIcon.External,
                    style = KettuButtonStyle.Primary,
                    compact = compact,
                    onClick = onOpenSession,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (orderedOptions.isEmpty()) {
                if (allowStep == AllowStep.OPEN) {
                    PermissionActionCardButton(
                        label = KettuStrings.t("Deny"),
                        description = null,
                        role = PermissionActionRole.Destructive,
                        onClick = { onAnswer("reject_once", emptyMap()) },
                    )
                } else if (risk == PermissionRisk.DESTRUCTIVE) {
                    Column(
                        modifier = Modifier.fillMaxWidth(),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        PermissionActionCardButton(
                            label = KettuStrings.t("Allow once"),
                            description = null,
                            role = PermissionActionRole.DestructiveAllow,
                            onClick = { onAllow("allow_once", emptyMap()) },
                        )
                        PermissionActionCardButton(
                            label = KettuStrings.t("Deny"),
                            description = null,
                            role = PermissionActionRole.Destructive,
                            onClick = { onAnswer("reject_once", emptyMap()) },
                        )
                    }
                } else {
                    AdaptiveRequestActionBar(
                        compact = compact,
                        secondaryText = KettuStrings.t("Reject"),
                        secondaryStyle = KettuButtonStyle.Danger,
                        secondaryIcon = KettuIcon.Close,
                        onSecondaryClick = { onAnswer("reject_once", emptyMap()) },
                        primaryText = KettuStrings.t("Allow"),
                        primaryStyle = KettuButtonStyle.Primary,
                        primaryIcon = KettuIcon.Check,
                        onPrimaryClick = { onAllow("allow_once", emptyMap()) },
                    )
                }
            } else {
                // Render every protocol-provided permission option as a full-width multi-line button
                // so narrow phone screens never clip scope labels or descriptions.
                val listModifier = if (orderedOptions.size > 4) {
                    Modifier
                        .fillMaxWidth()
                        .heightIn(max = if (compact) 220.dp else 280.dp)
                        .verticalScroll(rememberScrollState())
                } else {
                    Modifier.fillMaxWidth()
                }
                Column(
                    modifier = listModifier,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    orderedOptions.forEach { ordered ->
                        val opt = ordered.option
                        val optLabel = localizedPermissionOptionLabel(opt)
                        val optIcon = when (opt.id) {
                            KETTU_ALLOW_BOT_MCP_OPTION_ID -> KettuIcon.Bot
                            KETTU_ALLOW_SESSION_OPTION_ID -> KettuIcon.ShieldCheck
                            else -> null
                        }
                        PermissionActionCardButton(
                            label = optLabel,
                            description = opt.description?.let(::visibleRequestText),
                            role = ordered.role,
                            iconOverride = optIcon,
                            onClick = {
                                val answer = if (opt.kind.allows) onAllow else onAnswer
                                answer(opt.kind.rawValue, mapOf("optionId" to opt.id))
                            },
                        )
                    }
                }
                if (!compact) {
                    Row(
                        modifier = Modifier
                            .align(Alignment.End)
                            .heightIn(min = 36.dp)
                            .clip(RoundedCornerShape(8.dp))
                            .clickable { noteMode = true }
                            .padding(horizontal = 8.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Edit, size = 13.dp, tint = colors.ink3)
                        Text(
                            text = KettuStrings.t("Reject with note…"),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 2. Questions：多步问答（header 分页、单/多选、自由输入 allowsText、密文 secret）
// ----------------------------------------------------------------------------

/**
 * Builds the question answers to submit, omitting skipped questions and normalizing blank text
 * to null so the payload matches host validation rules.
 */
internal fun buildQuestionAnswers(
    questions: List<PendingQuestion>,
    selected: Map<Int, Set<Int>>,
    texts: Map<Int, String>,
): List<QuestionAnswer> = questions.indices.mapNotNull { i ->
    val question = questions[i]
    val typed = texts[i]?.trim()?.takeIf { it.isNotEmpty() }
    val rawPicked = selected[i].orEmpty().filter { it in question.options.indices }.sorted()
    val picked = if (!question.multiSelect && typed != null) emptyList() else rawPicked
    if (picked.isEmpty() && typed == null) {
        null
    } else {
        QuestionAnswer(question = i, choices = picked, text = typed)
    }
}

@Composable
internal fun QuestionsRequestBody(
    request: ThreadRequest.Questions,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val questions = request.questions
    if (questions.isEmpty()) return

    var stepIndex by remember(request.id) { mutableIntStateOf(0) }
    val selectedMap = remember(request.id) { mutableStateMapOf<Int, Set<Int>>() }
    val textMap = remember(request.id) { mutableStateMapOf<Int, String>() }
    var writingCustom by remember(request.id, stepIndex) { mutableStateOf(false) }
    var showSecret by remember(request.id, stepIndex) { mutableStateOf(false) }

    val safeStep = stepIndex.coerceIn(0, questions.lastIndex)
    val q = questions[safeStep]
    val isLast = safeStep == questions.lastIndex

    fun isStepAnswered(idx: Int): Boolean {
        val picked = selectedMap[idx].orEmpty()
        val typed = textMap[idx].orEmpty().trim()
        return picked.isNotEmpty() || typed.isNotEmpty()
    }

    val answeredCount = questions.indices.count { isStepAnswered(it) }

    fun submitAll() {
        val answers = buildQuestionAnswers(questions, selectedMap, textMap)
        onAnswer("questions", mapOf("answers" to answers))
    }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        // 多步 header 分页标签 + 进度小圆点
        if (questions.size > 1) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                questions.forEachIndexed { idx, item ->
                    val active = idx == safeStep
                    val done = isStepAnswered(idx)
                    val chipBg = when {
                        active -> colors.primaryBg
                        done -> colors.successTint
                        else -> colors.subtle
                    }
                    val chipFg = when {
                        active -> colors.primaryInk
                        done -> colors.success
                        else -> colors.ink2
                    }
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(999.dp))
                            .background(chipBg)
                            .clickable { stepIndex = idx }
                            .padding(horizontal = 10.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        if (done && !active) {
                            KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = chipFg)
                        }
                        Text(
                            text = item.header.ifBlank { "${idx + 1}" },
                            style = KettuType.pill,
                            color = chipFg,
                            maxLines = 1,
                        )
                    }
                }
            }
        }

        // Question prompt and selection hint.
        SelectionContainer {
            Text(
                text = q.question,
                style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                softWrap = true,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        Text(
            text = when {
                q.secret -> KettuStrings.t("Type your answer") + " · " + KettuStrings.t("Stays hidden as you type")
                q.multiSelect -> KettuStrings.t("Pick any that apply")
                q.allowsText -> KettuStrings.t("Pick one, or type your own")
                else -> KettuStrings.t("Pick one")
            },
            style = KettuType.facts,
            color = colors.ink3,
        )

        // Secret / free-text input view vs. full-width stacked selectable option cards.
        if (q.secret || writingCustom || q.options.isEmpty()) {
            val currentText = textMap[safeStep].orEmpty()
            RequestTextInputBox(
                value = currentText,
                onValueChange = {
                    textMap[safeStep] = it
                    if (!q.multiSelect && it.isNotBlank()) selectedMap.remove(safeStep)
                },
                placeholder = KettuStrings.t("Your answer"),
                singleLine = q.secret,
                secret = q.secret,
                revealSecret = showSecret,
                trailing = if (q.secret) {
                    {
                        KettuIconView(
                            icon = if (showSecret) KettuIcon.EyeOff else KettuIcon.Eye,
                            size = 18.dp,
                            tint = colors.ink3,
                            modifier = Modifier
                                .clip(CircleShape)
                                .clickable { showSecret = !showSecret }
                                .padding(4.dp),
                        )
                    }
                } else {
                    null
                },
            )
            if (writingCustom && q.options.isNotEmpty() && !q.secret) {
                Row(
                    modifier = Modifier
                        .heightIn(min = 36.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .clickable { writingCustom = false }
                        .padding(horizontal = 6.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.ChevronLeft, size = 13.dp, tint = colors.control)
                    Text(KettuStrings.t("Back to options"), style = KettuType.facts, color = colors.control)
                }
            }
        } else {
            val currentSet = selectedMap[safeStep].orEmpty()
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = if (compact) 260.dp else 340.dp)
                    .verticalScroll(rememberScrollState()),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                q.options.forEachIndexed { optIdx, choice ->
                    val isSelected = optIdx in currentSet
                    val (cleanLabel, recommended) = splitRecommendedOptionLabel(choice.label)
                    SelectableOptionCard(
                        title = cleanLabel,
                        description = choice.description,
                        selected = isSelected,
                        multiSelect = q.multiSelect,
                        recommended = recommended,
                        onClick = {
                            val next = if (q.multiSelect) {
                                if (isSelected) currentSet - optIdx else currentSet + optIdx
                            } else {
                                setOf(optIdx)
                            }
                            selectedMap[safeStep] = next
                            if (!q.multiSelect) textMap.remove(safeStep)
                        },
                    )
                }

                // Custom free-text option card ("Something else…").
                if (q.allowsText) {
                    val typed = textMap[safeStep].orEmpty()
                    val hasTyped = typed.isNotBlank()
                    val shape = RoundedCornerShape(12.dp)
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 44.dp)
                            .clip(shape)
                            .background(if (hasTyped) colors.attTint else colors.card)
                            .border(
                                width = if (hasTyped) 1.25.dp else 0.75.dp,
                                color = if (hasTyped) colors.fox else colors.line,
                                shape = shape,
                            )
                            .clickable { writingCustom = true }
                            .padding(horizontal = 12.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.Top,
                        horizontalArrangement = Arrangement.spacedBy(10.dp),
                    ) {
                        KettuIconView(
                            icon = KettuIcon.Edit,
                            size = 16.dp,
                            tint = if (hasTyped) colors.att else colors.ink3,
                            modifier = Modifier.padding(top = 2.dp),
                        )
                        Text(
                            text = typed.ifBlank { KettuStrings.t("Something else…") },
                            style = KettuType.body.copy(
                                fontSize = 15.sp,
                                fontWeight = if (hasTyped) FontWeight.Medium else FontWeight.Normal,
                            ),
                            color = if (hasTyped) colors.ink else colors.faint,
                            softWrap = true,
                            modifier = Modifier.weight(1f),
                        )
                    }
                }
            }
        }

        // Bottom step navigation and submit bar.
        val primaryLabel = when {
            !isLast -> KettuStrings.t("Next")
            questions.size == 1 -> KettuStrings.t("Submit")
            answeredCount > 0 -> KettuStrings.tf("Submit %d answers", answeredCount)
            else -> KettuStrings.t("Submit")
        }
        AdaptiveRequestActionBar(
            compact = compact,
            secondaryText = if (safeStep > 0) KettuStrings.t("Back") else KettuStrings.t("Skip"),
            secondaryIcon = if (safeStep > 0) KettuIcon.ArrowLeft else null,
            onSecondaryClick = {
                if (safeStep > 0) {
                    stepIndex = (safeStep - 1).coerceAtLeast(0)
                } else {
                    selectedMap.remove(safeStep)
                    textMap.remove(safeStep)
                    if (isLast) submitAll() else stepIndex = safeStep + 1
                }
            },
            primaryText = primaryLabel,
            primaryIcon = if (isLast) KettuIcon.Check else KettuIcon.ArrowRight,
            primaryEnabled = !isLast || answeredCount > 0,
            onPrimaryClick = { if (isLast) submitAll() else stepIndex = safeStep + 1 },
        )
    }
}

// ----------------------------------------------------------------------------
// 3. PlanApproval：Plan Markdown 展示 + Plan/Changes 差异切换 + 批准/附言反馈
// ----------------------------------------------------------------------------

@Composable
private fun PlanApprovalRequestBody(
    request: ThreadRequest.PlanApproval,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    onOpenSession: (() -> Unit)?,
) {
    val colors = Palette.colors
    val plan = request.plan
    val options = request.permission.options
    val hasDiff = !plan.previous.isNullOrBlank()
    var tab by remember(request.id) { mutableStateOf("plan") }

    val buildModes = remember(options) { options.filter { it.kind.allows } }
    val noteOpt = remember(options) {
        options.firstOrNull { it.note == true } ?: options.firstOrNull { !it.kind.allows }
    }
    var selectedModeId by remember(request.id) {
        mutableStateOf(
            buildModes.firstOrNull { it.preferred == true }?.id
                ?: buildModes.firstOrNull()?.id
                ?: "",
        )
    }
    var writingFeedback by remember(request.id) { mutableStateOf(false) }
    var feedbackText by remember(request.id) { mutableStateOf("") }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (hasDiff) {
            KettuSegmentedControl(
                options = listOf(
                    "plan" to KettuStrings.t("Plan"),
                    "changes" to KettuStrings.t("Changes"),
                ),
                selected = tab,
                onSelect = { tab = it },
                modifier = Modifier.fillMaxWidth(),
            )
        }

        // Plan markdown or diff preview box.
        Box(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = if (compact) 160.dp else 240.dp)
                .clip(RoundedCornerShape(12.dp))
                .background(colors.planPaper)
                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                .verticalScroll(rememberScrollState())
                .padding(12.dp),
        ) {
            if (tab == "changes" && hasDiff) {
                val lines = remember(plan.previous, plan.markdown) {
                    PlanDiff.lines(plan.previous.orEmpty(), plan.markdown)
                }
                SelectionContainer {
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        lines.forEach { item ->
                            when (item) {
                                is PlanLine.Same -> {
                                    Text(
                                        text = KettuStrings.tf("%lld lines unchanged", item.count),
                                        style = KettuType.facts,
                                        color = colors.faint,
                                    )
                                }
                                is PlanLine.Removed -> {
                                    Text(
                                        text = "− ${item.text}",
                                        style = KettuType.facts,
                                        color = colors.removed,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(4.dp))
                                            .background(colors.diffDel)
                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                    )
                                }
                                is PlanLine.Added -> {
                                    Text(
                                        text = "+ ${item.text}",
                                        style = KettuType.facts,
                                        color = colors.added,
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .clip(RoundedCornerShape(4.dp))
                                            .background(colors.diffAdd)
                                            .padding(horizontal = 6.dp, vertical = 2.dp),
                                    )
                                }
                            }
                        }
                    }
                }
            } else {
                KettuMarkdown(markdown = plan.markdown)
            }
        }

        if (writingFeedback) {
            RequestTextInputBox(
                value = feedbackText,
                onValueChange = { feedbackText = it },
                placeholder = KettuStrings.t("What should change?"),
                singleLine = false,
            )
            AdaptiveRequestActionBar(
                compact = compact,
                secondaryText = KettuStrings.t("Back"),
                onSecondaryClick = { writingFeedback = false },
                primaryText = KettuStrings.t("Send feedback"),
                primaryStyle = KettuButtonStyle.Primary,
                primaryIcon = KettuIcon.Send,
                primaryEnabled = feedbackText.isNotBlank(),
                onPrimaryClick = {
                    val payload = buildMap<String, Any?> {
                        if (noteOpt != null) put("optionId", noteOpt.id)
                        put("note", feedbackText.trim())
                    }
                    onAnswer(noteOpt?.kind?.rawValue ?: "reject_once", payload)
                },
            )
        } else {
            // Render multiple plan execution/approval modes as full-width stacked selectable cards
            // instead of a cramped horizontal segmented bar so every mode title and description is readable.
            if (buildModes.size > 1) {
                val modesModifier = if (buildModes.size > 3 || compact) {
                    Modifier
                        .fillMaxWidth()
                        .heightIn(max = if (compact) 180.dp else 240.dp)
                        .verticalScroll(rememberScrollState())
                } else {
                    Modifier.fillMaxWidth()
                }
                Column(
                    modifier = modesModifier,
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    buildModes.forEach { mode ->
                        val (cleanLabel, labelRecommended) = splitRecommendedOptionLabel(mode.name)
                        SelectableOptionCard(
                            title = visibleRequestText(cleanLabel),
                            description = mode.description?.let(::visibleRequestText),
                            selected = mode.id == selectedModeId,
                            multiSelect = false,
                            recommended = labelRecommended || mode.preferred == true,
                            onClick = { selectedModeId = mode.id },
                        )
                    }
                }
            }

            val activeMode = buildModes.firstOrNull { it.id == selectedModeId } ?: buildModes.firstOrNull()
            val approveLabel = if (compact) KettuStrings.t("Approve") else KettuStrings.t("Start building")
            val onApprove = {
                val payload = if (activeMode != null) mapOf("optionId" to activeMode.id) else emptyMap()
                onAnswer(activeMode?.kind?.rawValue ?: "allow_once", payload)
            }
            if (compact && onOpenSession != null) {
                AdaptiveRequestActionBar(
                    compact = true,
                    secondaryText = KettuStrings.t("View plan"),
                    secondaryIcon = KettuIcon.Plan,
                    onSecondaryClick = onOpenSession,
                    primaryText = approveLabel,
                    primaryIcon = KettuIcon.Check,
                    onPrimaryClick = onApprove,
                )
            } else if (noteOpt != null) {
                AdaptiveRequestActionBar(
                    compact = compact,
                    secondaryText = KettuStrings.t("Keep planning…"),
                    secondaryIcon = KettuIcon.Edit,
                    onSecondaryClick = { writingFeedback = true },
                    primaryText = approveLabel,
                    primaryIcon = KettuIcon.Check,
                    onPrimaryClick = onApprove,
                )
            } else {
                KettuButton(
                    text = approveLabel,
                    onClick = onApprove,
                    style = KettuButtonStyle.Primary,
                    icon = KettuIcon.Check,
                    maxLines = Int.MAX_VALUE,
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 44.dp),
                )
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 4. Elicitation：MCP 服务器动态表单 / URL 授权请求
// ----------------------------------------------------------------------------

@OptIn(ExperimentalLayoutApi::class)
@Composable
private fun ElicitationRequestBody(
    request: ThreadRequest.Elicitation,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val context = LocalContext.current

    when (val elicitation = request.elicitation) {
        is PendingElicitation.Form -> {
            val textValues = remember(request.id) {
                mutableStateMapOf<String, String>().apply {
                    elicitation.fields.forEach { f ->
                        when (val k = f.kind) {
                            is FormField.Kind.Text -> k.default?.let { put(f.key, it) }
                            is FormField.Kind.Number -> k.default?.let {
                                put(f.key, if (k.integer) it.toLong().toString() else it.toString())
                            }
                            is FormField.Kind.Choice -> k.default?.let { put(f.key, it) }
                            else -> Unit
                        }
                    }
                }
            }
            val boolValues = remember(request.id) {
                mutableStateMapOf<String, Boolean>().apply {
                    elicitation.fields.forEach { f ->
                        val k = f.kind as? FormField.Kind.BooleanField
                        if (k != null) put(f.key, k.default ?: false)
                    }
                }
            }
            val multiValues = remember(request.id) {
                mutableStateMapOf<String, Set<String>>().apply {
                    elicitation.fields.forEach { f ->
                        val k = f.kind as? FormField.Kind.Choices
                        if (k != null) put(f.key, k.default?.toSet().orEmpty())
                    }
                }
            }

            // 校验所有必填字段
            val canSubmit = elicitation.fields.all { field ->
                if (!field.required) return@all true
                when (field.kind) {
                    is FormField.Kind.Text -> !textValues[field.key].isNullOrBlank()
                    is FormField.Kind.Number -> textValues[field.key]?.toDoubleOrNull() != null
                    is FormField.Kind.BooleanField -> true
                    is FormField.Kind.Choice -> !textValues[field.key].isNullOrBlank()
                    is FormField.Kind.Choices -> !multiValues[field.key].isNullOrEmpty()
                    is FormField.Kind.Unsupported -> true
                }
            }

            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RequestResourceRow(icon = KettuIcon.Mcp, title = elicitation.server)
                if (elicitation.message.isNotBlank()) {
                    Text(elicitation.message, style = KettuType.facts, color = colors.ink2)
                }

                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(max = if (compact) 200.dp else 280.dp)
                        .verticalScroll(rememberScrollState()),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    elicitation.fields.forEach { field ->
                        Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                            Row(verticalAlignment = Alignment.CenterVertically) {
                                Text(
                                    text = field.title,
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                                if (field.required) {
                                    Text(" *", style = KettuType.facts, color = colors.dangerStrong)
                                }
                            }
                            if (!field.description.isNullOrBlank()) {
                                Text(field.description!!, style = KettuType.tag, color = colors.ink3)
                            }
                            when (val k = field.kind) {
                                is FormField.Kind.Text -> {
                                    val isSecret = k.format.equals("password", ignoreCase = true)
                                    RequestTextInputBox(
                                        value = textValues[field.key].orEmpty(),
                                        onValueChange = { textValues[field.key] = it },
                                        placeholder = k.format ?: field.title,
                                        singleLine = true,
                                        secret = isSecret,
                                    )
                                }
                                is FormField.Kind.Number -> {
                                    RequestTextInputBox(
                                        value = textValues[field.key].orEmpty(),
                                        onValueChange = { textValues[field.key] = it },
                                        placeholder = buildString {
                                            append(if (k.integer) "Integer" else "Number")
                                            if (k.minimum != null || k.maximum != null) {
                                                append(" (${k.minimum ?: ""}..${k.maximum ?: ""})")
                                            }
                                        },
                                        singleLine = true,
                                        keyboardType = if (k.integer) KeyboardType.Number else KeyboardType.Decimal,
                                    )
                                }
                                is FormField.Kind.BooleanField -> {
                                    Row(
                                        modifier = Modifier.fillMaxWidth(),
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.SpaceBetween,
                                    ) {
                                        Text(
                                            text = if (boolValues[field.key] == true) KettuStrings.t("On") else KettuStrings.t("Off"),
                                            style = KettuType.facts,
                                            color = colors.ink2,
                                        )
                                        KettuSwitch(
                                            checked = boolValues[field.key] == true,
                                            onCheckedChange = { boolValues[field.key] = it },
                                            label = field.title,
                                        )
                                    }
                                }
                                is FormField.Kind.Choice -> {
                                    BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
                                        val stackChoices = shouldStackSegmentedChoices(
                                            labels = k.choices.map { it.label },
                                            availableWidthDp = maxWidth.value,
                                        )
                                        if (stackChoices) {
                                            Column(
                                                modifier = Modifier.fillMaxWidth(),
                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                k.choices.forEach { ch ->
                                                    SelectableOptionCard(
                                                        title = ch.label,
                                                        description = null,
                                                        selected = textValues[field.key] == ch.value,
                                                        multiSelect = false,
                                                        recommended = false,
                                                        onClick = { textValues[field.key] = ch.value },
                                                    )
                                                }
                                            }
                                        } else {
                                            FlowRow(
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                k.choices.forEach { ch ->
                                                    val sel = textValues[field.key] == ch.value
                                                    SelectableFormChip(
                                                        label = ch.label,
                                                        selected = sel,
                                                        onClick = { textValues[field.key] = ch.value },
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                                is FormField.Kind.Choices -> {
                                    val cur = multiValues[field.key].orEmpty()
                                    BoxWithConstraints(modifier = Modifier.fillMaxWidth()) {
                                        val stackChoices = shouldStackSegmentedChoices(
                                            labels = k.choices.map { it.label },
                                            availableWidthDp = maxWidth.value,
                                        )
                                        if (stackChoices) {
                                            Column(
                                                modifier = Modifier.fillMaxWidth(),
                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                k.choices.forEach { ch ->
                                                    val sel = ch.value in cur
                                                    SelectableOptionCard(
                                                        title = ch.label,
                                                        description = null,
                                                        selected = sel,
                                                        multiSelect = true,
                                                        recommended = false,
                                                        onClick = {
                                                            multiValues[field.key] = if (sel) cur - ch.value else cur + ch.value
                                                        },
                                                    )
                                                }
                                            }
                                        } else {
                                            FlowRow(
                                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                                                verticalArrangement = Arrangement.spacedBy(6.dp),
                                            ) {
                                                k.choices.forEach { ch ->
                                                    val sel = ch.value in cur
                                                    SelectableFormChip(
                                                        label = ch.label,
                                                        selected = sel,
                                                        onClick = {
                                                            multiValues[field.key] = if (sel) cur - ch.value else cur + ch.value
                                                        },
                                                    )
                                                }
                                            }
                                        }
                                    }
                                }
                                is FormField.Kind.Unsupported -> {
                                    Text(
                                        text = KettuStrings.tf("Unsupported field type: %@", k.type),
                                        style = KettuType.facts,
                                        color = colors.ink3,
                                    )
                                }
                            }
                        }
                    }
                }

                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Decline"),
                        onClick = { onAnswer("reject_once", emptyMap()) },
                        style = KettuButtonStyle.Subtle,
                        modifier = Modifier.weight(1f),
                        compact = compact,
                    )
                    KettuButton(
                        text = KettuStrings.t("Submit"),
                        onClick = {
                            val assembled = linkedMapOf<String, FormValue>()
                            elicitation.fields.forEach { field ->
                                when (field.kind) {
                                    is FormField.Kind.Text -> {
                                        val v = textValues[field.key]?.takeIf { it.isNotEmpty() }
                                        if (v != null) assembled[field.key] = FormValue.Text(v)
                                    }
                                    is FormField.Kind.Number -> {
                                        val v = textValues[field.key]?.toDoubleOrNull()
                                        if (v != null) assembled[field.key] = FormValue.Number(v)
                                    }
                                    is FormField.Kind.BooleanField -> {
                                        assembled[field.key] = FormValue.Bool(boolValues[field.key] == true)
                                    }
                                    is FormField.Kind.Choice -> {
                                        val v = textValues[field.key]?.takeIf { it.isNotEmpty() }
                                        if (v != null) assembled[field.key] = FormValue.Text(v)
                                    }
                                    is FormField.Kind.Choices -> {
                                        val list = multiValues[field.key].orEmpty().toList()
                                        if (list.isNotEmpty()) assembled[field.key] = FormValue.ListValue(list)
                                    }
                                    is FormField.Kind.Unsupported -> Unit
                                }
                            }
                            onAnswer("allow_once", mapOf("values" to assembled))
                        },
                        style = KettuButtonStyle.Primary,
                        icon = KettuIcon.Check,
                        enabled = canSubmit,
                        modifier = Modifier.weight(1.5f),
                        compact = compact,
                    )
                }
            }
        }
        is PendingElicitation.Url -> {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RequestResourceRow(icon = KettuIcon.Globe, title = elicitation.server, subtitle = KettuStrings.t("Browser sign-in"))
                if (elicitation.message.isNotBlank()) {
                    Text(elicitation.message, style = KettuType.facts, color = colors.ink2)
                }
                RequestCodePreviewBox(text = elicitation.url, maxLines = 3)
                SelectionContainer {
                    Text(
                        text = KettuStrings.t("Only open links from MCP servers you trust."),
                        style = KettuType.tag,
                        color = colors.warning,
                    )
                }
                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Decline"),
                        onClick = { onAnswer("reject_once", emptyMap()) },
                        style = KettuButtonStyle.Subtle,
                        modifier = Modifier.weight(1f),
                        compact = compact,
                    )
                    KettuButton(
                        text = KettuStrings.t("Open in browser"),
                        onClick = {
                            runCatching {
                                context.startActivity(Intent(Intent.ACTION_VIEW, Uri.parse(elicitation.url)))
                            }
                            val allowOpt = request.permission.options.firstOrNull { it.kind.allows }
                            onAnswer(
                                allowOpt?.kind?.rawValue ?: "allow_once",
                                if (allowOpt != null) mapOf("optionId" to allowOpt.id) else emptyMap(),
                            )
                        },
                        style = KettuButtonStyle.Primary,
                        icon = KettuIcon.External,
                        modifier = Modifier.weight(1.5f),
                        compact = compact,
                    )
                }
            }
        }
        PendingElicitation.Other -> {
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Decline"),
                    onClick = { onAnswer("reject_once", emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    compact = compact,
                )
                KettuButton(
                    text = KettuStrings.t("Allow"),
                    onClick = { onAnswer("allow_once", emptyMap()) },
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.weight(1.4f),
                    compact = compact,
                )
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 5. DeviceAccess：请求控制移动设备
// ----------------------------------------------------------------------------

@Composable
private fun DeviceAccessRequestBody(
    request: ThreadRequest.DeviceAccess,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = KettuIcon.Phone,
            title = request.entry.deviceName,
            subtitle = KettuStrings.t("Screen & input"),
        )
        ThreeChoiceActionBar(
            compact = compact,
            primaryLabel = KettuStrings.t("This session"),
            primaryDecision = "session",
            secondaryLabel = KettuStrings.t("Always"),
            secondaryDecision = "always",
            declineLabel = KettuStrings.t("Deny"),
            declineDecision = "deny",
            onAnswer = onAnswer,
        )
    }
}

// ----------------------------------------------------------------------------
// 6. ProjectMcp：启用项目目录声明的 MCP 服务器
// ----------------------------------------------------------------------------

@Composable
private fun ProjectMcpRequestBody(
    request: ThreadRequest.ProjectMcp,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    val rows = remember(entry.items, entry.servers) {
        val declared = entry.items.orEmpty()
        if (declared.isNotEmpty()) {
            declared.map { item -> item.kind to item.target }
        } else {
            entry.servers.map { it.name to it.target }
        }
    }
    val files = entry.files.orEmpty()
    val selfRun = entry.selfRun.orEmpty()
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (files.isNotEmpty()) {
            Text(
                text = KettuStrings.tf("From %@", files.joinToString(", ")),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
        RequestKeyValueList(
            rows = rows,
            maxVisible = if (compact) 3 else 6,
        )
        if (selfRun.isNotEmpty()) {
            Text(
                text = KettuStrings.tf(
                    "Run directly by the agent: %@",
                    visibleRequestText(selfRun.joinToString(", ")),
                ),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
        ThreeChoiceActionBar(
            compact = compact,
            primaryLabel = KettuStrings.t("Use"),
            primaryDecision = "use",
            secondaryLabel = KettuStrings.t("Allow all"),
            secondaryDecision = "all",
            declineLabel = KettuStrings.t("Skip"),
            declineDecision = "skip",
            onAnswer = onAnswer,
        )
    }
}

// ----------------------------------------------------------------------------
// 7. HostAccess：Site / App / ComputerSetup
// ----------------------------------------------------------------------------

@Composable
private fun HostAccessRequestBody(
    request: ThreadRequest.HostAccess,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    when (val subj = request.entry.subject) {
        is HostRequestEntry.Subject.Site -> {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RequestResourceRow(icon = KettuIcon.Globe, title = subj.origin, mono = true)
                ThreeChoiceActionBar(
                    compact = compact,
                    primaryLabel = KettuStrings.t("This session"),
                    primaryDecision = "session",
                    secondaryLabel = KettuStrings.t("This project"),
                    secondaryDecision = "project",
                    declineLabel = KettuStrings.t("Deny"),
                    declineDecision = "deny",
                    onAnswer = onAnswer,
                )
            }
        }
        is HostRequestEntry.Subject.App -> {
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                RequestResourceRow(icon = KettuIcon.Browser, title = subj.name)
                ThreeChoiceActionBar(
                    compact = compact,
                    primaryLabel = KettuStrings.t("This session"),
                    primaryDecision = "session",
                    secondaryLabel = KettuStrings.t("Always"),
                    secondaryDecision = "always",
                    declineLabel = KettuStrings.t("Deny"),
                    declineDecision = "deny",
                    onAnswer = onAnswer,
                )
            }
        }
        HostRequestEntry.Subject.ComputerSetup -> {
            val steps = request.entry.steps
            val doneSet = request.entry.done.toSet()
            Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
                Text(
                    text = KettuStrings.t("Complete these permissions on your computer to let the agent control desktop apps."),
                    style = KettuType.facts,
                    color = colors.ink2,
                )
                if (steps.isNotEmpty()) {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 12.dp, vertical = 8.dp),
                        verticalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        steps.forEach { step ->
                            val isDone = step in doneSet
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(
                                    icon = if (isDone) KettuIcon.CheckCircle else KettuIcon.Circle,
                                    size = 16.dp,
                                    tint = if (isDone) colors.ok else colors.faint,
                                )
                                Text(
                                    text = setupStepLabel(step),
                                    style = KettuType.facts.copy(
                                        fontWeight = if (isDone) FontWeight.Normal else FontWeight.Medium,
                                    ),
                                    color = if (isDone) colors.ink3 else colors.ink,
                                )
                            }
                        }
                    }
                }
                KettuButton(
                    text = KettuStrings.t("Decline"),
                    onClick = { onAnswer("decline", emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.Close,
                    modifier = Modifier.fillMaxWidth(),
                    compact = compact,
                )
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 8. MemoryProposal：写入/更新/遗忘全局记忆
// ----------------------------------------------------------------------------

@Composable
private fun MemoryProposalRequestBody(
    request: ThreadRequest.MemoryProposal,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    val title = entry.draft?.title ?: entry.title
    val body = entry.draft?.body

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val scopeBadge = if (entry.layer == MemoryWriteEntry.Layer.BOT) {
            KettuStrings.t("Bot memory · proposed from an outside chat")
        } else {
            KettuStrings.t("Global memory always asks")
        }
        KettuTag(
            text = scopeBadge,
            color = colors.ink2,
            background = colors.subtle,
        )
        RequestResourceRow(icon = KettuIcon.Brain, title = title)
        if (!entry.draft?.description.isNullOrBlank()) {
            Text(entry.draft!!.description, style = KettuType.facts, color = colors.ink2)
        }
        if (!body.isNullOrBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = if (compact) 110.dp else 180.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .verticalScroll(rememberScrollState())
                    .padding(10.dp),
            ) {
                KettuMarkdown(markdown = body)
            }
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Skip"),
                onClick = { onAnswer("skip", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = when (entry.action) {
                    MemoryWriteEntry.Action.FORGET -> KettuStrings.t("Forget")
                    MemoryWriteEntry.Action.UPDATE -> KettuStrings.t("Update")
                    MemoryWriteEntry.Action.REMEMBER -> KettuStrings.t("Remember")
                },
                onClick = { onAnswer("remember", emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Check,
                modifier = Modifier.weight(1.5f),
                compact = compact,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 9. ControlStep：请人类接管完成的步骤
// ----------------------------------------------------------------------------

@Composable
private fun ControlStepRequestBody(
    request: ThreadRequest.ControlStep,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val entry = request.entry
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!entry.target.isNullOrBlank()) {
            RequestResourceRow(
                icon = controlSurfaceIcon(entry.surface),
                title = entry.target!!,
                subtitle = controlStepLabel(entry.step),
            )
        }
        if (entry.reason.isNotBlank()) {
            RequestReasonQuote(entry.reason)
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Skip"),
                onClick = { onAnswer("skipped", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = KettuStrings.t("Done"),
                onClick = { onAnswer("done", emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Check,
                modifier = Modifier.weight(1.5f),
                compact = compact,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 10. ProjectHooks：允许项目 Hooks
// ----------------------------------------------------------------------------

@Composable
private fun ProjectHooksRequestBody(
    request: ThreadRequest.ProjectHooks,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestKeyValueList(
            rows = request.entry.hooks.map { it.event to it.target },
            maxVisible = if (compact) 3 else 6,
        )
        ThreeChoiceActionBar(
            compact = compact,
            primaryLabel = KettuStrings.t("Use"),
            primaryDecision = "use",
            secondaryLabel = KettuStrings.t("Allow all"),
            secondaryDecision = "all",
            declineLabel = KettuStrings.t("Skip"),
            declineDecision = "skip",
            onAnswer = onAnswer,
        )
    }
}

// ----------------------------------------------------------------------------
// 11. ProblemReport: confirm sending / saving locally / editing / declining a drafted report
// ----------------------------------------------------------------------------

@Composable
private fun ProblemReportRequestBody(
    request: ThreadRequest.ProblemReport,
    compact: Boolean,
    saveOnly: Boolean,
    busy: String?,
    onSend: () -> Unit,
    onSave: () -> Unit,
    onEdit: () -> Unit,
    onDecline: () -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    val isBusy = busy != null
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(icon = KettuIcon.Bug, title = entry.title)
        if (entry.details.isNotBlank()) {
            Text(
                text = entry.details,
                style = KettuType.facts,
                color = colors.ink2,
                maxLines = if (compact) 3 else 5,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (!entry.error.isNullOrBlank()) {
            RequestCodePreviewBox(text = entry.error!!, maxLines = 3)
        }
        if (!compact) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = KettuStrings.t("Sent with it"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink3,
                )
                ProblemReportAttachmentLine(KettuIcon.Info, KettuStrings.t("Kettu's version and your system"))
                ProblemReportAttachmentLine(KettuIcon.Doc, KettuStrings.t("Logs and steps of the last hour"))
                ProblemReportAttachmentLine(KettuIcon.Chat, KettuStrings.t("This session and agent"))
            }
        }
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            KettuButton(
                text = when {
                    saveOnly && busy == "save" -> KettuStrings.t("Saving…")
                    !saveOnly && busy == "send" -> KettuStrings.t("Sending…")
                    saveOnly -> KettuStrings.t("Save locally")
                    else -> KettuStrings.t("Send to Kettu")
                },
                onClick = { if (saveOnly) onSave() else onSend() },
                style = KettuButtonStyle.Primary,
                icon = if (saveOnly) KettuIcon.Download else KettuIcon.ArrowUp,
                enabled = !isBusy,
                compact = compact,
                modifier = Modifier.fillMaxWidth(),
            )
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Don't send"),
                    onClick = onDecline,
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.Close,
                    enabled = !isBusy,
                    compact = compact,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("Edit…"),
                    onClick = onEdit,
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.Edit,
                    enabled = !isBusy,
                    compact = compact,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

@Composable
private fun ProblemReportAttachmentLine(
    icon: KettuIcon,
    text: String,
) {
    val colors = Palette.colors
    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        KettuIconView(icon = icon, size = 13.dp, tint = colors.ink3)
        Text(
            text = text,
            style = KettuType.facts,
            color = colors.ink,
        )
    }
}

// ----------------------------------------------------------------------------
// 12. MarketPublish：Marketplace 发布/下架（可见性选择 + 发布说明）
// ----------------------------------------------------------------------------

@Composable
private fun MarketPublishRequestBody(
    request: ThreadRequest.MarketPublish,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    var visibility by remember(request.id) { mutableStateOf(entry.visibility) }
    var notes by remember(request.id) { mutableStateOf(entry.notes.orEmpty()) }
    val isUnlist = entry.action == MarketPublishEntry.Action.UNLIST
    val isDelete = entry.action == MarketPublishEntry.Action.DELETE
    val isManaging = isUnlist || isDelete

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = KettuIcon.Marketplace,
            title = entry.item.name,
            subtitle = buildString {
                append(entry.item.kind)
                if (!entry.version.isNullOrBlank()) append(" · v${entry.version}")
            },
        )
        if (entry.item.description.isNotBlank()) {
            Text(entry.item.description, style = KettuType.facts, color = colors.ink2, maxLines = 3)
        }
        if (!isManaging) {
            KettuSegmentedControl(
                options = listOf(
                    MarketPublishEntry.Visibility.EVERYONE to KettuStrings.t("Public"),
                    MarketPublishEntry.Visibility.UNLISTED to KettuStrings.t("Unlisted"),
                ),
                selected = if (visibility == MarketPublishEntry.Visibility.UNLISTED) {
                    MarketPublishEntry.Visibility.UNLISTED
                } else {
                    MarketPublishEntry.Visibility.EVERYONE
                },
                onSelect = { visibility = it },
                modifier = Modifier.fillMaxWidth(),
            )
            if (!compact) {
                RequestTextInputBox(
                    value = notes,
                    onValueChange = { notes = it },
                    placeholder = KettuStrings.t("Release notes (optional)"),
                    singleLine = false,
                )
            }
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Not now"),
                onClick = { onAnswer("later", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = when {
                    isDelete -> KettuStrings.t("Delete")
                    isUnlist -> KettuStrings.t("Unlist")
                    else -> KettuStrings.t("Publish")
                },
                onClick = {
                    val payload = buildMap<String, Any?> {
                        if (!isManaging) {
                            put("visibility", visibility)
                            if (notes.isNotBlank()) put("notes", notes.trim())
                            entry.suggestedPublisher?.let { put("handle", it) }
                        }
                    }
                    onAnswer("confirm", payload)
                },
                style = if (isManaging) KettuButtonStyle.Danger else KettuButtonStyle.Primary,
                icon = if (isDelete) KettuIcon.Trash else if (isUnlist) KettuIcon.Close else KettuIcon.Check,
                modifier = Modifier.weight(1.5f),
                compact = compact,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 13. SettingsChange：逐条渲染设置旧值 → 新值变更清单
// ----------------------------------------------------------------------------

@Composable
private fun SettingsChangeRequestBody(
    request: ThreadRequest.SettingsChange,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .padding(horizontal = 12.dp, vertical = 4.dp),
        ) {
            request.entry.items.forEachIndexed { idx, item ->
                if (idx > 0) HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                Column(
                    modifier = Modifier.padding(vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = item.name,
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        Text(
                            text = item.from.text,
                            style = KettuType.facts.copy(textDecoration = TextDecoration.LineThrough),
                            color = colors.faint,
                            maxLines = 1,
                        )
                        KettuIconView(icon = KettuIcon.ArrowRight, size = 12.dp, tint = colors.ink3)
                        Text(
                            text = item.to.text,
                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                        )
                    }
                    if (!item.warning.isNullOrBlank()) {
                        SelectionContainer {
                            Text(
                                text = item.warning!!,
                                style = KettuType.tag,
                                color = colors.warning,
                            )
                        }
                    }
                }
            }
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Keep current"),
                onClick = { onAnswer("keep", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = KettuStrings.t("Apply change"),
                onClick = { onAnswer("change", emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Check,
                modifier = Modifier.weight(1.5f),
                compact = compact,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 14. SurfaceAccess：终端或浏览器标签页访问授权
// ----------------------------------------------------------------------------

@Composable
private fun SurfaceAccessRequestBody(
    request: ThreadRequest.SurfaceAccess,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    val isTerminal = entry.surface == SurfaceAccessEntry.Surface.TERMINAL
    val isRename = isTerminal && !entry.rename.isNullOrBlank()
    val upload = if (!isTerminal) entry.browserUpload else null
    val isBrowserTarget = !isTerminal && entry.browserTarget == true
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = when {
                upload != null -> KettuIcon.Upload
                isRename -> KettuIcon.Rename
                isTerminal -> KettuIcon.Terminal
                else -> KettuIcon.Browser
            },
            title = when {
                isRename -> "${entry.targetName} → ${entry.rename}"
                upload != null -> entry.targetName.ifBlank { upload.url }
                else -> entry.targetName
            },
            mono = isTerminal || upload != null,
            subtitle = when {
                upload != null -> KettuStrings.tf(
                    "Uploads %lld local files from this computer to %@",
                    upload.files.size,
                    upload.url,
                )
                isBrowserTarget -> KettuStrings.t("Opens and controls pages in this browser profile, using its sign-ins")
                isRename -> KettuStrings.t("Wants to rename your terminal")
                entry.readOnly == true -> KettuStrings.t("Read only")
                isTerminal && entry.passwords == true -> KettuStrings.t("Reads its recent output and types commands into it.")
                isTerminal -> KettuStrings.t("Reads its recent output and types commands into it. Passwords stay yours to type.")
                else -> KettuStrings.t("Opened by you")
            },
        )
        if (upload != null && upload.files.isNotEmpty()) {
            RequestKeyValueList(
                rows = upload.files.map { file -> file.path to formatByteSize(file.size) },
                maxVisible = if (compact) 3 else 6,
            )
        }
        AnswerRow {
            KettuButton(
                text = when {
                    isRename -> KettuStrings.t("Keep the name")
                    else -> KettuStrings.t("Deny")
                },
                onClick = { onAnswer("deny", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                icon = KettuIcon.Close,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = when {
                    upload != null -> KettuStrings.t("Allow upload")
                    isRename -> KettuStrings.t("Rename")
                    else -> KettuStrings.t("Allow")
                },
                onClick = { onAnswer("allow", emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = when {
                    upload != null -> KettuIcon.Upload
                    isRename -> KettuIcon.Rename
                    else -> KettuIcon.Check
                },
                modifier = Modifier.weight(1.5f),
                compact = compact,
            )
        }
    }
}

// ----------------------------------------------------------------------------
// 15. WorkflowProposal：推荐 Workflow 卡片（Start / Save / Another / Decline）
// ----------------------------------------------------------------------------

@Composable
private fun WorkflowProposalRequestBody(
    request: ThreadRequest.WorkflowProposal,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val s = request.suggestion
    val isSave = s.purpose == WorkflowSuggestion.Purpose.SAVE
    val localeKey = if (KettuStrings.isChinese()) "zh-CN" else null
    val (wfName, wfDesc) = s.workflow.text(localeKey)

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = s.title?.takeIf { it.isNotBlank() } ?: wfName,
                style = KettuType.rowTitle.copy(fontSize = 15.sp),
                color = colors.ink,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            KettuTag(
                text = KettuStrings.tf("%lld steps", s.workflow.steps.size),
                color = colors.primaryInk,
                background = colors.primaryBg,
            )
            if (!isSave) {
                KettuTag(
                    text = s.pace.rawValue.replaceFirstChar { it.uppercase() },
                    color = colors.info,
                    background = colors.infoTint,
                )
            }
        }
        val descText = s.task.ifBlank { wfDesc }
        if (descText.isNotBlank()) {
            Text(
                text = descText,
                style = KettuType.facts,
                color = colors.ink2,
                maxLines = if (compact) 2 else 4,
                overflow = TextOverflow.Ellipsis,
            )
        }
        if (s.workflow.steps.isNotEmpty()) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(4.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                s.workflow.steps.forEachIndexed { idx, step ->
                    if (idx > 0) {
                        KettuIconView(icon = KettuIcon.ArrowRight, size = 11.dp, tint = colors.faint)
                    }
                    KettuTag(
                        text = s.workflow.stepName(step.id, localeKey),
                        color = colors.ink2,
                        background = colors.subtle,
                    )
                }
            }
        }
        if (isSave) {
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Don't save"),
                    onClick = { onAnswer(WorkflowSuggestion.Reply.NOT_SAVE.rawValue, emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    compact = compact,
                )
                KettuButton(
                    text = KettuStrings.t("Save"),
                    onClick = { onAnswer(WorkflowSuggestion.Reply.SAVE.rawValue, emptyMap()) },
                    style = KettuButtonStyle.Primary,
                    icon = KettuIcon.Save,
                    modifier = Modifier.weight(1.5f),
                    compact = compact,
                )
            }
        } else {
            ThreeChoiceActionBar(
                compact = compact,
                primaryLabel = KettuStrings.t("Start"),
                primaryDecision = WorkflowSuggestion.Reply.START.rawValue,
                secondaryLabel = KettuStrings.t("Another"),
                secondaryDecision = WorkflowSuggestion.Reply.ANOTHER.rawValue,
                declineLabel = KettuStrings.t("Decline"),
                declineDecision = WorkflowSuggestion.Reply.DECLINE.rawValue,
                onAnswer = onAnswer,
            )
        }
    }
}

// ============================================================================
// 对话流历史/活跃请求状态卡片（供 SessionTimelineItems 复用）
// ============================================================================

/**
 * 渲染任意一种请求在对话流中的只读历史卡片或待办高亮提示卡。
 */
@Composable
fun ThreadRequestHistoryCard(
    icon: KettuIcon,
    title: String,
    detail: String?,
    statusLabel: String,
    statusTone: RequestStatusTone,
    deviceName: String? = null,
    waiting: Boolean = false,
    onFocusDock: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val statusColor = when (statusTone) {
        RequestStatusTone.Waiting -> colors.att
        RequestStatusTone.Allowed -> colors.success
        RequestStatusTone.Declined -> colors.ink3
        RequestStatusTone.Failed -> colors.dangerStrong
    }
    val statusBg = when (statusTone) {
        RequestStatusTone.Waiting -> colors.attTint
        RequestStatusTone.Allowed -> colors.successTint
        RequestStatusTone.Declined -> colors.subtle
        RequestStatusTone.Failed -> colors.dangerTint
    }

    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .then(if (waiting && onFocusDock != null) Modifier.clickable(onClick = onFocusDock) else Modifier),
        backgroundColor = if (waiting) colors.attTint.copy(alpha = 0.45f) else colors.card,
        borderColor = if (waiting) colors.attDot.copy(alpha = 0.4f) else colors.line,
        cornerRadius = 13.dp,
        padding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (waiting) {
                AttentionDot(size = 7.dp)
            } else {
                KettuIconView(icon = icon, size = 16.dp, tint = colors.ink2)
            }
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = title,
                    style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
                if (!detail.isNullOrBlank()) {
                    Text(
                        text = detail,
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 3,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            KettuTag(text = statusLabel, color = statusColor, background = statusBg)
        }
        if (!deviceName.isNullOrBlank()) {
            Spacer(Modifier.height(4.dp))
            Text(
                text = KettuStrings.tf("Answered on %@", deviceName),
                style = KettuType.tag,
                color = colors.faint,
            )
        }
    }
}

enum class RequestStatusTone { Waiting, Allowed, Declined, Failed }

// ============================================================================
// 共用微件与工具函数
// ============================================================================

@Composable
internal fun RequestPagerBar(
    index: Int,
    count: Int,
    onPrev: () -> Unit,
    onNext: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(999.dp))
            .background(colors.subtle)
            .padding(horizontal = 4.dp, vertical = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(2.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.ChevronLeft,
            size = 14.dp,
            tint = colors.ink2,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(onClick = onPrev)
                .padding(3.dp),
        )
        Text(
            text = "${index + 1} / $count",
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = colors.ink2,
            modifier = Modifier.padding(horizontal = 2.dp),
        )
        KettuIconView(
            icon = KettuIcon.ChevronRight,
            size = 14.dp,
            tint = colors.ink2,
            modifier = Modifier
                .clip(CircleShape)
                .clickable(onClick = onNext)
                .padding(3.dp),
        )
    }
}

@Composable
private fun RequestCountdownChip(endsAtMs: Double, isSettings: Boolean) {
    val colors = Palette.colors
    var nowMs by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(endsAtMs) {
        while (nowMs < endsAtMs) {
            delay(1000L)
            nowMs = System.currentTimeMillis()
        }
    }
    val remainSec = requestSecondsLeft(endsAtMs, nowMs)
    val formatted = String.format("%d:%02d", remainSec / 60, remainSec % 60)
    Text(
        text = if (isSettings) {
            KettuStrings.tf("Closes in %@", formatted)
        } else {
            KettuStrings.tf("Auto-deny in %@", formatted)
        },
        style = KettuType.tag,
        color = colors.ink3,
    )
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SelectableOptionCard(
    title: String,
    description: String?,
    selected: Boolean,
    multiSelect: Boolean,
    recommended: Boolean,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    enabled: Boolean = true,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .clip(shape)
            .background(if (selected) colors.attTint else colors.card)
            .border(
                width = if (selected) 1.25.dp else 0.75.dp,
                color = if (selected) colors.fox else colors.line,
                shape = shape,
            )
            .clickable(enabled = enabled, onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        ChoiceIndicator(multi = multiSelect, selected = selected)
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            if (recommended) {
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = title,
                        style = KettuType.body.copy(
                            fontSize = 15.sp,
                            lineHeight = 21.sp,
                            fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                        ),
                        color = colors.ink,
                        softWrap = true,
                    )
                    KettuTag(
                        text = KettuStrings.t("Recommended"),
                        color = colors.att,
                        background = if (selected) colors.card else colors.attTint,
                    )
                }
            } else {
                Text(
                    text = title,
                    style = KettuType.body.copy(
                        fontSize = 15.sp,
                        lineHeight = 21.sp,
                        fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal,
                    ),
                    color = colors.ink,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
            if (!description.isNullOrBlank()) {
                Text(
                    text = description,
                    style = KettuType.facts.copy(lineHeight = 19.sp),
                    color = colors.ink2,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
    }
}

@Composable
private fun PermissionRiskTag(risk: PermissionRisk) {
    val colors = Palette.colors
    val isDestructive = risk == PermissionRisk.DESTRUCTIVE
    val fg = if (isDestructive) colors.dangerStrong else colors.att
    val bg = if (isDestructive) colors.dangerTint else colors.attTint
    val borderColor = if (isDestructive) colors.dangerBorder else colors.attRing
    Row(
        modifier = Modifier
            .clip(RoundedCornerShape(6.dp))
            .background(bg)
            .border(0.5.dp, borderColor, RoundedCornerShape(6.dp))
            .padding(horizontal = 7.dp, vertical = 2.5.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        KettuIconView(icon = KettuIcon.Alert, size = 12.dp, tint = fg)
        Text(
            text = KettuStrings.t(if (isDestructive) "Destructive" else "Risky"),
            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
            color = fg,
        )
    }
}

@Composable
private fun PermissionActionCardButton(
    label: String,
    description: String?,
    role: PermissionActionRole,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
    iconOverride: KettuIcon? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    val interactionSource = remember { MutableInteractionSource() }
    val pressed by interactionSource.collectIsPressedAsState()
    val bg = when (role) {
        PermissionActionRole.Primary -> colors.primaryBg
        PermissionActionRole.Secondary -> colors.subtle
        PermissionActionRole.Destructive -> colors.dangerTint
        PermissionActionRole.DestructiveAlways -> colors.card
        PermissionActionRole.DestructiveAllow -> if (pressed) colors.dangerTint else colors.card
    }
    val border = when (role) {
        PermissionActionRole.Primary -> BorderStroke(1.dp, colors.control.copy(alpha = 0.28f))
        PermissionActionRole.Secondary -> BorderStroke(0.75.dp, colors.lineStrong)
        PermissionActionRole.Destructive -> BorderStroke(0.85.dp, colors.dangerBorder)
        PermissionActionRole.DestructiveAlways -> BorderStroke(0.85.dp, colors.dangerBorder)
        PermissionActionRole.DestructiveAllow -> BorderStroke(0.75.dp, colors.line)
    }
    val titleColor = when (role) {
        PermissionActionRole.Primary -> colors.primaryInk
        PermissionActionRole.Secondary -> colors.ink
        PermissionActionRole.Destructive -> colors.dangerStrong
        PermissionActionRole.DestructiveAlways -> colors.dangerStrong
        PermissionActionRole.DestructiveAllow -> colors.dangerStrong
    }
    val descColor = when (role) {
        PermissionActionRole.Primary -> colors.primaryInk.copy(alpha = 0.85f)
        PermissionActionRole.Secondary -> colors.ink2
        PermissionActionRole.Destructive -> colors.danger.copy(alpha = 0.9f)
        PermissionActionRole.DestructiveAlways -> colors.danger.copy(alpha = 0.9f)
        PermissionActionRole.DestructiveAllow -> colors.danger.copy(alpha = 0.9f)
    }
    val icon = iconOverride ?: when (role) {
        PermissionActionRole.Primary -> KettuIcon.Check
        PermissionActionRole.Secondary -> KettuIcon.CheckDouble
        PermissionActionRole.Destructive -> KettuIcon.Close
        PermissionActionRole.DestructiveAlways -> KettuIcon.MinusCircle
        PermissionActionRole.DestructiveAllow -> KettuIcon.Check
    }
    val iconTint = when (role) {
        PermissionActionRole.Primary -> colors.primaryInk
        PermissionActionRole.Secondary -> colors.ok
        PermissionActionRole.Destructive -> colors.dangerStrong
        PermissionActionRole.DestructiveAlways -> colors.dangerStrong
        PermissionActionRole.DestructiveAllow -> colors.dangerStrong
    }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .alpha(answerPauseAlpha())
            .clip(shape)
            .clickable(
                enabled = !answersPaused(),
                interactionSource = interactionSource,
                indication = if (role == PermissionActionRole.DestructiveAllow) null else LocalIndication.current,
                onClick = onClick,
            ),
        shape = shape,
        color = bg,
        border = border,
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(
                icon = icon,
                size = 18.dp,
                tint = iconTint,
                modifier = Modifier.padding(top = 1.dp),
            )
            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = label,
                    style = KettuType.button.copy(
                        fontWeight = if (role == PermissionActionRole.Primary) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = titleColor,
                    textAlign = TextAlign.Start,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
                if (!description.isNullOrBlank()) {
                    Text(
                        text = description,
                        style = KettuType.facts,
                        color = descColor,
                        textAlign = TextAlign.Start,
                        softWrap = true,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }
    }
}

/**
 * Renders a primary/secondary action pair horizontally when both labels are short, or stacks
 * them vertically at full width with multi-line wrapping whenever labels would risk clipping.
 */
@Composable
private fun AdaptiveRequestActionBar(
    compact: Boolean,
    secondaryText: String,
    onSecondaryClick: () -> Unit,
    primaryText: String,
    onPrimaryClick: () -> Unit,
    secondaryStyle: KettuButtonStyle = KettuButtonStyle.Subtle,
    secondaryIcon: KettuIcon? = null,
    secondaryEnabled: Boolean = true,
    primaryStyle: KettuButtonStyle = KettuButtonStyle.Primary,
    primaryIcon: KettuIcon? = null,
    primaryEnabled: Boolean = true,
) {
    val stack = shouldStackActionsVertically(
        labels = listOf(secondaryText, primaryText),
        compact = compact,
    )
    if (stack) {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = primaryText,
                onClick = onPrimaryClick,
                style = primaryStyle,
                icon = primaryIcon,
                enabled = primaryEnabled,
                compact = false,
                maxLines = Int.MAX_VALUE,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 44.dp),
            )
            KettuButton(
                text = secondaryText,
                onClick = onSecondaryClick,
                style = secondaryStyle,
                icon = secondaryIcon,
                enabled = secondaryEnabled,
                compact = false,
                maxLines = Int.MAX_VALUE,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 44.dp),
            )
        }
    } else {
        AnswerRow {
            KettuButton(
                text = secondaryText,
                onClick = onSecondaryClick,
                style = secondaryStyle,
                icon = secondaryIcon,
                enabled = secondaryEnabled,
                compact = false,
                maxLines = Int.MAX_VALUE,
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = 44.dp),
            )
            KettuButton(
                text = primaryText,
                onClick = onPrimaryClick,
                style = primaryStyle,
                icon = primaryIcon,
                enabled = primaryEnabled,
                compact = false,
                maxLines = Int.MAX_VALUE,
                modifier = Modifier
                    .weight(1.35f)
                    .heightIn(min = 44.dp),
            )
        }
    }
}

@Composable
private fun ThreeChoiceActionBar(
    compact: Boolean,
    primaryLabel: String,
    primaryDecision: String,
    secondaryLabel: String,
    secondaryDecision: String,
    declineLabel: String,
    declineDecision: String,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    if (compact) {
        AdaptiveRequestActionBar(
            compact = true,
            secondaryText = declineLabel,
            secondaryStyle = KettuButtonStyle.Danger,
            secondaryIcon = KettuIcon.Close,
            onSecondaryClick = { onAnswer(declineDecision, emptyMap()) },
            primaryText = primaryLabel,
            primaryStyle = KettuButtonStyle.Primary,
            primaryIcon = KettuIcon.Check,
            onPrimaryClick = { onAnswer(primaryDecision, emptyMap()) },
        )
    } else {
        Column(
            modifier = Modifier.fillMaxWidth(),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuButton(
                text = primaryLabel,
                onClick = { onAnswer(primaryDecision, emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Check,
                maxLines = Int.MAX_VALUE,
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(min = 44.dp),
            )
            val stackSecondaryRow = shouldStackActionsVertically(
                labels = listOf(secondaryLabel, declineLabel),
                compact = false,
            )
            if (stackSecondaryRow) {
                KettuButton(
                    text = secondaryLabel,
                    onClick = { onAnswer(secondaryDecision, emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.CheckDouble,
                    maxLines = Int.MAX_VALUE,
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 44.dp),
                )
                KettuButton(
                    text = declineLabel,
                    onClick = { onAnswer(declineDecision, emptyMap()) },
                    style = KettuButtonStyle.Danger,
                    icon = KettuIcon.Close,
                    maxLines = Int.MAX_VALUE,
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 44.dp),
                )
            } else {
                AnswerRow {
                    KettuButton(
                        text = secondaryLabel,
                        onClick = { onAnswer(secondaryDecision, emptyMap()) },
                        style = KettuButtonStyle.Subtle,
                        maxLines = Int.MAX_VALUE,
                        modifier = Modifier
                            .mainAnswer()
                            .weight(1f)
                            .heightIn(min = 44.dp),
                    )
                    KettuButton(
                        text = declineLabel,
                        onClick = { onAnswer(declineDecision, emptyMap()) },
                        style = KettuButtonStyle.Danger,
                        icon = KettuIcon.Close,
                        maxLines = Int.MAX_VALUE,
                        modifier = Modifier
                            .weight(1f)
                            .heightIn(min = 44.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun RequestResourceRow(
    icon: KettuIcon,
    title: String,
    mono: Boolean = false,
    subtitle: String? = null,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .padding(horizontal = 11.dp, vertical = 9.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        KettuIconView(
            icon = icon,
            size = 16.dp,
            tint = colors.ink2,
            modifier = Modifier.padding(top = 2.dp),
        )
        val visibleTexts = listOfNotNull(title, subtitle).toTypedArray()
        SelectableAsSent(*visibleTexts, modifier = Modifier.weight(1f)) {
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = visibleRequestText(title),
                    style = if (mono) KettuType.code else KettuType.facts.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    softWrap = true,
                )
                if (!subtitle.isNullOrBlank()) {
                    Text(
                        text = visibleRequestText(subtitle),
                        style = KettuType.tag,
                        color = colors.ink3,
                        softWrap = true,
                    )
                }
            }
        }
    }
}

/**
 * What a permission request would do, whole or one tap from whole, with the agent's words apart
 * from it. [diffPath] is a file whose change is already shown above.
 */
@Composable
internal fun PermissionRequestDetails(
    presentation: PermissionRequestPresentation,
    maxLines: Int = 6,
    diffPath: String? = null,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        presentation.toolName?.let { name ->
            SelectableAsSent(name) {
                Text(
                    text = visibleRequestText(name),
                    style = KettuType.code.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    softWrap = true,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        }
        val target = presentation.targetText
        if (target == null && presentation.textMissing) {
            Text(
                text = permissionTextNotSent(presentation),
                style = KettuType.facts,
                color = colors.ink2,
            )
        } else if (target != null && target != diffPath) {
            RequestCodePreviewBox(text = target, maxLines = maxLines)
        }
        if (diffPath == null) {
            presentation.inputText?.let { RequestCodePreviewBox(text = it, maxLines = maxLines) }
        }
        if (presentation.agentWords.isNotEmpty()) {
            Text(
                text = KettuStrings.t("Agent’s words"),
                style = KettuType.tag,
                color = colors.ink3,
            )
            presentation.agentWords.forEach { RequestReasonQuote(it) }
        }
    }
}

/** The second question before a request is allowed whose text the computer never sent. */
@Composable
private fun AllowUnseenDialog(
    presentation: PermissionRequestPresentation,
    onConfirm: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val pause = remember { AnswerPause() }
    pause.show(AnswerableItem("allow-unseen", mayFollowAnswer = false), listOf("allow-unseen"))
    val pauseView = pause.view()
    AlertDialog(
        onDismissRequest = onDismiss,
        title = { Text(KettuStrings.t("Allow without seeing it?"), style = KettuType.navTitle, color = colors.ink) },
        text = { Text(allowUnseenMessage(presentation), style = KettuType.body, color = colors.ink2) },
        confirmButton = {
            AnswerPauseScope(pauseView) {
                TextButton(
                    onClick = { if (!pause.active) onConfirm() },
                    enabled = !answersPaused(),
                    modifier = Modifier
                        .dropsPausedTaps(pause)
                        .alpha(answerPauseAlpha()),
                ) {
                    Text(KettuStrings.t("Allow anyway"), color = colors.dangerStrong)
                }
            }
        },
        dismissButton = {
            TextButton(onClick = onDismiss) {
                Text(KettuStrings.t("Cancel"), color = colors.ink2)
            }
        },
    )
}

internal fun allowUnseenMessage(presentation: PermissionRequestPresentation): String =
    if (presentation.toolKind == ToolEntry.Kind.EXECUTE) {
        KettuStrings.t("The computer didn’t send the command, so you can’t see what will run.")
    } else {
        KettuStrings.t("The computer didn’t send what this request would do, so you can’t see it here.")
    }

/** Says that the computer did not send what the request would do, and its size when it sent that. */
internal fun permissionTextNotSent(presentation: PermissionRequestPresentation): String {
    val runs = presentation.toolKind == ToolEntry.Kind.EXECUTE
    val omitted = presentation.omittedInput
    return when {
        omitted != null && runs -> KettuStrings.tf(
            "The computer didn’t send the command itself, only its size: %lld lines, %@.",
            omitted.lines,
            formatByteSize(omitted.size.toLong()),
        )
        omitted != null -> KettuStrings.tf(
            "The computer didn’t send what this request would do, only its size: %lld lines, %@.",
            omitted.lines,
            formatByteSize(omitted.size.toLong()),
        )
        runs -> KettuStrings.t("The computer didn’t send the command itself.")
        else -> KettuStrings.t("The computer didn’t send what this request would do.")
    }
}

@Composable
internal fun RequestCodePreviewBox(text: String, maxLines: Int = 4) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.codeBlock)
            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
    ) {
        ExpandableRequestText(text = text, maxLines = maxLines, style = KettuType.code, color = colors.threadInk)
    }
}

/** Lets [content] be selected, unless it draws [texts] with marks that a copy would take along. */
@Composable
internal fun SelectableAsSent(
    vararg texts: String,
    modifier: Modifier = Modifier,
    markBlanks: Boolean = true,
    content: @Composable () -> Unit,
) {
    val marked = remember(texts.toList(), markBlanks) { texts.any { visibleRequestText(it, markBlanks) != it } }
    if (marked) Box(modifier) { content() } else SelectionContainer(modifier) { content() }
}

/** Request text with its hidden characters marked. One cut at [maxLines] says so and opens whole. */
@Composable
internal fun ExpandableRequestText(
    text: String,
    maxLines: Int,
    style: TextStyle,
    color: Color,
    charsPerLine: Int = 34,
    offersCopy: Boolean = true,
) {
    val colors = Palette.colors
    val shown = remember(text) { visibleRequestText(text.trim()) }
    val marked = shown != text.trim()
    var expanded by remember(shown) { mutableStateOf(false) }
    // The estimate can miss a cut with large text or a narrow box, so the layout has the last word.
    var cut by remember(shown, maxLines) { mutableStateOf(false) }
    val expandable = cut || remember(shown, maxLines, charsPerLine) {
        shouldOfferPreviewExpansion(shown, collapsedMaxLines = maxLines, charsPerLine = charsPerLine)
    }

    Column(
        modifier = Modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // Avoid nested verticalScroll inside RequestDock / RequestSheetPage so scrolling down to
        // approval actions is never intercepted by the expanded text.
        val body: @Composable () -> Unit = {
            Text(
                text = shown,
                style = style,
                color = color,
                softWrap = true,
                onTextLayout = { if (!expanded && it.hasVisualOverflow) cut = true },
                maxLines = if (expanded) Int.MAX_VALUE else maxLines,
                overflow = if (expanded) TextOverflow.Clip else TextOverflow.Ellipsis,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        // A selection would take the marks along, so marked text is copied whole and as sent.
        if (marked) body() else SelectionContainer { body() }
        if (marked && offersCopy) {
            val clipboard = LocalClipboardManager.current
            Text(
                text = KettuStrings.t("Copy"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.control,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { clipboard.setText(AnnotatedString(text)) }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
            )
        }
        if (expandable) {
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { expanded = !expanded }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 12.dp,
                    tint = colors.control,
                )
                Text(
                    text = if (expanded) KettuStrings.t("Show less") else KettuStrings.t("Show more"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                )
            }
        }
    }
}

@Composable
private fun RequestReasonQuote(reason: String) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .width(2.dp)
                .heightIn(min = 18.dp)
                .background(colors.lineStrong, RoundedCornerShape(1.dp)),
        )
        Box(modifier = Modifier.weight(1f)) {
            ExpandableRequestText(
                text = reason,
                maxLines = 4,
                style = KettuType.facts,
                color = colors.threadMuted,
                charsPerLine = 38,
            )
        }
    }
}

@Composable
private fun RequestKeyValueList(
    rows: List<Pair<String, String>>,
    maxVisible: Int,
) {
    val colors = Palette.colors
    var showAll by remember(rows) { mutableStateOf(false) }
    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .padding(horizontal = 12.dp, vertical = 2.dp),
    ) {
        rows.take(if (showAll) rows.size else maxVisible).forEachIndexed { idx, (name, target) ->
            if (idx > 0) HorizontalDivider(color = colors.line, thickness = 0.5.dp)
            SelectableAsSent(name, target) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(vertical = 8.dp),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = visibleRequestText(name),
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        softWrap = true,
                    )
                    if (target.isNotBlank()) {
                        Text(
                            text = visibleRequestText(target),
                            style = KettuType.code.copy(fontSize = 12.sp),
                            color = colors.ink3,
                            softWrap = true,
                        )
                    }
                }
            }
        }
        if (rows.size > maxVisible) {
            HorizontalDivider(color = colors.line, thickness = 0.5.dp)
            Text(
                text = if (showAll) KettuStrings.t("Show less") else KettuStrings.tf("%lld more", rows.size - maxVisible),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.control,
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable { showAll = !showAll }
                    .padding(vertical = 6.dp),
            )
        }
    }
}

private sealed interface CompactDiffDisplayRow {
    data class HunkHeader(val header: String) : CompactDiffDisplayRow
    data class Line(val line: DiffLine) : CompactDiffDisplayRow
}

@Composable
internal fun CompactDiffPreview(
    diff: LineDiff,
    maxLines: Int = 10,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val allRows = remember(diff) {
        if (diff.hunks.size > 1) {
            buildList<CompactDiffDisplayRow> {
                diff.hunks.forEach { hunk ->
                    add(CompactDiffDisplayRow.HunkHeader(hunk.header))
                    val hunkLines = diff.lines.subList(
                        hunk.start.coerceIn(0, diff.lines.size),
                        hunk.endExclusive.coerceIn(0, diff.lines.size),
                    )
                    val interesting = hunkLines.filter { it.kind != DiffLine.Kind.CONTEXT }
                    (interesting.ifEmpty { hunkLines }).forEach { add(CompactDiffDisplayRow.Line(it)) }
                }
            }
        } else {
            val interesting = diff.lines.filter { it.kind != DiffLine.Kind.CONTEXT }
            (interesting.ifEmpty { diff.lines }).map { CompactDiffDisplayRow.Line(it) }
        }
    }
    val hasMore = allRows.size > maxLines
    var expanded by remember(diff) { mutableStateOf(false) }
    val visibleRows = remember(allRows, maxLines, expanded) {
        if (expanded) allRows else allRows.take(maxLines)
    }
    val lineTexts = remember(visibleRows) {
        visibleRows.mapNotNull { (it as? CompactDiffDisplayRow.Line)?.line?.text }.toTypedArray()
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.codeBlock)
            .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
            .padding(vertical = 4.dp),
    ) {
        val linesModifier = if (expanded) {
            Modifier
                .fillMaxWidth()
                .heightIn(max = 240.dp)
                .verticalScroll(rememberScrollState())
        } else {
            Modifier.fillMaxWidth()
        }
        Box(modifier = linesModifier) {
            SelectableAsSent(*lineTexts, markBlanks = false) {
                Column(modifier = Modifier.fillMaxWidth()) {
                    visibleRows.forEach { row ->
                        when (row) {
                            is CompactDiffDisplayRow.HunkHeader -> {
                                Text(
                                    text = row.header,
                                    style = KettuType.code.copy(fontSize = 11.sp, lineHeight = 15.sp),
                                    color = colors.ink3,
                                    softWrap = false,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(colors.subtle)
                                        .padding(horizontal = 8.dp, vertical = 2.dp),
                                )
                            }
                            is CompactDiffDisplayRow.Line -> {
                                val line = row.line
                                val bg = when (line.kind) {
                                    DiffLine.Kind.ADDED -> colors.diffAdd
                                    DiffLine.Kind.REMOVED -> colors.diffDel
                                    DiffLine.Kind.CONTEXT -> Color.Transparent
                                }
                                val fg = when (line.kind) {
                                    DiffLine.Kind.ADDED -> colors.added
                                    DiffLine.Kind.REMOVED -> colors.removed
                                    DiffLine.Kind.CONTEXT -> colors.ink2
                                }
                                val prefix = when (line.kind) {
                                    DiffLine.Kind.ADDED -> "+"
                                    DiffLine.Kind.REMOVED -> "−"
                                    DiffLine.Kind.CONTEXT -> " "
                                }
                                Text(
                                    text = "$prefix ${visibleRequestText(line.text, markBlanks = false)}",
                                    style = KettuType.code.copy(fontSize = 12.sp, lineHeight = 16.sp),
                                    color = fg,
                                    softWrap = true,
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .background(bg)
                                        .padding(horizontal = 8.dp, vertical = 2.dp),
                                )
                            }
                        }
                    }
                }
            }
        }
        if (hasMore) {
            Row(
                modifier = Modifier
                    .padding(horizontal = 8.dp, vertical = 4.dp)
                    .clip(RoundedCornerShape(6.dp))
                    .clickable { expanded = !expanded }
                    .padding(horizontal = 4.dp, vertical = 2.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 12.dp,
                    tint = colors.control,
                )
                Text(
                    text = if (expanded) KettuStrings.t("Show less") else KettuStrings.t("Show full diff"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                )
            }
        }
    }
}

@Composable
private fun RequestTextInputBox(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    singleLine: Boolean,
    secret: Boolean = false,
    revealSecret: Boolean = false,
    keyboardType: KeyboardType = KeyboardType.Text,
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(12.dp)
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(colors.card)
            .border(1.dp, colors.control, shape)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(modifier = Modifier.weight(1f)) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    style = KettuType.body.copy(fontSize = 15.sp),
                    color = colors.faint,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
                singleLine = singleLine,
                maxLines = if (singleLine) 1 else 5,
                cursorBrush = SolidColor(colors.control),
                visualTransformation = if (secret && !revealSecret) PasswordVisualTransformation() else VisualTransformation.None,
                keyboardOptions = secretFieldKeyboardOptions(secret, fallbackType = keyboardType),
                modifier = Modifier.fillMaxWidth(),
            )
        }
        trailing?.invoke()
    }
}

@Composable
private fun ChoiceIndicator(multi: Boolean, selected: Boolean) {
    val colors = Palette.colors
    val shape = if (multi) RoundedCornerShape(5.dp) else CircleShape
    Box(
        modifier = Modifier
            .padding(top = 2.dp)
            .size(18.dp)
            .clip(shape)
            .background(if (selected) colors.fox else Color.Transparent)
            .border(1.5.dp, if (selected) colors.fox else colors.lineStrong, shape),
        contentAlignment = Alignment.Center,
    ) {
        if (selected) {
            if (multi) {
                KettuIconView(icon = KettuIcon.Check, size = 12.dp, tint = Color.White)
            } else {
                Box(
                    modifier = Modifier
                        .size(7.dp)
                        .clip(CircleShape)
                        .background(Color.White),
                )
            }
        }
    }
}

@Composable
private fun SelectableFormChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(999.dp)
    Box(
        modifier = Modifier
            .heightIn(min = 36.dp)
            .clip(shape)
            .background(if (selected) colors.attTint else colors.subtle)
            .border(if (selected) 1.dp else 0.8.dp, if (selected) colors.fox else colors.line, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 7.dp),
        contentAlignment = Alignment.Center,
    ) {
        Text(
            text = label,
            style = KettuType.facts.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
            color = if (selected) colors.ink else colors.ink2,
            softWrap = true,
        )
    }
}

private fun supportsReplyInstead(request: ThreadRequest): Boolean = when (request) {
    is ThreadRequest.BotWorkRequest -> request.entry.permission?.let {
        it.questions.isNullOrEmpty() && it.plan == null && it.elicitation == null
    } ?: true
    is ThreadRequest.Permission,
    is ThreadRequest.DeviceAccess,
    is ThreadRequest.ProjectMcp,
    is ThreadRequest.HostAccess,
    is ThreadRequest.MemoryProposal,
    is ThreadRequest.ControlStep,
    is ThreadRequest.ProjectHooks,
    is ThreadRequest.SettingsChange,
    is ThreadRequest.SurfaceAccess,
    is ThreadRequest.BotChange,
    is ThreadRequest.BotTargetAccess,
    is ThreadRequest.BotSshAccess,
    is ThreadRequest.RoutineChange,
    is ThreadRequest.McpChange,
    is ThreadRequest.GenUi,
    is ThreadRequest.SshAccess,
    is ThreadRequest.SshExec,
    is ThreadRequest.SshRollout,
    is ThreadRequest.Decision,
    -> true
    is ThreadRequest.BotChannelReply,
    is ThreadRequest.BotDelivery,
    is ThreadRequest.Questions,
    is ThreadRequest.PlanApproval,
    is ThreadRequest.Elicitation,
    is ThreadRequest.ProblemReport,
    is ThreadRequest.MarketPublish,
    is ThreadRequest.WorkflowProposal,
    is ThreadRequest.FileAccess,
    -> false
}

/** When [request] ends by this phone's clock, for one of [hostState]'s computer. */
internal fun requestEndsAt(request: ThreadRequest, hostState: HostUiState?): Double? =
    requestExpiresAt(request)?.let { hostState?.phoneTime(it) ?: it }

/** Whole seconds until [endsAtMs], and none once it is over. */
internal fun requestSecondsLeft(endsAtMs: Double, nowMs: Long): Int =
    ceil(((endsAtMs - nowMs) / 1000.0).coerceAtLeast(0.0)).toInt()

private fun requestExpiresAt(request: ThreadRequest): Double? = when (request) {
    is ThreadRequest.DeviceAccess -> request.entry.expiresAt
    is ThreadRequest.HostAccess -> request.entry.expiresAt
    is ThreadRequest.SettingsChange -> request.entry.expiresAt
    is ThreadRequest.SurfaceAccess -> request.entry.expiresAt
    is ThreadRequest.BotChange -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.BotTargetAccess -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.BotSshAccess -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.RoutineChange -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.McpChange -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.SshAccess -> request.entry.expiresAt.takeIf { it > 0.0 }
    is ThreadRequest.SshExec -> request.entry.expiresAt?.takeIf { it > 0.0 }
    is ThreadRequest.SshRollout -> request.entry.expiresAt?.takeIf { it > 0.0 }
    else -> null
}

internal fun requestIcon(request: ThreadRequest): KettuIcon = when (request) {
    is ThreadRequest.Permission -> toolKindIcon(request.tool.toolKind)
    is ThreadRequest.Questions -> KettuIcon.ChatQuestion
    is ThreadRequest.PlanApproval -> KettuIcon.Plan
    is ThreadRequest.Elicitation -> KettuIcon.Mcp
    is ThreadRequest.DeviceAccess -> KettuIcon.Phone
    is ThreadRequest.ProjectMcp -> KettuIcon.Mcp
    is ThreadRequest.HostAccess -> when (request.entry.subject) {
        is HostRequestEntry.Subject.Site -> KettuIcon.Globe
        is HostRequestEntry.Subject.App -> KettuIcon.Browser
        HostRequestEntry.Subject.ComputerSetup -> KettuIcon.Computer
    }
    is ThreadRequest.MemoryProposal -> KettuIcon.Brain
    is ThreadRequest.ControlStep -> controlSurfaceIcon(request.entry.surface)
    is ThreadRequest.ProjectHooks -> KettuIcon.Wrench
    is ThreadRequest.ProblemReport -> KettuIcon.Bug
    is ThreadRequest.MarketPublish -> KettuIcon.Marketplace
    is ThreadRequest.SettingsChange -> KettuIcon.Settings
    is ThreadRequest.SurfaceAccess -> if (request.entry.surface == SurfaceAccessEntry.Surface.TERMINAL) KettuIcon.Terminal else KettuIcon.Browser
    is ThreadRequest.WorkflowProposal -> KettuIcon.Workflow
    is ThreadRequest.BotChange -> KettuIcon.Bot
    is ThreadRequest.BotTargetAccess -> KettuIcon.FolderOpen
    is ThreadRequest.BotSshAccess -> KettuIcon.Terminal
    is ThreadRequest.BotChannelReply -> KettuIcon.Send
    is ThreadRequest.BotWorkRequest -> toolKindIcon(request.entry.toolKind)
    is ThreadRequest.BotDelivery -> KettuIcon.Bot
    is ThreadRequest.RoutineChange -> KettuIcon.Routines
    is ThreadRequest.McpChange -> KettuIcon.Mcp
    is ThreadRequest.GenUi -> KettuIcon.Shapes
    is ThreadRequest.SshAccess -> KettuIcon.ServerStack
    is ThreadRequest.SshExec -> KettuIcon.Terminal
    is ThreadRequest.SshRollout -> if (isSshCanaryFailed(request.entry.canaryResult)) KettuIcon.Alert else KettuIcon.CheckCircle
    is ThreadRequest.Decision -> KettuIcon.Shapes
    is ThreadRequest.FileAccess -> KettuIcon.Lock
}

internal fun toolKindIcon(kind: ToolEntry.Kind): KettuIcon = when (kind) {
    ToolEntry.Kind.READ -> KettuIcon.FileView
    ToolEntry.Kind.EDIT -> KettuIcon.FileEdit
    ToolEntry.Kind.DELETE -> KettuIcon.Trash
    ToolEntry.Kind.MOVE -> KettuIcon.FolderOpen
    ToolEntry.Kind.SEARCH -> KettuIcon.Search
    ToolEntry.Kind.EXECUTE -> KettuIcon.Terminal
    ToolEntry.Kind.THINK -> KettuIcon.Brain
    ToolEntry.Kind.FETCH -> KettuIcon.Globe
    ToolEntry.Kind.SWITCH_MODE -> KettuIcon.Sliders
    ToolEntry.Kind.OTHER -> KettuIcon.Wrench
}

private fun controlSurfaceIcon(surface: ControlSurface): KettuIcon = when (surface) {
    ControlSurface.BROWSER -> KettuIcon.Browser
    ControlSurface.DEVICE -> KettuIcon.Phone
    ControlSurface.TERMINAL -> KettuIcon.Terminal
    ControlSurface.COMPUTER -> KettuIcon.Computer
}

private fun controlStepLabel(step: ControlAskEntry.Step): String = when (step) {
    ControlAskEntry.Step.SIGN_IN -> KettuStrings.t("Sign in")
    ControlAskEntry.Step.CODE -> KettuStrings.t("Enter a code")
    ControlAskEntry.Step.CHECK -> KettuStrings.t("Pass a check")
    ControlAskEntry.Step.OTHER -> KettuStrings.t("Your turn")
}

private fun setupStepLabel(step: HostRequestEntry.SetupStep): String = when (step) {
    HostRequestEntry.SetupStep.ENABLE -> KettuStrings.t("Enable computer control")
    HostRequestEntry.SetupStep.ACCESSIBILITY -> KettuStrings.t("Accessibility permission")
    HostRequestEntry.SetupStep.SCREEN_RECORDING -> KettuStrings.t("Screen recording permission")
}

internal fun requestHeadline(request: ThreadRequest, computerName: String? = null): String = when (request) {
    is ThreadRequest.Permission -> buildPermissionRequestPresentation(request).headline
    is ThreadRequest.Questions -> request.questions.firstOrNull()?.header?.takeIf { it.isNotBlank() }
        ?: KettuStrings.t("Questions")
    is ThreadRequest.PlanApproval -> KettuStrings.t("Plan ready")
    is ThreadRequest.Elicitation -> when (val e = request.elicitation) {
        is PendingElicitation.Form -> e.server
        is PendingElicitation.Url -> e.server
        PendingElicitation.Other -> KettuStrings.t("Input requested")
    }
    is ThreadRequest.DeviceAccess -> KettuStrings.tf("Use %@", request.entry.deviceName)
    is ThreadRequest.ProjectMcp -> {
        val declared = request.entry.items.orEmpty()
        val count = if (declared.isNotEmpty()) declared.size else request.entry.servers.size
        KettuStrings.tf("%lld MCP servers", count)
    }
    is ThreadRequest.HostAccess -> when (val s = request.entry.subject) {
        is HostRequestEntry.Subject.Site -> KettuStrings.tf("Open %@", s.origin)
        is HostRequestEntry.Subject.App -> KettuStrings.tf("Use %@", s.name)
        HostRequestEntry.Subject.ComputerSetup -> KettuStrings.t("Set up computer use")
    }
    is ThreadRequest.MemoryProposal -> if (request.entry.layer == MemoryWriteEntry.Layer.BOT) {
        when (request.entry.action) {
            MemoryWriteEntry.Action.REMEMBER -> KettuStrings.tf("Remember %@ in Bot memory", request.entry.title)
            MemoryWriteEntry.Action.UPDATE -> KettuStrings.tf("Change %@ in Bot memory", request.entry.title)
            MemoryWriteEntry.Action.FORGET -> KettuStrings.tf("Forget %@ from Bot memory", request.entry.title)
        }
    } else {
        when (request.entry.action) {
            MemoryWriteEntry.Action.REMEMBER -> KettuStrings.t("Save to global memory")
            MemoryWriteEntry.Action.UPDATE -> KettuStrings.t("Update global memory")
            MemoryWriteEntry.Action.FORGET -> KettuStrings.t("Forget global memory")
        }
    }
    is ThreadRequest.ControlStep -> controlStepLabel(request.entry.step)
    is ThreadRequest.ProjectHooks -> KettuStrings.tf("%lld project hooks", request.entry.hooks.size)
    is ThreadRequest.ProblemReport -> KettuStrings.t("Problem report")
    is ThreadRequest.MarketPublish -> when (request.entry.action) {
        MarketPublishEntry.Action.UNLIST -> KettuStrings.t("Unlist from Marketplace")
        MarketPublishEntry.Action.DELETE -> KettuStrings.t("Delete from Marketplace")
        MarketPublishEntry.Action.PUBLISH -> KettuStrings.t("Publish to Marketplace")
    }
    is ThreadRequest.SettingsChange -> KettuStrings.tf("Change %lld settings", request.entry.items.size)
    is ThreadRequest.SurfaceAccess -> when {
        request.entry.surface == SurfaceAccessEntry.Surface.BROWSER && request.entry.browserUpload != null ->
            KettuStrings.t("Upload local files")
        request.entry.surface == SurfaceAccessEntry.Surface.BROWSER && request.entry.browserTarget == true ->
            KettuStrings.t("Switch to your browser")
        request.entry.surface == SurfaceAccessEntry.Surface.TERMINAL && !request.entry.rename.isNullOrBlank() ->
            KettuStrings.t("Rename terminal")
        request.entry.surface == SurfaceAccessEntry.Surface.TERMINAL ->
            KettuStrings.t("Use your terminal")
        else -> KettuStrings.t("Use your browser tab")
    }
    is ThreadRequest.WorkflowProposal -> if (request.suggestion.purpose == WorkflowSuggestion.Purpose.SAVE) {
        KettuStrings.t("Save workflow")
    } else {
        KettuStrings.t("Suggested workflow")
    }
    is ThreadRequest.BotChange -> when (request.entry.action) {
        BotChangeEntry.Action.CREATE -> KettuStrings.t("Create Bot")
        BotChangeEntry.Action.UPDATE -> KettuStrings.t("Update Bot")
        BotChangeEntry.Action.DELETE -> KettuStrings.t("Delete Bot")
        BotChangeEntry.Action.ROLE_EDIT -> KettuStrings.t("Update Bot role")
    }
    is ThreadRequest.BotTargetAccess -> {
        val target = request.entry.requestedProjectName?.takeIf { it.isNotBlank() }
            ?: request.entry.requestedProjectPath?.substringAfterLast('/')?.takeIf { it.isNotBlank() }
            ?: request.entry.hostName.ifBlank { KettuStrings.t("Target access") }
        if (request.entry.registerProjectOnly) {
            KettuStrings.tf("Register %@ as project", target)
        } else {
            target
        }
    }
    is ThreadRequest.BotSshAccess -> request.entry.alias.ifBlank {
        request.entry.endpoint.ifBlank { KettuStrings.t("SSH access") }
    }
    is ThreadRequest.BotChannelReply -> request.entry.chatTitle?.takeIf { it.isNotBlank() }
        ?: request.entry.channelTitle.ifBlank { KettuStrings.t("Channel reply") }
    is ThreadRequest.BotWorkRequest -> botWorkPermission(request.entry)
        ?.let { buildPermissionRequestPresentation(it).headline }
        ?: request.entry.toolTitle.ifBlank {
            request.entry.workSessionTitle.ifBlank { KettuStrings.t("Work approval") }
        }
    is ThreadRequest.BotDelivery -> request.entry.title.ifBlank {
        request.entry.projectName.ifBlank { KettuStrings.t("Code delivery") }
    }
    is ThreadRequest.RoutineChange -> routineChangeActionTitle(request.entry.action)
    is ThreadRequest.McpChange -> mcpChangeHeadline(request.entry, computerName)
    is ThreadRequest.GenUi -> request.entry.title.ifBlank { KettuStrings.t("Interactive UI") }
    is ThreadRequest.SshAccess -> sshAccessHeadline(request.entry, computerName)
    is ThreadRequest.SshExec -> sshExecHeadline(request.entry)
    is ThreadRequest.SshRollout -> sshRolloutHeadline(request.entry)
    is ThreadRequest.Decision -> request.entry.title.ifBlank { KettuStrings.t("Pick an option") }
    is ThreadRequest.FileAccess -> KettuStrings.t("Needs macOS file access")
}

internal fun localizedPermissionOptionLabel(option: PendingPermission.Option): String {
    when (option.id) {
        KETTU_ALLOW_BOT_MCP_OPTION_ID -> return KettuStrings.t("Always allow for this Bot")
        KETTU_ALLOW_SESSION_OPTION_ID -> return KettuStrings.t("Always allow in this session")
    }
    // Trim only standard ASCII whitespace so control characters like U+0008 stay visible as marks.
    val trimmed = option.name.trim { it == ' ' || it == '\t' || it == '\n' || it == '\r' }
    val canonical = when (trimmed.lowercase()) {
        // A name that does not say how long the answer lasts gets the words of its kind.
        "",
        "allow", "approve", "yes",
        "deny", "reject", "decline", "no",
        -> permissionKindLabelKey(option.kind)
        "allow once", "approve once", "allow this time" -> "Allow once"
        "always allow", "allow always" -> "Always allow"
        "reject once", "deny once" -> "Deny"
        "always deny", "always reject", "reject always", "deny always" -> "Always deny"
        else -> null
    }
    if (canonical != null) return KettuStrings.t(canonical)
    return visibleRequestText(trimmed).replace("\n", " \u21B5 ")
}

/** The desktop app's words for each kind of answer. */
internal fun permissionKindLabelKey(kind: PermissionKind): String = when (kind) {
    PermissionKind.ALLOW_ONCE -> "Allow once"
    PermissionKind.ALLOW_ALWAYS -> "Always allow"
    PermissionKind.REJECT_ONCE -> "Deny"
    PermissionKind.REJECT_ALWAYS -> "Always deny"
}

@Composable
private fun BotTargetAccessRequestBody(
    request: ThreadRequest.BotTargetAccess,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val entry = request.entry
    val registerOnly = entry.registerProjectOnly
    val canPromoteProject = entry.requestedFolder == true &&
        entry.hostId == null &&
        !entry.requestedProjectPath.isNullOrBlank() &&
        !registerOnly
    val targetTitle = entry.requestedProjectName?.takeIf { it.isNotBlank() }
        ?: entry.requestedProjectPath?.takeIf { it.isNotBlank() }
        ?: entry.hostName
    val subtitle = buildList {
        if (registerOnly) add(KettuStrings.t("Register folder as project"))
        entry.hostName.takeIf { it.isNotBlank() && it != targetTitle }?.let { add(it) }
    }.joinToString(" · ").takeIf { it.isNotBlank() }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = if (registerOnly) KettuIcon.FolderAdd else KettuIcon.FolderOpen,
            title = targetTitle.ifBlank { KettuStrings.t("Target access") },
            subtitle = subtitle,
        )
        if (entry.reason.isNotBlank()) RequestReasonQuote(entry.reason)
        val paths = entry.requestedProjectPath?.let { listOf(it) }
        val mode = if (paths != null) BotHostProjectMode.SELECTED_PROJECTS else BotHostProjectMode.ALL_PROJECTS
        val payload = buildMap<String, Any?> {
            put("projectMode", mode)
            if (paths != null) put("projectPaths", paths)
            put("level", entry.requestedLevel)
        }
        val promotePayload = payload + ("registerProject" to true)
        if (registerOnly) {
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Decline"),
                    onClick = { onAnswer("decline", emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    compact = compact,
                )
                KettuButton(
                    text = KettuStrings.t("Add as project & allow"),
                    icon = KettuIcon.FolderAdd,
                    onClick = { onAnswer("allow_permanent", promotePayload) },
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.weight(1.6f),
                    compact = compact,
                )
            }
        } else {
            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Decline"),
                    onClick = { onAnswer("decline", emptyMap()) },
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    compact = compact,
                )
                KettuButton(
                    text = KettuStrings.t("Allow once"),
                    onClick = { onAnswer("allow_once", payload) },
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.mainAnswer().weight(1f),
                    compact = compact,
                )
                KettuButton(
                    text = if (canPromoteProject) KettuStrings.t("Allow folder") else KettuStrings.t("Always allow"),
                    onClick = { onAnswer("allow_permanent", payload) },
                    style = KettuButtonStyle.Subtle,
                    modifier = Modifier.weight(1f),
                    compact = compact,
                )
            }
            if (canPromoteProject) {
                KettuButton(
                    text = KettuStrings.t("Add as project & allow"),
                    icon = KettuIcon.FolderAdd,
                    onClick = { onAnswer("allow_permanent", promotePayload) },
                    style = KettuButtonStyle.Subtle,
                    maxLines = Int.MAX_VALUE,
                    modifier = Modifier.fillMaxWidth(),
                    compact = compact,
                )
            }
        }
    }
}

@Composable
private fun BotSshAccessRequestBody(
    request: ThreadRequest.BotSshAccess,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val entry = request.entry
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = KettuIcon.Terminal,
            title = entry.alias.ifBlank { entry.endpoint },
            subtitle = entry.endpoint.takeIf { it.isNotBlank() && it != entry.alias },
        )
        if (entry.reason.isNotBlank()) RequestReasonQuote(entry.reason)
        val payload = mapOf<String, Any?>("level" to entry.level)
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Decline"),
                onClick = { onAnswer("decline", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = KettuStrings.t("Allow once"),
                onClick = { onAnswer("allow_once", payload) },
                style = KettuButtonStyle.Primary,
                modifier = Modifier.mainAnswer().weight(1f),
                compact = compact,
            )
            KettuButton(
                text = KettuStrings.t("Always allow"),
                onClick = { onAnswer("allow_permanent", payload) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
        }
    }
}

@Composable
private fun BotChannelReplyRequestBody(
    request: ThreadRequest.BotChannelReply,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
) {
    val colors = Palette.colors
    val entry = request.entry
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        RequestResourceRow(
            icon = KettuIcon.Send,
            title = entry.chatTitle?.takeIf { it.isNotBlank() } ?: entry.channelTitle,
            subtitle = entry.sendAs,
        )
        if (entry.body.isNotBlank()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .heightIn(max = if (compact) 100.dp else 160.dp)
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .verticalScroll(rememberScrollState())
                    .padding(10.dp),
            ) {
                Text(text = entry.body, style = KettuType.facts, color = colors.ink)
            }
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Keep in Kettu"),
                onClick = { onAnswer("keep", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            KettuButton(
                text = KettuStrings.t("Send"),
                onClick = { onAnswer("send", emptyMap()) },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Send,
                modifier = Modifier.weight(1.2f),
                compact = compact,
            )
        }
    }
}

@Composable
private fun BotWorkRequestBody(
    request: ThreadRequest.BotWorkRequest,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    onOpenSession: (() -> Unit)?,
) {
    val entry = request.entry
    val subRequest = remember(entry) { resolveBotWorkApprovalSubRequest(entry) }
    val sourceMeta = listOfNotNull(
        entry.workSessionTitle.takeIf { it.isNotBlank() },
        entry.workHostName?.takeIf { it.isNotBlank() },
    ).joinToString(" · ").takeIf { it.isNotBlank() }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (sourceMeta != null) {
            RequestResourceRow(
                icon = KettuIcon.Bot,
                title = sourceMeta,
                subtitle = null,
            )
        }
        when (subRequest) {
            is ThreadRequest.Permission -> PermissionRequestBody(subRequest, compact, onAnswer, false, onOpenSession)
            is ThreadRequest.Questions -> QuestionsRequestBody(subRequest, compact, onAnswer)
            is ThreadRequest.PlanApproval -> PlanApprovalRequestBody(subRequest, compact, onAnswer, onOpenSession)
            is ThreadRequest.Elicitation -> ElicitationRequestBody(subRequest, compact, onAnswer)
            else -> {
                if (!entry.reason.isNullOrBlank()) RequestReasonQuote(entry.reason!!)
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun BotDeliveryRequestBody(
    request: ThreadRequest.BotDelivery,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    showResourceRow: Boolean = true,
) {
    val colors = Palette.colors
    val entry = request.entry
    val delivery = entry.delivery
    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (showResourceRow) {
            RequestResourceRow(
                icon = KettuIcon.Bot,
                title = entry.title.ifBlank { entry.projectName },
                subtitle = entry.branch,
            )
        }
        val showBranchTag = !showResourceRow && !entry.branch.isNullOrBlank()
        val hasStats = showBranchTag ||
            (delivery.files ?: 0) > 0 ||
            (delivery.added ?: 0) > 0 ||
            (delivery.removed ?: 0) > 0
        if (hasStats) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (showBranchTag) {
                    val branchLabel = if (!delivery.base.isNullOrBlank()) {
                        "${entry.branch} → ${delivery.base}"
                    } else {
                        entry.branch!!
                    }
                    cn.sparkon.tutti.ui.bots.BotMiniTag(
                        text = branchLabel,
                        fg = colors.ink2,
                        bg = colors.subtle,
                    )
                }
                delivery.files?.takeIf { it > 0 }?.let { f ->
                    cn.sparkon.tutti.ui.bots.BotMiniTag(
                        text = cn.sparkon.tutti.ui.common.filesText(f),
                        fg = colors.ink2,
                        bg = colors.subtle,
                    )
                }
                delivery.added?.takeIf { it > 0 }?.let { a ->
                    cn.sparkon.tutti.ui.bots.BotMiniTag(
                        text = "+$a",
                        fg = colors.success,
                        bg = colors.successTint,
                    )
                }
                delivery.removed?.takeIf { it > 0 }?.let { r ->
                    cn.sparkon.tutti.ui.bots.BotMiniTag(
                        text = "-$r",
                        fg = colors.dangerStrong,
                        bg = colors.dangerTint,
                    )
                }
            }
        }
        if (delivery.summary.isNotBlank()) RequestReasonQuote(delivery.summary)
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Discard"),
                onClick = { onAnswer("discard", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            if (delivery.isUnfinished) {
                KettuButton(
                    text = KettuStrings.t("Continue"),
                    onClick = { onAnswer("continue", emptyMap()) },
                    style = KettuButtonStyle.Primary,
                    modifier = Modifier.weight(1.2f),
                    compact = compact,
                )
            } else {
                if (!delivery.hasPr) {
                    KettuButton(
                        text = KettuStrings.t("Push PR"),
                        onClick = { onAnswer("push_pr", emptyMap()) },
                        style = KettuButtonStyle.Primary,
                        modifier = Modifier.mainAnswer().weight(1f),
                        compact = compact,
                    )
                }
                KettuButton(
                    text = KettuStrings.t("Merge"),
                    onClick = { onAnswer("merge", emptyMap()) },
                    style = if (delivery.hasPr) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                    modifier = if (delivery.hasPr) Modifier.mainAnswer().weight(1f) else Modifier.weight(1f),
                    compact = compact,
                )
            }
        }
    }
}

/** Confirmation body for a Bot self-management proposal (create, update, delete, or role edit). */
@Composable
private fun BotChangeRequestBody(
    request: ThreadRequest.BotChange,
    compact: Boolean,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    onEditFirst: ((cn.sparkon.tutti.ui.bots.NewBotPrefill) -> Unit)? = null,
    sessionId: String? = null,
) {
    val colors = Palette.colors
    val entry = request.entry
    val fields = entry.bot
    val grants = fields.grants.orEmpty()
    val widerIndices = entry.proposer?.widerGrantIndices.orEmpty().toSet()
    var keepSessions by remember(request.id) { mutableStateOf(fields.keepSessions ?: true) }

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        val targetLabel = buildString {
            append(fields.name.ifBlank { KettuStrings.t("Bot") })
            if (fields.handle.isNotBlank()) {
                append(" (@${fields.handle})")
            }
        }
        val subtitleParts = buildList {
            add(
                when (entry.action) {
                    BotChangeEntry.Action.CREATE -> KettuStrings.t("New (create)")
                    BotChangeEntry.Action.UPDATE -> KettuStrings.t("Update")
                    BotChangeEntry.Action.DELETE -> KettuStrings.t("Delete")
                    BotChangeEntry.Action.ROLE_EDIT -> "ROLE.md"
                },
            )
            entry.proposer?.botName?.takeIf { it.isNotBlank() }?.let { proposer ->
                add(KettuStrings.tf("Proposed by %@", proposer))
            }
        }
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Box(modifier = Modifier.weight(1f)) {
                RequestResourceRow(
                    icon = KettuIcon.Bot,
                    title = targetLabel,
                    subtitle = subtitleParts.joinToString(" · "),
                )
            }
            if (widerIndices.isNotEmpty()) {
                cn.sparkon.tutti.ui.bots.BotMiniTag(
                    text = KettuStrings.t("Wider than proposer"),
                    fg = colors.att,
                    bg = colors.attTint,
                    border = colors.attRing,
                )
            }
        }
        val preview = when {
            entry.action == BotChangeEntry.Action.ROLE_EDIT && !fields.roleMarkdown.isNullOrBlank() -> fields.roleMarkdown
            fields.description.isNotBlank() -> fields.description
            else -> null
        }
        if (!preview.isNullOrBlank()) {
            RequestReasonQuote(preview)
        }
        if (grants.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                grants.take(4).forEachIndexed { idx, grant ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(
                            icon = cn.sparkon.tutti.ui.bots.BotV2Labels.grantKindIcon(grant),
                            size = 13.dp,
                            tint = if (idx in widerIndices) colors.att else colors.ink2,
                        )
                        Text(
                            text = cn.sparkon.tutti.ui.bots.BotV2Labels.grantTitle(grant),
                            style = KettuType.facts,
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f),
                        )
                        when (grant) {
                            is sh.kettu.kit.model.BotGrant.Ssh -> cn.sparkon.tutti.ui.bots.BotSshLevelPill(grant.level)
                            is sh.kettu.kit.model.BotGrant.Project -> cn.sparkon.tutti.ui.bots.BotGrantLevelPill(grant.level)
                            is sh.kettu.kit.model.BotGrant.Folder -> cn.sparkon.tutti.ui.bots.BotGrantLevelPill(grant.level)
                            is sh.kettu.kit.model.BotGrant.Computer -> cn.sparkon.tutti.ui.bots.BotGrantLevelPill(grant.level)
                            is sh.kettu.kit.model.BotGrant.McpTool -> cn.sparkon.tutti.ui.bots.BotMiniTag(
                                text = KettuStrings.t("Always allow"),
                                fg = colors.control,
                                bg = colors.controlTint,
                            )
                        }
                    }
                }
                if (grants.size > 4) {
                    Text(
                        text = KettuStrings.tf("+%lld more", (grants.size - 4).toLong()),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
            }
        }
        if (entry.action == BotChangeEntry.Action.DELETE) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle)
                    .kettuSwitchRow(
                        checked = keepSessions,
                        onCheckedChange = { keepSessions = it },
                    )
                    .padding(horizontal = 12.dp, vertical = 9.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Text(
                    text = KettuStrings.t("Keep existing sessions"),
                    style = KettuType.facts,
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                KettuSwitch(
                    checked = keepSessions,
                    onCheckedChange = { keepSessions = it },
                    decorative = true,
                )
            }
        }

        val confirmStyle = if (entry.action == BotChangeEntry.Action.DELETE) {
            KettuButtonStyle.Danger
        } else {
            KettuButtonStyle.Primary
        }
        val confirmText = when (entry.action) {
            BotChangeEntry.Action.CREATE -> KettuStrings.t("Create")
            BotChangeEntry.Action.UPDATE -> KettuStrings.t("Apply")
            BotChangeEntry.Action.DELETE -> KettuStrings.t("Delete")
            BotChangeEntry.Action.ROLE_EDIT -> KettuStrings.t("Apply")
        }
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Cancel"),
                onClick = { onAnswer("decline", emptyMap()) },
                style = KettuButtonStyle.Subtle,
                icon = KettuIcon.Close,
                modifier = Modifier.weight(1f),
                compact = compact,
            )
            if (entry.action == BotChangeEntry.Action.CREATE && onEditFirst != null) {
                KettuButton(
                    text = KettuStrings.t("Edit first"),
                    onClick = {
                        onEditFirst(
                            cn.sparkon.tutti.ui.bots.NewBotPrefill(
                                name = fields.name,
                                handle = fields.handle,
                                description = fields.description,
                                avatar = fields.avatar,
                                agentId = fields.agentId,
                                model = fields.model,
                                effort = fields.effort,
                                roleMarkdown = fields.roleMarkdown.orEmpty(),
                                grants = grants,
                                changeRequestId = entry.id,
                                changeSessionId = sessionId,
                            ),
                        )
                    },
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.Edit,
                    modifier = Modifier.weight(1.1f),
                    compact = compact,
                )
            }
            KettuButton(
                text = confirmText,
                onClick = {
                    val payload = if (entry.action == BotChangeEntry.Action.DELETE) {
                        mapOf("keepSessions" to keepSessions)
                    } else {
                        emptyMap()
                    }
                    onAnswer("confirm", payload)
                },
                style = confirmStyle,
                icon = KettuIcon.Check,
                modifier = Modifier.weight(1.3f),
                compact = compact,
            )
        }
    }
}

/** Compact dock guidance for a blocking inline GenUI card living in the conversation thread. */
@Composable
private fun GenUiRequestBody(
    request: ThreadRequest.GenUi,
    onAnswer: (String, Map<String, Any?>) -> Unit,
    onJumpToEntry: ((String) -> Unit)?,
    onOpenSession: (() -> Unit)?,
) {
    val colors = Palette.colors
    Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
        Text(
            text = request.entry.spec?.subtitle?.takeIf { it.isNotBlank() }
                ?: KettuStrings.t("Complete or dismiss the interactive card in the thread above."),
            style = KettuType.facts,
            color = colors.ink2,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
        )
        AnswerRow {
            KettuButton(
                text = KettuStrings.t("Dismiss"),
                style = KettuButtonStyle.Ghost,
                compact = true,
                onClick = { onAnswer("dismiss", emptyMap()) },
            )
            if (onJumpToEntry != null) {
                KettuButton(
                    text = KettuStrings.t("Jump to card"),
                    icon = KettuIcon.ArrowUp,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    onClick = { onJumpToEntry(request.entry.id) },
                    modifier = Modifier.weight(1f),
                )
            } else if (onOpenSession != null) {
                KettuButton(
                    text = KettuStrings.t("Open session"),
                    icon = KettuIcon.External,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    onClick = onOpenSession,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

// ----------------------------------------------------------------------------
// 19. FileAccess: macOS protected-path access card (read-only options + Not now)
// ----------------------------------------------------------------------------

internal fun fileAccessCategoryLabel(category: FileAccessCategory): String = when (category) {
    FileAccessCategory.OTHER_APP -> KettuStrings.t("Other apps’ data")
    FileAccessCategory.DESKTOP -> KettuStrings.t("Desktop")
    FileAccessCategory.DOCUMENTS -> KettuStrings.t("Documents")
    FileAccessCategory.DOWNLOADS -> KettuStrings.t("Downloads")
    FileAccessCategory.ICLOUD -> KettuStrings.t("iCloud Drive")
    FileAccessCategory.VOLUMES -> KettuStrings.t("External & network volumes")
    FileAccessCategory.MAIL -> KettuStrings.t("Mail")
    FileAccessCategory.MESSAGES -> KettuStrings.t("Messages")
    FileAccessCategory.SAFARI -> KettuStrings.t("Safari")
    FileAccessCategory.PROTECTED -> KettuStrings.t("macOS protected location")
}

internal fun fileAccessCardTitle(entry: FileAccessEntry, agentName: String?): String {
    val agent = agentName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("The agent")
    return when {
        entry.hasDirectory -> if (entry.access == FileAccessMode.WRITE) {
            KettuStrings.tf("%@ needs to edit a folder macOS protects", agent)
        } else {
            KettuStrings.tf("%@ needs to read a folder macOS protects", agent)
        }
        entry.paths.size > 1 -> if (entry.access == FileAccessMode.WRITE) {
            KettuStrings.tf("%@ needs to edit files macOS protects", agent)
        } else {
            KettuStrings.tf("%@ needs to read files macOS protects", agent)
        }
        else -> if (entry.access == FileAccessMode.WRITE) {
            KettuStrings.tf("%@ needs to edit a file macOS protects", agent)
        } else {
            KettuStrings.tf("%@ needs to read a file macOS protects", agent)
        }
    }
}

@Composable
internal fun FileAccessFileRow(
    rawPath: String,
    homeDir: String,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val info = remember(rawPath, homeDir) { describeFileAccessPath(rawPath, homeDir) }
    val categoryLabel = fileAccessCategoryLabel(info.category)
    val locationHead = if (!info.appName.isNullOrBlank()) {
        KettuStrings.tf("%@’s data", info.appName!!)
    } else {
        categoryLabel
    }
    val subtitle = remember(locationHead, info.crumbs) {
        if (info.crumbs.isEmpty()) locationHead
        else "$locationHead · ${info.crumbs.joinToString(" › ")}"
    }
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .border(0.5.dp, colors.lineSubtle, RoundedCornerShape(10.dp))
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        KettuIconView(
            icon = if (info.isDirectory) KettuIcon.Folder else KettuIcon.File,
            size = 17.dp,
            tint = colors.ink2,
        )
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
            Text(
                text = info.name,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = subtitle,
                style = KettuType.tag,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(999.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(999.dp))
                .padding(horizontal = 7.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            KettuIconView(icon = KettuIcon.Lock, size = 10.dp, tint = colors.ink3)
            Text(
                text = categoryLabel,
                style = KettuType.tag.copy(fontSize = 11.sp),
                color = colors.ink2,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
    }
}

@Composable
internal fun FileAccessRequestBody(
    entry: FileAccessEntry,
    compact: Boolean,
    hostName: String?,
    agentName: String? = null,
    onDecline: () -> Unit,
) {
    val colors = Palette.colors
    val homeDir = remember(entry.paths) { inferFileAccessHomeDir(entry.paths) }
    val visiblePaths = remember(entry.paths) { entry.paths.take(3) }
    val overflow = (entry.paths.size - visiblePaths.size).coerceAtLeast(0)
    val hostLabel = hostName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("this Mac")
    val allowSingleFile = entry.access == FileAccessMode.READ && !entry.hasDirectory

    Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
        if (!agentName.isNullOrBlank()) {
            Text(
                text = fileAccessCardTitle(entry, agentName),
                style = KettuType.rowTitle.copy(fontSize = 15.sp),
                color = colors.ink,
            )
        }
        if (visiblePaths.isNotEmpty()) {
            Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                visiblePaths.forEach { raw ->
                    FileAccessFileRow(rawPath = raw, homeDir = homeDir)
                }
                if (overflow > 0) {
                    Text(
                        text = KettuStrings.tf("and %lld more", overflow),
                        style = KettuType.tag,
                        color = colors.ink3,
                        modifier = Modifier.padding(start = 4.dp),
                    )
                }
            }
        }
        if (!compact) {
            Text(
                text = KettuStrings.tf(
                    "This is macOS privacy, not %@’s permission mode: macOS decides which files Kettu can open.",
                    agentName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("the agent"),
                ),
                style = KettuType.facts,
                color = colors.ink2,
            )
        }
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(10.dp))
                .background(colors.attTint)
                .border(0.5.dp, colors.attRing, RoundedCornerShape(10.dp))
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = KettuIcon.Computer, size = 14.dp, tint = colors.att)
            Text(
                text = KettuStrings.tf("Finish this on %@: macOS asks there.", hostLabel),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
        }
        if (!compact) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                FileAccessOptionSummaryRow(
                    number = "1",
                    title = KettuStrings.t("Turn on Full Disk Access"),
                    badge = KettuStrings.t("Recommended"),
                    summary = KettuStrings.t("Once, in System Settings. Every agent and terminal in Kettu can then open files like this."),
                )
                if (allowSingleFile) {
                    HorizontalDivider(thickness = 0.5.dp, color = colors.line)
                    FileAccessOptionSummaryRow(
                        number = "2",
                        title = KettuStrings.t("Allow only this file"),
                        badge = null,
                        summary = KettuStrings.t("Pick it in Finder. Kettu copies it into this session as a read-only copy."),
                    )
                } else {
                    Text(
                        text = KettuStrings.t("Writing files or reading folders requires Full Disk Access."),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
            }
        }
        KettuButton(
            text = KettuStrings.t("Not now"),
            icon = KettuIcon.Close,
            style = KettuButtonStyle.Subtle,
            compact = compact,
            onClick = onDecline,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

@Composable
private fun FileAccessOptionSummaryRow(
    number: String,
    title: String,
    badge: String?,
    summary: String,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Box(
            modifier = Modifier
                .padding(top = 1.dp)
                .size(18.dp)
                .clip(CircleShape)
                .background(colors.card)
                .border(0.5.dp, colors.line, CircleShape),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = number,
                style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink3,
            )
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                )
                if (badge != null) {
                    KettuTag(
                        text = badge,
                        color = colors.primaryInk,
                        background = colors.primaryBg,
                    )
                }
            }
            Text(
                text = summary,
                style = KettuType.tag,
                color = colors.ink3,
            )
        }
    }
}
