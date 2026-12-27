package cn.sparkon.tutti.ui.tasks

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.BoxWithConstraints
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.WindowInsets
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.ime
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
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
import androidx.compose.ui.platform.LocalConfiguration
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AnnounceItemByItself
import cn.sparkon.tutti.ui.common.AnswerPause
import cn.sparkon.tutti.ui.common.AnswerPauseScope
import cn.sparkon.tutti.ui.common.AnswerableItem
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.dropsPausedTaps
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.common.view
import sh.kettu.kit.client.artifactComments
import sh.kettu.kit.client.comment
import sh.kettu.kit.client.markSent
import sh.kettu.kit.client.reply
import sh.kettu.kit.client.resolve
import sh.kettu.kit.model.AgentStatus
import sh.kettu.kit.model.ArtifactComments
import sh.kettu.kit.model.ArtifactTypeName
import sh.kettu.kit.model.BlockedReason
import sh.kettu.kit.model.CircuitBreakerKind
import sh.kettu.kit.model.CommentAnchor
import sh.kettu.kit.model.CommentThread
import sh.kettu.kit.model.DiffLine
import sh.kettu.kit.model.HandedDocument
import sh.kettu.kit.model.LineDiff
import sh.kettu.kit.model.RoundView
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StepBy
import sh.kettu.kit.model.StuckReason
import sh.kettu.kit.model.TaskNeed
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.UserContent
import sh.kettu.kit.model.WorkflowHostCapabilities
import sh.kettu.kit.model.WorkflowOutcome
import sh.kettu.kit.model.WorkflowStep
import java.text.DateFormat
import java.util.Date

// ============================================================================
// Task Review Dock, Wait Pill, Ended Bar, Version Compare & Comments Sheets
// (1:1 parity with iOS TaskDock.swift / TaskDocumentScreen.swift & g7-flow)
// ============================================================================

internal fun activeTaskNeeds(view: TaskView): List<TaskNeed> =
    if (view.status == TaskStatus.RUNNING) {
        view.needs.filterNot { it is TaskNeed.Unknown }
    } else {
        emptyList()
    }

internal fun taskNextStepAfter(
    view: TaskView,
    round: RoundView,
    localeKey: String,
): String? {
    val step = view.workflow.steps.firstOrNull { it.id == round.stepId } ?: return null
    val outcomeName = round.outcome ?: step.outcomes.firstOrNull()?.name ?: return null
    val outcome = step.outcomes.firstOrNull { it.name == outcomeName } ?: return null
    if (outcome.end != null || outcome.to.isEmpty()) return null
    return outcome.to.joinToString(", ") { view.workflow.stepName(it, localeKey) }
}

internal fun taskNeedKey(need: TaskNeed): String = when (need) {
    is TaskNeed.Review -> "review/${need.stepId}/${need.roundId}"
    is TaskNeed.Person -> "person/${need.stepId}/${need.roundId}"
    is TaskNeed.Asking -> "asking/${need.stepId}/${need.roundId}"
    is TaskNeed.Blocked -> "blocked/${need.stepId}"
    is TaskNeed.Stuck -> "stuck/${need.stepId}/${need.roundId}"
    is TaskNeed.EndMerge -> "merge/${need.stepId}"
    is TaskNeed.CircuitBreaker -> "circuit_breaker/${need.stepId}/${need.reason.rawValue}"
    TaskNeed.Unknown -> "unknown"
}

/**
 * The need the dock shows: the one with [shownKey] while it still waits, otherwise the first one.
 */
internal fun shownTaskNeed(needs: List<TaskNeed>, shownKey: String?): TaskNeed? =
    needs.firstOrNull { taskNeedKey(it) == shownKey } ?: needs.firstOrNull()

/** True when the round under review handed in a document that can be opened. */
internal fun taskReviewHasDocument(need: TaskNeed.Review, rounds: List<RoundView>): Boolean =
    rounds.any { it.id == need.roundId && it.document != null }

internal fun taskAgentName(
    round: RoundView?,
    agents: List<AgentStatus>,
): String {
    val id = round?.by?.agentId ?: return KettuStrings.t("the agent")
    return agents.firstOrNull { it.id == id }?.name ?: id
}

internal fun taskNeedTitle(
    need: TaskNeed,
    view: TaskView,
    agents: List<AgentStatus>,
    localeKey: String,
): String = when (need) {
    is TaskNeed.Review -> KettuStrings.tf(
        "%@ is waiting for your review",
        view.workflow.stepName(need.stepId, localeKey),
    )
    is TaskNeed.Person -> KettuStrings.tf(
        "Your turn: %@",
        view.workflow.stepName(need.stepId, localeKey),
    )
    is TaskNeed.Asking -> {
        val stepName = view.workflow.stepName(need.stepId, localeKey)
        if (!need.question.isNullOrBlank()) {
            KettuStrings.tf("Waiting for you · %@ (step)", stepName)
        } else {
            val round = view.rounds.firstOrNull { it.id == need.roundId }
            KettuStrings.tf(
                "%@ in %@ is asking you",
                taskAgentName(round, agents),
                stepName,
            )
        }
    }
    is TaskNeed.Blocked -> KettuStrings.tf(
        "%@ can't start",
        view.workflow.stepName(need.stepId, localeKey),
    )
    is TaskNeed.Stuck -> KettuStrings.tf(
        "%@ is stuck",
        view.workflow.stepName(need.stepId, localeKey),
    )
    is TaskNeed.EndMerge -> KettuStrings.t("The task's branch didn't merge at the end")
    is TaskNeed.CircuitBreaker -> when (need.reason) {
        CircuitBreakerKind.MAX_ROUNDS -> KettuStrings.t("Paused by global round limit")
        CircuitBreakerKind.MAX_DURATION -> KettuStrings.t("Paused by global duration limit")
        CircuitBreakerKind.UNKNOWN -> KettuStrings.t("Task paused by circuit breaker")
    }
    TaskNeed.Unknown -> ""
}

/**
 * Collapsible floating wait pill at the bottom-right of the Flowchart when a task waits for user
 * input, matching iOS `TaskWaitPill`.
 */
@Composable
internal fun TaskWaitPill(
    title: String,
    onOpen: () -> Unit,
    dotColor: Color? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = CircleShape
    Row(
        modifier = modifier
            .height(38.dp)
            .kettuGlass(shape = shape, style = KettuGlassStyle.Surface)
            .clip(shape)
            .clickable(onClick = onOpen)
            .padding(start = 13.dp, end = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        Box(
            modifier = Modifier
                .size(7.dp)
                .clip(CircleShape)
                .background(dotColor ?: colors.att),
        )
        Text(
            text = title,
            style = KettuType.body.copy(fontSize = 14.5.sp),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f, fill = false),
        )
        KettuIconView(icon = KettuIcon.ChevronUp, size = 13.dp, tint = colors.ink3)
    }
}

/**
 * Bottom iOS-style Review & Action Dock for active [TaskNeed]s on Timeline and Flowchart.
 *
 * Includes a two-line document row (`title` on line 1, `Version N · Compare with version N-1` on
 * line 2), open comment count reminder, sunk note field, and full-width primary/secondary buttons.
 */
@Composable
internal fun TaskReviewDock(
    view: TaskView,
    host: HostModel,
    agents: List<AgentStatus>,
    localeKey: String,
    busy: Boolean,
    shownKey: String?,
    onShownKeyChange: (String) -> Unit,
    pause: AnswerPause = remember(view.id) { AnswerPause() },
    onFold: (() -> Unit)? = null,
    onOpenDocument: (roundId: String) -> Unit,
    onOpenSession: (sessionId: String) -> Unit,
    onOpenRemoteSession: ((hostId: String?, sessionId: String) -> Unit)? = null,
    onPickStep: (stepId: String) -> Unit,
    onReviewRound: (roundId: String, approve: Boolean, note: String) -> Unit,
    onAnswerStep: (roundId: String, outcome: String, note: String) -> Unit,
    onRetryStep: (stepId: String, note: String) -> Unit,
    canExtendCircuitBreaker: Boolean = false,
    onExtendCircuitBreaker: ((addRounds: Int?, addDurationMinutes: Int?, unlimited: Boolean, note: String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val needs = remember(view.status, view.needs) { activeTaskNeeds(view) }
    val need = shownTaskNeed(needs, shownKey) ?: return
    val shownIndex = needs.indexOf(need)
    val needKey = remember(need) { taskNeedKey(need) }
    val density = LocalDensity.current
    val imeBottomPx = WindowInsets.ime.getBottom(density)
    pause.show(
        item = AnswerableItem(id = needKey, group = view.id, mayFollowAnswer = false),
        waiting = needs.map(::taskNeedKey),
        keyboardUp = imeBottomPx > 0,
    )
    pause.settle(moving = pause.whileWriting && imeBottomPx > 0, place = imeBottomPx)
    val pauseView = pause.view()
    AnnounceItemByItself(pauseView, taskNeedTitle(need, view, agents, localeKey))

    // Keep the step on screen by its key, so a list that changes elsewhere never swaps it.
    LaunchedEffect(needKey) { onShownKeyChange(needKey) }

    var note by remember(needKey) { mutableStateOf("") }
    var chosenOutcome by remember(needKey) { mutableStateOf<String?>(null) }
    var openCommentCount by remember(needKey) { mutableStateOf<Int?>(null) }

    val colors = Palette.colors
    val round = remember(need, view.rounds) {
        when (need) {
            is TaskNeed.Review -> view.rounds.firstOrNull { it.id == need.roundId }
            is TaskNeed.Person -> view.rounds.firstOrNull { it.id == need.roundId }
            is TaskNeed.Asking -> view.rounds.firstOrNull { it.id == need.roundId }
            is TaskNeed.Stuck -> view.rounds.firstOrNull { it.id == need.roundId }
            else -> null
        }
    }
    val step = remember(need, view.workflow.steps) {
        need.stepIdOrNull?.let { id -> view.workflow.steps.firstOrNull { it.id == id } }
    }

    // Load open comment count for handed-in review documents so the dock reminds the reviewer
    // that their open comments automatically go back on Send back.
    val reviewDocId = (need as? TaskNeed.Review)?.let { round?.document?.artifactId }
    LaunchedEffect(reviewDocId) {
        if (reviewDocId == null) {
            openCommentCount = null
        } else {
            val threads = runCatching { host.client.artifactComments(reviewDocId) }.getOrNull()
            openCommentCount = threads?.count { !it.isResolved }
        }
    }

    val shape = RoundedCornerShape(24.dp)
    val screenHeightDp = LocalConfiguration.current.screenHeightDp
    val imeBottomDp = with(density) { imeBottomPx.toDp().value }
    val visibleBudgetDp = (screenHeightDp - imeBottomDp - 140f).coerceAtLeast(220f)
    val preferredMaxHeight = minOf(
        cn.sparkon.tutti.ui.requests.resolveRequestDockMaxHeightDp(screenHeightDp),
        visibleBudgetDp,
    ).dp
    val bodyScrollState = rememberScrollState()
    LaunchedEffect(needKey) {
        bodyScrollState.scrollTo(0)
    }

    BoxWithConstraints(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 4.dp),
    ) {
        val resolvedMaxHeight = if (constraints.hasBoundedHeight && maxHeight > 0.dp) {
            minOf(maxHeight, preferredMaxHeight)
        } else {
            preferredMaxHeight
        }
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(max = resolvedMaxHeight),
            shape = shape,
            color = colors.card,
            border = BorderStroke(1.dp, colors.attRing),
            shadowElevation = 4.dp,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                // Header row (tapping folds on Flowchart)
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .then(
                            if (onFold != null) {
                                Modifier
                                    .clip(RoundedCornerShape(8.dp))
                                    .clickable(onClick = onFold)
                            } else {
                                Modifier
                            },
                        ),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    when (need) {
                        is TaskNeed.Review -> Box(
                            modifier = Modifier
                                .padding(horizontal = 3.dp)
                                .size(7.dp)
                                .clip(CircleShape)
                                .background(colors.att),
                        )
                        is TaskNeed.Person -> KettuIconView(icon = KettuIcon.User, size = 17.dp, tint = colors.att)
                        is TaskNeed.Asking -> KettuIconView(icon = KettuIcon.Help, size = 17.dp, tint = colors.att)
                        is TaskNeed.Blocked -> KettuIconView(icon = KettuIcon.Clock, size = 17.dp, tint = colors.att)
                        is TaskNeed.Stuck -> KettuIconView(icon = KettuIcon.AlertCircle, size = 17.dp, tint = colors.dangerStrong)
                        is TaskNeed.EndMerge -> KettuIconView(icon = KettuIcon.Merge, size = 17.dp, tint = colors.dangerStrong)
                        is TaskNeed.CircuitBreaker -> KettuIconView(icon = KettuIcon.AlertCircle, size = 17.dp, tint = colors.warning)
                        TaskNeed.Unknown -> Unit
                    }

                    Text(
                        text = taskNeedTitle(need, view, agents, localeKey),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f),
                    )

                    if (needs.size > 1) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(2.dp),
                        ) {
                            Box(
                                modifier = Modifier
                                    .size(28.dp)
                                    .clip(CircleShape)
                                    .clickable {
                                        onShownKeyChange(taskNeedKey(needs[(shownIndex - 1 + needs.size) % needs.size]))
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.ChevronLeft, size = 13.dp, tint = colors.ink2)
                            }
                            Text(
                                text = "${shownIndex + 1}/${needs.size}",
                                style = KettuType.tag.tabular,
                                color = colors.ink3,
                            )
                            Box(
                                modifier = Modifier
                                    .size(28.dp)
                                    .clip(CircleShape)
                                    .clickable {
                                        onShownKeyChange(taskNeedKey(needs[(shownIndex + 1) % needs.size]))
                                    },
                                contentAlignment = Alignment.Center,
                            ) {
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.ink2)
                            }
                        }
                    } else if (onFold != null) {
                        KettuIconView(icon = KettuIcon.ChevronDown, size = 15.dp, tint = colors.ink3)
                    }
                }

                // Scrollable content body: keeps header and bottom actions pinned even on long prompts,
                // many outcomes, or when the soft keyboard is open.
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .weight(1f, fill = false)
                        .verticalScroll(bodyScrollState),
                    verticalArrangement = Arrangement.spacedBy(10.dp),
                ) {
                    when (need) {
                        is TaskNeed.Review -> {
                            val r = round
                            if (r != null) {
                                val agentName = if (r.by != null) taskAgentName(r, agents) else KettuStrings.t("You")
                                val outcomeName = r.outcome?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Done")
                                val said = r.note?.trim()?.takeIf { it.isNotEmpty() }
                                Text(
                                    text = buildAnnotatedString {
                                        append(agentName)
                                        append(" ")
                                        append(KettuStrings.t("reported"))
                                        append(" ")
                                        withStyle(SpanStyle(fontWeight = FontWeight.Medium, color = colors.ink)) {
                                            append(outcomeName)
                                        }
                                        if (said != null) {
                                            append(": ")
                                            append(said)
                                        } else {
                                            append(".")
                                        }
                                    },
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                    maxLines = 4,
                                    overflow = TextOverflow.Ellipsis,
                                )

                                // Two-line review dock document row (`g7-flow/_dock-review.html` & `TaskDock.swift:287-315`)
                                val doc = r.document
                                if (doc != null) {
                                    ReviewDockDocumentRow(
                                        document = doc,
                                        onClick = { onOpenDocument(r.id) },
                                    )
                                }

                                val commentCount = openCommentCount ?: 0
                                if (commentCount > 0) {
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                                        modifier = Modifier.padding(horizontal = 2.dp),
                                    ) {
                                        KettuIconView(icon = KettuIcon.Message, size = 14.dp, tint = colors.ink3)
                                        Text(
                                            text = if (commentCount == 1) {
                                                KettuStrings.t("Your 1 comment on the document goes back with a send back")
                                            } else {
                                                KettuStrings.tf(
                                                    "Your %lld comments on the document go back with a send back",
                                                    commentCount,
                                                )
                                            },
                                            style = KettuType.tag,
                                            color = colors.ink3,
                                        )
                                    }
                                }

                                TaskDockNoteInput(
                                    value = note,
                                    onValueChange = { note = it },
                                    placeholder = KettuStrings.tf(
                                        "What %@ should change, if you send it back",
                                        agentName,
                                    ),
                                )
                            }
                        }

                        is TaskNeed.Person -> {
                            if (step != null) {
                                val firstLine = step.prompt.trim().lineSequence().firstOrNull()
                                    ?.trimStart('#', ' ')?.trim()
                                    ?.takeIf { it.isNotEmpty() && it != view.workflow.stepName(step.id, localeKey) }
                                if (firstLine != null) {
                                    Text(
                                        text = firstLine,
                                        style = KettuType.facts.copy(fontSize = 14.sp),
                                        color = colors.ink2,
                                    )
                                }
                                val outcomes = step.outcomes.ifEmpty {
                                    listOf(WorkflowOutcome(name = KettuStrings.t("Done")))
                                }
                                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                                    outcomes.forEach { outcome ->
                                        val selected = chosenOutcome == outcome.name
                                        val leadsText = outcomeLeadsText(outcome, view, localeKey)
                                        Row(
                                            modifier = Modifier
                                                .fillMaxWidth()
                                                .clip(RoundedCornerShape(12.dp))
                                                .background(if (selected) colors.primaryBg else colors.subtle)
                                                .border(
                                                    width = if (selected) 1.dp else 0.5.dp,
                                                    color = if (selected) colors.control else colors.line,
                                                    shape = RoundedCornerShape(12.dp),
                                                )
                                                .clickable(enabled = !busy) { chosenOutcome = outcome.name }
                                                .padding(horizontal = 12.dp, vertical = 10.dp),
                                            verticalAlignment = Alignment.CenterVertically,
                                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                                        ) {
                                            Box(
                                                modifier = Modifier
                                                    .size(18.dp)
                                                    .clip(CircleShape)
                                                    .background(if (selected) colors.control else colors.card)
                                                    .border(
                                                        width = if (selected) 0.dp else 1.dp,
                                                        color = colors.lineStrong,
                                                        shape = CircleShape,
                                                    ),
                                                contentAlignment = Alignment.Center,
                                            ) {
                                                if (selected) {
                                                    KettuIconView(icon = KettuIcon.Check, size = 11.dp, tint = colors.onFill)
                                                }
                                            }
                                            Text(
                                                text = outcome.name,
                                                style = KettuType.body.copy(fontSize = 15.sp),
                                                color = colors.ink,
                                                maxLines = 1,
                                                overflow = TextOverflow.Ellipsis,
                                                modifier = Modifier.weight(1f),
                                            )
                                            if (leadsText.isNotEmpty()) {
                                                Text(
                                                    text = leadsText,
                                                    style = KettuType.tag,
                                                    color = colors.ink3,
                                                    maxLines = 1,
                                                    overflow = TextOverflow.Ellipsis,
                                                )
                                            }
                                        }
                                    }
                                }
                                TaskDockNoteInput(
                                    value = note,
                                    onValueChange = { note = it },
                                    placeholder = KettuStrings.t("A note with your answer (optional)"),
                                )
                            }
                        }

                        is TaskNeed.Asking -> {
                            val question = need.question?.takeIf { it.isNotBlank() }
                            if (question != null) {
                                KettuMarkdown(
                                    markdown = question,
                                    modifier = Modifier.fillMaxWidth(),
                                )
                            } else {
                                Text(
                                    text = KettuStrings.t("Its session waits for a permission or an answer."),
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                )
                            }
                        }

                        is TaskNeed.Blocked -> {
                            val detail = when (val r = need.reason) {
                                is BlockedReason.Limit -> {
                                    val name = agents.firstOrNull { it.id == r.agentId }?.name ?: r.agentId
                                    KettuStrings.tf("%@ has reached its plan limit.", name)
                                }
                                is BlockedReason.Unusable -> {
                                    val name = agents.firstOrNull { it.id == r.agentId }?.name ?: r.agentId
                                    KettuStrings.tf("%@ can't run: %@", name, r.why)
                                }
                                BlockedReason.NoAgent -> KettuStrings.t("No available agent for this step.")
                                BlockedReason.NoPicker -> KettuStrings.t("No agent is allowed to pick who runs next.")
                                is BlockedReason.Picking -> KettuStrings.t("Waiting for the previous step to pick an agent.")
                                BlockedReason.Unknown -> KettuStrings.t("This step can't start yet.")
                            }
                            Text(
                                text = detail,
                                style = KettuType.facts.copy(fontSize = 14.sp),
                                color = colors.ink2,
                            )
                            val retries = need.reason is BlockedReason.Unusable || need.reason is BlockedReason.NoAgent
                            if (retries) {
                                TaskDockNoteInput(
                                    value = note,
                                    onValueChange = { note = it },
                                    placeholder = KettuStrings.t("A note for the step's agent (optional)"),
                                )
                            }
                        }

                        is TaskNeed.Stuck -> {
                            val reasonText = when (need.reason) {
                                StuckReason.SEND_BACK_LIMIT -> KettuStrings.t("Reached send-back limit.")
                                StuckReason.NO_REPORT -> KettuStrings.t("Step finished without calling report_step.")
                                StuckReason.NO_PICK -> KettuStrings.t("Step did not pick an agent for the next step.")
                                StuckReason.PICKS_REFUSED -> KettuStrings.t("Picked agents were refused.")
                                StuckReason.SESSION_GONE -> KettuStrings.t("The step's session is gone.")
                                StuckReason.START_FAILED -> KettuStrings.t("Failed to start the step session.")
                                StuckReason.MERGE_FAILED -> KettuStrings.t("Failed to merge branch changes.")
                                StuckReason.PATHS_OUTSIDE -> KettuStrings.t("The step changed files outside its allowed paths.")
                                StuckReason.UNKNOWN -> KettuStrings.t("Step is stuck.")
                            }
                            Text(
                                text = reasonText,
                                style = KettuType.facts.copy(fontSize = 14.sp),
                                color = colors.ink2,
                            )
                            if (!need.detail.isNullOrBlank()) {
                                SelectionContainer {
                                    Text(
                                        text = need.detail!!,
                                        style = KettuType.code.copy(fontSize = 12.sp),
                                        color = colors.dangerStrong,
                                        maxLines = 4,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                }
                            }
                            TaskDockNoteInput(
                                value = note,
                                onValueChange = { note = it },
                                placeholder = KettuStrings.t("A note for the step's agent (optional)"),
                            )
                        }

                        is TaskNeed.EndMerge -> {
                            val msg = need.error?.takeIf { it.isNotBlank() } ?: KettuStrings.tf(
                                "%lld files conflict. Resolve them in the task's worktree, then retry.",
                                need.conflicts.size,
                            )
                            Text(
                                text = msg,
                                style = KettuType.facts.copy(fontSize = 14.sp),
                                color = colors.ink2,
                            )
                            if (need.conflicts.isNotEmpty()) {
                                SelectionContainer {
                                    Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                                        need.conflicts.take(6).forEach { line ->
                                            Text(
                                                text = line,
                                                style = KettuType.code.copy(fontSize = 12.sp),
                                                color = colors.ink2,
                                                maxLines = 2,
                                                overflow = TextOverflow.Ellipsis,
                                            )
                                        }
                                    }
                                }
                            }
                            TaskDockNoteInput(
                                value = note,
                                onValueChange = { note = it },
                                placeholder = KettuStrings.t("A note for the step's agent (optional)"),
                            )
                        }

                        is TaskNeed.CircuitBreaker -> {
                            val stepName = need.stepId.takeIf { it.isNotBlank() }?.let {
                                view.workflow.stepName(it, localeKey)
                            }
                            if (stepName != null) {
                                Text(
                                    text = KettuStrings.tf("Stopped at %@", stepName),
                                    style = KettuType.facts.copy(fontSize = 14.sp),
                                    color = colors.ink2,
                                )
                            }
                            if (canExtendCircuitBreaker && onExtendCircuitBreaker != null) {
                                TaskDockNoteInput(
                                    value = note,
                                    onValueChange = { note = it },
                                    placeholder = KettuStrings.t("A note for the step's agent (optional)"),
                                )
                            }
                        }

                        TaskNeed.Unknown -> Unit
                    }
                }

                // Pinned bottom action bar so Approve / Send back / Retry stay visible and tappable.
                AnswerPauseScope(pauseView) {
                Box(modifier = Modifier.fillMaxWidth().dropsPausedTaps(pause)) {
                when (need) {
                    is TaskNeed.Review -> {
                        val r = round
                        if (r != null) {
                            val nextName = remember(view, r, localeKey) { taskNextStepAfter(view, r, localeKey) }
                            val approveLabel = if (nextName != null) {
                                KettuStrings.tf("Approve, go to %@", nextName)
                            } else {
                                KettuStrings.t("Approve")
                            }
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuButton(
                                    text = approveLabel,
                                    icon = KettuIcon.Check,
                                    style = KettuButtonStyle.Primary,
                                    enabled = !busy,
                                    maxLines = 2,
                                    onClick = { onReviewRound(r.id, true, "") },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Send back"),
                                    icon = KettuIcon.Reply,
                                    style = KettuButtonStyle.Subtle,
                                    enabled = !busy,
                                    onClick = {
                                        val sending = note
                                        note = ""
                                        onReviewRound(r.id, false, sending)
                                    },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                            }
                        }
                    }

                    is TaskNeed.Person -> {
                        if (step != null) {
                            val picked = chosenOutcome
                            KettuButton(
                                text = picked ?: KettuStrings.t("Choose an outcome"),
                                icon = if (picked != null) KettuIcon.Check else null,
                                style = KettuButtonStyle.Primary,
                                enabled = !busy && picked != null,
                                onClick = {
                                    val sel = chosenOutcome ?: return@KettuButton
                                    val sending = note
                                    note = ""
                                    chosenOutcome = null
                                    onAnswerStep(need.roundId, sel, sending)
                                },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 44.dp),
                            )
                        }
                    }

                    is TaskNeed.Asking -> {
                        val hasQuestion = !need.question.isNullOrBlank()
                        KettuButton(
                            text = if (hasQuestion) {
                                KettuStrings.t("Open session to reply")
                            } else {
                                KettuStrings.t("Open session")
                            },
                            icon = if (hasQuestion) KettuIcon.Chat else KettuIcon.External,
                            style = KettuButtonStyle.Primary,
                            enabled = !busy,
                            maxLines = Int.MAX_VALUE,
                            onClick = {
                                if (onOpenRemoteSession != null) {
                                    onOpenRemoteSession(need.hostId, need.sessionId)
                                } else {
                                    onOpenSession(need.sessionId)
                                }
                            },
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 44.dp),
                        )
                    }

                    is TaskNeed.Blocked -> {
                        val retries = need.reason is BlockedReason.Unusable || need.reason is BlockedReason.NoAgent
                        val pinnable = step?.by == StepBy.AGENT && need.reason !is BlockedReason.Picking
                        if (retries || pinnable) {
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                if (retries) {
                                    KettuButton(
                                        text = KettuStrings.t("Retry"),
                                        icon = KettuIcon.Refresh,
                                        style = KettuButtonStyle.Primary,
                                        enabled = !busy,
                                        onClick = {
                                            val sending = note
                                            note = ""
                                            onRetryStep(need.stepId, sending)
                                        },
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 44.dp),
                                    )
                                }
                                if (pinnable) {
                                    KettuButton(
                                        text = if (need.reason is BlockedReason.Limit) {
                                            KettuStrings.t("Pin someone else…")
                                        } else {
                                            KettuStrings.t("Choose who does it")
                                        },
                                        icon = KettuIcon.Pin,
                                        style = if (retries) KettuButtonStyle.Subtle else KettuButtonStyle.Primary,
                                        enabled = !busy,
                                        onClick = { onPickStep(need.stepId) },
                                        modifier = Modifier
                                            .fillMaxWidth()
                                            .heightIn(min = 44.dp),
                                    )
                                }
                            }
                        }
                    }

                    is TaskNeed.Stuck -> {
                        Column(
                            modifier = Modifier.fillMaxWidth(),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuButton(
                                text = KettuStrings.t("Retry"),
                                icon = KettuIcon.Refresh,
                                style = KettuButtonStyle.Primary,
                                enabled = !busy,
                                onClick = {
                                    val sending = note
                                    note = ""
                                    onRetryStep(need.stepId, sending)
                                },
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .heightIn(min = 44.dp),
                            )
                            val sessionId = round?.sessionId
                            if (!sessionId.isNullOrBlank()) {
                                KettuButton(
                                    text = KettuStrings.t("Open session"),
                                    icon = KettuIcon.External,
                                    style = KettuButtonStyle.Subtle,
                                    enabled = !busy,
                                    onClick = { onOpenSession(sessionId) },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                            }
                        }
                    }

                    is TaskNeed.EndMerge -> {
                        KettuButton(
                            text = KettuStrings.t("Retry"),
                            icon = KettuIcon.Refresh,
                            style = KettuButtonStyle.Primary,
                            enabled = !busy,
                            onClick = {
                                val sending = note
                                note = ""
                                onRetryStep(need.stepId, sending)
                            },
                            modifier = Modifier
                                .fillMaxWidth()
                                .heightIn(min = 44.dp),
                        )
                    }

                    is TaskNeed.CircuitBreaker -> {
                        if (canExtendCircuitBreaker && onExtendCircuitBreaker != null) {
                            val extendLabel = if (need.reason == CircuitBreakerKind.MAX_DURATION) {
                                KettuStrings.tf(
                                    "Add %lld minutes and continue",
                                    WorkflowHostCapabilities.DEFAULT_EXTEND_DURATION_MINUTES,
                                )
                            } else {
                                KettuStrings.tf(
                                    "Add %lld rounds and continue",
                                    WorkflowHostCapabilities.DEFAULT_EXTEND_ROUNDS,
                                )
                            }
                            Column(
                                modifier = Modifier.fillMaxWidth(),
                                verticalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuButton(
                                    text = extendLabel,
                                    icon = KettuIcon.Refresh,
                                    style = KettuButtonStyle.Primary,
                                    enabled = !busy,
                                    maxLines = Int.MAX_VALUE,
                                    onClick = {
                                        val sending = note
                                        note = ""
                                        if (need.reason == CircuitBreakerKind.MAX_DURATION) {
                                            onExtendCircuitBreaker(
                                                null,
                                                WorkflowHostCapabilities.DEFAULT_EXTEND_DURATION_MINUTES,
                                                false,
                                                sending,
                                            )
                                        } else {
                                            onExtendCircuitBreaker(
                                                WorkflowHostCapabilities.DEFAULT_EXTEND_ROUNDS,
                                                null,
                                                false,
                                                sending,
                                            )
                                        }
                                    },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                                KettuButton(
                                    text = KettuStrings.t("Remove limit"),
                                    style = KettuButtonStyle.Subtle,
                                    enabled = !busy,
                                    maxLines = Int.MAX_VALUE,
                                    onClick = {
                                        val sending = note
                                        note = ""
                                        onExtendCircuitBreaker(null, null, true, sending)
                                    },
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .heightIn(min = 44.dp),
                                )
                            }
                        }
                    }

                    TaskNeed.Unknown -> Unit
                }
                }
                }
            }
        }
    }
}

/**
 * Two-line document row inside the review dock (`g7-flow/_dock-review.html` & `TaskDock.swift`):
 * Line 1: document title (single line ellipsis)
 * Line 2: `Version N` + (when `version > 1`) ` · ` + blue `Compare with version N-1`.
 */
@Composable
internal fun ReviewDockDocumentRow(
    document: HandedDocument,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    Row(
        modifier = modifier
            .fillMaxWidth()
            .heightIn(min = 50.dp)
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .clickable(onClick = onClick)
            .padding(start = 11.dp, end = 10.dp, top = 9.dp, bottom = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = KettuIcon.Doc, size = 17.dp, tint = colors.iconInk)
        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = document.title.ifBlank { KettuStrings.t("Document") },
                style = KettuType.body.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = buildAnnotatedString {
                    withStyle(SpanStyle(color = colors.ink3)) {
                        append(KettuStrings.tf("Version %lld", document.version))
                    }
                    if (document.version > 1) {
                        withStyle(SpanStyle(color = colors.ink3)) {
                            append(" · ")
                        }
                        withStyle(SpanStyle(color = colors.primaryInk, fontWeight = FontWeight.Medium)) {
                            append(KettuStrings.tf("Compare with version %lld", document.version - 1))
                        }
                    }
                },
                style = KettuType.tag.copy(fontSize = 12.5.sp),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.ink3)
    }
}

@Composable
private fun TaskDockNoteInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 44.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(colors.subtle)
            .padding(horizontal = 13.dp, vertical = 11.dp),
        contentAlignment = Alignment.CenterStart,
    ) {
        if (value.isEmpty()) {
            Text(
                text = placeholder,
                style = KettuType.body.copy(fontSize = 15.sp),
                color = colors.faint,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )
        }
        BasicTextField(
            value = value,
            onValueChange = onValueChange,
            textStyle = KettuType.body.copy(fontSize = 15.sp, color = colors.ink),
            cursorBrush = SolidColor(colors.control),
            minLines = 1,
            maxLines = 5,
            modifier = Modifier.fillMaxWidth(),
        )
    }
}

private fun outcomeLeadsText(
    outcome: WorkflowOutcome,
    view: TaskView,
    localeKey: String,
): String {
    val end = outcome.end
    if (end != null) {
        return when (end) {
            sh.kettu.kit.model.TaskEnd.DROPPED -> "→ ${KettuStrings.t("ends as Not worth doing")}"
            else -> "→ ${KettuStrings.t("ends as Done")}"
        }
    }
    if (outcome.to.isEmpty()) return ""
    return "→ ${outcome.to.joinToString(", ") { view.workflow.stepName(it, localeKey) }}"
}

/**
 * Compact bottom bar shown on Timeline once a task has ended (`TaskEndedBar` in iOS `TaskScreen.swift`).
 */
@Composable
internal fun TaskEndedBar(
    view: TaskView,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val done = view.status == TaskStatus.DONE
    val title = when (view.status) {
        TaskStatus.DONE -> KettuStrings.t("Task done")
        TaskStatus.CANCELLED -> KettuStrings.t("Task cancelled")
        TaskStatus.DROPPED -> KettuStrings.t("Task ended as not worth doing")
        else -> KettuStrings.t("Task ended")
    }
    val shape = RoundedCornerShape(28.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 10.dp, vertical = 4.dp)
            .heightIn(min = 54.dp)
            .kettuGlass(shape = shape, style = KettuGlassStyle.Tray)
            .padding(horizontal = 18.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(
            icon = if (done) KettuIcon.CheckCircle else KettuIcon.StopCircle,
            size = 18.dp,
            tint = if (done) colors.ok else colors.ink3,
        )
        Text(
            text = buildAnnotatedString {
                withStyle(SpanStyle(fontWeight = FontWeight.Medium, color = colors.ink)) {
                    append(title)
                }
                val branch = view.summary.branch?.takeIf { it.isNotBlank() }
                if (branch != null) {
                    append(" · ")
                    withStyle(SpanStyle(color = colors.ink2)) {
                        append(branch)
                    }
                }
            },
            style = KettuType.body.copy(fontSize = 14.5.sp),
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// ============================================================================
// Document Version Compare Sheet (`TaskDocumentCompare` / `g7-flow/compare.html`)
// ============================================================================

@Composable
internal fun TaskDocumentCompareSheet(
    document: HandedDocument,
    previousMarkdown: String?,
    currentMarkdown: String?,
    loading: Boolean,
    error: String?,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    val diff = remember(previousMarkdown, currentMarkdown) {
        if (previousMarkdown != null && currentMarkdown != null) {
            LineDiff.compute(old = previousMarkdown, new = currentMarkdown, context = 2)
        } else {
            null
        }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 300.dp, max = 640.dp)
            .navigationBarsPadding(),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 20.dp, vertical = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Text(
                text = KettuStrings.tf("Version %lld against %lld", document.version, document.version - 1),
                style = KettuType.navTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(CircleShape)
                    .background(colors.subtle)
                    .clickable(onClick = onClose),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)

        when {
            loading -> {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(220.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    DotMatrix(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            error != null -> {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(24.dp),
                    horizontalAlignment = Alignment.CenterHorizontally,
                    verticalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Alert, size = 24.dp, tint = colors.dangerStrong)
                    Text(
                        text = KettuStrings.t("Couldn't compare the versions"),
                        style = KettuType.rowTitle,
                        color = colors.ink,
                    )
                    Text(text = error, style = KettuType.facts, color = colors.ink3)
                }
            }
            diff == null || diff.hunks.isEmpty() -> {
                Text(
                    text = KettuStrings.t("The two versions read the same."),
                    style = KettuType.body,
                    color = colors.ink3,
                    modifier = Modifier.padding(20.dp),
                )
            }
            else -> {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .verticalScroll(rememberScrollState())
                        .padding(vertical = 8.dp),
                ) {
                    diff.hunks.forEachIndexed { idx, hunk ->
                        if (idx > 0) {
                            Text(
                                text = "\u22EF",
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
                            )
                        }
                        for (lineIdx in hunk.range) {
                            val line = diff.lines[lineIdx]
                            val rowBg = when (line.kind) {
                                DiffLine.Kind.ADDED -> colors.diffAdd
                                DiffLine.Kind.REMOVED -> colors.diffDel
                                DiffLine.Kind.CONTEXT -> colors.card
                            }
                            val prefix = when (line.kind) {
                                DiffLine.Kind.ADDED -> "+ "
                                DiffLine.Kind.REMOVED -> "− "
                                DiffLine.Kind.CONTEXT -> "  "
                            }
                            val textColor = when (line.kind) {
                                DiffLine.Kind.REMOVED -> colors.ink2
                                else -> colors.ink
                            }
                            Text(
                                text = prefix + line.text.ifEmpty { " " },
                                style = KettuType.body.copy(
                                    fontSize = 14.sp,
                                    textDecoration = if (line.kind == DiffLine.Kind.REMOVED) {
                                        TextDecoration.LineThrough
                                    } else {
                                        TextDecoration.None
                                    },
                                ),
                                color = textColor,
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .background(rowBg)
                                    .padding(horizontal = 16.dp, vertical = 3.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// Document Comments Sheet (`TaskCommentsSheet` / `g7-flow/comments.html`)
// Hides "Send to" footer when `hideSendFooter == true` (document under review)
// ============================================================================

@Composable
internal fun TaskCommentsModalSheet(
    host: HostModel,
    document: HandedDocument,
    threads: List<CommentThread>,
    hideSendFooter: Boolean,
    targetSessions: List<SessionSummary>,
    agents: List<AgentStatus>,
    onThreadsChanged: (List<CommentThread>) -> Unit,
    onToast: (String) -> Unit,
    onClose: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var draft by remember { mutableStateOf("") }
    var replyDraft by remember { mutableStateOf("") }
    var replyingToId by remember { mutableStateOf<String?>(null) }
    var showResolved by remember { mutableStateOf(false) }
    var selectedSessionId by remember(targetSessions) { mutableStateOf(targetSessions.firstOrNull()?.id) }
    var pickerExpanded by remember { mutableStateOf(false) }
    var busy by remember { mutableStateOf(false) }

    val openThreads = remember(threads) { threads.filter { !it.isResolved } }
    val resolvedThreads = remember(threads) { threads.filter { it.isResolved } }
    val pendingThreads = remember(openThreads) { openThreads.filter { it.isPending } }
    val targetSession = remember(selectedSessionId, targetSessions) {
        targetSessions.firstOrNull { it.id == selectedSessionId } ?: targetSessions.firstOrNull()
    }

    suspend fun refreshComments() {
        runCatching { host.client.artifactComments(document.artifactId) }
            .onSuccess { onThreadsChanged(it) }
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(min = 280.dp, max = 600.dp)
            .navigationBarsPadding(),
    ) {
        // Header
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 20.dp, end = 16.dp, top = 8.dp, bottom = 10.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = KettuStrings.t("Comments"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                if (threads.isNotEmpty()) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = KettuStrings.tf("%lld open", openThreads.size),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                        if (resolvedThreads.isNotEmpty()) {
                            Text(text = "·", style = KettuType.facts, color = colors.ink3)
                            Text(
                                text = if (showResolved) {
                                    KettuStrings.t("Hide resolved")
                                } else {
                                    KettuStrings.tf("Show %lld resolved", resolvedThreads.size)
                                },
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.primaryInk,
                                modifier = Modifier
                                    .clip(RoundedCornerShape(6.dp))
                                    .clickable { showResolved = !showResolved }
                                    .padding(horizontal = 4.dp, vertical = 1.dp),
                            )
                        }
                    }
                }
            }
            Box(
                modifier = Modifier
                    .size(32.dp)
                    .clip(CircleShape)
                    .background(colors.subtle)
                    .clickable(onClick = onClose),
                contentAlignment = Alignment.Center,
            ) {
                KettuIconView(icon = KettuIcon.Close, size = 15.dp, tint = colors.ink2)
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)

        // Scrollable comments list + new comment input
        Column(
            modifier = Modifier
                .weight(1f, fill = false)
                .verticalScroll(rememberScrollState())
                .padding(vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (threads.isEmpty()) {
                Text(
                    text = if (hideSendFooter) {
                        KettuStrings.t(
                            "No comments yet. Comments you leave here go back automatically if you send this step back.",
                        )
                    } else {
                        KettuStrings.t(
                            "No comments yet. Leave one on the page, and send it to an agent when you are ready.",
                        )
                    },
                    style = KettuType.body.copy(fontSize = 14.5.sp),
                    color = colors.ink3,
                    modifier = Modifier.padding(horizontal = 20.dp, vertical = 8.dp),
                )
            }

            val visible = if (showResolved) openThreads + resolvedThreads else openThreads
            visible.forEachIndexed { idx, thread ->
                if (idx > 0) {
                    HorizontalDivider(
                        modifier = Modifier.padding(start = 50.dp),
                        thickness = 0.5.dp,
                        color = colors.line,
                    )
                }
                TaskCommentThreadRow(
                    number = idx + 1,
                    thread = thread,
                    agents = agents,
                    isReplying = replyingToId == thread.id,
                    replyDraft = replyDraft,
                    onReplyDraftChange = { replyDraft = it },
                    onToggleReply = {
                        replyDraft = ""
                        replyingToId = if (replyingToId == thread.id) null else thread.id
                    },
                    onSubmitReply = {
                        val body = replyDraft.trim()
                        if (body.isEmpty() || busy) return@TaskCommentThreadRow
                        busy = true
                        scope.launch {
                            runCatching {
                                host.client.reply(document.artifactId, thread.id, body)
                                replyDraft = ""
                                replyingToId = null
                                refreshComments()
                            }.onFailure { err ->
                                onToast(err.message ?: KettuStrings.t("Something went wrong"))
                            }
                            busy = false
                        }
                    },
                    onToggleResolve = {
                        if (busy) return@TaskCommentThreadRow
                        busy = true
                        scope.launch {
                            runCatching {
                                host.client.resolve(document.artifactId, thread.id, !thread.isResolved)
                                if (!thread.isResolved && replyingToId == thread.id) replyingToId = null
                                refreshComments()
                            }.onFailure { err ->
                                onToast(err.message ?: KettuStrings.t("Something went wrong"))
                            }
                            busy = false
                        }
                    },
                )
            }

            // New comment input
            CommentComposerInput(
                value = draft,
                onValueChange = { draft = it },
                placeholder = KettuStrings.t("Add a comment on this page…"),
                enabled = !busy,
                onSubmit = {
                    val body = draft.trim()
                    if (body.isEmpty() || busy) return@CommentComposerInput
                    busy = true
                    scope.launch {
                        runCatching {
                            host.client.comment(
                                id = document.artifactId,
                                anchor = CommentAnchor.page(
                                    version = document.version,
                                    page = null,
                                    path = ArtifactTypeName.DOCUMENT.entry,
                                ),
                                body = body,
                            )
                            draft = ""
                            refreshComments()
                        }.onFailure { err ->
                            onToast(err.message ?: KettuStrings.t("Something went wrong"))
                        }
                        busy = false
                    }
                },
                modifier = Modifier.padding(horizontal = 16.dp, vertical = 4.dp),
            )
        }

        // Send-to footer: strictly HIDDEN while document is under review (`hideSendFooter == true`)
        if (!hideSendFooter && pendingThreads.isNotEmpty() && targetSession != null) {
            HorizontalDivider(thickness = 0.5.dp, color = colors.line)
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 16.dp, vertical = 10.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Text(
                    text = KettuStrings.tf("Send %lld open comments to", pendingThreads.size),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(modifier = Modifier.weight(1f)) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .height(42.dp)
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.subtle)
                                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                                .clickable(enabled = targetSessions.size > 1) { pickerExpanded = true }
                                .padding(horizontal = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            AgentMark(agentId = targetSession.agentId, size = 16.dp)
                            Text(
                                text = targetSession.title?.takeIf { it.isNotBlank() }
                                    ?: KettuStrings.t("New session"),
                                style = KettuType.body.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            if (targetSessions.size > 1) {
                                KettuIconView(icon = KettuIcon.UpDown, size = 13.dp, tint = colors.faint)
                            }
                        }
                        DropdownMenu(
                            expanded = pickerExpanded,
                            onDismissRequest = { pickerExpanded = false },
                            modifier = Modifier.background(colors.card),
                        ) {
                            targetSessions.forEach { candidate ->
                                DropdownMenuItem(
                                    text = {
                                        Text(
                                            text = candidate.title?.takeIf { it.isNotBlank() }
                                                ?: KettuStrings.t("New session"),
                                            style = KettuType.body,
                                            color = colors.ink,
                                            maxLines = 1,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    },
                                    onClick = {
                                        selectedSessionId = candidate.id
                                        pickerExpanded = false
                                    },
                                )
                            }
                        }
                    }

                    KettuButton(
                        text = KettuStrings.t("Send"),
                        icon = KettuIcon.Send,
                        style = KettuButtonStyle.Primary,
                        enabled = !busy && host.isOnline,
                        onClick = {
                            if (busy) return@KettuButton
                            busy = true
                            scope.launch {
                                runCatching {
                                    val prompt = ArtifactComments.prompt(
                                        artifactId = document.artifactId,
                                        title = document.title,
                                        version = document.version,
                                        threads = pendingThreads,
                                    )
                                    val sentThreadIds = pendingThreads.map { it.id }
                                    suspend fun arrived() {
                                        host.client.markSent(document.artifactId, sentThreadIds, targetSession.id)
                                        refreshComments()
                                    }
                                    host.sendOnce.send(
                                        place = "comments",
                                        to = targetSession.id,
                                        sent = listOf(
                                            ArtifactComments.sent(
                                                document.artifactId,
                                                document.title,
                                                document.version,
                                                pendingThreads,
                                            ),
                                        ),
                                        arrived = { runCatching { arrived() } },
                                    ) { requestId ->
                                        host.client.queue(
                                            targetSession.id,
                                            listOf(UserContent.Text(prompt)),
                                            requestId = requestId,
                                        )
                                    }
                                    arrived()
                                    onToast(KettuStrings.t("Sent to the agent"))
                                }.onFailure { err ->
                                    onToast(host.sendFailureWords(err) ?: KettuStrings.t("Something went wrong"))
                                }
                                busy = false
                            }
                        },
                        modifier = Modifier.height(42.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun TaskCommentThreadRow(
    number: Int,
    thread: CommentThread,
    agents: List<AgentStatus>,
    isReplying: Boolean,
    replyDraft: String,
    onReplyDraftChange: (String) -> Unit,
    onToggleReply: () -> Unit,
    onSubmitReply: () -> Unit,
    onToggleResolve: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (thread.isResolved) 0.6f else 1f)
            .padding(horizontal = 18.dp, vertical = 6.dp),
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .padding(top = 1.dp)
                .size(22.dp)
                .clip(CircleShape)
                .background(if (thread.isResolved) colors.subtle else colors.control),
            contentAlignment = Alignment.Center,
        ) {
            Text(
                text = number.toString(),
                style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.SemiBold),
                color = if (thread.isResolved) colors.ink3 else colors.onFill,
            )
        }

        Column(
            modifier = Modifier.weight(1f),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (thread.anchor.text.isNotBlank()) {
                Text(
                    text = "“${thread.anchor.text.trim()}”",
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            thread.comments.forEachIndexed { cIdx, c ->
                val authorLabel = if (c.byAgent) {
                    agents.firstOrNull { it.id == c.author.person }?.name ?: c.author.person
                } else {
                    KettuStrings.t("You")
                }
                val timeLabel = remember(c.createdAt) {
                    runCatching {
                        DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(c.createdAt.toLong()))
                    }.getOrDefault("")
                }
                Column(
                    modifier = if (cIdx > 0) {
                        Modifier
                            .fillMaxWidth()
                            .padding(start = 8.dp)
                    } else {
                        Modifier.fillMaxWidth()
                    },
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = authorLabel,
                            style = KettuType.tag.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                            color = if (cIdx > 0) colors.ink2 else colors.ink,
                        )
                        if (timeLabel.isNotEmpty()) {
                            Text(
                                text = timeLabel,
                                style = KettuType.tag.tabular,
                                color = colors.ink3,
                            )
                        }
                    }
                    Text(
                        text = c.body,
                        style = KettuType.body.copy(fontSize = 14.5.sp),
                        color = if (cIdx > 0) colors.ink2 else colors.ink,
                    )
                }
            }

            if (thread.sentAt != null && !thread.isResolved) {
                Text(
                    text = KettuStrings.t("Sent to the agent"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }

            Row(horizontalArrangement = Arrangement.spacedBy(12.dp)) {
                if (!thread.isResolved) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable(onClick = onToggleReply)
                            .padding(vertical = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.Reply, size = 13.dp, tint = colors.ink2)
                        Text(text = KettuStrings.t("Reply"), style = KettuType.tag, color = colors.ink2)
                    }
                }
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onToggleResolve)
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(
                        icon = if (thread.isResolved) KettuIcon.Undo else KettuIcon.Check,
                        size = 13.dp,
                        tint = colors.ink2,
                    )
                    Text(
                        text = if (thread.isResolved) KettuStrings.t("Reopen") else KettuStrings.t("Mark resolved"),
                        style = KettuType.tag,
                        color = colors.ink2,
                    )
                }
            }

            if (isReplying) {
                CommentComposerInput(
                    value = replyDraft,
                    onValueChange = onReplyDraftChange,
                    placeholder = KettuStrings.t("Reply…"),
                    enabled = true,
                    onSubmit = onSubmitReply,
                )
            }
        }
    }
}

@Composable
private fun CommentComposerInput(
    value: String,
    onValueChange: (String) -> Unit,
    placeholder: String,
    enabled: Boolean,
    onSubmit: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val ready = enabled && value.isNotBlank()
    Row(
        modifier = modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(12.dp))
            .background(colors.subtle)
            .padding(start = 12.dp, end = 5.dp, top = 5.dp, bottom = 5.dp),
        verticalAlignment = Alignment.Bottom,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Box(
            modifier = Modifier
                .weight(1f)
                .padding(vertical = 6.dp),
        ) {
            if (value.isEmpty()) {
                Text(
                    text = placeholder,
                    style = KettuType.body.copy(fontSize = 14.5.sp),
                    color = colors.faint,
                )
            }
            BasicTextField(
                value = value,
                onValueChange = onValueChange,
                textStyle = KettuType.body.copy(fontSize = 14.5.sp, color = colors.ink),
                cursorBrush = SolidColor(colors.control),
                minLines = 1,
                maxLines = 4,
                modifier = Modifier.fillMaxWidth(),
            )
        }
        Box(
            modifier = Modifier
                .size(30.dp)
                .clip(CircleShape)
                .background(if (ready) colors.primaryBg else colors.subtle)
                .clickable(enabled = ready, onClick = onSubmit),
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.ArrowUp,
                size = 15.dp,
                tint = if (ready) colors.primaryInk else colors.faint,
            )
        }
    }
}
