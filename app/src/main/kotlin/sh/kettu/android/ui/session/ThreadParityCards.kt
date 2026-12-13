package cn.sparkon.tutti.ui.session

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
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
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.composer.PlanLimitSingleRing
import cn.sparkon.tutti.ui.composer.planLimitBarName
import sh.kettu.kit.model.CardWindow
import sh.kettu.kit.model.FromKettuEvent
import sh.kettu.kit.model.ThreadSwarmMemberState
import sh.kettu.kit.model.ThreadSwarmReceipt
import sh.kettu.kit.model.ThreadSwarmStatus
import sh.kettu.kit.model.ToolContent
import sh.kettu.kit.model.ToolEntry
import sh.kettu.kit.model.UserEntry
import sh.kettu.kit.model.plainText
import java.text.DateFormat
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
        is FromKettuEvent.Resumed -> KettuIcon.Rotate to if (!event.version.isNullOrBlank()) {
            KettuStrings.tf("Kettu updated to %@ · Continuing where it stopped", event.version)
        } else {
            KettuStrings.t("Kettu restarted · Continuing where it stopped")
        }
        is FromKettuEvent.Retried -> KettuIcon.Refresh to KettuStrings.t("Retrying · Continuing where it stopped")
        is FromKettuEvent.FileAccessReopened -> KettuIcon.FolderOpen to KettuStrings.t("File access granted · Continuing")
        is FromKettuEvent.FileAccessAllowed -> KettuIcon.Check to KettuStrings.t("File access allowed · Continuing")
        is FromKettuEvent.WorkAsks -> KettuIcon.Check to KettuStrings.t("Sent your answer to the agent")
        is FromKettuEvent.DecisionAnswer -> KettuIcon.Shapes to KettuStrings.t("Sent your decision to the agent")
        is FromKettuEvent.DecisionUndo -> KettuIcon.Undo to KettuStrings.t("Undid decision · Continuing")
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

// ============================================================================
// 2. Swarm Receipt Card & Live Dock Fallback (`g4-thread/swarm-receipt.html`)
// ============================================================================

@Composable
internal fun SwarmReceiptCard(
    swarm: ThreadSwarmReceipt,
    onOpenSwarm: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val workers = remember(swarm.members) { swarm.workerMembers }
    val doneCount = swarm.effectiveDoneCount
    val totalCount = swarm.effectiveTotalCount
    val active = swarm.status == ThreadSwarmStatus.ACTIVE
    val progress = swarm.progressFraction.toFloat()

    val statusColor = when (swarm.status) {
        ThreadSwarmStatus.ACTIVE -> colors.control
        ThreadSwarmStatus.DONE -> colors.ok
        ThreadSwarmStatus.IDLE -> colors.ink3
    }
    val statusText = when (swarm.status) {
        ThreadSwarmStatus.ACTIVE -> if (totalCount > 0) {
            KettuStrings.tf("%lld/%lld done", doneCount, totalCount)
        } else {
            KettuStrings.t("Active")
        }
        ThreadSwarmStatus.DONE -> KettuStrings.t("Done")
        ThreadSwarmStatus.IDLE -> KettuStrings.t("Idle")
    }

    KettuCard(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp),
        backgroundColor = colors.card,
        borderColor = if (active) colors.control.copy(alpha = 0.35f) else colors.line,
        cornerRadius = 16.dp,
        padding = PaddingValues(14.dp),
    ) {
        Column(verticalArrangement = Arrangement.spacedBy(10.dp)) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(statusColor.copy(alpha = 0.12f)),
                    contentAlignment = Alignment.Center,
                ) {
                    if (active) {
                        DotMatrix(size = 13.dp, color = statusColor, animated = true)
                    } else {
                        KettuIconView(icon = KettuIcon.Users, size = 15.dp, tint = statusColor)
                    }
                }
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = swarm.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Swarm"),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    val goal = swarm.overview?.goal?.takeIf { it.isNotBlank() }
                    if (goal != null) {
                        Text(
                            text = goal,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 2,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                KettuTag(
                    text = statusText,
                    color = statusColor,
                    background = statusColor.copy(alpha = 0.12f),
                )
            }

            if (totalCount > 0) {
                // Progress track
                Box(
                    modifier = Modifier
                        .fillMaxWidth()
                        .height(4.dp)
                        .clip(CircleShape)
                        .background(colors.subtle),
                ) {
                    Box(
                        modifier = Modifier
                            .fillMaxWidth(progress.coerceAtLeast(if (active) 0.08f else 0f))
                            .height(4.dp)
                            .clip(CircleShape)
                            .background(statusColor),
                    )
                }

                // Member roster
                Column(verticalArrangement = Arrangement.spacedBy(5.dp)) {
                    workers.take(6).forEach { member ->
                        val dotColor = when (member.state) {
                            ThreadSwarmMemberState.WORKING -> colors.control
                            ThreadSwarmMemberState.WAITING -> colors.ok
                            ThreadSwarmMemberState.STOPPED, ThreadSwarmMemberState.KILLED -> colors.ink3
                        }
                        Row(
                            modifier = Modifier.fillMaxWidth(),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            if (member.state == ThreadSwarmMemberState.WORKING) {
                                DotMatrix(size = 9.dp, color = colors.control, animated = true)
                            } else {
                                Box(
                                    modifier = Modifier
                                        .size(7.dp)
                                        .clip(CircleShape)
                                        .background(dotColor),
                                )
                            }
                            Text(
                                text = "@${member.name}",
                                style = KettuType.code.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                            Text(
                                text = member.model?.takeIf { it.isNotBlank() } ?: member.role.rawValue,
                                style = KettuType.tag,
                                color = colors.ink3,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            if (member.quotaPaused == true) {
                                KettuTag(
                                    text = KettuStrings.t("Quota paused"),
                                    color = colors.warning,
                                    background = colors.warningTint,
                                )
                            }
                        }
                    }
                    if (workers.size > 6) {
                        Text(
                            text = KettuStrings.tf("+%lld more members", workers.size - 6),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }
            }

            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = if (swarm.postCount > 0) {
                        KettuStrings.tf("%lld board posts", swarm.postCount)
                    } else {
                        KettuStrings.tf("%lld members", swarm.members.size)
                    },
                    style = KettuType.tag.tabular,
                    color = colors.ink3,
                )
                if (onOpenSwarm != null) {
                    KettuButton(
                        text = KettuStrings.t("Open Swarm"),
                        style = KettuButtonStyle.Primary,
                        icon = KettuIcon.Users,
                        compact = true,
                        onClick = onOpenSwarm,
                    )
                }
            }
        }
    }
}

/**
 * Compact live Swarm dock shown above the composer when an active Swarm exists and Integration
 * has not supplied a custom [SessionScreen] `swarmDockSlot`.
 */
@Composable
internal fun SwarmLiveDockFallback(
    swarm: ThreadSwarmReceipt,
    onOpenSwarm: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val workers = swarm.workerMembers
    val working = workers.count { it.state == ThreadSwarmMemberState.WORKING }
    val shape = RoundedCornerShape(16.dp)
    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 12.dp, vertical = 4.dp)
            .kettuGlass(shape = shape, style = KettuGlassStyle.Surface)
            .clip(shape)
            .clickable(onClick = onOpenSwarm)
            .padding(horizontal = 12.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        DotMatrix(size = 13.dp, color = colors.control, animated = true)
        Column(modifier = Modifier.weight(1f)) {
            Text(
                text = swarm.title.takeIf { it.isNotBlank() } ?: KettuStrings.t("Swarm active"),
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            Text(
                text = KettuStrings.tf(
                    "%lld working · %lld/%lld done",
                    working,
                    swarm.effectiveDoneCount,
                    swarm.effectiveTotalCount,
                ),
                style = KettuType.tag.tabular,
                color = colors.ink3,
                maxLines = 1,
            )
        }
        Text(
            text = KettuStrings.t("Open Swarm"),
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = colors.primaryInk,
        )
        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
    }
}

// ============================================================================
// 3. Rate Limit Reached Card (`g4-thread/limit-reached.html`)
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

@Composable
internal fun StepCheckCard(
    tool: ToolEntry,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    var showFeedback by remember(tool.id) { mutableStateOf(false) }

    val callTool = remember(tool.title) { McpCall.of(tool.title)?.singleOrNull()?.tool.orEmpty() }
    val parsedInput = remember(tool.rawInput) {
        tool.rawInput?.let { runCatching { StepCheckJson.parseToJsonElement(it) as? JsonObject }.getOrNull() }
    }
    val structuredObj = tool.structured as? JsonObject
    val outcome = (parsedInput?.get("outcome") as? JsonPrimitive)?.content
    val summary = (parsedInput?.get("summary") as? JsonPrimitive)?.content
        ?: (parsedInput?.get("note") as? JsonPrimitive)?.content
    val kettuReply = remember(tool.content) {
        tool.content.filterIsInstance<ToolContent.Markdown>()
            .joinToString("\n\n") { stripToolMarkdownFence(it.markdown).trim() }
            .trim()
    }
    val acceptedFromStructured = (structuredObj?.get("accepted") as? JsonPrimitive)?.content?.toBooleanStrictOrNull()
    val refused = if (acceptedFromStructured != null) {
        !acceptedFromStructured
    } else {
        tool.status == ToolEntry.Status.FAILED ||
            kettuReply.contains("refused", ignoreCase = true) ||
            kettuReply.contains("rejected", ignoreCase = true)
    }
    val running = tool.status == ToolEntry.Status.IN_PROGRESS || tool.status == ToolEntry.Status.PENDING

    val checkLines = remember(structuredObj, outcome) {
        parseStepCheckLines(structuredObj, outcome)
    }

    val cardShape = RoundedCornerShape(14.dp)
    val borderColor = when {
        refused -> colors.dangerBorder
        else -> colors.line
    }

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
                if (running) {
                    DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                } else {
                    KettuIconView(
                        icon = if (callTool == "pick_step_agents") KettuIcon.Users else KettuIcon.Workflow,
                        size = 15.dp,
                        tint = if (refused) colors.dangerStrong else colors.ok,
                    )
                }
                Text(
                    text = if (callTool == "pick_step_agents") {
                        KettuStrings.t("Pick step agents")
                    } else if (!outcome.isNullOrBlank()) {
                        KettuStrings.tf("Report step · %@", outcome)
                    } else {
                        KettuStrings.t("Report step")
                    },
                    style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
                if (!running) {
                    KettuTag(
                        text = if (refused) KettuStrings.t("Refused") else KettuStrings.t("Accepted"),
                        color = if (refused) colors.dangerStrong else colors.ok,
                        background = if (refused) colors.dangerTint else colors.successTint,
                    )
                }
            }

            if (checkLines.isNotEmpty()) {
                Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                    checkLines.forEach { (ok, label) ->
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

            if (!summary.isNullOrBlank()) {
                Text(
                    text = summary,
                    style = KettuType.facts,
                    color = colors.ink2,
                    maxLines = 3,
                    overflow = TextOverflow.Ellipsis,
                )
            }

            if (kettuReply.isNotEmpty()) {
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
                            Text(text = kettuReply, style = KettuType.facts, color = colors.ink2)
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
