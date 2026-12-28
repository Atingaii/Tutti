package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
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
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.DeliveryWork
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.work
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.AlertDialog
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.DropdownMenu
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.bottomSafeInsetPadding
import cn.sparkon.tutti.ui.common.filesText
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.requests.PermissionRequestDetails
import cn.sparkon.tutti.ui.requests.buildPermissionRequestPresentation
import cn.sparkon.tutti.ui.requests.localizedPermissionOptionLabel
import cn.sparkon.tutti.ui.requests.visibleRequestText
import sh.kettu.kit.client.answerBotSshAccess
import sh.kettu.kit.model.BotChannelReplyEntry
import sh.kettu.kit.model.BotDelivery
import sh.kettu.kit.model.BotDeliveryAction
import sh.kettu.kit.model.BotDeliveryChoice
import sh.kettu.kit.model.BotDeliveryEntry
import sh.kettu.kit.model.BotDeliveryStepKind
import sh.kettu.kit.model.BotDeliveryStepState
import sh.kettu.kit.model.BotEventEntry
import sh.kettu.kit.model.BotGrantLevel
import sh.kettu.kit.model.BotHostProjectMode
import sh.kettu.kit.model.BotNoticeEntry
import sh.kettu.kit.model.BotReceiptEntry
import sh.kettu.kit.model.BotReceiptJob
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotSessionRef
import sh.kettu.kit.model.BotSshAccessDecision
import sh.kettu.kit.model.BotSshAccessEntry
import sh.kettu.kit.model.BotSshAccessOutcome
import sh.kettu.kit.model.BotSshGrantLevel
import sh.kettu.kit.model.BotTargetAccessDecision
import sh.kettu.kit.model.BotTargetAccessEntry
import sh.kettu.kit.model.BotTargetAccessOutcome
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWorkRequestEntry
import sh.kettu.kit.model.KETTU_ALLOW_BOT_MCP_OPTION_ID
import sh.kettu.kit.model.KETTU_ALLOW_SESSION_OPTION_ID
import sh.kettu.kit.model.PermissionKind
import sh.kettu.kit.model.PermissionResult
import sh.kettu.kit.model.ThreadRequest
import java.util.Locale
import cn.sparkon.tutti.ui.requests.AllowStep
import cn.sparkon.tutti.ui.requests.allowStep

// ============================================================================
// 1. BotReceiptCard (`bot_receipt`)
// ============================================================================

/** Lightweight receipt card listing one or more jobs dispatched by a Bot. */
@Composable
fun BotReceiptCard(
    entry: BotReceiptEntry,
    host: HostModel,
    hostState: HostUiState,
    onOpenWorkSession: (targetHostId: String?, sessionId: String) -> Unit,
    onOpenTask: (botId: String, requestId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (entry.jobs.isEmpty()) return
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.line),
    ) {
        Column(modifier = Modifier.fillMaxWidth()) {
            entry.jobs.forEachIndexed { idx, job ->
                val liveReq = remember(hostState.botRequests, job.requestId) {
                    hostState.botRequests.firstOrNull { it.id == job.requestId }
                }
                BotReceiptJobRow(
                    job = job,
                    liveRequest = liveReq,
                    botId = entry.botId,
                    fallbackHostName = hostState.name,
                    onClick = {
                        val sid = liveReq?.sessionId ?: job.sessionId
                        val thid = liveReq?.targetHostId ?: job.targetHostId
                        if (!sid.isNullOrBlank()) {
                            onOpenWorkSession(thid, sid)
                        } else if (entry.botId.isNotBlank()) {
                            onOpenTask(entry.botId, job.requestId)
                        }
                    },
                )
                if (idx < entry.jobs.lastIndex) {
                    HorizontalDivider(
                        thickness = 0.5.dp,
                        color = colors.lineSubtle,
                        modifier = Modifier.padding(start = 42.dp),
                    )
                }
            }
        }
    }
}

@Composable
private fun BotReceiptJobRow(
    job: BotReceiptJob,
    liveRequest: BotRequest?,
    botId: String,
    fallbackHostName: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val status = liveRequest?.status ?: job.status
    val title = (liveRequest?.title ?: job.title).ifBlank { KettuStrings.t("Bot task") }
    val projectLabel = when {
        job.workspace == true -> KettuStrings.t("Bot space")
        job.projectName.isNotBlank() -> job.projectName
        job.projectPath.isNotBlank() -> BotV2Labels.shortenGrantPath(job.projectPath)
        else -> ""
    }
    val hostLabel = job.targetHostName.ifBlank { fallbackHostName }
    val subtitle = buildList {
        if (projectLabel.isNotBlank()) add(projectLabel)
        if (hostLabel.isNotBlank() && job.targetHostId != null) add(hostLabel)
        val branch = liveRequest?.branch ?: job.branch
        if (!branch.isNullOrBlank()) add(branch)
    }.joinToString(" · ")

    val statusTint = when (status) {
        BotRequestStatus.WaitingUser -> colors.att
        BotRequestStatus.Running -> colors.fox
        BotRequestStatus.Delivered -> colors.success
        BotRequestStatus.Failed, BotRequestStatus.ApprovalTimeout -> colors.dangerStrong
        else -> colors.ink3
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(modifier = Modifier.size(20.dp), contentAlignment = Alignment.Center) {
            when (status) {
                BotRequestStatus.Running -> DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                BotRequestStatus.WaitingUser -> KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.att)
                BotRequestStatus.Delivered -> KettuIconView(icon = KettuIcon.CheckCircle, size = 16.dp, tint = colors.success)
                BotRequestStatus.Failed, BotRequestStatus.ApprovalTimeout -> KettuIconView(icon = KettuIcon.XCircle, size = 16.dp, tint = colors.dangerStrong)
                BotRequestStatus.WaitingHost -> KettuIconView(icon = KettuIcon.WifiOff, size = 15.dp, tint = colors.ink3)
                else -> KettuIconView(icon = KettuIcon.Clock, size = 15.dp, tint = colors.ink3)
            }
        }
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Text(
                text = title,
                style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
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
        job.level?.let { BotGrantLevelPill(it) }
        Text(
            text = BotV2Labels.requestStatusLabel(status),
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = statusTint,
            maxLines = 1,
        )
        if (botId.isNotBlank() || !job.sessionId.isNullOrBlank()) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
        }
    }
}

// ============================================================================
// 2. BotDeliveryCard (`bot_delivery`) + reusable BotDeliveryDetailBlock
// ============================================================================

/** 3-state code delivery card inside Bot chat with interactive delivery actions. */
@Composable
fun BotDeliveryCard(
    entry: BotDeliveryEntry,
    host: HostModel,
    hostState: HostUiState,
    onOpenWorkSession: (targetHostId: String?, sessionId: String) -> Unit,
    onOpenTask: (botId: String, requestId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val liveDelivery = remember(hostState.botRequests, entry.requestId, entry.delivery) {
        hostState.botRequests.firstOrNull { it.id == entry.requestId }?.delivery ?: entry.delivery
    }
    val needsAction = liveDelivery.waits
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(if (needsAction) 1.dp else 0.5.dp, if (needsAction) colors.attRing else colors.line),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clickable {
                        if (!entry.sessionId.isNullOrBlank()) {
                            onOpenWorkSession(entry.targetHostId, entry.sessionId!!)
                        } else if (entry.botId.isNotBlank() && entry.requestId.isNotBlank()) {
                            onOpenTask(entry.botId, entry.requestId)
                        }
                    },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Pr,
                    size = 16.dp,
                    tint = if (needsAction) colors.att else colors.control,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = entry.title.ifBlank { entry.projectName.ifBlank { KettuStrings.t("Code delivery") } },
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val meta = buildList {
                        if (entry.projectName.isNotBlank()) add(entry.projectName)
                        if (!entry.branch.isNullOrBlank()) add(entry.branch!!)
                    }.joinToString(" · ")
                    if (meta.isNotBlank()) {
                        Text(
                            text = meta,
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                BotMiniTag(
                    text = BotV2Labels.deliveryHeadline(liveDelivery),
                    fg = when {
                        needsAction -> colors.att
                        liveDelivery.isPassed -> colors.ink2
                        liveDelivery.triaging == true -> colors.fox
                        liveDelivery.steps.any { it.state == BotDeliveryStepState.FAILED } -> colors.dangerStrong
                        liveDelivery.steps.any { it.state == BotDeliveryStepState.RUNNING } -> colors.fox
                        else -> colors.success
                    },
                    bg = when {
                        needsAction -> colors.attTint
                        liveDelivery.isPassed -> colors.subtle
                        liveDelivery.triaging == true -> colors.controlTint
                        liveDelivery.steps.any { it.state == BotDeliveryStepState.FAILED } -> colors.dangerTint
                        liveDelivery.steps.any { it.state == BotDeliveryStepState.RUNNING } -> colors.controlTint
                        else -> colors.successTint
                    },
                )
            }

            BotDeliveryDetailBlock(
                delivery = liveDelivery,
                work = entry.work(host),
            )
        }
    }
}

/** Shared delivery detail block rendered inside both `BotDeliveryCard` and `BotTaskDetailScreen`. */
@OptIn(ExperimentalLayoutApi::class)
@Composable
fun BotDeliveryDetailBlock(
    delivery: BotDelivery,
    work: DeliveryWork,
    modifier: Modifier = Modifier,
) {
    val host = work.host
    val requestId = work.requestId
    val branch = work.branch
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var busyAction by remember(requestId) { mutableStateOf<BotDeliveryAction?>(null) }
    var actionError by remember(requestId, delivery.reportedAt) { mutableStateOf<String?>(null) }

    fun trigger(action: BotDeliveryAction) {
        if (busyAction != null || requestId.isBlank()) return
        busyAction = action
        actionError = null
        scope.launch {
            val questions = host.app?.worktreeQuestions
            val sent = questions?.answerDelivery(work, action) ?: host.botDeliveryAction(requestId, action)
            sent
                .onSuccess {
                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                }
                .onFailure { err ->
                    actionError = err.message ?: KettuStrings.t("Action failed")
                }
            busyAction = null
        }
    }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        if (delivery.summary.isNotBlank()) {
            Text(
                text = delivery.summary,
                style = KettuType.facts,
                color = colors.ink2,
            )
        }

        // Diff stats + branch/base info
        val hasDiffStats = (delivery.files ?: 0) > 0 || (delivery.added ?: 0) > 0 || (delivery.removed ?: 0) > 0
        if (hasDiffStats || !delivery.base.isNullOrBlank()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (!branch.isNullOrBlank() && !delivery.base.isNullOrBlank()) {
                    BotMiniTag(
                        text = "$branch → ${delivery.base}",
                        fg = colors.ink2,
                        bg = colors.subtle,
                    )
                }
                delivery.files?.takeIf { it > 0 }?.let { f ->
                    BotMiniTag(
                        text = filesText(f),
                        fg = colors.ink2,
                        bg = colors.subtle,
                    )
                }
                delivery.added?.takeIf { it > 0 }?.let { a ->
                    BotMiniTag(text = "+$a", fg = colors.success, bg = colors.successTint)
                }
                delivery.removed?.takeIf { it > 0 }?.let { r ->
                    BotMiniTag(text = "-$r", fg = colors.dangerStrong, bg = colors.dangerTint)
                }
            }
        }

        // Self-checks strip
        if (delivery.checks.isNotEmpty()) {
            FlowRow(
                horizontalArrangement = Arrangement.spacedBy(6.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                delivery.checks.forEach { chk ->
                    val label = if (chk.count != null) "${chk.name} (${chk.count})" else chk.name
                    BotMiniTag(
                        text = if (chk.ok) "✓ $label" else "✕ $label",
                        fg = if (chk.ok) colors.success else colors.dangerStrong,
                        bg = if (chk.ok) colors.successTint else colors.dangerTint,
                    )
                }
            }
        }

        // Delivery pipeline steps
        if (delivery.steps.isNotEmpty()) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                delivery.steps.forEach { step ->
                    Row(
                        modifier = Modifier.fillMaxWidth(),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Box(modifier = Modifier.size(15.dp), contentAlignment = Alignment.Center) {
                            when (step.state) {
                                BotDeliveryStepState.RUNNING -> DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                                BotDeliveryStepState.DONE -> KettuIconView(icon = KettuIcon.CheckCircle, size = 14.dp, tint = colors.success)
                                BotDeliveryStepState.FAILED -> KettuIconView(icon = KettuIcon.XCircle, size = 14.dp, tint = colors.dangerStrong)
                                BotDeliveryStepState.TODO -> KettuIconView(icon = KettuIcon.Circle, size = 13.dp, tint = colors.faint)
                            }
                        }
                        val stepTitle = buildString {
                            append(BotV2Labels.deliveryStepKindLabel(step.kind))
                            if (step.kind == BotDeliveryStepKind.PR && step.pr != null) {
                                append(" #${step.pr}")
                            }
                            if (step.kind == BotDeliveryStepKind.CI && step.passed != null && step.total != null) {
                                append(" (${step.passed}/${step.total})")
                            }
                            if (step.kind == BotDeliveryStepKind.MERGE && !step.into.isNullOrBlank()) {
                                append(" → ${step.into}")
                            }
                        }
                        Text(
                            text = stepTitle,
                            style = KettuType.facts,
                            color = colors.ink,
                            modifier = Modifier.weight(1f),
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        Text(
                            text = BotV2Labels.deliveryStepStateLabel(step.state),
                            style = KettuType.tag,
                            color = when (step.state) {
                                BotDeliveryStepState.DONE -> colors.success
                                BotDeliveryStepState.FAILED -> colors.dangerStrong
                                BotDeliveryStepState.RUNNING -> colors.fox
                                BotDeliveryStepState.TODO -> colors.ink3
                            },
                        )
                    }
                }
            }
        }

        if (!actionError.isNullOrBlank()) {
            Text(text = actionError!!, style = KettuType.tag, color = colors.dangerStrong)
        }

        if (delivery.choice == BotDeliveryChoice.DISCARD) {
            Text(
                text = KettuStrings.t(
                    if (delivery.cleanedAt == null) "Discarded · worktree kept" else "Discarded · worktree cleaned up",
                ),
                style = KettuType.tag,
                color = colors.ink3,
            )
        }

        // Interactive action controls
        val online = host.isOnline
        when {
            delivery.awaitsChoice -> {
                AnswerRow {
                    if (!delivery.hasPr) {
                        KettuButton(
                            text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.PUSH_PR),
                            style = KettuButtonStyle.Primary,
                            compact = true,
                            enabled = online && busyAction == null,
                            modifier = Modifier.mainAnswer().weight(1.2f),
                            onClick = { trigger(BotDeliveryAction.PUSH_PR) },
                        )
                    }
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.MERGE),
                        style = if (delivery.hasPr) KettuButtonStyle.Primary else KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = online && busyAction == null,
                        modifier = if (delivery.hasPr) Modifier.mainAnswer().weight(1.2f) else Modifier.weight(1f),
                        onClick = { trigger(BotDeliveryAction.MERGE) },
                    )
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.DISCARD),
                        style = KettuButtonStyle.Ghost,
                        compact = true,
                        enabled = online && busyAction == null,
                        onClick = { trigger(BotDeliveryAction.DISCARD) },
                    )
                }
            }

            delivery.isUnfinished -> {
                AnswerRow {
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.CONTINUE),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = online && busyAction == null,
                        modifier = Modifier.mainAnswer().weight(1f),
                        onClick = { trigger(BotDeliveryAction.CONTINUE) },
                    )
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.DISCARD),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        enabled = online && busyAction == null,
                        modifier = Modifier.weight(1f),
                        onClick = { trigger(BotDeliveryAction.DISCARD) },
                    )
                }
            }

            delivery.isHeld -> {
                AnswerRow {
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.CONTINUE),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = online && busyAction == null,
                        modifier = Modifier.mainAnswer().weight(1f),
                        onClick = { trigger(BotDeliveryAction.CONTINUE) },
                    )
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.DISCARD),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = online && busyAction == null,
                        modifier = Modifier.weight(1f),
                        onClick = { trigger(BotDeliveryAction.DISCARD) },
                    )
                }
            }

            delivery.canHold -> {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.End,
                ) {
                    KettuButton(
                        text = BotV2Labels.deliveryActionLabel(BotDeliveryAction.HOLD),
                        icon = KettuIcon.Pause,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = online && busyAction == null,
                        onClick = { trigger(BotDeliveryAction.HOLD) },
                    )
                }
            }
        }
    }
}

// ============================================================================
// 3. BotNoticeCard (`bot_notice`)
// ============================================================================

/** Owner-only notice recording an external trigger (channel, webhook, routine) in a Bot's chat. */
@Composable
fun BotNoticeCard(
    entry: BotNoticeEntry,
    hostState: HostUiState,
    onOpenWorkSession: (targetHostId: String?, sessionId: String) -> Unit,
    onOpenTask: (botId: String, requestId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val liveReq = remember(hostState.botRequests, entry.job.requestId) {
        hostState.botRequests.firstOrNull { it.id == entry.job.requestId }
    }
    val status = liveReq?.status ?: entry.job.status
    val sourceLabel = entry.sourceLabel.ifBlank { botSourceShortLabel(entry.sourceKind) }
    val shape = RoundedCornerShape(14.dp)

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(shape)
            .clickable {
                val sid = liveReq?.sessionId ?: entry.job.sessionId
                val thid = liveReq?.targetHostId ?: entry.job.targetHostId
                if (!sid.isNullOrBlank()) {
                    onOpenWorkSession(thid, sid)
                } else if (entry.botId.isNotBlank() && entry.job.requestId.isNotBlank()) {
                    onOpenTask(entry.botId, entry.job.requestId)
                }
            },
        shape = shape,
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.line),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                BotMiniTag(
                    text = sourceLabel,
                    fg = colors.info,
                    bg = colors.infoTint,
                )
                entry.senderLabel?.takeIf { it.isNotBlank() }?.let { sender ->
                    Text(
                        text = sender,
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                Spacer(Modifier.weight(1f))
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Lock, size = 11.dp, tint = colors.ink3)
                    Text(
                        text = KettuStrings.t("Visible only to you"),
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.ink3,
                    )
                }
            }

            if (entry.asked.isNotBlank()) {
                Text(
                    text = entry.asked,
                    style = KettuType.facts,
                    color = colors.ink,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (status == BotRequestStatus.Running) {
                    DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                }
                Text(
                    text = (liveReq?.title ?: entry.job.title).ifBlank { KettuStrings.t("External task") },
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                Text(
                    text = BotV2Labels.requestStatusLabel(status),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = when (status) {
                        BotRequestStatus.WaitingUser -> colors.att
                        BotRequestStatus.Running -> colors.fox
                        BotRequestStatus.Delivered -> colors.success
                        BotRequestStatus.Failed -> colors.dangerStrong
                        else -> colors.ink3
                    },
                )
                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
            }
        }
    }
}

// ============================================================================
// 4. BotEventLine (`bot_event`)
// ============================================================================

/** Inline paused / resumed timeline divider row inside a Bot conversation. */
@Composable
fun BotEventLine(
    entry: BotEventEntry,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val botLabel = entry.botName.ifBlank { KettuStrings.t("Bot") }
    val text = when (entry.event) {
        BotEventEntry.EventKind.PAUSED -> KettuStrings.tf("%@ paused", botLabel)
        BotEventEntry.EventKind.RESUMED -> KettuStrings.tf("%@ resumed", botLabel)
    }
    val icon = when (entry.event) {
        BotEventEntry.EventKind.PAUSED -> KettuIcon.Pause
        BotEventEntry.EventKind.RESUMED -> KettuIcon.Play
    }
    val timeText = BotV2Labels.formatRelativeTime(entry.at.takeIf { it > 0.0 })

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.lineSubtle)
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(5.dp),
        ) {
            KettuIconView(icon = icon, size = 12.dp, tint = colors.ink3)
            Text(
                text = if (timeText.isNotBlank()) "$text · $timeText" else text,
                style = KettuType.tag,
                color = colors.ink3,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
        }
        HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.lineSubtle)
    }
}

// ============================================================================
// 5. BotTargetAccessCard & BotTargetAccessLine (`bot_target_access`)
// ============================================================================

/** In-place resource access approval card or settled receipt line for a project/folder/computer. */
@Composable
fun BotTargetAccessCard(
    entry: BotTargetAccessEntry,
    sessionId: String,
    host: HostModel,
    modifier: Modifier = Modifier,
) {
    val outcome = entry.outcome
    if (outcome != null) {
        BotTargetAccessLine(entry = entry, outcome = outcome, modifier = modifier)
        return
    }

    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var selectedLevel by remember(entry.id) { mutableStateOf(entry.requestedLevel) }
    var levelMenuOpen by remember { mutableStateOf(false) }
    var busy by remember(entry.id) { mutableStateOf(false) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }

    val registerOnly = entry.registerProjectOnly
    val canPromoteProject = entry.requestedFolder == true &&
        entry.hostId == null &&
        !entry.requestedProjectPath.isNullOrBlank() &&
        !registerOnly
    val allowedLevels = remember(entry.requestedLevel) {
        BotGrantLevel.upTo(entry.requestedLevel)
    }
    val targetTitle = entry.requestedProjectName?.takeIf { it.isNotBlank() }
        ?: entry.requestedProjectPath?.let { BotV2Labels.shortenGrantPath(it) }
        ?: entry.hostName.ifBlank { KettuStrings.t("Computer") }
    val scopeIcon = when {
        registerOnly -> KettuIcon.FolderAdd
        entry.requestedFolder == true -> KettuIcon.Folder
        !entry.requestedProjectPath.isNullOrBlank() -> KettuIcon.Branch
        else -> KettuIcon.Computer
    }

    fun submit(decision: BotTargetAccessDecision, registerProject: Boolean = false) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            val paths = entry.requestedProjectPath?.let { listOf(it) }
            val mode = if (paths != null) BotHostProjectMode.SELECTED_PROJECTS else BotHostProjectMode.ALL_PROJECTS
            host.answerBotTargetAccess(
                sessionId = sessionId,
                entryId = entry.id,
                decision = decision,
                projectMode = if (decision != BotTargetAccessDecision.DECLINE) mode else null,
                projectPaths = if (decision != BotTargetAccessDecision.DECLINE) paths else null,
                level = if (decision != BotTargetAccessDecision.DECLINE) selectedLevel else null,
                registerProject = if (decision == BotTargetAccessDecision.ALLOW_PERMANENT && registerProject) true else null,
            ).onSuccess {
                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Action failed")
            }
            busy = false
        }
    }

    val shape = RoundedCornerShape(14.dp)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = scopeIcon, size = 17.dp, tint = colors.att)
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = if (registerOnly) {
                            KettuStrings.tf("Register %@ as project", targetTitle)
                        } else {
                            targetTitle
                        },
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        HostSystemIcon(system = entry.platform, size = 11.dp, tint = colors.ink3)
                        val hostSubtitle = buildList {
                            if (registerOnly) add(KettuStrings.t("Register folder as project"))
                            if (entry.hostName.isNotBlank()) add(entry.hostName)
                            if (!entry.requestedProjectPath.isNullOrBlank()) {
                                add(BotV2Labels.shortenGrantPath(entry.requestedProjectPath!!))
                            }
                        }.joinToString(" · ")
                        Text(
                            text = hostSubtitle.ifBlank { KettuStrings.t("Resource access") },
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Box {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle)
                            .clickable(enabled = !busy && allowedLevels.size > 1) { levelMenuOpen = true }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        Text(
                            text = BotV2Labels.grantLevelLabel(selectedLevel),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = if (selectedLevel == BotGrantLevel.FULL) colors.dangerStrong else colors.ink,
                        )
                        if (allowedLevels.size > 1) {
                            KettuIconView(icon = KettuIcon.ChevronDown, size = 12.dp, tint = colors.ink3)
                        }
                    }
                    DropdownMenu(
                        expanded = levelMenuOpen,
                        onDismissRequest = { levelMenuOpen = false },
                        containerColor = colors.raised,
                    ) {
                        allowedLevels.forEach { lvl ->
                            DropdownMenuItem(
                                text = {
                                    Text(
                                        text = BotV2Labels.grantLevelLabel(lvl),
                                        style = KettuType.facts,
                                        color = if (lvl == BotGrantLevel.FULL) colors.dangerStrong else colors.ink,
                                    )
                                },
                                trailingIcon = if (lvl == selectedLevel) {
                                    { KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control) }
                                } else null,
                                onClick = {
                                    selectedLevel = lvl
                                    levelMenuOpen = false
                                },
                            )
                        }
                    }
                }
            }

            if (entry.reason.isNotBlank()) {
                Text(
                    text = entry.reason,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.tag, color = colors.dangerStrong)
            }

            if (registerOnly) {
                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Decline"),
                        style = KettuButtonStyle.Ghost,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        onClick = { submit(BotTargetAccessDecision.DECLINE) },
                    )
                    KettuButton(
                        text = KettuStrings.t("Add as project & allow"),
                        icon = KettuIcon.FolderAdd,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        modifier = Modifier.weight(1f),
                        onClick = { submit(BotTargetAccessDecision.ALLOW_PERMANENT, registerProject = true) },
                    )
                }
            } else {
                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Decline"),
                        style = KettuButtonStyle.Ghost,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        onClick = { submit(BotTargetAccessDecision.DECLINE) },
                    )
                    KettuButton(
                        text = KettuStrings.t("Allow once"),
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        modifier = Modifier.mainAnswer().weight(1f),
                        onClick = { submit(BotTargetAccessDecision.ALLOW_ONCE) },
                    )
                    KettuButton(
                        text = if (canPromoteProject) KettuStrings.t("Allow folder") else KettuStrings.t("Always allow"),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        modifier = Modifier.weight(1f),
                        onClick = { submit(BotTargetAccessDecision.ALLOW_PERMANENT) },
                    )
                }
                if (canPromoteProject) {
                    KettuButton(
                        text = KettuStrings.t("Add as project & allow"),
                        icon = KettuIcon.FolderAdd,
                        style = KettuButtonStyle.Subtle,
                        maxLines = Int.MAX_VALUE,
                        compact = true,
                        enabled = host.isOnline && !busy,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = { submit(BotTargetAccessDecision.ALLOW_PERMANENT, registerProject = true) },
                    )
                }
            }
        }
    }
}

@Composable
private fun BotTargetAccessLine(
    entry: BotTargetAccessEntry,
    outcome: BotTargetAccessOutcome,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val target = entry.requestedProjectName?.takeIf { it.isNotBlank() }
        ?: entry.hostName.ifBlank { KettuStrings.t("Resource") }
    val (label, tint) = when (outcome) {
        is BotTargetAccessOutcome.Allowed -> {
            val lvl = outcome.level?.let { " · ${BotV2Labels.grantLevelLabel(it)}" }.orEmpty()
            val prefix = when {
                outcome.promotedProject -> KettuStrings.t("Added as project & allowed")
                outcome.permanent -> KettuStrings.t("Always allowed")
                else -> KettuStrings.t("Allowed once")
            }
            "$prefix$lvl" to colors.success
        }
        BotTargetAccessOutcome.Declined -> KettuStrings.t("Declined") to colors.dangerStrong
        BotTargetAccessOutcome.Expired -> KettuStrings.t("Expired") to colors.ink3
        BotTargetAccessOutcome.Ended -> KettuStrings.t("Ended") to colors.ink3
    }
    BotSettledCardLine(
        icon = if (outcome is BotTargetAccessOutcome.Allowed && outcome.promotedProject) KettuIcon.FolderAdd else KettuIcon.FolderOpen,
        title = target,
        status = label,
        statusTint = tint,
        modifier = modifier,
    )
}

// ============================================================================
// 6. BotSshAccessCard & BotSshAccessLine (`bot_ssh_access`)
// ============================================================================

/** In-place Managed SSH server access approval card or settled receipt line. */
@Composable
fun BotSshAccessCard(
    entry: BotSshAccessEntry,
    sessionId: String,
    host: HostModel,
    modifier: Modifier = Modifier,
) {
    val outcome = entry.outcome
    if (outcome != null) {
        BotSshAccessLine(entry = entry, outcome = outcome, modifier = modifier)
        return
    }

    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var selectedLevel by remember(entry.id) { mutableStateOf(entry.level) }
    var busy by remember(entry.id) { mutableStateOf(false) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }

    fun submit(decision: BotSshAccessDecision) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            host.answers.givenHere(entry.id) {
                runCatching {
                    host.client.answerBotSshAccess(
                        sessionId = sessionId,
                        entryId = entry.id,
                        decision = decision,
                        level = if (decision != BotSshAccessDecision.DECLINE) selectedLevel else null,
                    )
                }
            }.onSuccess {
                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Action failed")
            }
            busy = false
        }
    }

    val shape = RoundedCornerShape(14.dp)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, if (entry.production) colors.dangerBorder else colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Server,
                    size = 17.dp,
                    tint = if (entry.production) colors.dangerStrong else colors.att,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = entry.alias.ifBlank { entry.endpoint.ifBlank { KettuStrings.t("SSH server") } },
                            style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        if (entry.production) {
                            BotMiniTag(
                                text = KettuStrings.t("Production"),
                                fg = colors.dangerStrong,
                                bg = colors.dangerTint,
                                border = colors.dangerBorder,
                            )
                        }
                    }
                    if (entry.endpoint.isNotBlank()) {
                        Text(
                            text = entry.endpoint,
                            style = KettuType.tag.copy(fontFamily = KettuMonoFont),
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
            }

            if (entry.reason.isNotBlank()) {
                Text(text = visibleRequestText(entry.reason), style = KettuType.facts, color = colors.ink2)
            }

            if (entry.level == BotSshGrantLevel.EXEC) {
                KettuSegmentedControl(
                    options = listOf(
                        BotSshGrantLevel.READ to BotV2Labels.sshLevelLabel(BotSshGrantLevel.READ),
                        BotSshGrantLevel.EXEC to BotV2Labels.sshLevelLabel(BotSshGrantLevel.EXEC),
                    ),
                    selected = selectedLevel,
                    onSelect = { selectedLevel = it },
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.tag, color = colors.dangerStrong)
            }

            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Decline"),
                    style = KettuButtonStyle.Ghost,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    onClick = { submit(BotSshAccessDecision.DECLINE) },
                )
                KettuButton(
                    text = KettuStrings.t("Allow once"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    modifier = Modifier.mainAnswer().weight(1f),
                    onClick = { submit(BotSshAccessDecision.ALLOW_ONCE) },
                )
                KettuButton(
                    text = KettuStrings.t("Always allow"),
                    style = if (entry.production) KettuButtonStyle.Danger else KettuButtonStyle.Primary,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    modifier = Modifier.weight(1f),
                    onClick = { submit(BotSshAccessDecision.ALLOW_PERMANENT) },
                )
            }
        }
    }
}

@Composable
private fun BotSshAccessLine(
    entry: BotSshAccessEntry,
    outcome: BotSshAccessOutcome,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val target = entry.alias.ifBlank { entry.endpoint.ifBlank { KettuStrings.t("SSH server") } }
    val (label, tint) = when (outcome) {
        is BotSshAccessOutcome.Allowed -> {
            val prefix = if (outcome.permanent) KettuStrings.t("Always allowed") else KettuStrings.t("Allowed once")
            "$prefix · ${BotV2Labels.sshLevelLabel(outcome.level)}" to colors.success
        }
        BotSshAccessOutcome.Declined -> KettuStrings.t("Declined") to colors.dangerStrong
        BotSshAccessOutcome.Expired -> KettuStrings.t("Expired") to colors.ink3
        BotSshAccessOutcome.Ended -> KettuStrings.t("Ended") to colors.ink3
    }
    BotSettledCardLine(
        icon = KettuIcon.Server,
        title = target,
        status = label,
        statusTint = tint,
        modifier = modifier,
    )
}

// ============================================================================
// 7. BotChannelReplyCard & BotChannelReplyLine (`bot_channel_reply`)
// ============================================================================

/** Group channel reply review card with edit modal, or settled receipt line. */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotChannelReplyCard(
    entry: BotChannelReplyEntry,
    host: HostModel,
    modifier: Modifier = Modifier,
) {
    if (entry.state != BotChannelReplyEntry.State.WAITING) {
        BotChannelReplyLine(entry = entry, modifier = modifier)
        return
    }

    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var busy by remember(entry.id) { mutableStateOf(false) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }
    var editingOpen by remember(entry.id) { mutableStateOf(false) }
    var editedBody by remember(entry.id, entry.body) { mutableStateOf(entry.body) }

    fun answer(sendToChannel: Boolean, text: String? = null) {
        if (busy) return
        busy = true
        error = null
        scope.launch {
            host.answerBotChannelReply(
                botId = entry.botId,
                replyId = entry.replyId,
                sendToChannel = sendToChannel,
                text = text,
            ).onSuccess {
                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                editingOpen = false
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Action failed")
            }
            busy = false
        }
    }

    val targetTitle = listOfNotNull(
        entry.channelTitle.takeIf { it.isNotBlank() },
        entry.chatTitle?.takeIf { it.isNotBlank() },
    ).joinToString(" · ").ifBlank { KettuStrings.t("Channel reply") }

    val shape = RoundedCornerShape(14.dp)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Send, size = 15.dp, tint = colors.att)
                Text(
                    text = targetTitle,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                BotMiniTag(
                    text = KettuStrings.t("Review reply"),
                    fg = colors.att,
                    bg = colors.attTint,
                )
            }

            entry.ask?.let { ask ->
                if (ask.text.isNotBlank()) {
                    Text(
                        text = buildString {
                            ask.senderLabel?.takeIf { it.isNotBlank() }?.let { append("$it: ") }
                            append(ask.text)
                        },
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(10.dp),
            ) {
                Text(
                    text = entry.body,
                    style = KettuType.facts,
                    color = colors.ink,
                )
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.tag, color = colors.dangerStrong)
            }

            AnswerRow {
                KettuButton(
                    text = KettuStrings.t("Keep internal"),
                    style = KettuButtonStyle.Ghost,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    onClick = { answer(sendToChannel = false) },
                )
                KettuButton(
                    text = KettuStrings.t("Edit…"),
                    icon = KettuIcon.Edit,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    onClick = {
                        editedBody = entry.body
                        editingOpen = true
                    },
                )
                KettuButton(
                    text = KettuStrings.t("Send"),
                    icon = KettuIcon.Send,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = host.isOnline && !busy,
                    onClick = { answer(sendToChannel = true) },
                )
            }
        }
    }

    if (editingOpen) {
        ModalBottomSheet(
            onDismissRequest = { if (!busy) editingOpen = false },
            sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
            containerColor = colors.card,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .navigationBarsPadding()
                    .padding(horizontal = 16.dp)
                    .padding(bottom = 20.dp),
                verticalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    text = KettuStrings.t("Edit reply before sending"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
                Text(
                    text = targetTitle,
                    style = KettuType.tag,
                    color = colors.ink3,
                )
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(12.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                        .padding(12.dp),
                ) {
                    BasicTextField(
                        value = editedBody,
                        onValueChange = { editedBody = it },
                        textStyle = KettuType.body.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        minLines = 4,
                        maxLines = 12,
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                AnswerRow {
                    KettuButton(
                        text = KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Subtle,
                        enabled = !busy,
                        modifier = Modifier.weight(1f),
                        onClick = { editingOpen = false },
                    )
                    KettuButton(
                        text = KettuStrings.t("Send edited"),
                        icon = KettuIcon.Send,
                        style = KettuButtonStyle.Primary,
                        enabled = host.isOnline && !busy && editedBody.isNotBlank(),
                        modifier = Modifier.weight(1.2f),
                        onClick = { answer(sendToChannel = true, text = editedBody.trim()) },
                    )
                }
            }
        }
    }
}

@Composable
private fun BotChannelReplyLine(
    entry: BotChannelReplyEntry,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val target = entry.chatTitle?.takeIf { it.isNotBlank() }
        ?: entry.channelTitle.ifBlank { KettuStrings.t("Channel reply") }
    val (status, tint) = when (entry.state) {
        BotChannelReplyEntry.State.SENT -> {
            val label = if (entry.edited == true) KettuStrings.t("Sent (edited)") else KettuStrings.t("Sent")
            label to colors.success
        }
        BotChannelReplyEntry.State.KEPT -> KettuStrings.t("Kept internal") to colors.ink3
        BotChannelReplyEntry.State.FAILED -> (entry.error?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Failed")) to colors.dangerStrong
        BotChannelReplyEntry.State.WAITING -> KettuStrings.t("Waiting for review") to colors.att
    }
    BotSettledCardLine(
        icon = KettuIcon.Send,
        title = target,
        status = status,
        statusTint = tint,
        modifier = modifier,
    )
}

// ============================================================================
// 8. BotWorkRequestCard (`bot_work_request`)
// ============================================================================

/** Bot 主对话时间线中展示的工作会话升级审批卡片（提交目标始终为当前 Bot 主对话 sessionId）。 */
@Composable
fun BotWorkRequestCard(
    entry: BotWorkRequestEntry,
    app: AppModel,
    host: HostModel,
    sessionId: String,
    onOpenWorkSession: (targetHostId: String?, sessionId: String) -> Unit,
    onAnswer: ((decision: String, payload: Map<String, Any?>) -> Unit)? = null,
    onFocusPending: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    @Suppress("UNUSED_PARAMETER")
    val ignoredApp = app
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var busy by remember(entry.id) { mutableStateOf(false) }
    var error by remember(entry.id) { mutableStateOf<String?>(null) }

    val title = entry.toolTitle.ifBlank {
        entry.workSessionTitle.ifBlank { KettuStrings.t("Work approval") }
    }

    if (!entry.waits) {
        val (status, tint) = when (val res = entry.permissionResult) {
            is PermissionResult.Answered -> {
                val allowed = res.kind.allows || res.optionId.lowercase(Locale.ROOT).contains("allow")
                val label = when (res.optionId) {
                    KETTU_ALLOW_BOT_MCP_OPTION_ID -> KettuStrings.t("Always allowed for this Bot")
                    KETTU_ALLOW_SESSION_OPTION_ID -> KettuStrings.t("Allowed in this session")
                    else -> if (allowed) KettuStrings.t("Allowed") else KettuStrings.t("Declined")
                }
                label to (if (allowed) colors.success else colors.dangerStrong)
            }
            else -> KettuStrings.t("Ended") to colors.ink3
        }
        BotSettledCardLine(
            icon = KettuIcon.Shield,
            title = title,
            status = status,
            statusTint = tint,
            onClick = if (entry.workSessionId.isNotBlank()) {
                { onOpenWorkSession(entry.workHostId, entry.workSessionId) }
            } else null,
            modifier = modifier,
        )
        return
    }

    val perm = entry.permission ?: return
    val needsComplexInteraction = !perm.questions.isNullOrEmpty() ||
        perm.plan != null ||
        perm.elicitation != null

    fun answerOption(kind: PermissionKind, optionId: String) {
        if (onAnswer != null) {
            error = null
            onAnswer(kind.rawValue, mapOf("optionId" to optionId))
            return
        }
        if (busy || sessionId.isBlank()) return
        busy = true
        error = null
        scope.launch {
            runCatching {
                // 协议规定必须向 Bot 主对话 sessionId 提交，由主机转发给对应工作会话（含跨机）
                host.client.respondToPermission(
                    sessionId = sessionId,
                    requestId = perm.requestId,
                    optionId = optionId,
                )
            }.onSuccess {
                haptic.performHapticFeedback(HapticFeedbackType.Confirm)
            }.onFailure { err ->
                error = err.message ?: KettuStrings.t("Action failed")
            }
            busy = false
        }
    }

    val presentation = remember(entry) { botWorkPermission(entry)?.let(::buildPermissionRequestPresentation) }
    val shape = RoundedCornerShape(14.dp)
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AgentMark(agentId = entry.workAgentId, size = 18.dp)
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = presentation?.let { KettuStrings.t(it.actionTagKey) } ?: title,
                        style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val meta = listOfNotNull(
                        entry.workSessionTitle.takeIf { it.isNotBlank() },
                        entry.workHostName?.takeIf { it.isNotBlank() },
                    ).joinToString(" · ")
                    if (meta.isNotBlank()) {
                        Text(
                            text = meta,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                if (entry.workSessionId.isNotBlank()) {
                    Text(
                        text = KettuStrings.t("Open"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.control,
                        modifier = Modifier
                            .clip(RoundedCornerShape(7.dp))
                            .background(colors.controlTint)
                            .clickable { onOpenWorkSession(entry.workHostId, entry.workSessionId) }
                            .padding(horizontal = 8.dp, vertical = 4.dp),
                    )
                }
            }

            val detail = entry.reason?.takeIf { it.isNotBlank() }
            if (presentation != null) {
                PermissionRequestDetails(presentation = presentation, maxLines = 4)
            } else if (detail != null) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(9.dp))
                        .background(colors.subtle)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                ) {
                    Text(
                        text = detail,
                        style = KettuType.facts,
                        color = colors.ink2,
                        maxLines = 4,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }

            if (!error.isNullOrBlank()) {
                Text(text = error!!, style = KettuType.tag, color = colors.dangerStrong)
            }

            if (needsComplexInteraction) {
                if (onFocusPending != null) {
                    KettuButton(
                        text = KettuStrings.t("Review below"),
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        modifier = Modifier.fillMaxWidth(),
                        onClick = onFocusPending,
                    )
                }
            } else {
                val options = perm.options
                val rejectOpt = options.firstOrNull { it.kind == PermissionKind.REJECT_ONCE }
                    ?: options.firstOrNull { !it.kind.allows }
                // With no text to decide on, the work session's own card is where it can be allowed.
                val opens = presentation != null && allowStep(presentation, inOwnSession = false) == AllowStep.OPEN
                val allowable = if (opens) emptyList() else options
                val allowOnce = allowable.firstOrNull {
                    it.kind == PermissionKind.ALLOW_ONCE
                } ?: allowable.firstOrNull { it != rejectOpt }
                val botMcpOpt = allowable.firstOrNull { it.id == KETTU_ALLOW_BOT_MCP_OPTION_ID }
                val otherAllowAlways = allowable.firstOrNull {
                    it != rejectOpt && it != allowOnce && it != botMcpOpt && it.kind == PermissionKind.ALLOW_ALWAYS
                }
                val inlineAlways = otherAllowAlways ?: botMcpOpt
                val extraBotMcpOpt = if (otherAllowAlways != null) botMcpOpt else null

                Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                    AnswerRow {
                        if (rejectOpt != null) {
                            KettuButton(
                                text = localizedPermissionOptionLabel(rejectOpt),
                                style = KettuButtonStyle.Ghost,
                                compact = true,
                                enabled = host.isOnline && !busy,
                                onClick = { answerOption(rejectOpt.kind, rejectOpt.id) },
                            )
                        }
                        if (inlineAlways != null) {
                            KettuButton(
                                text = localizedPermissionOptionLabel(inlineAlways).ifBlank { KettuStrings.t("Allow always") },
                                icon = if (inlineAlways.id == KETTU_ALLOW_BOT_MCP_OPTION_ID) KettuIcon.Bot else null,
                                style = KettuButtonStyle.Subtle,
                                compact = true,
                                enabled = host.isOnline && !busy,
                                modifier = Modifier.weight(1f),
                                onClick = { answerOption(inlineAlways.kind, inlineAlways.id) },
                            )
                        }
                        if (opens && entry.workSessionId.isNotBlank()) {
                            KettuButton(
                                text = KettuStrings.t("Open session"),
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                modifier = Modifier.weight(1f),
                                onClick = { onOpenWorkSession(entry.workHostId, entry.workSessionId) },
                            )
                        }
                        if (allowOnce != null) {
                            KettuButton(
                                text = localizedPermissionOptionLabel(allowOnce).ifBlank { KettuStrings.t("Allow") },
                                style = KettuButtonStyle.Primary,
                                compact = true,
                                enabled = host.isOnline && !busy,
                                modifier = Modifier.weight(1f),
                                onClick = { answerOption(allowOnce.kind, allowOnce.id) },
                            )
                        }
                    }
                    if (extraBotMcpOpt != null) {
                        KettuButton(
                            text = localizedPermissionOptionLabel(extraBotMcpOpt),
                            maxLines = Int.MAX_VALUE,
                            icon = KettuIcon.Bot,
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = host.isOnline && !busy,
                            modifier = Modifier.fillMaxWidth(),
                            onClick = { answerOption(extraBotMcpOpt.kind, extraBotMcpOpt.id) },
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// Shared quiet settled line helper
// ============================================================================

@Composable
private fun BotSettledCardLine(
    icon: KettuIcon,
    title: String,
    status: String,
    statusTint: androidx.compose.ui.graphics.Color,
    onClick: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(11.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 3.dp)
            .clip(shape)
            .background(colors.subtle)
            .border(0.5.dp, colors.lineSubtle, shape)
            .then(if (onClick != null) Modifier.clickable(onClick = onClick) else Modifier)
            .padding(horizontal = 11.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = icon, size = 14.dp, tint = colors.ink3)
        Text(
            text = title,
            style = KettuType.facts,
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = status,
            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
            color = statusTint,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
        if (onClick != null) {
            KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.faint)
        }
    }
}

// ============================================================================
// 9. BotWorkReadOnlyBar (SessionScreen bottom footer for BOT_WORK sessions)
// ============================================================================

/**
 * Read-only bottom bar shown on `SessionScreen` when viewing a Bot work session (`SessionOrigin.BOT_WORK`).
 * Offers `Stop` (when running), `Tell <Bot>` (opens Bot chat with context quote prefilled),
 * and `Copy as my session` (`bots.copyAsMySession`, replacing legacy detach).
 */
@Composable
fun BotWorkReadOnlyBar(
    sessionId: String,
    sessionTitle: String,
    sourceChatId: String?,
    botRef: BotSessionRef,
    bot: BotView?,
    homeHostId: String,
    homeHost: HostModel?,
    host: HostModel,
    isRunning: Boolean,
    isOnline: Boolean,
    onStop: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onToast: (String) -> Unit,
    modifier: Modifier = Modifier,
    executionLevel: BotGrantLevel? = null,
    applyBottomInsets: Boolean = true,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var showCopyDialog by remember { mutableStateOf(false) }
    var copying by remember { mutableStateOf(false) }

    val botDisplayName = bot?.name ?: botRef.botName ?: KettuStrings.t("Bot")
    val resolvedChatId = sourceChatId?.takeIf { it.isNotBlank() } ?: bot?.defaultChat?.id ?: "main"

    val trayShape = RoundedCornerShape(26.dp)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .then(
                if (applyBottomInsets) {
                    Modifier.bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp)
                } else {
                    Modifier
                },
            )
            .padding(horizontal = 8.dp, vertical = 2.dp)
            .kettuGlass(
                shape = trayShape,
                style = KettuGlassStyle.Tray,
            ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (bot != null) {
                    BotAvatarView(
                        avatar = bot.avatar,
                        name = bot.name,
                        size = 24.dp,
                        botId = bot.id,
                        host = homeHost ?: host,
                        status = if (isRunning) sh.kettu.kit.model.BotStatus.RUNNING else null,
                    )
                } else {
                    KettuIconView(icon = KettuIcon.Bot, size = 18.dp, tint = colors.ink2)
                }
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = if (isRunning) {
                            KettuStrings.tf("%@ is running this session · Watch-only", botDisplayName)
                        } else {
                            KettuStrings.tf("%@ ran this session · Watch-only", botDisplayName)
                        },
                        style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = KettuStrings.t("You can only watch here. Guide the Bot in chat or copy this session to take over."),
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
                if (executionLevel != null) {
                    val isFull = executionLevel == BotGrantLevel.FULL
                    BotMiniTag(
                        text = if (isRunning) {
                            KettuStrings.tf("Runs at %@", BotV2Labels.grantLevelLabel(executionLevel))
                        } else {
                            KettuStrings.tf("Ran at %@", BotV2Labels.grantLevelLabel(executionLevel))
                        },
                        fg = if (isFull) colors.dangerStrong else colors.ink2,
                        bg = if (isFull) colors.dangerTint else colors.subtle,
                        border = if (isFull) colors.dangerBorder else colors.lineSubtle,
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (isRunning && isOnline) {
                    KettuButton(
                        text = KettuStrings.t("Stop"),
                        icon = KettuIcon.Stop,
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        onClick = onStop,
                    )
                }
                KettuButton(
                    text = KettuStrings.tf("Tell %@", botDisplayName),
                    icon = KettuIcon.Chat,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    modifier = Modifier.weight(1f),
                    onClick = {
                        val quote = if (sessionTitle.isNotBlank()) {
                            KettuStrings.tf("About “%@”: ", sessionTitle)
                        } else {
                            null
                        }
                        onNavigate(
                            AppRoute.BotChat(
                                hostId = homeHostId,
                                botId = botRef.botId,
                                chatId = resolvedChatId,
                                draftQuote = quote,
                            ),
                        )
                    },
                )
                KettuButton(
                    text = if (copying) KettuStrings.t("Copying…") else KettuStrings.t("Copy as mine"),
                    icon = KettuIcon.Copy,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = isOnline && !copying,
                    onClick = { showCopyDialog = true },
                )
            }
        }
    }

    if (showCopyDialog) {
        AlertDialog(
            onDismissRequest = { if (!copying) showCopyDialog = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Copy as my session?"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "Creates a regular session you own with the conversation so far. %@ keeps its original record untouched.",
                        botDisplayName,
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(enabled = !copying, onClick = { showCopyDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !copying,
                    onClick = {
                        copying = true
                        scope.launch {
                            host.copyBotWorkAsMySession(sessionId)
                                .onSuccess { res ->
                                    copying = false
                                    showCopyDialog = false
                                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                                    onToast(KettuStrings.t("Copied to your sessions"))
                                    val destHostId = res.hostId ?: host.id
                                    onNavigate(AppRoute.Session(SessionRef(destHostId, res.session.id)))
                                }
                                .onFailure { err ->
                                    copying = false
                                    showCopyDialog = false
                                    onToast(err.message ?: KettuStrings.t("Copy failed"))
                                }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Copy"), color = colors.control)
                }
            },
        )
    }
}

/**
 * `BOT_WORK` 工作会话存在待审批权限/问答/计划/表单请求时的底部停靠引导栏：
 * 主机禁止对工作会话直连调用 `permissions.respond`，因此直接引导跳回 Bot 主对话完成审批，
 * 避免在工作会话页提交报错或陷入互跳死循环。
 */
@Composable
fun BotWorkEscalatedApprovalBar(
    sessionId: String,
    botRef: BotSessionRef,
    bot: BotView?,
    homeHostId: String,
    homeHost: HostModel?,
    canOpenBotMainChat: Boolean,
    host: HostModel,
    pendingTitle: String?,
    pendingCount: Int,
    isRunning: Boolean,
    isOnline: Boolean,
    onStop: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    onToast: (String) -> Unit,
    modifier: Modifier = Modifier,
    applyBottomInsets: Boolean = true,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val haptic = LocalHapticFeedback.current
    var showCopyDialog by remember { mutableStateOf(false) }
    var copying by remember { mutableStateOf(false) }

    val botDisplayName = bot?.name ?: botRef.botName ?: KettuStrings.t("Bot")
    val mainChatId = remember(bot) { resolveBotMainChatId(bot) }

    val trayShape = RoundedCornerShape(26.dp)
    Box(
        modifier = modifier
            .fillMaxWidth()
            .then(
                if (applyBottomInsets) {
                    Modifier.bottomSafeInsetPadding(minBottomWhenNoNavBar = 10.dp)
                } else {
                    Modifier
                },
            )
            .padding(horizontal = 8.dp, vertical = 2.dp)
            .kettuGlass(
                shape = trayShape,
                style = KettuGlassStyle.Tray,
                borderColor = colors.attRing,
                borderWidth = 1.dp,
            ),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AttentionDot(size = 8.dp)
                Text(
                    text = if (pendingCount > 1) {
                        KettuStrings.tf("%lld waiting for approval", pendingCount.toLong())
                    } else {
                        KettuStrings.t("Waiting for approval")
                    },
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.att,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (bot != null) {
                    BotAvatarView(
                        avatar = bot.avatar,
                        name = bot.name,
                        size = 20.dp,
                        botId = bot.id,
                        host = homeHost ?: host,
                        status = null,
                    )
                }
            }

            if (!pendingTitle.isNullOrBlank()) {
                Text(
                    text = pendingTitle,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            Text(
                text = if (canOpenBotMainChat) {
                    KettuStrings.t("Respond to this request in the Bot's chat.")
                } else {
                    KettuStrings.tf("Approve this request on the computer hosting %@.", botDisplayName)
                },
                style = KettuType.facts,
                color = colors.ink2,
            )

            if (canOpenBotMainChat) {
                KettuButton(
                    text = KettuStrings.tf("Handle in %@", botDisplayName),
                    maxLines = Int.MAX_VALUE,
                    icon = KettuIcon.Chat,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    modifier = Modifier.fillMaxWidth(),
                    onClick = {
                        onNavigate(
                            AppRoute.BotChat(
                                hostId = homeHostId,
                                botId = botRef.botId,
                                chatId = mainChatId,
                            ),
                        )
                    },
                )
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                if (isRunning && isOnline) {
                    KettuButton(
                        text = KettuStrings.t("Stop"),
                        icon = KettuIcon.Stop,
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        modifier = Modifier.weight(1f),
                        onClick = onStop,
                    )
                }
                KettuButton(
                    text = if (copying) KettuStrings.t("Copying…") else KettuStrings.t("Copy as mine"),
                    icon = KettuIcon.Copy,
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = isOnline && !copying,
                    modifier = Modifier.weight(1f),
                    onClick = { showCopyDialog = true },
                )
            }
        }
    }

    if (showCopyDialog) {
        AlertDialog(
            onDismissRequest = { if (!copying) showCopyDialog = false },
            containerColor = colors.card,
            title = {
                Text(
                    text = KettuStrings.t("Copy as my session?"),
                    style = KettuType.navTitle,
                    color = colors.ink,
                )
            },
            text = {
                Text(
                    text = KettuStrings.tf(
                        "Creates a regular session you own with the conversation so far. %@ keeps its original record untouched.",
                        botDisplayName,
                    ),
                    style = KettuType.body,
                    color = colors.ink2,
                )
            },
            dismissButton = {
                TextButton(enabled = !copying, onClick = { showCopyDialog = false }) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            },
            confirmButton = {
                TextButton(
                    enabled = !copying,
                    onClick = {
                        copying = true
                        scope.launch {
                            host.copyBotWorkAsMySession(sessionId)
                                .onSuccess { res ->
                                    copying = false
                                    showCopyDialog = false
                                    haptic.performHapticFeedback(HapticFeedbackType.Confirm)
                                    onToast(KettuStrings.t("Copied to your sessions"))
                                    val destHostId = res.hostId ?: host.id
                                    onNavigate(AppRoute.Session(SessionRef(destHostId, res.session.id)))
                                }
                                .onFailure { err ->
                                    copying = false
                                    showCopyDialog = false
                                    onToast(err.message ?: KettuStrings.t("Copy failed"))
                                }
                        }
                    },
                ) {
                    Text(KettuStrings.t("Copy"), color = colors.control)
                }
            },
        )
    }
}
