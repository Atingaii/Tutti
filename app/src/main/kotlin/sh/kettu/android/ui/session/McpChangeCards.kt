package cn.sparkon.tutti.ui.session

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextDecoration
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import sh.kettu.kit.model.McpChangeEntry

// ============================================================================
// In-thread mcp_change confirmation cards, dock body, and settled history lines
// (1:1 parity with iOS McpChangeCards.swift & McpDocks.swift)
// ============================================================================

/** Card title for a waiting `mcp_change` proposal. */
internal fun mcpChangeTitle(entry: McpChangeEntry): String = when {
    entry.action == McpChangeEntry.Action.ADD -> KettuStrings.t("Add MCP server")
    entry.turnsOn -> KettuStrings.t("Turn on MCP server")
    else -> KettuStrings.t("Turn off MCP server")
}

/** Primary confirmation button label for an `mcp_change` proposal. */
internal fun mcpChangeConfirmLabel(entry: McpChangeEntry): String = when {
    entry.action == McpChangeEntry.Action.ADD -> KettuStrings.t("Add")
    entry.turnsOn -> KettuStrings.t("Turn on")
    else -> KettuStrings.t("Turn off")
}

/** Single-line dock/bar headline summarizing an `mcp_change` proposal. */
internal fun mcpChangeHeadline(entry: McpChangeEntry, computerName: String? = null): String {
    val server = entry.server
    if (server != null) {
        return if (!computerName.isNullOrBlank()) {
            KettuStrings.tf("Add %@ on %@", server.name, computerName)
        } else {
            KettuStrings.tf("Add %@", server.name)
        }
    }
    val titles = entry.items.map { it.title }.toSet()
    val what = if (titles.size == 1) {
        titles.first()
    } else {
        KettuStrings.tf("%lld MCP server switches", entry.items.size)
    }
    return if (entry.turnsOn) {
        KettuStrings.tf("Turn on %@", what)
    } else {
        KettuStrings.tf("Turn off %@", what)
    }
}

/** Subtitle identifying the proposing agent and computer. */
internal fun mcpChangeWhoLine(
    entry: McpChangeEntry,
    agentName: String,
    computerName: String,
): String = if (entry.action == McpChangeEntry.Action.ADD) {
    KettuStrings.tf("%@ wants to add an MCP server on %@", agentName, computerName)
} else {
    KettuStrings.tf("%@ wants to change MCP servers on %@", agentName, computerName)
}

/** Localized scope text for a single switch target. */
internal fun mcpChangeTargetText(
    target: McpChangeEntry.Target,
    agentNameOf: (String) -> String,
): String = when (target) {
    McpChangeEntry.Target.Server -> KettuStrings.t("Whole server")
    is McpChangeEntry.Target.Agent -> KettuStrings.tf("For %@", agentNameOf(target.agentId))
    is McpChangeEntry.Target.Project -> KettuStrings.tf("In %@", lastPathComponent(target.path))
    is McpChangeEntry.Target.Tool -> KettuStrings.tf("Tool %@", target.tool)
}

/** Formatted detail line for one switch transition, reversed when undone. */
internal fun mcpChangeSwitchRowText(
    item: McpChangeEntry.Switch,
    undone: Boolean,
    agentNameOf: (String) -> String,
): String {
    val from = if (if (undone) item.to else item.from) KettuStrings.t("On") else KettuStrings.t("Off")
    val to = if (if (undone) item.from else item.to) KettuStrings.t("On") else KettuStrings.t("Off")
    val scope = mcpChangeTargetText(item.target, agentNameOf)
    return "${item.title} · $scope: $from → $to"
}

/** Settled summary phrase matching iOS `McpChangeLine.words`. */
internal fun mcpChangeSettledText(
    entry: McpChangeEntry,
    agentNameOf: (String) -> String,
): String {
    val done = entry.outcome as? McpChangeEntry.Outcome.Done
    val isDone = done != null && !done.undone
    val isUndone = done?.undone == true

    val server = entry.server
    if (server != null) {
        val base = if (isDone) {
            KettuStrings.tf("Added the MCP server %@", server.title)
        } else {
            KettuStrings.tf("Didn’t add the MCP server %@", server.title)
        }
        val check = mcpChangeCheckWords(entry)
        return if (!check.isNullOrBlank()) "$base · $check" else base
    }

    if (entry.items.size == 1) {
        val item = entry.items.first()
        return when {
            isDone -> mcpChangeSwitchedPhrase(item, agentNameOf)
            isUndone -> KettuStrings.tf("Undid: %@", mcpChangeSwitchRowText(item, undone = true, agentNameOf))
            else -> KettuStrings.tf("Didn’t change: %@", mcpChangeSwitchRowText(item, undone = false, agentNameOf))
        }
    }

    val count = entry.items.size
    return when {
        isDone -> KettuStrings.tf("Changed %lld MCP server switches", count)
        isUndone -> KettuStrings.tf("Undid %lld MCP server switches", count)
        else -> KettuStrings.tf("Didn’t change %lld MCP server switches", count)
    }
}

private fun mcpChangeSwitchedPhrase(
    item: McpChangeEntry.Switch,
    agentNameOf: (String) -> String,
): String = when (val target = item.target) {
    McpChangeEntry.Target.Server ->
        if (item.to) KettuStrings.tf("Turned on %@", item.title) else KettuStrings.tf("Turned off %@", item.title)
    is McpChangeEntry.Target.Agent -> {
        val name = agentNameOf(target.agentId)
        if (item.to) KettuStrings.tf("Turned on %@ for %@", item.title, name) else KettuStrings.tf("Turned off %@ for %@", item.title, name)
    }
    is McpChangeEntry.Target.Project -> {
        val folder = lastPathComponent(target.path)
        if (item.to) KettuStrings.tf("Turned on %@ in %@", item.title, folder) else KettuStrings.tf("Turned off %@ in %@", item.title, folder)
    }
    is McpChangeEntry.Target.Tool ->
        if (item.to) {
            KettuStrings.tf("Turned on the tool %@ of %@", target.tool, item.title)
        } else {
            KettuStrings.tf("Turned off the tool %@ of %@", target.tool, item.title)
        }
}

/** Post-addition verification finding shown beside an added server line. */
internal fun mcpChangeCheckWords(entry: McpChangeEntry): String? {
    val done = entry.outcome as? McpChangeEntry.Outcome.Done ?: return null
    if (entry.action != McpChangeEntry.Action.ADD || done.undone) return null
    return when (val check = done.check) {
        null -> KettuStrings.t("Checking…")
        is McpChangeEntry.Check.Connected -> KettuStrings.tf("Connected, %lld tools", check.tools)
        McpChangeEntry.Check.NeedsSignIn -> KettuStrings.t("Needs sign-in")
        McpChangeEntry.Check.ProjectOnly -> KettuStrings.t("Only works in a project folder")
        is McpChangeEntry.Check.Error -> KettuStrings.tf("Error: %@", check.reason)
    }
}

/** Reason note shown when an `mcp_change` entry expired, ended with the turn, or failed. */
internal fun mcpChangeOutcomeNote(outcome: McpChangeEntry.Outcome?): String? = when (outcome) {
    McpChangeEntry.Outcome.Expired -> KettuStrings.t("no answer in time")
    McpChangeEntry.Outcome.Ended -> KettuStrings.t("the turn ended first")
    is McpChangeEntry.Outcome.Failed -> outcome.message.takeIf { it.isNotBlank() }
    else -> null
}

/** True when [entry] matches an in-session text search [query]. */
internal fun mcpChangeMatchesQuery(entry: McpChangeEntry, query: String): Boolean {
    if (query.isBlank()) return true
    val server = entry.server
    if (server != null) {
        if (server.name.contains(query, ignoreCase = true) ||
            server.title.contains(query, ignoreCase = true) ||
            server.target.contains(query, ignoreCase = true)
        ) {
            return true
        }
    }
    return entry.items.any { item ->
        item.title.contains(query, ignoreCase = true) ||
            item.serverId.contains(query, ignoreCase = true) ||
            when (val t = item.target) {
                McpChangeEntry.Target.Server -> false
                is McpChangeEntry.Target.Agent -> t.agentId.contains(query, ignoreCase = true)
                is McpChangeEntry.Target.Project -> t.path.contains(query, ignoreCase = true)
                is McpChangeEntry.Target.Tool -> t.tool.contains(query, ignoreCase = true)
            }
    }
}

private fun lastPathComponent(path: String): String {
    val trimmed = path.trimEnd('/', '\\')
    return trimmed.substringAfterLast('/').substringAfterLast('\\').ifBlank { path }
}

private fun resolveAgentName(hostState: HostUiState?, agentId: String): String =
    hostState?.agents?.firstOrNull { it.id == agentId }?.name?.takeIf { it.isNotBlank() } ?: agentId

/**
 * Timeline entry renderer for `kind = "mcp_change"`:
 * - While waiting (`outcome == null`), draws [McpChangeCard].
 * - Once settled (`outcome != null`), draws [McpChangeLine] with expandable details, Undo, or Open.
 */
@Composable
fun McpChangeTimelineItem(
    entry: McpChangeEntry,
    agentName: String,
    hostState: HostUiState,
    connected: Boolean,
    answersInDock: Boolean = true,
    onJumpToPending: (() -> Unit)? = null,
    onAnswer: ((decision: String) -> Unit)? = null,
    onUndo: (suspend () -> Unit)? = null,
    onOpenMarketplace: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    if (entry.outcome == null) {
        McpChangeCard(
            entry = entry,
            agentName = agentName,
            hostState = hostState,
            connected = connected,
            answersInDock = answersInDock,
            onJumpToPending = onJumpToPending,
            onAnswer = onAnswer,
            modifier = modifier,
        )
    } else {
        McpChangeLine(
            entry = entry,
            hostState = hostState,
            connected = connected,
            onUndo = onUndo,
            onOpenMarketplace = onOpenMarketplace,
            modifier = modifier,
        )
    }
}

/**
 * Waiting in-thread card for an agent's MCP add/switch proposal.
 * Ringed in fox orange while holding the turn; answers inline when [answersInDock] is false,
 * or focuses the bottom RequestDock when [answersInDock] is true.
 */
@Composable
fun McpChangeCard(
    entry: McpChangeEntry,
    agentName: String,
    hostState: HostUiState,
    connected: Boolean,
    answersInDock: Boolean = true,
    onJumpToPending: (() -> Unit)? = null,
    onAnswer: ((decision: String) -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    val a11yLabel = KettuStrings.t("MCP server request")
    var busyDecision by remember(entry.id) { mutableStateOf<String?>(null) }

    Surface(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 4.dp)
            .semantics { contentDescription = a11yLabel }
            .clip(shape)
            .then(
                if (answersInDock && onJumpToPending != null) {
                    Modifier.clickable(onClick = onJumpToPending)
                } else {
                    Modifier
                },
            ),
        shape = shape,
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 12.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.Top,
                horizontalArrangement = Arrangement.spacedBy(9.dp),
            ) {
                Box(
                    modifier = Modifier
                        .padding(top = 1.dp)
                        .size(28.dp)
                        .clip(RoundedCornerShape(8.dp))
                        .background(colors.attTint),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(
                        icon = KettuIcon.Mcp,
                        size = 16.dp,
                        tint = colors.attDot,
                    )
                }
                Column(
                    modifier = Modifier.weight(1f),
                    verticalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = mcpChangeTitle(entry),
                        style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = mcpChangeWhoLine(entry, agentName, hostState.name),
                        style = KettuType.facts,
                        color = colors.threadMuted,
                        softWrap = true,
                    )
                }
            }

            if (answersInDock) {
                val summary = entry.server?.let { "${it.name} · ${it.target}" }
                    ?: entry.items.firstOrNull()?.let { item ->
                        val scope = mcpChangeTargetText(item.target) { resolveAgentName(hostState, it) }
                        if (entry.items.size == 1) {
                            "${item.title} · $scope"
                        } else {
                            KettuStrings.tf("%lld MCP server switches", entry.items.size)
                        }
                    }
                if (!summary.isNullOrBlank()) {
                    Text(
                        text = summary,
                        style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.padding(start = 37.dp),
                    )
                }
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(start = 37.dp),
                    horizontalArrangement = Arrangement.End,
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = if (onJumpToPending != null) {
                            KettuStrings.t("Waiting below")
                        } else {
                            KettuStrings.t("Waiting for confirmation")
                        },
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.att,
                    )
                }
            } else {
                McpChangeFactsContent(entry = entry, hostState = hostState, compact = false)
                HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                McpChangeActionButtons(
                    entry = entry,
                    compact = false,
                    enabled = connected && busyDecision == null,
                    busyDecision = busyDecision,
                    onAnswer = { decision ->
                        busyDecision = decision
                        onAnswer?.invoke(decision)
                    },
                )
            }
        }
    }
}

/**
 * Interactive body for `ThreadRequest.McpChange` mounted inside both the session RequestDock
 * (`compact = false`, full key-value facts + security notes) and global RequestSheet / Home card
 * (`compact = true`, concise summary rows).
 */
@Composable
fun McpChangeDock(
    entry: McpChangeEntry,
    hostState: HostUiState?,
    compact: Boolean,
    onAnswer: (decision: String, payload: Map<String, Any?>) -> Unit,
    modifier: Modifier = Modifier,
) {
    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        McpChangeFactsContent(
            entry = entry,
            hostState = hostState,
            compact = compact,
        )
        McpChangeActionButtons(
            entry = entry,
            compact = compact,
            enabled = true,
            busyDecision = null,
            onAnswer = { decision -> onAnswer(decision, emptyMap()) },
        )
    }
}

@Composable
private fun McpChangeFactsContent(
    entry: McpChangeEntry,
    hostState: HostUiState?,
    compact: Boolean,
) {
    val colors = Palette.colors
    val server = entry.server

    if (compact) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(12.dp))
                .background(colors.subtle)
                .padding(horizontal = 12.dp, vertical = 4.dp),
        ) {
            if (server != null) {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .heightIn(min = 38.dp)
                        .padding(vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = server.title,
                        style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Spacer(Modifier.weight(1f))
                    Text(
                        text = server.target,
                        style = KettuType.code.copy(fontSize = 12.5.sp),
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            } else {
                entry.items.forEachIndexed { idx, item ->
                    if (idx > 0) HorizontalDivider(color = colors.line, thickness = 0.5.dp)
                    val scope = mcpChangeTargetText(item.target) { resolveAgentName(hostState, it) }
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .heightIn(min = 38.dp)
                            .padding(vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        Text(
                            text = item.title,
                            style = KettuType.facts.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                            modifier = Modifier.weight(1f, fill = false),
                        )
                        Spacer(Modifier.weight(1f))
                        Text(
                            text = scope,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        KettuIconView(icon = KettuIcon.ArrowRight, size = 12.dp, tint = colors.ink3)
                        Text(
                            text = if (item.to) KettuStrings.t("On") else KettuStrings.t("Off"),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        return
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .heightIn(max = 260.dp)
            .verticalScroll(rememberScrollState()),
        verticalArrangement = Arrangement.spacedBy(7.dp),
    ) {
        if (server != null) {
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.line),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 3.dp),
                ) {
                    McpDockFactRow(label = KettuStrings.t("Name"), first = true) {
                        SelectionContainer {
                            Text(
                                text = server.name,
                                style = KettuType.code.copy(fontSize = 13.sp),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    McpDockFactRow(
                        label = if (server.remote) KettuStrings.t("Address") else KettuStrings.t("Command"),
                    ) {
                        SelectionContainer {
                            Text(
                                text = server.target,
                                style = KettuType.code.copy(fontSize = 13.sp),
                                color = colors.ink,
                                maxLines = 2,
                                overflow = TextOverflow.Ellipsis,
                            )
                        }
                    }
                    McpDockFactRow(label = KettuStrings.t("Runs (mode)")) {
                        val runsText = when {
                            !server.remote -> KettuStrings.t("Kettu starts it on this computer, in each session’s folder")
                            server.transport == "sse" -> KettuStrings.t("Remote, over SSE")
                            else -> KettuStrings.t("Remote, over HTTP")
                        }
                        Text(
                            text = runsText,
                            style = KettuType.facts.copy(fontSize = 13.5.sp),
                            color = colors.ink,
                            maxLines = 2,
                        )
                    }
                    if (server.remote) {
                        McpDockFactRow(label = KettuStrings.t("Sign-in")) {
                            val signInText = when (server.oauth) {
                                true -> KettuStrings.t("Kettu signs in with OAuth")
                                null -> KettuStrings.t("Not known until it is checked")
                                false -> if (server.values.isEmpty()) {
                                    KettuStrings.t("None")
                                } else {
                                    KettuStrings.t("With the headers below")
                                }
                            }
                            Text(
                                text = signInText,
                                style = KettuType.facts.copy(fontSize = 13.5.sp),
                                color = colors.ink,
                            )
                        }
                    }
                    server.values.forEach { value ->
                        McpDockFactRow(label = value.name) {
                            when (value.state) {
                                McpChangeEntry.Value.State.REFERENCE -> Text(
                                    text = value.reference.orEmpty(),
                                    style = KettuType.code.copy(fontSize = 13.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                )
                                McpChangeEntry.Value.State.UNSET -> Text(
                                    text = KettuStrings.t("Not set"),
                                    style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                                    color = colors.warning,
                                )
                                McpChangeEntry.Value.State.FIXED -> Text(
                                    text = KettuStrings.t("Fixed value, not shown"),
                                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                                    color = colors.ink2,
                                )
                            }
                        }
                    }
                    McpDockFactRow(label = KettuStrings.t("For")) {
                        val ids = server.agents
                        if (ids != null) {
                            Row(
                                modifier = Modifier.horizontalScroll(rememberScrollState()),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                ids.forEach { agentId ->
                                    Row(
                                        verticalAlignment = Alignment.CenterVertically,
                                        horizontalArrangement = Arrangement.spacedBy(4.dp),
                                    ) {
                                        AgentMark(agentId = agentId, size = 14.dp)
                                        Text(
                                            text = resolveAgentName(hostState, agentId),
                                            style = KettuType.facts.copy(fontSize = 13.5.sp),
                                            color = colors.ink,
                                            maxLines = 1,
                                        )
                                    }
                                }
                            }
                        } else {
                            Text(
                                text = KettuStrings.t("Every agent"),
                                style = KettuType.facts.copy(fontSize = 13.5.sp),
                                color = colors.ink,
                            )
                        }
                    }
                }
            }

            if (!server.remote) {
                Text(
                    text = KettuStrings.t("It runs with your own permissions."),
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink2,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
            if (server.values.any { it.state == McpChangeEntry.Value.State.UNSET } || server.oauth == true) {
                Text(
                    text = KettuStrings.t(
                        "Fill in what is not set under Change… on the server’s page once it is added; it never goes through the agent.",
                    ),
                    style = KettuType.facts.copy(fontSize = 13.sp),
                    color = colors.ink2,
                    modifier = Modifier.padding(horizontal = 4.dp),
                )
            }
        } else {
            Surface(
                shape = RoundedCornerShape(14.dp),
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.line),
                modifier = Modifier.fillMaxWidth(),
            ) {
                Column(
                    modifier = Modifier
                        .fillMaxWidth()
                        .padding(horizontal = 12.dp, vertical = 3.dp),
                ) {
                    entry.items.forEachIndexed { idx, item ->
                        McpDockFactRow(label = item.title, first = idx == 0, labelWidthDp = 86) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(5.dp),
                            ) {
                                Text(
                                    text = mcpChangeTargetText(item.target) { resolveAgentName(hostState, it) },
                                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = if (item.from) KettuStrings.t("On") else KettuStrings.t("Off"),
                                    style = KettuType.facts.copy(
                                        fontSize = 13.sp,
                                        textDecoration = TextDecoration.LineThrough,
                                    ),
                                    color = colors.ink3,
                                )
                                KettuIconView(icon = KettuIcon.ArrowRight, size = 12.dp, tint = colors.ink3)
                                Text(
                                    text = if (item.to) KettuStrings.t("On") else KettuStrings.t("Off"),
                                    style = KettuType.facts.copy(fontSize = 13.5.sp, fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                            }
                        }
                    }
                }
            }
        }
    }
}

@Composable
private fun McpDockFactRow(
    label: String,
    first: Boolean = false,
    labelWidthDp: Int = 74,
    value: @Composable () -> Unit,
) {
    val colors = Palette.colors
    if (!first) {
        HorizontalDivider(color = colors.line, thickness = 0.5.dp)
    }
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 7.dp),
        verticalAlignment = Alignment.Top,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Text(
            text = label,
            style = KettuType.facts.copy(fontSize = 13.sp),
            color = colors.ink3,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.width(labelWidthDp.dp),
        )
        Box(modifier = Modifier.weight(1f)) {
            value()
        }
    }
}

@Composable
private fun McpChangeActionButtons(
    entry: McpChangeEntry,
    compact: Boolean,
    enabled: Boolean,
    busyDecision: String?,
    onAnswer: (String) -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier.fillMaxWidth(),
        horizontalArrangement = Arrangement.spacedBy(8.dp),
        verticalAlignment = Alignment.CenterVertically,
    ) {
        if (busyDecision == "decline") {
            Box(
                modifier = Modifier
                    .weight(1f)
                    .heightIn(min = if (compact) 32.dp else 44.dp)
                    .clip(RoundedCornerShape(if (compact) 8.dp else 12.dp))
                    .background(colors.subtle),
                contentAlignment = Alignment.Center,
            ) {
                DotMatrix(size = 13.dp, color = colors.ink2, animated = true)
            }
        } else {
            KettuButton(
                text = KettuStrings.t("Don’t"),
                onClick = { onAnswer("decline") },
                style = KettuButtonStyle.Subtle,
                icon = KettuIcon.Close,
                enabled = enabled,
                compact = compact,
                modifier = Modifier.weight(1f),
            )
        }

        if (busyDecision == "confirm") {
            Box(
                modifier = Modifier
                    .weight(1.4f)
                    .heightIn(min = if (compact) 32.dp else 44.dp)
                    .clip(RoundedCornerShape(if (compact) 8.dp else 12.dp))
                    .background(colors.primaryBg),
                contentAlignment = Alignment.Center,
            ) {
                DotMatrix(size = 13.dp, color = colors.primaryInk, animated = true)
            }
        } else {
            KettuButton(
                text = mcpChangeConfirmLabel(entry),
                onClick = { onAnswer("confirm") },
                style = KettuButtonStyle.Primary,
                icon = KettuIcon.Check,
                enabled = enabled,
                compact = compact,
                modifier = Modifier.weight(1.4f),
            )
        }
    }
}

/**
 * Compact settled timeline line for a decided `mcp_change` entry:
 * - Expandable when multiple switches were toggled
 * - Displays check status / failure / timeout / device attribution
 * - Offers live Undo (with 3x3 DotMatrix progress) when still undoable, or Open for added servers.
 */
@Composable
fun McpChangeLine(
    entry: McpChangeEntry,
    hostState: HostUiState,
    connected: Boolean,
    onUndo: (suspend () -> Unit)? = null,
    onOpenMarketplace: (() -> Unit)? = null,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var expanded by remember(entry.id) { mutableStateOf(false) }
    var undoing by remember(entry.id) { mutableStateOf(false) }

    val outcome = entry.outcome
    val done = outcome as? McpChangeEntry.Outcome.Done
    val isUndone = done?.undone == true
    val isDone = done != null && !isUndone
    val isFailed = outcome is McpChangeEntry.Outcome.Failed

    val icon = when {
        isUndone -> KettuIcon.Undo
        isDone -> KettuIcon.CheckCircle
        else -> KettuIcon.XCircle
    }
    val iconTint = when {
        isUndone -> colors.threadMuted
        isDone -> colors.ok
        isFailed -> colors.dangerStrong
        else -> colors.threadFaint
    }

    val phrase = mcpChangeSettledText(entry) { resolveAgentName(hostState, it) }
    val outcomeNote = mcpChangeOutcomeNote(outcome)
    val deviceNote = entry.device?.name?.takeIf { it.isNotBlank() }?.let {
        KettuStrings.tf("Answered on %@", it)
    }
    val expandable = entry.items.size > 1

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 5.dp),
        verticalArrangement = Arrangement.spacedBy(3.dp),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .heightIn(min = 24.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(7.dp),
        ) {
            KettuIconView(icon = icon, size = 14.dp, tint = iconTint)

            if (expandable) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(6.dp))
                        .clickable { expanded = !expanded }
                        .padding(vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = phrase,
                        style = KettuType.facts.copy(fontSize = 13.5.sp),
                        color = colors.threadMuted,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                        modifier = Modifier.weight(1f, fill = false),
                    )
                    KettuIconView(
                        icon = if (expanded) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                        size = 12.dp,
                        tint = colors.threadFaint,
                    )
                }
            } else {
                Text(
                    text = phrase,
                    style = KettuType.facts.copy(fontSize = 13.5.sp),
                    color = colors.threadMuted,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }

            if (entry.canUndo && onUndo != null) {
                Box(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(enabled = !undoing && connected) {
                            undoing = true
                            scope.launch {
                                try {
                                    onUndo()
                                } finally {
                                    undoing = false
                                }
                            }
                        }
                        .padding(horizontal = 6.dp, vertical = 2.dp),
                    contentAlignment = Alignment.Center,
                ) {
                    if (undoing) {
                        DotMatrix(size = 11.dp, color = colors.control, animated = true)
                    } else {
                        Text(
                            text = KettuStrings.t("Undo"),
                            style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                            color = if (connected) colors.control else colors.disabled,
                        )
                    }
                }
            } else if (entry.action == McpChangeEntry.Action.ADD && isDone && onOpenMarketplace != null) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(6.dp))
                        .clickable(onClick = onOpenMarketplace)
                        .padding(horizontal = 4.dp, vertical = 2.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(2.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Open"),
                        style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.Medium),
                        color = colors.control,
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
                }
            }
        }

        val metaParts = buildList {
            if (!isFailed && !outcomeNote.isNullOrBlank()) add(outcomeNote)
            if (!deviceNote.isNullOrBlank()) add(deviceNote)
        }
        if (metaParts.isNotEmpty()) {
            Text(
                text = metaParts.joinToString(" · "),
                style = KettuType.tag,
                color = colors.threadFaint,
                maxLines = 2,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.padding(start = 21.dp),
            )
        }
        if (isFailed && !outcomeNote.isNullOrBlank()) {
            SelectionContainer(modifier = Modifier.padding(start = 21.dp)) {
                Text(
                    text = outcomeNote,
                    style = KettuType.tag,
                    color = colors.dangerStrong,
                    softWrap = true,
                )
            }
        }

        AnimatedVisibility(visible = expandable && expanded) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(start = 21.dp, top = 4.dp)
                    .clip(RoundedCornerShape(12.dp))
                    .background(colors.subtle)
                    .padding(horizontal = 12.dp, vertical = 9.dp),
                verticalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                entry.items.forEach { item ->
                    Text(
                        text = mcpChangeSwitchRowText(item, undone = isUndone) { resolveAgentName(hostState, it) },
                        style = KettuType.facts.copy(fontSize = 13.sp),
                        color = colors.threadText,
                    )
                }
            }
        }
    }
}
