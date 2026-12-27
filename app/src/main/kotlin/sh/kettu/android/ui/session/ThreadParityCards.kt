package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuMarkdown
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.composer.PlanLimitSingleRing
import cn.sparkon.tutti.ui.composer.planLimitBarName
import cn.sparkon.tutti.ui.requests.FileAccessRequestBody
import sh.kettu.kit.model.CardWindow
import sh.kettu.kit.model.DecisionAnswerKind
import sh.kettu.kit.model.FILE_ACCESS_TOOL
import sh.kettu.kit.model.FileAccessCopiedFile
import sh.kettu.kit.model.FileAccessEntry
import sh.kettu.kit.model.FileAccessMode
import sh.kettu.kit.model.FileAccessOutcome
import sh.kettu.kit.model.FromKettuEvent
import sh.kettu.kit.model.RemoteDelegationEntry
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.ThreadEntry
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.model.describeFileAccessPath
import sh.kettu.kit.model.inferFileAccessHomeDir
import sh.kettu.kit.model.plainText
import sh.kettu.kit.model.waitsForTasks
import java.text.DateFormat
import java.util.Calendar
import java.util.Date

// ============================================================================
// 1. Kettu Resume / Retry / System Divider (`g4-thread/kettu-divider.html`)
// ============================================================================

@Composable
internal fun KettuDividerRow(
    entry: UserEntry,
    modifier: Modifier = Modifier,
) {
    val event = entry.kettuEvent ?: return
    val colors = Palette.colors
    var expanded by remember(entry.id) { mutableStateOf(false) }
    var showFullPrompt by remember(entry.id) { mutableStateOf(false) }

    val promptText = remember(entry.content) { entry.content.plainText().trim() }
    val (icon, title) = when (event) {
        is FromKettuEvent.Resumed -> {
            val prefix = when (event.reason) {
                "update" -> if (!event.version.isNullOrBlank()) {
                    KettuStrings.tf("Kettu updated to %@", event.version!!)
                } else {
                    KettuStrings.t("Kettu restarted for an update")
                }
                "crash" -> KettuStrings.t("Kettu quit unexpectedly")
                else -> KettuStrings.t("Kettu restarted")
            }
            val suffix = when (event.waiting) {
                "background" -> KettuStrings.t("Checking background work, then continuing")
                "user" -> KettuStrings.t("Checking what still needs you, then continuing")
                else -> KettuStrings.t("Continuing where it stopped")
            }
            KettuIcon.Rotate to "$prefix · $suffix"
        }
        is FromKettuEvent.Retried ->
            KettuIcon.Refresh to "${KettuStrings.t("Retrying")} · ${KettuStrings.t("Continuing where it stopped")}"
        is FromKettuEvent.FileAccessReopened ->
            KettuIcon.FolderOpen to KettuStrings.t("Kettu reopened with Full Disk Access · continuing the task")
        is FromKettuEvent.FileAccessAllowed -> {
            val label = event.label?.takeIf { it.isNotBlank() }
            KettuIcon.Check to if (label != null) {
                KettuStrings.tf("Allowed reading %@, continue the task", label)
            } else {
                KettuStrings.t("File access allowed · Continuing")
            }
        }
        is FromKettuEvent.WorkAsks -> KettuIcon.Check to KettuStrings.t("Sent your answer to the agent")
        is FromKettuEvent.DecisionAnswer -> KettuIcon.Shapes to KettuStrings.t("Sent your decision to the agent")
        is FromKettuEvent.DecisionUndo -> KettuIcon.Undo to KettuStrings.t("Undid decision · Continuing")
        is FromKettuEvent.InboxAnswer -> KettuIcon.Inbox to KettuStrings.t("Replied from inbox")
        is FromKettuEvent.Other -> KettuIcon.Info to KettuStrings.t("Kettu continued the session")
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 10.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.line)
            Row(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.subtle)
                    .border(0.5.dp, colors.line, CircleShape)
                    .clickable(enabled = promptText.isNotEmpty()) { expanded = !expanded }
                    .padding(horizontal = 10.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(icon = icon, size = 12.dp, tint = colors.ink3)
                Text(
                    text = title,
                    style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (promptText.isNotEmpty()) {
                    KettuIconView(
                        icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                        size = 11.dp,
                        tint = colors.faint,
                    )
                }
            }
            HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.line)
        }

        if (expanded && promptText.isNotEmpty()) {
            val isLong = promptText.length > 360
            val shown = if (showFullPrompt || !isLong) promptText else promptText.take(360) + "…"
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.card)
                    .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = KettuStrings.t("Sent to the agent"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink3,
                )
                SelectionContainer {
                    Text(
                        text = shown,
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
                if (isLong) {
                    Text(
                        text = if (showFullPrompt) KettuStrings.t("Show less") else KettuStrings.t("Show all it was given"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.control,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable { showFullPrompt = !showFullPrompt }
                            .padding(vertical = 2.dp),
                    )
                }
            }
        }
    }
}

/**
 * Quiet left-aligned event line for non-divider `FromKettuEvent` items (e.g., `work_asks`,
 * `resumed` with `cut`/`background`/`released`, `decision_answer`, `decision_undo`, `inbox_answer`).
 */
@Composable
internal fun KettuEventLine(
    entry: UserEntry,
    onOpenSession: ((String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val event = entry.kettuEvent ?: return
    val colors = Palette.colors
    var expanded by remember(entry.id) { mutableStateOf(false) }
    val promptText = remember(entry.content) { entry.content.plainText().trim() }

    val triple: Triple<KettuIcon, String, String?> = when (event) {
        is FromKettuEvent.WorkAsks -> {
            val label = event.label.takeIf { it.isNotBlank() }
            val actionText = when (event.ask) {
                "question" -> if (label != null) KettuStrings.tf("asks: %@", label) else KettuStrings.t("has a question")
                "plan" -> KettuStrings.t("sent its plan for review")
                "elicitation" -> if (label != null) KettuStrings.tf("waits for an answer: %@", label) else KettuStrings.t("waits for an answer")
                else -> if (label != null) KettuStrings.tf("asks to approve: %@", label) else KettuStrings.t("asks for approval")
            }
            val head = entry.from?.title?.takeIf { it.isNotBlank() }?.let { "$it · $actionText" } ?: actionText
            Triple(KettuIcon.Bell, head, entry.from?.sessionId?.takeIf { it.isNotBlank() })
        }
        is FromKettuEvent.Resumed -> {
            val line = when (event.reason) {
                "background" -> KettuStrings.t("The computer was cut off while background work ran; Kettu asked this work to check it and continue")
                "released" -> KettuStrings.t("Started again; Kettu asked this work to continue from where it stopped")
                else -> KettuStrings.t("The computer was cut off; Kettu asked this work to continue from where it stopped")
            }
            Triple(KettuIcon.Rotate, line, null)
        }
        is FromKettuEvent.DecisionAnswer -> {
            val label = event.optionLabel?.takeIf { it.isNotBlank() }
            val note = event.note?.takeIf { it.isNotBlank() }
            val line = when (event.answer) {
                DecisionAnswerKind.REVISE -> if (note != null) KettuStrings.tf("Asked for another version: %@", note) else KettuStrings.t("Asked for another version")
                DecisionAnswerKind.NONE -> if (note != null) KettuStrings.tf("None picked: %@", note) else KettuStrings.t("None picked")
                DecisionAnswerKind.PICK -> when {
                    label != null && note != null -> KettuStrings.tf("You picked %@ — %@", label, note)
                    label != null -> KettuStrings.tf("You picked %@", label)
                    else -> KettuStrings.t("Sent your decision to the agent")
                }
            }
            Triple(KettuIcon.Shapes, line, null)
        }
        is FromKettuEvent.DecisionUndo ->
            Triple(KettuIcon.Undo, KettuStrings.t("Undid the last choice"), null)
        is FromKettuEvent.InboxAnswer -> {
            val label = event.label?.takeIf { it.isNotBlank() }
            val note = event.note?.takeIf { it.isNotBlank() }
            val line = when {
                label != null && note != null -> KettuStrings.tf("Replied from inbox: %@ — %@", label, note)
                label != null -> KettuStrings.tf("Replied from inbox: %@", label)
                note != null -> KettuStrings.tf("Replied from inbox: %@", note)
                else -> KettuStrings.t("Replied from inbox")
            }
            Triple(KettuIcon.Inbox, line, null)
        }
        is FromKettuEvent.FileAccessReopened ->
            Triple(KettuIcon.FolderOpen, KettuStrings.t("Kettu reopened with Full Disk Access · continuing the task"), null)
        is FromKettuEvent.FileAccessAllowed -> {
            val label = event.label.takeIf { it.isNotBlank() }
            Triple(
                KettuIcon.Check,
                if (label != null) KettuStrings.tf("Allowed reading %@, continue the task", label)
                else KettuStrings.t("File access allowed · Continuing"),
                null,
            )
        }
        is FromKettuEvent.Retried ->
            Triple(KettuIcon.Refresh, KettuStrings.t("Retrying · Continuing where it stopped"), null)
        is FromKettuEvent.Other ->
            Triple(KettuIcon.Info, KettuStrings.t("Kettu continued the session"), null)
    }
    val (icon, text, openTargetSessionId) = triple

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(8.dp))
                .clickable(enabled = openTargetSessionId != null && onOpenSession != null || promptText.isNotEmpty()) {
                    if (openTargetSessionId != null && onOpenSession != null) {
                        onOpenSession(openTargetSessionId)
                    } else if (promptText.isNotEmpty()) {
                        expanded = !expanded
                    }
                }
                .padding(vertical = 2.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            KettuIconView(icon = icon, size = 13.dp, tint = colors.threadFaint)
            Text(
                text = text,
                style = KettuType.body.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
                color = colors.threadMuted,
                modifier = Modifier.weight(1f),
            )
            if (openTargetSessionId != null && onOpenSession != null) {
                KettuIconView(icon = KettuIcon.External, size = 12.dp, tint = colors.control)
            } else if (promptText.isNotEmpty()) {
                KettuIconView(
                    icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                    size = 11.dp,
                    tint = colors.threadFaint,
                )
            }
        }
        if (expanded && promptText.isNotEmpty()) {
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 10.dp, vertical = 8.dp),
            ) {
                SelectionContainer {
                    Text(
                        text = promptText,
                        style = KettuType.facts,
                        color = colors.ink2,
                    )
                }
            }
        }
    }
}

// ============================================================================
// 5. Remote Cross-Host Delegation Entry (`remote_delegation`)
// ============================================================================

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun RemoteDelegationRow(
    entry: RemoteDelegationEntry,
    app: AppModel,
    currentHost: HostModel,
    allEntries: List<ThreadEntry>,
    onOpenSession: (hostId: String, sessionId: String) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val targetHost: HostModel? = remember(entry.targetHostId, currentHost.id) {
        if (entry.targetHostId.isNullOrBlank()) currentHost else app.hostById(entry.targetHostId!!)
    }
    val targetHostState = targetHost?.state?.collectAsState()?.value
    val targetSession = remember(targetHostState?.sessions, entry.targetSessionId) {
        targetHostState?.sessions?.firstOrNull { it.id == entry.targetSessionId }
    }
    val settledReport = remember(allEntries, entry.phase, entry.delegationId) {
        if (entry.phase != "started") null
        else allEntries.asReversed().firstNotNullOfOrNull { candidate ->
            (candidate as? ThreadEntry.RemoteDelegation)?.entry?.takeIf {
                it.phase == "report" && it.delegationId == entry.delegationId
            }
        }
    }

    val title = targetSession?.title?.takeIf { it.isNotBlank() } ?: entry.targetTitle.ifBlank { entry.targetSessionId.take(8) }
    val hostName = targetHostState?.name?.takeIf { it.isNotBlank() } ?: entry.targetHostName
    val hostPlatform = targetHostState?.platform?.takeIf { it.isNotBlank() } ?: entry.targetHostPlatform
    val hostOffline = entry.targetHostId != null && (targetHostState == null || targetHostState.linkVisual != HostLinkVisual.Online)
    val resolvedHostId = targetHost?.id ?: entry.targetHostId ?: currentHost.id
    val canOpen = targetHost != null && (targetSession != null || !entry.targetProjectPath.isNullOrBlank())

    if (entry.phase == "started") {
        val reportedOutcome = settledReport?.outcome
        val waiting = reportedOutcome == null && targetSession?.attention == SessionAttention.PERMISSION
        val failed = reportedOutcome == "failed" ||
            targetSession?.attention == SessionAttention.ERROR ||
            targetSession?.status == SessionStatus.FAILED ||
            targetSession?.status == SessionStatus.AUTH_REQUIRED
        val stopped = reportedOutcome == "stopped"
        val background = targetSession?.takeIf { reportedOutcome == null && !failed && it.waitsForTasks }
        val running = reportedOutcome == null && !failed && background == null && (
            targetSession?.status == SessionStatus.RUNNING ||
                targetSession?.status == SessionStatus.AWAITING_PERMISSION ||
                targetSession?.status == SessionStatus.STARTING ||
                (targetSession == null && !hostOffline)
            )
        val done = reportedOutcome == "completed" || (
            reportedOutcome == null && !failed && !running && background == null && (
                targetSession?.status == SessionStatus.READY ||
                    targetSession?.status == SessionStatus.CLOSED
                )
            )

        Row(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp)
                .clip(RoundedCornerShape(10.dp))
                .background(colors.subtle)
                .clickable(enabled = canOpen) { onOpenSession(resolvedHostId, entry.targetSessionId) }
                .padding(horizontal = 10.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            AgentMark(agentId = entry.targetAgentId, size = 15.dp)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = KettuStrings.tf("Delegated to %@", hostName),
                        style = KettuType.tag,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    HostSystemIcon(
                        system = hostPlatform,
                        size = 11.dp,
                        tint = colors.ink2,
                    )
                    if (!entry.targetProjectName.isNullOrBlank()) {
                        Text(
                            text = "· ${entry.targetProjectName}",
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Text(
                    text = title,
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
            when {
                waiting -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                    ) {
                        AttentionDot(size = 6.dp)
                        Text(
                            text = KettuStrings.t("Needs approval"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                        )
                    }
                }
                failed -> {
                    Row(
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(3.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.AlertCircle, size = 13.dp, tint = colors.dangerStrong)
                        Text(
                            text = KettuStrings.t("Failed"),
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                        )
                    }
                }
                stopped -> Text(text = KettuStrings.t("Stopped"), style = KettuType.tag, color = colors.ink3)
                hostOffline && !done -> Text(text = KettuStrings.t("Offline"), style = KettuType.tag, color = colors.ink3)
                running -> DotMatrix(size = 11.dp, color = colors.info, animated = true)
                background != null -> BackgroundTasksMark(session = background, size = 11.dp)
                done -> Text(text = KettuStrings.t("Done"), style = KettuType.tag, color = colors.ink3)
            }
            if (canOpen) {
                KettuIconView(icon = KettuIcon.External, size = 13.dp, tint = colors.ink3)
            }
        }
        return
    }

    // `phase == "report"`
    val outcome = entry.outcome ?: "completed"
    val isCompleted = outcome == "completed"
    val isStopped = outcome == "stopped"
    val headline = when {
        isCompleted -> KettuStrings.tf("%@ on %@ finished", entry.targetAgentName, hostName)
        isStopped -> KettuStrings.tf("%@ on %@ was stopped", entry.targetAgentName, hostName)
        else -> KettuStrings.tf("%@ on %@ failed", entry.targetAgentName, hostName)
    }
    val statusIcon = when {
        isCompleted -> KettuIcon.CheckCircle
        isStopped -> KettuIcon.StopCircle
        else -> KettuIcon.AlertCircle
    }
    val statusTint = when {
        isCompleted -> colors.ok
        isStopped -> colors.ink3
        else -> colors.dangerStrong
    }
    val timeLabel = remember(entry.at) { formatDelegationTime(entry.at) }
    var summaryExpanded by remember(entry.id) { mutableStateOf(false) }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .clip(RoundedCornerShape(14.dp))
            .background(colors.subtle)
            .padding(horizontal = 13.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            KettuIconView(icon = statusIcon, size = 15.dp, tint = statusTint)
            AgentMark(agentId = entry.targetAgentId, size = 14.dp)
            Text(
                text = headline,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.weight(1f),
            )
            if (timeLabel.isNotEmpty()) {
                Text(
                    text = timeLabel,
                    style = KettuType.tag.tabular,
                    color = colors.ink3,
                )
            }
        }

        FlowRow(
            modifier = Modifier.padding(start = 21.dp),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalArrangement = Arrangement.spacedBy(3.dp),
        ) {
            if (!entry.targetProjectName.isNullOrBlank()) {
                Text(
                    text = entry.targetProjectName!!,
                    style = KettuType.tag,
                    color = colors.ink3,
                )
                Text(text = "·", style = KettuType.tag, color = colors.ink3)
            }
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(4.dp))
                    .clickable(enabled = canOpen) { onOpenSession(resolvedHostId, entry.targetSessionId) },
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = if (canOpen) colors.control else colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (canOpen) {
                    KettuIconView(icon = KettuIcon.External, size = 11.dp, tint = colors.control)
                }
            }
        }

        val errText = entry.error?.takeIf { it.isNotBlank() }
        if (errText != null) {
            SelectionContainer {
                Text(
                    text = errText,
                    style = KettuType.facts,
                    color = colors.dangerStrong,
                    modifier = Modifier.padding(start = 21.dp),
                )
            }
        }

        val summaryText = entry.summary?.takeIf { it.isNotBlank() }
        if (summaryText != null) {
            val mayTruncate = summaryText.length > 160 || summaryText.count { it == '\n' } >= 3
            Column(
                modifier = Modifier
                    .padding(start = 21.dp)
                    .then(
                        if (mayTruncate) Modifier.clickable { summaryExpanded = !summaryExpanded } else Modifier,
                    ),
                verticalArrangement = Arrangement.spacedBy(2.dp),
            ) {
                Text(
                    text = summaryText,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = if (summaryExpanded) Int.MAX_VALUE else 3,
                    overflow = TextOverflow.Ellipsis,
                )
                if (mayTruncate) {
                    Text(
                        text = if (summaryExpanded) KettuStrings.t("Show less") else KettuStrings.t("Show more"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                }
            }
        }
    }
}

private fun formatDelegationTime(epochMs: Double): String = runCatching {
    if (epochMs <= 0.0) return ""
    val target = Date(epochMs.toLong())
    val today = Calendar.getInstance()
    val cal = Calendar.getInstance().apply { time = target }
    val sameDay = today.get(Calendar.YEAR) == cal.get(Calendar.YEAR) &&
        today.get(Calendar.DAY_OF_YEAR) == cal.get(Calendar.DAY_OF_YEAR)
    if (sameDay) {
        DateFormat.getTimeInstance(DateFormat.SHORT).format(target)
    } else {
        DateFormat.getDateTimeInstance(DateFormat.SHORT, DateFormat.SHORT).format(target)
    }
}.getOrDefault("")

// ============================================================================
// 6. macOS File Access Entry (`file_access`)
// ============================================================================

/** Returns true when an adjacent `request_file_access` tool row already represents this entry. */
internal fun hasMatchingFileAccessToolRow(
    entries: List<ThreadEntry>,
    entry: FileAccessEntry,
): Boolean {
    if (!entry.isToolSource) return false
    val afterId = entry.after
    if (!afterId.isNullOrBlank()) {
        val anchor = entries.firstOrNull { it.id == afterId }
        if (anchor is ThreadEntry.Tool && anchor.entry.title.contains(FILE_ACCESS_TOOL)) return true
    }
    val idx = entries.indexOfFirst { it.id == entry.id }
    if (idx < 0) return false
    for (i in (idx - 1) downTo maxOf(0, idx - 4)) {
        val prev = entries[i]
        if (prev is ThreadEntry.User) break
        if (prev is ThreadEntry.Tool && prev.entry.title.contains(FILE_ACCESS_TOOL)) return true
    }
    return false
}

@Composable
internal fun FileAccessDoneBadge(
    outcome: FileAccessOutcome,
    reopened: Boolean?,
    copied: List<FileAccessCopiedFile>?,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val (icon, text, positive) = when (outcome) {
        FileAccessOutcome.Granted -> Triple(
            KettuIcon.CheckCircle,
            if (reopened == true) {
                KettuStrings.t("Full Disk Access on · Kettu reopened")
            } else {
                KettuStrings.t("Full Disk Access on")
            },
            true,
        )
        FileAccessOutcome.Copied -> {
            val name = copied?.firstOrNull()?.name?.takeIf { it.isNotBlank() } ?: KettuStrings.t("file")
            Triple(KettuIcon.Copy, KettuStrings.tf("Copied %@ · read-only copy", name), true)
        }
        FileAccessOutcome.NotApplicable ->
            Triple(KettuIcon.MinusCircle, KettuStrings.t("Not needed here"), false)
        FileAccessOutcome.Declined, is FileAccessOutcome.Other ->
            Triple(KettuIcon.MinusCircle, KettuStrings.t("Not allowed"), false)
    }
    val tint = if (positive) colors.ok else colors.ink3
    val bg = if (positive) colors.successTint else colors.subtle
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(999.dp))
            .background(bg)
            .padding(horizontal = 8.dp, vertical = 3.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        KettuIconView(icon = icon, size = 12.dp, tint = tint)
        Text(
            text = text,
            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
            color = if (positive) colors.ink else colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
internal fun FileAccessTimelineRow(
    entry: FileAccessEntry,
    allEntries: List<ThreadEntry>,
    agentName: String,
    hostName: String?,
    isOnline: Boolean,
    onDecline: () -> Unit,
    onDismissFallback: () -> Unit,
    onJumpToPending: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val hostLabel = hostName?.takeIf { it.isNotBlank() } ?: KettuStrings.t("this Mac")

    // Settled tool card: collapse away if adjacent `request_file_access` tool row exists.
    if (entry.isToolSource && entry.outcome != null) {
        if (hasMatchingFileAccessToolRow(allEntries, entry)) return
        Row(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Lock, size = 14.dp, tint = colors.ink3)
            Text(
                text = KettuStrings.t("Request file access"),
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
            )
            FileAccessDoneBadge(
                outcome = entry.outcome!!,
                reopened = entry.reopened,
                copied = entry.copied,
            )
        }
        return
    }

    // Dismissed or already completed fallback card: hide cleanly.
    if (entry.isFallbackSource && (entry.dismissed == true || entry.outcome != null)) {
        return
    }

    // Active non-blocking fallback hint card.
    if (entry.isFallbackSource) {
        val homeDir = remember(entry.paths) { inferFileAccessHomeDir(entry.paths) }
        val first = remember(entry.paths, homeDir) { describeFileAccessPath(entry.paths.firstOrNull().orEmpty(), homeDir) }
        val extra = (entry.paths.size - 1).coerceAtLeast(0)
        val targetName = if (extra > 0) {
            KettuStrings.tf("%@ and %lld more", first.name, extra)
        } else {
            first.name
        }
        val title = if (entry.access == FileAccessMode.WRITE) {
            KettuStrings.tf("macOS blocked %@ from editing %@", agentName, targetName)
        } else {
            KettuStrings.tf("macOS blocked %@ from reading %@", agentName, targetName)
        }
        var dismissing by remember(entry.id) { mutableStateOf(false) }

        KettuCard(
            modifier = modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 4.dp),
            backgroundColor = colors.subtle,
            borderColor = colors.line,
            cornerRadius = 13.dp,
            padding = PaddingValues(horizontal = 12.dp, vertical = 10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Lock,
                    size = 16.dp,
                    tint = colors.ink2,
                    modifier = Modifier.padding(top = 2.dp),
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
                    Text(
                        text = title,
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.tf("Finish this on %@: macOS asks there.", hostLabel),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
                Box(
                    modifier = Modifier
                        .size(26.dp)
                        .clip(CircleShape)
                        .clickable(enabled = isOnline && !dismissing) {
                            dismissing = true
                            onDismissFallback()
                        },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink3)
                }
            }
        }
        return
    }

    // Blocking waiting `source == "tool"` request card.
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp),
        shape = RoundedCornerShape(16.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(14.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .then(if (onJumpToPending != null) Modifier.clickable(onClick = onJumpToPending) else Modifier),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                AttentionDot(size = 7.dp)
                KettuIconView(icon = KettuIcon.Lock, size = 16.dp, tint = colors.att)
                Text(
                    text = KettuStrings.t("Request file access"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                KettuTag(
                    text = KettuStrings.t("Waiting for you"),
                    color = colors.att,
                    background = colors.attTint,
                )
            }

            FileAccessRequestBody(
                entry = entry,
                compact = false,
                hostName = hostName,
                agentName = agentName,
                onDecline = onDecline,
            )
        }
    }
}

// ============================================================================
// 2. Rate Limit Reached Card (`g4-thread/limit-reached.html`)
// ============================================================================

@Composable
internal fun RateLimitThreadCard(
    window: CardWindow,
    accountName: String?,
    continuesAtMs: Double?,
    onCancelContinue: (() -> Unit)?,
    onSwitchAgent: () -> Unit,
    onOpenUsage: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val windowTitle = remember(window, KettuStrings.currentLocale) { planLimitBarName(window.limit) }
    val resetsText = remember(window.limit.resetsAt) {
        window.limit.resetsAt?.takeIf { it > 0.0 }?.let { formatLimitTime(it) }
    }
    val continuesText = remember(continuesAtMs) {
        continuesAtMs?.takeIf { it > 0.0 }?.let { formatLimitTime(it) }
    }

    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 4.dp),
        backgroundColor = colors.card,
        borderColor = colors.dangerBorder,
        cornerRadius = 16.dp,
        padding = PaddingValues(13.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(8.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                PlanLimitSingleRing(
                    usedShare = 1f,
                    displayShare = 1f,
                    size = 20.dp,
                    strokeWidth = 2.8.dp,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = KettuStrings.tf("%@ limit reached", windowTitle),
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                        color = colors.ink,
                    )
                    val detail = buildList {
                        accountName?.takeIf { it.isNotBlank() }?.let { add(it) }
                        resetsText?.let { add(KettuStrings.tf("Resets %@", it)) }
                    }.joinToString(" · ")
                    if (detail.isNotEmpty()) {
                        Text(text = detail, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }

            if (continuesText != null && onCancelContinue != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Clock, size = 13.dp, tint = colors.ink2)
                    Text(
                        text = KettuStrings.tf("Continues %@", continuesText),
                        style = KettuType.facts,
                        color = colors.ink2,
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = KettuStrings.t("Don’t continue"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.dangerStrong,
                        modifier = Modifier
                            .clip(RoundedCornerShape(6.dp))
                            .clickable(onClick = onCancelContinue)
                            .padding(horizontal = 6.dp, vertical = 2.dp),
                    )
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuButton(
                    text = KettuStrings.t("Switch agent"),
                    style = KettuButtonStyle.Primary,
                    icon = KettuIcon.Swap,
                    compact = true,
                    onClick = onSwitchAgent,
                    modifier = Modifier.weight(1f),
                )
                KettuButton(
                    text = KettuStrings.t("View usage"),
                    style = KettuButtonStyle.Subtle,
                    icon = KettuIcon.Usage,
                    compact = true,
                    onClick = onOpenUsage,
                    modifier = Modifier.weight(1f),
                )
            }
        }
    }
}

private fun formatLimitTime(epochMs: Double): String = runCatching {
    DateFormat.getTimeInstance(DateFormat.SHORT).format(Date(epochMs.toLong()))
}.getOrDefault("")

// ============================================================================
// 4. Workflow Step Check Card (NO colored left vertical bars — `g7-flow`)
// ============================================================================

private val StepCheckJson = Json { ignoreUnknownKeys = true; isLenient = true }

internal data class StepCheckCardModel(
    val callTool: String,
    val outcome: String?,
    val waitingForUserQuestion: String?,
    val summary: String?,
    val kettuReply: String,
    val refused: Boolean,
    val running: Boolean,
    val checkLines: List<Pair<Boolean, String>>,
    val nextKind: String?,
    val headerTitle: String,
    val showStatusTag: Boolean,
    val nextLineText: String?,
)

internal fun parseStepCheckCardModel(tool: ToolEntry): StepCheckCardModel {
    val callTool = McpCall.of(tool.title)?.singleOrNull()?.tool.orEmpty()
    val parsedInput = tool.rawInput?.let {
        runCatching { StepCheckJson.parseToJsonElement(it) as? JsonObject }.getOrNull()
    }
    val structuredObj = tool.structured as? JsonObject
    val outcome = (parsedInput?.get("outcome") as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() }
    val waitingForUserQuestion = if (callTool == "report_step") {
        (parsedInput?.get("waiting_for_user") as? JsonPrimitive)?.content?.trim()?.takeIf { it.isNotEmpty() }
    } else {
        null
    }
    val summary = (parsedInput?.get("summary") as? JsonPrimitive)?.content
        ?: (parsedInput?.get("note") as? JsonPrimitive)?.content
    val kettuReply = tool.content.filterIsInstance<ToolContent.Markdown>()
        .joinToString("\n\n") { stripToolMarkdownFence(it.markdown).trim() }
        .trim()
    val acceptedFromStructured = (structuredObj?.get("accepted") as? JsonPrimitive)?.content?.toBooleanStrictOrNull()
    val refused = if (acceptedFromStructured != null) {
        !acceptedFromStructured
    } else {
        tool.status == ToolEntry.Status.FAILED ||
            kettuReply.contains("refused", ignoreCase = true) ||
            kettuReply.contains("rejected", ignoreCase = true)
    }
    val running = tool.status == ToolEntry.Status.IN_PROGRESS || tool.status == ToolEntry.Status.PENDING
    val checkLines = parseStepCheckLines(structuredObj, outcome)
    val nextObj = structuredObj?.get("next") as? JsonObject
    val nextKind = (nextObj?.get("kind") as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() }

    val headerTitle = when {
        callTool == "pick_step_agents" -> KettuStrings.t("Pick step agents")
        waitingForUserQuestion != null -> KettuStrings.t("Waiting for you (step)")
        !outcome.isNullOrBlank() -> KettuStrings.tf("Report step · %@", outcome)
        else -> KettuStrings.t("Report step")
    }
    // Mirror desktop: hide the "Accepted" badge on an accepted waiting_for_user question card.
    val showStatusTag = !running && (refused || waitingForUserQuestion == null)
    val nextLineText = when (nextKind) {
        "user" -> KettuStrings.t("Reply here and the step goes on.")
        else -> null
    }
    return StepCheckCardModel(
        callTool = callTool,
        outcome = outcome,
        waitingForUserQuestion = waitingForUserQuestion,
        summary = summary,
        kettuReply = kettuReply,
        refused = refused,
        running = running,
        checkLines = checkLines,
        nextKind = nextKind,
        headerTitle = headerTitle,
        showStatusTag = showStatusTag,
        nextLineText = nextLineText,
    )
}

@Composable
internal fun StepCheckCard(
    tool: ToolEntry,
    modifier: Modifier = Modifier,
    showSpinner: Boolean = false,
) {
    val colors = Palette.colors
    var showFeedback by remember(tool.id) { mutableStateOf(false) }

    val model = remember(tool, KettuStrings.currentLocale) { parseStepCheckCardModel(tool) }
    val refused = model.refused
    val running = model.running
    val isWaitingQuestion = model.waitingForUserQuestion != null

    val cardShape = RoundedCornerShape(14.dp)
    val borderColor = if (refused) colors.dangerBorder else colors.line

    // Clean full-border card with ZERO colored left vertical bar (per g7-flow & iOS StepCheckCards.swift).
    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(vertical = 3.dp),
        shape = cardShape,
        color = colors.card,
        border = BorderStroke(if (refused) 1.dp else 0.5.dp, borderColor),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 12.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (showSpinner) {
                    DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                } else {
                    KettuIconView(
                        icon = if (model.callTool == "pick_step_agents") KettuIcon.Users else KettuIcon.Workflow,
                        size = 15.dp,
                        tint = when {
                            running -> colors.threadMuted
                            refused -> colors.dangerStrong
                            isWaitingQuestion -> colors.att
                            else -> colors.ok
                        },
                    )
                }
                Text(
                    text = model.headerTitle,
                    style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (model.showStatusTag) {
                    KettuTag(
                        text = if (refused) KettuStrings.t("Refused") else KettuStrings.t("Accepted"),
                        color = if (refused) colors.dangerStrong else colors.ok,
                        background = if (refused) colors.dangerTint else colors.successTint,
                    )
                }
            }

            if (model.waitingForUserQuestion != null) {
                KettuMarkdown(
                    markdown = model.waitingForUserQuestion,
                    modifier = Modifier.fillMaxWidth(),
                )
            }

            if (model.checkLines.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    model.checkLines.forEach { (ok, label) ->
                        Row(
                            verticalAlignment = Alignment.Top,
                            horizontalArrangement = Arrangement.spacedBy(7.dp),
                        ) {
                            KettuIconView(
                                icon = if (ok) KettuIcon.Check else KettuIcon.Close,
                                size = 14.dp,
                                tint = if (ok) colors.ok else colors.dangerStrong,
                                modifier = Modifier.padding(top = 2.dp),
                            )
                            Text(
                                text = label,
                                style = KettuType.facts,
                                color = if (ok) colors.ink2 else colors.ink,
                            )
                        }
                    }
                }
            }

            if (!model.summary.isNullOrBlank()) {
                Text(
                    text = model.summary,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (model.nextLineText != null) {
                Text(
                    text = model.nextLineText,
                    style = KettuType.facts,
                    color = colors.ink2,
                )
            }

            if (model.kettuReply.isNotEmpty()) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { showFeedback = !showFeedback }
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    Text(
                        text = KettuStrings.t("What Kettu said"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                    KettuIconView(
                        icon = if (showFeedback) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                        size = 11.dp,
                        tint = colors.control,
                    )
                }
                if (showFeedback) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(8.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 10.dp, vertical = 8.dp),
                    ) {
                        SelectionContainer {
                            Text(text = model.kettuReply, style = KettuType.facts, color = colors.ink2)
                        }
                    }
                }
            }
        }
    }
}

private fun parseStepCheckLines(structured: JsonObject?, outcome: String?): List<Pair<Boolean, String>> {
    val checks = structured?.get("checks") as? JsonArray ?: return emptyList()
    val out = ArrayList<Pair<Boolean, String>>()
    for (el in checks) {
        val obj = el as? JsonObject ?: continue
        val nested = obj["lines"] as? JsonArray
        if (nested != null) {
            for (lineEl in nested) {
                val lo = lineEl as? JsonObject ?: continue
                parseOneCheckLine(lo, outcome)?.let { out.add(it) }
            }
        } else {
            parseOneCheckLine(obj, outcome)?.let { out.add(it) }
        }
    }
    return out
}

private fun parseOneCheckLine(obj: JsonObject, outcome: String?): Pair<Boolean, String>? {
    val check = (obj["check"] as? JsonPrimitive)?.content ?: return null
    val ok = (obj["ok"] as? JsonPrimitive)?.content?.toBooleanStrictOrNull() ?: true
    val detail = (obj["detail"] as? JsonPrimitive)?.content?.takeIf { it.isNotBlank() }
    if (ok && (check == "step_open" || check == "step")) return null
    if (!ok && detail != null) return false to detail
    val label = when (check) {
        "outcome" -> if (!outcome.isNullOrBlank()) {
            KettuStrings.tf("“%@” is one of this step's outcomes", outcome)
        } else {
            KettuStrings.t("It reported one of this step's outcomes")
        }
        "note" -> KettuStrings.t("The note it hands in is there")
        "document" -> KettuStrings.t("It wrote the document it hands in during this step")
        "committed" -> KettuStrings.t("Its changes are committed")
        "merged" -> KettuStrings.t("The merge is committed")
        "picks" -> KettuStrings.t("Its picks hold")
        "tools" -> KettuStrings.t("The step's tools can be handed to it")
        "limit" -> KettuStrings.t("Its plan limit isn't used up")
        "review" -> KettuStrings.t("It doesn't review its own work")
        else -> detail ?: check
    }
    return ok to label
}
