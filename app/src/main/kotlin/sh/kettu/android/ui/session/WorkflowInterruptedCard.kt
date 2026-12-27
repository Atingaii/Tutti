package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.role
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import sh.kettu.kit.client.WorkflowContinueOutcome
import sh.kettu.kit.client.continueInterruptedWorkflow
import sh.kettu.kit.model.BlockedReason
import sh.kettu.kit.model.CircuitBreakerKind
import sh.kettu.kit.model.SessionInterruptedBannerState
import sh.kettu.kit.model.StuckReason
import sh.kettu.kit.model.TaskView
import sh.kettu.kit.model.WorkflowContinueAction
import sh.kettu.kit.model.WorkflowHostCapabilities
import sh.kettu.kit.model.WorkflowInterruptionKind
import sh.kettu.kit.model.WorkflowTaskInterruption

/** Result of invoking the host RPC that continues an interrupted or stopped workflow task. */
internal sealed interface WorkflowContinueResult {
    data class Updated(val view: TaskView) : WorkflowContinueResult
    data class AlreadyContinued(val view: TaskView?) : WorkflowContinueResult
    data class Failed(val message: String) : WorkflowContinueResult
}

/**
 * Executes the host-supported continue action via [continueInterruptedWorkflow], recording
 * unsupported RPC methods on older hosts and treating stale state / retry conflicts neutrally.
 */
internal suspend fun executeWorkflowContinue(
    host: HostModel,
    interruption: WorkflowTaskInterruption,
    hostVersion: String?,
    localeKey: String = "en",
    unsupportedMethods: Set<String> = emptySet(),
    note: String? = null,
    unlimited: Boolean = false,
): WorkflowContinueResult {
    return when (
        val outcome = host.client.continueInterruptedWorkflow(
            interruption = interruption,
            hostVersion = hostVersion,
            localeKey = localeKey,
            unsupportedMethods = unsupportedMethods,
            note = note,
            unlimited = unlimited,
        )
    ) {
        is WorkflowContinueOutcome.Continued -> {
            host.refreshAll()
            WorkflowContinueResult.Updated(outcome.view)
        }
        is WorkflowContinueOutcome.AlreadyContinued -> {
            host.refreshAll()
            WorkflowContinueResult.AlreadyContinued(outcome.view)
        }
        is WorkflowContinueOutcome.MethodUnsupported -> {
            if (outcome.method.isNotEmpty()) {
                host.markTaskMethodUnsupported(outcome.method)
            }
            WorkflowContinueResult.Failed(KettuStrings.t("Kettu on that computer is too old for this."))
        }
        is WorkflowContinueOutcome.Failed -> {
            WorkflowContinueResult.Failed(outcome.message ?: KettuStrings.t("Something went wrong"))
        }
    }
}

private fun workflowInterruptionDetail(interruption: WorkflowTaskInterruption): String? {
    return when (interruption.kind) {
        WorkflowInterruptionKind.STUCK -> {
            val head = when (interruption.stuckReason) {
                StuckReason.SEND_BACK_LIMIT -> KettuStrings.t("Send-back limit reached")
                StuckReason.NO_REPORT -> KettuStrings.t("The agent finished without reporting an outcome")
                StuckReason.NO_PICK -> KettuStrings.t("No agent could be chosen for the next step")
                StuckReason.PICKS_REFUSED -> KettuStrings.t("The chosen agent could not start")
                StuckReason.SESSION_GONE -> KettuStrings.t("The step's session is gone")
                StuckReason.START_FAILED -> KettuStrings.t("Could not start the step")
                StuckReason.MERGE_FAILED -> KettuStrings.t("Could not merge step branches")
                StuckReason.PATHS_OUTSIDE -> KettuStrings.t("The step changed files outside its allowed paths.")
                StuckReason.UNKNOWN, null -> null
            }
            val detail = interruption.detail?.trim()?.takeIf { it.isNotEmpty() }
            when {
                head != null && detail != null -> "$head: $detail"
                head != null -> head
                detail != null -> detail
                else -> null
            }
        }
        WorkflowInterruptionKind.BLOCKED -> when (val r = interruption.blockedReason) {
            is BlockedReason.Limit -> KettuStrings.tf("%@ has reached its plan limit.", r.agentId)
            is BlockedReason.Unusable -> KettuStrings.tf("%@ can't run: %@", r.agentId, r.why)
            BlockedReason.NoAgent -> KettuStrings.t("No available agent for this step.")
            BlockedReason.NoPicker -> KettuStrings.t("No agent is allowed to pick who runs next.")
            is BlockedReason.Picking -> KettuStrings.t("Waiting for the previous step to pick an agent.")
            BlockedReason.Unknown, null -> null
        }
        WorkflowInterruptionKind.END_MERGE -> interruption.detail?.trim()?.takeIf { it.isNotEmpty() }
            ?: KettuStrings.t("The task's branch didn't merge at the end")
        WorkflowInterruptionKind.CIRCUIT_BREAKER -> when (interruption.circuitBreakerNeed?.reason) {
            CircuitBreakerKind.MAX_DURATION -> KettuStrings.t("Paused by global duration limit")
            CircuitBreakerKind.MAX_ROUNDS -> KettuStrings.t("Paused by global round limit")
            CircuitBreakerKind.UNKNOWN, null -> KettuStrings.t("Task paused by circuit breaker")
        }
        WorkflowInterruptionKind.CANCELLED,
        WorkflowInterruptionKind.STOPPED_ROUND,
        -> null
    }
}

private fun workflowContinueButtonLabel(interruption: WorkflowTaskInterruption, busy: Boolean): String {
    if (busy) return KettuStrings.t("Continuing…")
    return when (interruption.continueAction) {
        WorkflowContinueAction.EXTEND_CIRCUIT_BREAKER -> {
            if (interruption.circuitBreakerNeed?.reason == CircuitBreakerKind.MAX_DURATION) {
                KettuStrings.tf("Add %lld minutes and continue", WorkflowHostCapabilities.DEFAULT_EXTEND_DURATION_MINUTES)
            } else {
                KettuStrings.tf("Add %lld rounds and continue", WorkflowHostCapabilities.DEFAULT_EXTEND_ROUNDS)
            }
        }
        else -> KettuStrings.t("Continue")
    }
}

/**
 * Recovery card shown inside an origin or step session (and on a stopped task page) when a
 * workflow task stopped mid-way. Names the step where it stopped and offers host-gated "Continue"
 * and "Open this step’s session" actions.
 *
 * When [onDismiss] is provided (only in a session for a user-stopped `CANCELLED` workflow), a
 * close button lets the user put the card away; stuck/blocked/limit-paused workflows always stay
 * visible without a close button.
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun WorkflowInterruptedCard(
    interruption: WorkflowTaskInterruption,
    currentSessionId: String?,
    isOnline: Boolean,
    busy: Boolean,
    error: String?,
    canOpenStepSession: Boolean,
    showTaskLink: Boolean = true,
    onContinue: () -> Unit,
    onOpenStepSession: () -> Unit,
    onOpenTask: (() -> Unit)? = null,
    onDismiss: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val isCancelled = interruption.kind == WorkflowInterruptionKind.CANCELLED
    val isErrorKind = interruption.kind == WorkflowInterruptionKind.STUCK ||
        interruption.kind == WorkflowInterruptionKind.END_MERGE
    val accentColor = when {
        isErrorKind -> colors.dangerStrong
        isCancelled ||
            interruption.kind == WorkflowInterruptionKind.STOPPED_ROUND ||
            interruption.kind == WorkflowInterruptionKind.CIRCUIT_BREAKER -> colors.warning
        else -> colors.att
    }
    val borderColor = when {
        isErrorKind -> colors.dangerBorder
        isCancelled -> colors.lineStrong
        else -> colors.attRing
    }
    val title = when (interruption.kind) {
        WorkflowInterruptionKind.CANCELLED -> KettuStrings.t("Workflow stopped")
        WorkflowInterruptionKind.CIRCUIT_BREAKER -> KettuStrings.t("Task paused by circuit breaker")
        else -> KettuStrings.t("Workflow interrupted")
    }
    val detail = workflowInterruptionDetail(interruption)
    val canContinue = interruption.continueAction != null && isOnline
    val showStepSessionButton = canOpenStepSession &&
        !interruption.stepSessionId.isNullOrBlank() &&
        interruption.stepSessionId != currentSessionId
    val showOpenTaskButton = showTaskLink && onOpenTask != null && !showStepSessionButton
    val dismissLabel = KettuStrings.t("Dismiss")

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.card,
        border = BorderStroke(1.dp, borderColor),
        shadowElevation = 2.dp,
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
                KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = accentColor)
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (showTaskLink && onOpenTask != null && showStepSessionButton) {
                    Row(
                        modifier = Modifier
                            .clip(RoundedCornerShape(8.dp))
                            .clickable(onClick = onOpenTask)
                            .padding(horizontal = 6.dp, vertical = 3.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Open task"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            maxLines = 1,
                            softWrap = false,
                        )
                        KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.ink3)
                    }
                }
                if (onDismiss != null) {
                    Box(
                        modifier = Modifier
                            .size(28.dp)
                            .clip(CircleShape)
                            .clickable(enabled = !busy, onClick = onDismiss)
                            .semantics {
                                role = Role.Button
                                contentDescription = dismissLabel
                            },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink3)
                    }
                }
            }

            Text(
                text = KettuStrings.tf("Stopped at %@", interruption.stepName),
                style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
            )

            if (!detail.isNullOrBlank()) {
                Text(
                    text = detail,
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink2,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (!error.isNullOrBlank()) {
                Text(
                    text = error,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = colors.dangerStrong,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (canContinue || showStepSessionButton || showOpenTaskButton) {
                FlowRow(
                    modifier = Modifier.fillMaxWidth(),
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    if (canContinue) {
                        KettuButton(
                            text = workflowContinueButtonLabel(interruption, busy),
                            icon = if (busy) null else KettuIcon.Refresh,
                            style = KettuButtonStyle.Primary,
                            compact = true,
                            enabled = !busy,
                            loading = busy,
                            maxLines = Int.MAX_VALUE,
                            onClick = onContinue,
                        )
                    }
                    if (showStepSessionButton) {
                        KettuButton(
                            text = KettuStrings.t("Open this step’s session"),
                            icon = KettuIcon.Chat,
                            style = if (canContinue) KettuButtonStyle.Subtle else KettuButtonStyle.Primary,
                            compact = true,
                            enabled = !busy,
                            maxLines = Int.MAX_VALUE,
                            onClick = onOpenStepSession,
                        )
                    } else if (showOpenTaskButton) {
                        KettuButton(
                            text = KettuStrings.t("Open task"),
                            icon = KettuIcon.Flowchart,
                            style = if (canContinue) KettuButtonStyle.Subtle else KettuButtonStyle.Primary,
                            compact = true,
                            enabled = !busy,
                            maxLines = Int.MAX_VALUE,
                            onClick = { onOpenTask?.invoke() },
                        )
                    }
                }
            }
        }
    }
}

/**
 * Recovery banner for a regular or Bot main session interrupted by a computer restart, update, or
 * unexpected exit (mirrors Desktop `InterruptedRow`).
 */
@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SessionInterruptedCard(
    banner: SessionInterruptedBannerState,
    busy: Boolean,
    error: String?,
    onContinue: () -> Unit,
    onDismiss: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val title = when (banner.interrupted.reason) {
        "update" -> KettuStrings.t("Interrupted by update restart")
        "crash" -> KettuStrings.t("Interrupted when Kettu exited unexpectedly")
        else -> KettuStrings.t("Interrupted by restart")
    }
    val note = when {
        banner.interrupted.waitingBackground == true -> KettuStrings.t("Its loop or timer is paused until you continue")
        banner.interrupted.waitingForUser == true -> KettuStrings.t("It was waiting for your input")
        else -> KettuStrings.t("Review where it left off, then continue")
    }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 6.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
        shadowElevation = 2.dp,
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
                KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.warning)
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }

            Text(
                text = note,
                style = KettuType.facts.copy(fontSize = 13.sp),
                color = colors.ink2,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )

            if (!error.isNullOrBlank()) {
                Text(
                    text = error,
                    style = KettuType.facts.copy(fontSize = 12.5.sp),
                    color = colors.dangerStrong,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            FlowRow(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (banner.canResume) {
                    KettuButton(
                        text = if (busy) KettuStrings.t("Continuing…") else KettuStrings.t("Continue"),
                        icon = if (busy) null else KettuIcon.Refresh,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = !busy,
                        loading = busy,
                        maxLines = Int.MAX_VALUE,
                        onClick = onContinue,
                    )
                }
                KettuButton(
                    text = KettuStrings.t("Dismiss"),
                    style = KettuButtonStyle.Subtle,
                    compact = true,
                    enabled = !busy,
                    maxLines = Int.MAX_VALUE,
                    onClick = onDismiss,
                )
            }
        }
    }
}
