package cn.sparkon.tutti.ui.subagents

import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableLongStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.layout.Layout
import androidx.compose.ui.layout.Measurable
import androidx.compose.ui.layout.boundsInWindow
import androidx.compose.ui.layout.onGloballyPositioned
import androidx.compose.ui.platform.LocalDensity
import androidx.compose.ui.semantics.clearAndSetSemantics
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.SpanStyle
import androidx.compose.ui.text.buildAnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.text.withStyle
import androidx.compose.ui.unit.Constraints
import androidx.compose.ui.unit.Dp
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.distinctUntilChanged
import kotlinx.coroutines.flow.map
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RunsOn
import cn.sparkon.tutti.app.SubagentRead
import cn.sparkon.tutti.app.names
import cn.sparkon.tutti.system.BackgroundWords
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.BackgroundTasksMark
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.ModelWithOrigin
import cn.sparkon.tutti.ui.home.isWorking
import cn.sparkon.tutti.ui.swarm.SwarmMemberMark
import sh.kettu.kit.model.LastTurn
import sh.kettu.kit.model.SessionAttention
import sh.kettu.kit.model.SessionOrigin
import sh.kettu.kit.model.SessionStatus
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.StopReason
import sh.kettu.kit.model.SubagentNames
import sh.kettu.kit.model.SwarmSidebarMember
import sh.kettu.kit.model.subagentElapsedMs
import sh.kettu.kit.model.waitsForTasks

/** From this text size on, a line that is too long wraps instead of leaving parts out. */
internal const val WRAPS_FROM_SCALE = 1.25f

internal enum class SubagentState { RUNNING, WAITING, BACKGROUND, DONE, FAILED, STOPPED }

internal fun subagentState(session: SessionSummary, read: SubagentRead?): SubagentState = when {
    session.permissionCount > 0 || session.status == SessionStatus.AWAITING_PERMISSION -> SubagentState.WAITING
    session.isWorking -> SubagentState.RUNNING
    session.waitsForTasks -> SubagentState.BACKGROUND
    session.status == SessionStatus.FAILED || session.attention == SessionAttention.ERROR ||
        session.lastTurn?.reason == LastTurn.Reason.FAILED || session.lastTurn?.reason == LastTurn.Reason.LIMIT ->
        SubagentState.FAILED
    session.lastTurn?.reason == LastTurn.Reason.CANCELLED || read?.progress?.stopReason == StopReason.CANCELLED ||
        read?.stopReason == StopReason.CANCELLED.rawValue -> SubagentState.STOPPED
    else -> SubagentState.DONE
}

/** The state in a word, for the page's bar and for TalkBack. */
@Composable
internal fun SubagentState.word(): String = when (this) {
    SubagentState.RUNNING -> KettuStrings.t("Running")
    SubagentState.WAITING -> KettuStrings.t("Needs approval")
    // Its own work is done; only the tasks it left go on.
    SubagentState.DONE, SubagentState.BACKGROUND -> KettuStrings.t("Done")
    SubagentState.FAILED -> KettuStrings.t("Failed")
    SubagentState.STOPPED -> KettuStrings.t("Stopped")
}

internal fun formatSubagentTime(ms: Double): String {
    val sec = (ms / 1000.0).toLong().coerceAtLeast(0L)
    val zh = KettuStrings.isChinese()
    return when {
        sec < 60L -> if (zh) "$sec 秒" else "${sec}s"
        sec < 3600L -> if (zh) "${sec / 60L} 分 ${sec % 60L} 秒" else "${sec / 60L}m ${sec % 60L}s"
        else -> if (zh) "${sec / 3600L} 小时 ${sec % 3600L / 60L} 分" else "${sec / 3600L}h ${sec % 3600L / 60L}m"
    }
}

/** What was read of [session], kept up to its summary while [visible]. */
@Composable
internal fun rememberSubagentRead(host: HostModel, session: SessionSummary, visible: Boolean = true): SubagentRead? {
    val reads = host.subagentReads
    val read by remember(host, session.id) { reads.reads.map { it[session.id] }.distinctUntilChanged() }
        .collectAsState(reads.reads.value[session.id])
    val hostState by host.state.collectAsState()
    val online = hostState.onlineEpoch
    LaunchedEffect(host, session.id, session.status, session.updatedAt, session.lastTurn, online, visible) {
        if (visible && online != null) reads.follow(session)
    }
    return read
}

/** The phone's time, each second while [ticking]. */
@Composable
internal fun rememberSecond(ticking: Boolean): Long {
    var now by remember { mutableLongStateOf(System.currentTimeMillis()) }
    LaunchedEffect(ticking) {
        now = System.currentTimeMillis()
        while (ticking) {
            delay(1_000L - System.currentTimeMillis() % 1_000L)
            now = System.currentTimeMillis()
        }
    }
    return now
}

/** How long [session] runs or ran, in words; null when that is not known. */
internal fun subagentTime(hostState: HostUiState, session: SessionSummary, read: SubagentRead?, nowMs: Long): String? {
    val now = hostState.hostNow(nowMs)
    val ms = if (session.origin == SessionOrigin.SUBAGENT) {
        subagentElapsedMs(session, read?.progress, now)
    } else if (session.isWorking) {
        (now - (session.turnStartedAt ?: session.createdAt)).coerceAtLeast(0.0)
    } else {
        read?.progress?.durationMs
    }
    return ms?.let(::formatSubagentTime)
}

/** The names of what [runsOn] tells, by the model providers and accounts the app knows now. */
@Composable
internal fun rememberNames(hostState: HostUiState, runsOn: RunsOn?): SubagentNames? {
    val account = hostState.agents.firstOrNull { it.id == runsOn?.menus?.agentId }?.account
    return remember(runsOn, account, hostState.providers, hostState.agentProviders) { runsOn?.let(hostState::names) }
}

/** The model with its origin before it and its effort behind it in a quieter ink; null without a model. */
internal fun modelText(names: SubagentNames?, ink: Color, quiet: Color): AnnotatedString? {
    val model = names?.model ?: return null
    return buildAnnotatedString {
        names.origin?.let { withStyle(SpanStyle(color = quiet)) { append("${it.text} ") } }
        withStyle(SpanStyle(color = ink, fontWeight = FontWeight.Medium)) { append(model) }
        names.effort?.let { withStyle(SpanStyle(color = quiet)) { append(" $it") } }
    }
}

/**
 * One sub-agent or sub-session, the same in the thread, behind the count, in Sub-sessions and on
 * the Board: whose it is at the left, what it runs on under its title, and its state at the right.
 */
@Composable
internal fun SubagentRow(
    host: HostModel,
    hostState: HostUiState,
    session: SessionSummary,
    modifier: Modifier = Modifier,
    chevron: Boolean = false,
    markSize: Dp = 24.dp,
    surface: Color = Palette.colors.card,
    swarmMember: SwarmSidebarMember? = null,
    /** Said of a sub-session that runs. */
    startedByYou: Boolean = false,
    /** What a sub-agent that waits asks for, on a line of its own. */
    asks: AnnotatedString? = null,
    /** Takes the place of the state. */
    trailing: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    var visible by remember(session.id) { mutableStateOf(false) }
    val read = rememberSubagentRead(host, session, visible)
    val names = rememberNames(hostState, read?.runsOn)
    val state = subagentState(session, read)
    val now = rememberSecond(ticking = visible && state == SubagentState.RUNNING)
    val large = LocalDensity.current.fontScale >= WRAPS_FROM_SCALE

    val title = swarmMember?.name ?: session.title?.ifBlank { null }
        ?: KettuStrings.t(if (session.origin == SessionOrigin.SUBAGENT) "Sub-agent" else "Untitled session")
    val word = when (state) {
        SubagentState.WAITING -> state.word().takeIf { asks == null }
        SubagentState.FAILED, SubagentState.STOPPED -> state.word()
        SubagentState.BACKGROUND -> BackgroundWords.of(session)
        SubagentState.RUNNING -> KettuStrings.t("Started by you").takeIf { startedByYou }
        SubagentState.DONE -> null
    }
    val counts = state == SubagentState.RUNNING || state == SubagentState.DONE
    val tools = read?.progress?.tools?.takeIf { counts && it > 0 && session.origin == SessionOrigin.SUBAGENT }
        ?.let { KettuStrings.tf("^[%lld tool](inflect: true)", it) }
    val time = if (state == SubagentState.WAITING || state == SubagentState.BACKGROUND) {
        null
    } else {
        subagentTime(hostState, session, read, now)
    }

    val spoken = listOfNotNull(
        hostState.agentName(session.agentId),
        title,
        names?.origin?.text,
        names?.model,
        names?.effort,
        state.word().takeIf { it != word && state != SubagentState.BACKGROUND },
        word,
        asks?.text,
        tools,
        time,
    ).joinToString(", ")

    Row(
        modifier = modifier
            .fillMaxWidth()
            .onGloballyPositioned { at ->
                val onScreen = at.boundsInWindow().let { it.width > 0f && it.height > 0f }
                if (visible != onScreen) visible = onScreen
            },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(11.dp),
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .clearAndSetSemantics { contentDescription = spoken },
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(11.dp),
        ) {
            if (swarmMember != null) {
                SwarmMemberMark(name = swarmMember.name, colorKey = swarmMember.colorKey, size = markSize)
            } else {
                AgentMark(
                    agentId = session.agentId,
                    size = markSize,
                    color = hostState.agentColor(session.agentId),
                    dotRingColor = surface,
                )
            }
            Column(modifier = Modifier.weight(1f)) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                    color = colors.ink,
                    maxLines = if (large) 3 else 1,
                    overflow = TextOverflow.Ellipsis,
                )
                SubagentLine(
                    names = names?.takeIf { it.model != null },
                    word = word,
                    wordColor = when (state) {
                        SubagentState.WAITING -> colors.att
                        SubagentState.FAILED -> colors.danger
                        else -> colors.ink3
                    },
                    tools = tools,
                    time = time,
                    wraps = large,
                    reading = read == null,
                )
                if (asks != null) {
                    Text(
                        text = asks,
                        style = KettuType.facts,
                        color = colors.att,
                        maxLines = if (large) 3 else 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
            if (trailing == null) SubagentStateMark(state, session)
        }
        trailing?.invoke()
        if (chevron) KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
    }
}

@Composable
private fun SubagentStateMark(state: SubagentState, session: SessionSummary) {
    val colors = Palette.colors
    when (state) {
        SubagentState.RUNNING -> DotMatrix(size = 14.dp, color = colors.fox)
        SubagentState.WAITING -> AttentionDot(size = 8.dp)
        SubagentState.BACKGROUND -> BackgroundTasksMark(session = session, size = 14.dp)
        SubagentState.DONE -> KettuIconView(icon = KettuIcon.Check, size = 16.dp, tint = colors.ok)
        SubagentState.FAILED -> KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.dangerStrong)
        SubagentState.STOPPED -> Unit
    }
}

/**
 * `Magpie · opencode GLM-5.2 High · 14 tools · 2m 10s`. Where that is too long the time goes first, then the
 * tools, and then what [ModelWithOrigin] gives up; in large text it wraps after the model instead.
 */
@Composable
private fun SubagentLine(
    names: SubagentNames?,
    word: String?,
    wordColor: Color,
    tools: String?,
    time: String?,
    wraps: Boolean,
    reading: Boolean,
) {
    val colors = Palette.colors
    val style = KettuType.facts.tabular
    if (names == null && word == null && tools == null && time == null) {
        // Keeps the row's height for what is still to come.
        if (reading) Text(text = "", style = style)
        return
    }

    fun rest(vararg parts: String?): AnnotatedString = buildAnnotatedString {
        for (part in parts) {
            if (part == null) continue
            if (length > 0) append(DOT)
            if (part == word) withStyle(SpanStyle(color = wordColor)) { append(part) } else append(part)
        }
    }

    val all = rest(word, tools, time)
    val rests = listOf(all, rest(word, tools), rest(word)).filter { it.isNotEmpty() }.distinct()
    Layout(
        contents = listOf(
            {
                names?.model?.let { model ->
                    ModelWithOrigin(
                        origin = names.origin,
                        name = model,
                        nameStyle = style.copy(fontWeight = FontWeight.Medium),
                        quietStyle = style,
                        quietColor = colors.ink3,
                        nameColor = colors.ink2,
                        effort = names.effort,
                    )
                }
            },
            {
                for (rest in rests) {
                    Text(
                        text = if (names != null) buildAnnotatedString { append(DOT); append(rest) } else rest,
                        style = style,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            },
            {
                if (wraps) {
                    modelText(names, colors.ink2, colors.ink3)?.let { Text(text = it, style = style, color = colors.ink3) }
                    if (all.isNotEmpty()) Text(text = all, style = style, color = colors.ink3)
                }
            },
        ),
    ) { (models, facts, lines), constraints ->
        val loose = constraints.copy(minWidth = 0, minHeight = 0)
        val model = models.firstOrNull()
        fun width(part: Measurable?) = part?.maxIntrinsicWidth(Constraints.Infinity) ?: 0
        val room = minOf(loose.maxWidth, width(model) + width(facts.firstOrNull()))
        fun fits(fact: Measurable?) = width(model) + width(fact) <= room
        if (lines.isNotEmpty() && !fits(facts.firstOrNull())) {
            val placed = lines.map { it.measure(loose) }
            return@Layout layout(placed.maxOf { it.width }, placed.sumOf { it.height }) {
                var y = 0
                for (line in placed) {
                    line.placeRelative(0, y)
                    y += line.height
                }
            }
        }
        // The state's word always stays, and so does the last fact where there is no model.
        val shown = facts.firstOrNull(::fits) ?: facts.lastOrNull().takeIf { word != null || model == null }
        val end = shown?.measure(loose)
        val start = model?.measure(loose.copy(maxWidth = (room - (end?.width ?: 0)).coerceAtLeast(0)))
        val width = (start?.width ?: 0) + (end?.width ?: 0)
        layout(width, maxOf(start?.height ?: 0, end?.height ?: 0)) {
            start?.placeRelative(0, 0)
            end?.placeRelative(start?.width ?: 0, 0)
        }
    }
}

private const val DOT = " · "
