package cn.sparkon.tutti.ui.swarm

import androidx.compose.foundation.Canvas
import androidx.compose.foundation.ExperimentalFoundationApi
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.combinedClickable
import androidx.compose.foundation.gestures.detectTapGestures
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.ExperimentalLayoutApi
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.material3.DropdownMenu
import androidx.compose.material3.DropdownMenuItem
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Slider
import androidx.compose.material3.SliderDefaults
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.geometry.Offset
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.Path
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.graphics.StrokeCap
import androidx.compose.ui.graphics.drawscope.Stroke
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.input.pointer.pointerInput
import androidx.compose.ui.platform.LocalHapticFeedback
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.isActive
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.KettuSwitch
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.live.TurnDots
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.model.SwarmCoordinatorPrompts
import sh.kettu.kit.model.SwarmGraphEdge
import sh.kettu.kit.model.SwarmMember
import sh.kettu.kit.model.SwarmMemberState
import sh.kettu.kit.model.SwarmPost
import sh.kettu.kit.model.SwarmPostKind
import sh.kettu.kit.model.SwarmPostToken
import sh.kettu.kit.model.SwarmSnapshot
import sh.kettu.kit.model.SwarmStatus
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale
import kotlin.math.PI
import kotlin.math.atan2
import kotlin.math.cos
import kotlin.math.hypot
import kotlin.math.sin

// ============================================================================
// Full Swarm Control Screen: Board / Members / Graph Tabs + Member DM
// (1:1 parity with hi-fi `g6-live/swarm*.html` & iOS PR #222 SwarmPanelView)
// ============================================================================

private enum class SwarmTab { Board, Members, Graph }

/**
 * Full Swarm panel screen with live `Board`, `Members`, and interactive `Graph` tabs,
 * plus drill-down into [SwarmMemberDMScreen].
 */
@Composable
fun SwarmPanelScreen(
    app: AppModel,
    host: HostModel,
    sessionRef: SessionRef,
    onBack: () -> Unit,
    onNavigate: (AppRoute) -> Unit,
    embedded: Boolean = false,
) {
    val colors = Palette.colors
    val holder = rememberSwarmSessionState(host = host, sessionId = sessionRef.sessionId)
    val swarm = holder.swarm

    var activeTab by remember(sessionRef) { mutableStateOf(SwarmTab.Board) }
    var selectedMemberName by remember(sessionRef) { mutableStateOf<String?>(null) }

    LaunchedEffect(swarm?.latestPost?.seq) {
        holder.markAllRead()
    }

    fun prefillCoordinatorDraft(prompt: String) {
        val coordSessionId = holder.swarmState.resolvedCoordinatorSessionId ?: sessionRef.sessionId
        val coordRef = SessionRef(host.id, coordSessionId)
        val coordSession = host.sessionModel(coordSessionId)
        val cur = coordSession.state.value.draft
        val next = if (cur.isEmpty() || cur.last().isWhitespace()) cur + prompt else "$cur $prompt"
        coordSession.updateDraft(next)
        app.showToast(KettuStrings.t("Added to Coordinator composer"))
        if (coordSessionId != sessionRef.sessionId) {
            onNavigate(AppRoute.Session(coordRef))
        } else {
            onBack()
        }
    }

    // Drill-down to Member DM view
    val openMember = selectedMemberName?.let { name -> swarm?.member(name) }
    if (swarm != null && openMember != null) {
        SwarmMemberDMScreen(
            app = app,
            host = host,
            swarm = swarm,
            member = openMember,
            onBack = { selectedMemberName = null },
            onOpenMemberSession = { targetSessionId ->
                onNavigate(AppRoute.Session(SessionRef(host.id, targetSessionId)))
            },
            onRequestModelSwitch = { member ->
                selectedMemberName = null
                prefillCoordinatorDraft(SwarmCoordinatorPrompts.switchModelPrompt(member.name))
            },
            onBackToCoordinator = {
                selectedMemberName = null
                val coordId = swarm.coordinatorSessionId ?: holder.swarmState.resolvedCoordinatorSessionId
                if (coordId != null && coordId != sessionRef.sessionId) {
                    onNavigate(AppRoute.Session(SessionRef(host.id, coordId)))
                } else {
                    onBack()
                }
            },
        )
        return
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding(),
    ) {
        if (!embedded) {
            SecondaryTopBar(
                title = swarm?.title?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Swarm"),
                subtitle = if (swarm != null) {
                    KettuStrings.tf("%lld active · %lld standby", swarm.activeCount, swarm.standbyCount)
                } else {
                    host.state.collectAsState().value.name
                },
                onBack = onBack,
            )
        }

        when {
            holder.loading && swarm == null -> {
                Box(modifier = Modifier.weight(1f).fillMaxWidth(), contentAlignment = Alignment.Center) {
                    TurnDots(size = 20.dp, color = colors.fox, animated = true)
                }
            }
            swarm == null -> {
                Box(modifier = Modifier.weight(1f).fillMaxWidth().padding(28.dp), contentAlignment = Alignment.Center) {
                    Column(horizontalAlignment = Alignment.CenterHorizontally, verticalArrangement = Arrangement.spacedBy(8.dp)) {
                        KettuIconView(icon = KettuIcon.Share, size = 32.dp, tint = colors.faint)
                        Text(text = KettuStrings.t("No active swarm"), style = KettuType.navTitle, color = colors.ink)
                        Text(
                            text = KettuStrings.t("Start a swarm with /swarm in the session to coordinate agents on a shared board."),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            }
            else -> {
                // Header overview: goal, progress bar, workstream pills
                SwarmOverviewHeader(swarm = swarm)

                // Board / Members / Graph segmented control
                Box(modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp)) {
                    KettuSegmentedControl(
                        options = listOf(
                            SwarmTab.Board to "${KettuStrings.t("Board")} (${swarm.posts.size})",
                            SwarmTab.Members to "${KettuStrings.t("Members")} (${swarm.aliveCount})",
                            SwarmTab.Graph to KettuStrings.t("Graph"),
                        ),
                        selected = activeTab,
                        onSelect = { activeTab = it },
                        modifier = Modifier.fillMaxWidth(),
                    )
                }

                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

                Box(modifier = Modifier.weight(1f).fillMaxWidth()) {
                    when (activeTab) {
                        SwarmTab.Board -> SwarmBoardTab(
                            swarm = swarm,
                            seenSeq = holder.seenPostSeq,
                            onOpenMember = { name -> selectedMemberName = name },
                        )
                        SwarmTab.Members -> SwarmMembersTab(
                            swarm = swarm,
                            onSelectMember = { member -> selectedMemberName = member.name },
                            onOpenSession = { targetSessionId ->
                                onNavigate(AppRoute.Session(SessionRef(host.id, targetSessionId)))
                            },
                            onSwitchModel = { member ->
                                prefillCoordinatorDraft(SwarmCoordinatorPrompts.switchModelPrompt(member.name))
                            },
                            onRemoveMember = { member ->
                                prefillCoordinatorDraft(SwarmCoordinatorPrompts.removeMemberPrompt(member.name))
                            },
                        )
                        SwarmTab.Graph -> SwarmGraphTab(
                            swarm = swarm,
                            onOpenMember = { name -> selectedMemberName = name },
                        )
                    }
                }
            }
        }
    }
}

@Composable
private fun SwarmOverviewHeader(swarm: SwarmSnapshot) {
    val colors = Palette.colors
    val overview = swarm.overview
    val isLive = swarm.activeCount > 0 && swarm.status == SwarmStatus.ACTIVE

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .background(colors.desk)
            .padding(horizontal = 16.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            if (isLive) {
                TurnDots(size = 12.dp, color = colors.paneAgent, animated = true)
            }
            KettuTag(
                text = when {
                    swarm.status == SwarmStatus.DONE -> KettuStrings.t("Done")
                    isLive -> KettuStrings.t("Live")
                    else -> KettuStrings.t("Idle")
                },
                color = when {
                    swarm.status == SwarmStatus.DONE -> colors.ok
                    isLive -> colors.paneAgentInk
                    else -> colors.ink2
                },
                background = when {
                    swarm.status == SwarmStatus.DONE -> colors.ok.copy(alpha = 0.14f)
                    isLive -> colors.paneAgent.copy(alpha = 0.14f)
                    else -> colors.subtle
                },
            )
            Text(
                text = KettuStrings.tf("%lld active · %lld standby", swarm.activeCount, swarm.standbyCount),
                style = KettuType.facts,
                color = colors.ink2,
                modifier = Modifier.weight(1f),
            )
            overview?.progressPercent?.let { pct ->
                Text(
                    text = "$pct%",
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.control,
                )
            }
        }

        overview?.goal?.takeIf { it.isNotBlank() }?.let { goal ->
            Text(
                text = goal,
                style = KettuType.facts,
                color = colors.ink,
                maxLines = 3,
                overflow = TextOverflow.Ellipsis,
            )
        }

        overview?.progress?.let { frac ->
            Box(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(5.dp)
                    .clip(CircleShape)
                    .background(colors.line),
            ) {
                Box(
                    modifier = Modifier
                        .fillMaxWidth(frac.toFloat().coerceIn(0f, 1f))
                        .height(5.dp)
                        .clip(CircleShape)
                        .background(if (swarm.status == SwarmStatus.DONE) colors.ok else colors.control),
                )
            }
        }

        if (!overview?.workstreams.isNullOrEmpty()) {
            Row(
                modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                overview!!.workstreams.forEach { ws ->
                    val done = ws.status.equals("done", ignoreCase = true)
                    val running = ws.status.equals("running", ignoreCase = true) || ws.status.equals("in_progress", ignoreCase = true)
                    KettuTag(
                        text = ws.title,
                        color = when {
                            done -> colors.ok
                            running -> colors.primaryInk
                            else -> colors.ink2
                        },
                        background = when {
                            done -> colors.ok.copy(alpha = 0.14f)
                            running -> colors.primaryBg
                            else -> colors.card
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun SwarmBoardTab(
    swarm: SwarmSnapshot,
    seenSeq: Int,
    onOpenMember: (String) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val listState = rememberLazyListState()
    var query by remember { mutableStateOf("") }
    var followLatest by remember { mutableStateOf(true) }
    var selectedChannel by remember { mutableStateOf<String?>(null) }
    var memberFilter by remember { mutableStateOf<String?>(null) }

    val channels = remember(swarm.effectiveChannels) { swarm.effectiveChannels }
    val memberMap = remember(swarm.members) { swarm.members.associateBy { it.name } }

    val filteredPosts = remember(swarm.posts, query, selectedChannel, memberFilter) {
        val q = query.trim().lowercase(Locale.ROOT)
        swarm.posts.sortedBy { it.seq }.filter { post ->
            if (selectedChannel != null && post.effectiveChannel != selectedChannel) return@filter false
            if (memberFilter != null) {
                val m = memberFilter!!
                val matchesMember = post.from.equals(m, ignoreCase = true) ||
                    post.resolvedMentions.any { it.equals(m, ignoreCase = true) }
                if (!matchesMember) return@filter false
            }
            if (q.isNotEmpty()) {
                val hay = "${post.from} ${post.text} #${post.seq}".lowercase(Locale.ROOT)
                if (q !in hay) return@filter false
            }
            true
        }
    }

    LaunchedEffect(filteredPosts.size, followLatest) {
        if (followLatest && filteredPosts.isNotEmpty()) {
            listState.animateScrollToItem(filteredPosts.lastIndex)
        }
    }

    Column(modifier = Modifier.fillMaxSize()) {
        // Search + Follow KettuSwitch + Channel chips
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Row(
                    modifier = Modifier
                        .weight(1f)
                        .clip(RoundedCornerShape(10.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                        .padding(horizontal = 10.dp, vertical = 7.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Search, size = 14.dp, tint = colors.ink3)
                    Box(modifier = Modifier.weight(1f)) {
                        if (query.isEmpty()) {
                            Text(KettuStrings.t("Search board…"), style = KettuType.facts, color = colors.faint)
                        }
                        BasicTextField(
                            value = query,
                            onValueChange = { query = it },
                            singleLine = true,
                            textStyle = KettuType.facts.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    if (query.isNotEmpty()) {
                        KettuIconView(
                            icon = KettuIcon.XCircle,
                            size = 14.dp,
                            tint = colors.ink3,
                            modifier = Modifier.clickable { query = "" },
                        )
                    }
                }
                Text(text = KettuStrings.t("Follow"), style = KettuType.tag, color = colors.ink2)
                KettuSwitch(checked = followLatest, onCheckedChange = { followLatest = it })
            }

            if (channels.size > 1 || memberFilter != null) {
                Row(
                    modifier = Modifier.fillMaxWidth().horizontalScroll(rememberScrollState()),
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    if (channels.size > 1) {
                        SwarmFilterChip(
                            label = KettuStrings.t("All"),
                            selected = selectedChannel == null,
                            onClick = { selectedChannel = null },
                        )
                        channels.forEach { ch ->
                            SwarmFilterChip(
                                label = "#$ch",
                                selected = selectedChannel == ch,
                                onClick = { selectedChannel = if (selectedChannel == ch) null else ch },
                            )
                        }
                    }
                    if (memberFilter != null) {
                        SwarmFilterChip(
                            label = "@$memberFilter ×",
                            selected = true,
                            onClick = { memberFilter = null },
                        )
                    }
                }
            }
        }

        if (filteredPosts.isEmpty()) {
            Box(modifier = Modifier.weight(1f).fillMaxWidth().padding(24.dp), contentAlignment = Alignment.Center) {
                Text(text = KettuStrings.t("No board messages yet"), style = KettuType.facts, color = colors.ink3)
            }
        } else {
            LazyColumn(
                state = listState,
                modifier = Modifier.weight(1f).fillMaxWidth(),
                contentPadding = PaddingValues(horizontal = 16.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                var insertedUnreadDivider = false
                filteredPosts.forEach { post ->
                    if (!insertedUnreadDivider && seenSeq > 0 && post.seq > seenSeq) {
                        insertedUnreadDivider = true
                        item(key = "unread_divider") {
                            Row(
                                modifier = Modifier.fillMaxWidth().padding(vertical = 4.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.control)
                                Text(
                                    text = KettuStrings.t("New messages"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.control,
                                )
                                HorizontalDivider(modifier = Modifier.weight(1f), thickness = 0.5.dp, color = colors.control)
                            }
                        }
                    }
                    item(key = "post_${post.seq}") {
                        SwarmPostCard(
                            post = post,
                            memberMap = memberMap,
                            onTapAuthor = { onOpenMember(post.from) },
                            onTapMention = { mentioned ->
                                if (mentioned.equals("all", ignoreCase = true)) {
                                    memberFilter = null
                                } else {
                                    memberFilter = if (memberFilter == mentioned) null else mentioned
                                }
                            },
                            onTapSeq = { targetSeq ->
                                val idx = filteredPosts.indexOfFirst { it.seq == targetSeq }
                                if (idx >= 0) {
                                    followLatest = false
                                    scope.launch { listState.animateScrollToItem(idx) }
                                }
                            },
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalLayoutApi::class)
@Composable
internal fun SwarmPostCard(
    post: SwarmPost,
    memberMap: Map<String, SwarmMember>,
    onTapAuthor: (() -> Unit)? = null,
    onTapMention: (String) -> Unit,
    onTapSeq: (Int) -> Unit,
) {
    val colors = Palette.colors
    val author = memberMap[post.from]
    val tokens = remember(post.text) { SwarmPostToken.tokenize(post.text) }

    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(12.dp)) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = "@${post.from}",
                style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                color = if (author?.isCoordinator == true) colors.primaryInk else colors.ink,
                modifier = Modifier
                    .clip(RoundedCornerShape(6.dp))
                    .then(if (onTapAuthor != null) Modifier.clickable(onClick = onTapAuthor) else Modifier),
            )
            val modelLabel = post.fromModel ?: author?.shortModel
            if (!modelLabel.isNullOrBlank()) {
                KettuTag(text = modelLabel, color = colors.ink3, background = colors.subtle)
            }
            if (post.kind != null && post.kind != SwarmPostKind.POST) {
                KettuTag(
                    text = post.kind!!.rawValue.replace('_', ' '),
                    color = when (post.kind) {
                        SwarmPostKind.FINDING, SwarmPostKind.DECISION -> colors.primaryInk
                        SwarmPostKind.BRIEF -> colors.violet
                        else -> colors.ink2
                    },
                    background = when (post.kind) {
                        SwarmPostKind.FINDING, SwarmPostKind.DECISION -> colors.primaryBg
                        SwarmPostKind.BRIEF -> colors.violetTint
                        else -> colors.subtle
                    },
                )
            }
            Spacer(Modifier.weight(1f))
            Text(
                text = "#${post.seq}",
                fontFamily = KettuMonoFont,
                style = KettuType.tag,
                color = colors.faint,
            )
            if (post.at > 0.0) {
                Text(
                    text = formatSwarmClock(post.at),
                    style = KettuType.tag,
                    color = colors.faint,
                )
            }
        }
        Spacer(Modifier.height(6.dp))
        FlowRow(
            horizontalArrangement = Arrangement.spacedBy(4.dp),
            verticalArrangement = Arrangement.spacedBy(4.dp),
        ) {
            tokens.forEach { tok ->
                when (tok) {
                    is SwarmPostToken.Plain -> {
                        Text(text = tok.text, style = KettuType.body, color = colors.ink)
                    }
                    is SwarmPostToken.Mention -> {
                        Text(
                            text = "@${tok.name}",
                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.primaryBg)
                                .clickable { onTapMention(tok.name) }
                                .padding(horizontal = 5.dp, vertical = 1.dp),
                        )
                    }
                    is SwarmPostToken.SeqRef -> {
                        Text(
                            text = "#${tok.seq}",
                            fontFamily = KettuMonoFont,
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.control,
                            modifier = Modifier
                                .clip(RoundedCornerShape(6.dp))
                                .background(colors.controlTint)
                                .clickable { onTapSeq(tok.seq) }
                                .padding(horizontal = 5.dp, vertical = 1.dp),
                        )
                    }
                    is SwarmPostToken.Code -> {
                        Text(
                            text = tok.text,
                            fontFamily = KettuMonoFont,
                            fontSize = 12.sp,
                            color = colors.ink,
                            modifier = Modifier
                                .clip(RoundedCornerShape(5.dp))
                                .background(colors.subtle)
                                .padding(horizontal = 5.dp, vertical = 1.dp),
                        )
                    }
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SwarmMembersTab(
    swarm: SwarmSnapshot,
    onSelectMember: (SwarmMember) -> Unit,
    onOpenSession: (String) -> Unit,
    onSwitchModel: (SwarmMember) -> Unit,
    onRemoveMember: (SwarmMember) -> Unit,
) {
    val colors = Palette.colors
    val haptic = LocalHapticFeedback.current
    var query by remember { mutableStateOf("") }
    var showRemoved by remember { mutableStateOf(false) }

    val filtered = remember(swarm.members, query) {
        val q = query.trim().lowercase(Locale.ROOT)
        if (q.isEmpty()) swarm.members
        else swarm.members.filter { m ->
            m.name.lowercase(Locale.ROOT).contains(q) ||
                m.model?.lowercase(Locale.ROOT)?.contains(q) == true ||
                m.brief?.lowercase(Locale.ROOT)?.contains(q) == true
        }
    }
    val coordinators = remember(filtered) { filtered.filter { it.isCoordinator } }
    val working = remember(filtered) { filtered.filter { !it.isCoordinator && it.state == SwarmMemberState.WORKING } }
    val standby = remember(filtered) { filtered.filter { !it.isCoordinator && it.isStandby } }
    val removed = remember(filtered) { filtered.filter { !it.isCoordinator && it.state == SwarmMemberState.KILLED } }

    LazyColumn(
        modifier = Modifier.fillMaxSize(),
        contentPadding = PaddingValues(16.dp),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        item(key = "member_search") {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(10.dp))
                    .background(colors.subtle)
                    .border(0.5.dp, colors.line, RoundedCornerShape(10.dp))
                    .padding(horizontal = 10.dp, vertical = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                KettuIconView(icon = KettuIcon.Search, size = 14.dp, tint = colors.ink3)
                Box(modifier = Modifier.weight(1f)) {
                    if (query.isEmpty()) {
                        Text(KettuStrings.t("Filter members…"), style = KettuType.facts, color = colors.faint)
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = { query = it },
                        singleLine = true,
                        textStyle = KettuType.facts.copy(color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
            }
        }

        if (coordinators.isNotEmpty()) {
            item(key = "hdr_coord") { KettuSectionHeader(title = KettuStrings.t("Coordinator")) }
            items(coordinators, key = { "c_${it.name}" }) { member ->
                SwarmMemberRow(member, onSelectMember, onOpenSession, onSwitchModel, onRemoveMember, haptic)
            }
        }
        if (working.isNotEmpty()) {
            item(key = "hdr_working") { KettuSectionHeader(title = KettuStrings.t("Working")) }
            items(working, key = { "w_${it.name}" }) { member ->
                SwarmMemberRow(member, onSelectMember, onOpenSession, onSwitchModel, onRemoveMember, haptic)
            }
        }
        if (standby.isNotEmpty()) {
            item(key = "hdr_standby") { KettuSectionHeader(title = KettuStrings.t("Standby · idle at zero cost")) }
            items(standby, key = { "s_${it.name}" }) { member ->
                SwarmMemberRow(member, onSelectMember, onOpenSession, onSwitchModel, onRemoveMember, haptic)
            }
        }
        if (removed.isNotEmpty()) {
            item(key = "hdr_removed") {
                Row(
                    modifier = Modifier
                        .fillMaxWidth()
                        .clickable { showRemoved = !showRemoved }
                        .padding(vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                ) {
                    Text(
                        text = "${KettuStrings.t("Removed")} (${removed.size})",
                        style = KettuType.section,
                        color = colors.ink3,
                        modifier = Modifier.weight(1f),
                    )
                    KettuIconView(
                        icon = if (showRemoved) KettuIcon.ChevronUp else KettuIcon.ChevronDown,
                        size = 15.dp,
                        tint = colors.ink3,
                    )
                }
            }
            if (showRemoved) {
                items(removed, key = { "r_${it.name}" }) { member ->
                    SwarmMemberRow(member, onSelectMember, onOpenSession, onSwitchModel, onRemoveMember, haptic)
                }
            }
        }
    }
}

@OptIn(ExperimentalFoundationApi::class)
@Composable
private fun SwarmMemberRow(
    member: SwarmMember,
    onSelect: (SwarmMember) -> Unit,
    onOpenSession: (String) -> Unit,
    onSwitchModel: (SwarmMember) -> Unit,
    onRemove: (SwarmMember) -> Unit,
    haptic: androidx.compose.ui.hapticfeedback.HapticFeedback,
) {
    val colors = Palette.colors
    var menuOpen by remember(member.name) { mutableStateOf(false) }
    val killed = member.state == SwarmMemberState.KILLED

    Box {
        KettuCard(
            modifier = Modifier
                .fillMaxWidth()
                .alpha(if (killed) 0.55f else 1f)
                .combinedClickable(
                    onClick = { onSelect(member) },
                    onLongClick = {
                        haptic.performHapticFeedback(HapticFeedbackType.LongPress)
                        menuOpen = true
                    },
                ),
            padding = PaddingValues(13.dp),
        ) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(34.dp)
                        .clip(RoundedCornerShape(10.dp))
                        .background(
                            when {
                                member.state == SwarmMemberState.WORKING -> colors.paneAgent.copy(alpha = 0.14f)
                                member.isCoordinator -> colors.primaryBg
                                else -> colors.subtle
                            },
                        ),
                    contentAlignment = Alignment.Center,
                ) {
                    if (member.state == SwarmMemberState.WORKING) {
                        TurnDots(size = 13.dp, color = colors.paneAgent, animated = true)
                    } else {
                        KettuIconView(
                            icon = if (member.isCoordinator) KettuIcon.Share else KettuIcon.Bot,
                            size = 17.dp,
                            tint = if (member.isCoordinator) colors.primaryInk else colors.iconInk,
                        )
                    }
                }
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Row(verticalAlignment = Alignment.CenterVertically, horizontalArrangement = Arrangement.spacedBy(6.dp)) {
                        Text(
                            text = "@${member.name}",
                            style = KettuType.rowTitle.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        member.shortModel?.let { m ->
                            KettuTag(text = m, color = colors.ink3, background = colors.subtle)
                        }
                        member.workspace?.let { ws ->
                            KettuTag(text = ws.rawValue, color = colors.primaryInk, background = colors.primaryBg)
                        }
                    }
                    member.brief?.takeIf { it.isNotBlank() }?.let { brief ->
                        Text(
                            text = brief,
                            style = KettuType.facts,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Box(
                    modifier = Modifier
                        .size(28.dp)
                        .clip(CircleShape)
                        .clickable { menuOpen = true },
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.More, size = 15.dp, tint = colors.ink3)
                }
            }
        }

        DropdownMenu(
            expanded = menuOpen,
            onDismissRequest = { menuOpen = false },
            modifier = Modifier.background(colors.card),
        ) {
            member.sessionId?.takeIf { it.isNotBlank() }?.let { sid ->
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Open session"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.External, size = 16.dp, tint = colors.iconInk) },
                    onClick = { menuOpen = false; onOpenSession(sid) },
                )
            }
            if (!member.isCoordinator && !killed) {
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Switch model…"), style = KettuType.body, color = colors.ink) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Swap, size = 16.dp, tint = colors.control) },
                    onClick = { menuOpen = false; onSwitchModel(member) },
                )
                DropdownMenuItem(
                    text = { Text(KettuStrings.t("Remove"), style = KettuType.body, color = colors.dangerStrong) },
                    leadingIcon = { KettuIconView(icon = KettuIcon.Trash, size = 16.dp, tint = colors.dangerStrong) },
                    onClick = { menuOpen = false; onRemove(member) },
                )
            }
        }
    }
}

@Composable
private fun SwarmGraphTab(
    swarm: SwarmSnapshot,
    onOpenMember: (String) -> Unit,
) {
    val colors = Palette.colors
    val sortedPosts = remember(swarm.posts) { swarm.posts.sortedBy { it.seq } }
    val totalSteps = sortedPosts.size
    var stepIndex by remember(totalSteps) { mutableIntStateOf(totalSteps.coerceAtLeast(0)) }
    var playing by remember { mutableStateOf(false) }
    var focusedMember by remember { mutableStateOf<String?>(null) }

    LaunchedEffect(playing, totalSteps) {
        if (!playing || totalSteps == 0) return@LaunchedEffect
        if (stepIndex >= totalSteps) stepIndex = 1
        while (isActive && playing) {
            delay(900)
            if (stepIndex < totalSteps) {
                stepIndex += 1
            } else {
                playing = false
            }
        }
    }

    val currentPost = remember(sortedPosts, stepIndex) {
        if (stepIndex in 1..sortedPosts.size) sortedPosts[stepIndex - 1] else sortedPosts.lastOrNull()
    }
    val edges = remember(swarm.members, sortedPosts, currentPost?.seq, stepIndex, totalSteps) {
        val capSeq = if (stepIndex < totalSteps) currentPost?.seq else null
        SwarmGraphEdge.build(swarm.members, sortedPosts, upToSeq = capSeq)
    }
    val memberMap = remember(swarm.members) { swarm.members.associateBy { it.name } }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .padding(16.dp),
        verticalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        // Playback scrubber bar
        if (totalSteps > 0) {
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(horizontal = 12.dp, vertical = 8.dp)) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(32.dp)
                            .clip(CircleShape)
                            .background(colors.primaryBg)
                            .clickable { playing = !playing },
                        contentAlignment = Alignment.Center,
                    ) {
                        KettuIconView(
                            icon = if (playing) KettuIcon.Pause else KettuIcon.Play,
                            size = 15.dp,
                            tint = colors.primaryInk,
                        )
                    }
                    Slider(
                        value = stepIndex.toFloat().coerceIn(1f, totalSteps.toFloat()),
                        onValueChange = {
                            playing = false
                            stepIndex = it.toInt().coerceIn(1, totalSteps)
                        },
                        valueRange = 1f..totalSteps.toFloat().coerceAtLeast(1f),
                        colors = SliderDefaults.colors(
                            thumbColor = colors.control,
                            activeTrackColor = colors.control,
                            inactiveTrackColor = colors.line,
                        ),
                        modifier = Modifier.weight(1f),
                    )
                    Text(
                        text = "#${currentPost?.seq ?: stepIndex}/$totalSteps",
                        fontFamily = KettuMonoFont,
                        style = KettuType.tag,
                        color = colors.ink2,
                    )
                    if (stepIndex < totalSteps) {
                        Text(
                            text = KettuStrings.t("Live"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                            modifier = Modifier
                                .clip(CircleShape)
                                .background(colors.primaryBg)
                                .clickable {
                                    playing = false
                                    stepIndex = totalSteps
                                }
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                }
            }
        }

        // Directed Bezier communication graph canvas
        KettuCard(
            modifier = Modifier
                .fillMaxWidth()
                .weight(1f),
            padding = PaddingValues(10.dp),
        ) {
            val members = swarm.members
            if (members.isEmpty()) {
                Box(modifier = Modifier.fillMaxSize(), contentAlignment = Alignment.Center) {
                    Text(text = KettuStrings.t("No members yet"), style = KettuType.facts, color = colors.ink3)
                }
            } else {
                var nodeCenters by remember(members) { mutableStateOf<Map<String, Offset>>(emptyMap()) }
                Box(modifier = Modifier.fillMaxSize()) {
                    Canvas(
                        modifier = Modifier
                            .fillMaxSize()
                            .pointerInput(members, nodeCenters) {
                                detectTapGestures { tap ->
                                    val hit = nodeCenters.entries.minByOrNull { (_, c) -> hypot(c.x - tap.x, c.y - tap.y) }
                                    if (hit != null && hypot(hit.value.x - tap.x, hit.value.y - tap.y) <= 44.dp.toPx()) {
                                        focusedMember = if (focusedMember == hit.key) null else hit.key
                                    } else {
                                        focusedMember = null
                                    }
                                }
                            },
                    ) {
                        val cx = size.width / 2f
                        val cy = size.height / 2f
                        val radius = (minOf(size.width, size.height) * 0.34f).coerceAtLeast(56f)
                        val positions = LinkedHashMap<String, Offset>()
                        members.forEachIndexed { idx, m ->
                            if (m.isCoordinator && members.size > 2) {
                                positions[m.name] = Offset(cx, cy)
                            } else {
                                val angle = -PI / 2.0 + (2.0 * PI * idx / members.size)
                                positions[m.name] = Offset(
                                    x = cx + (radius * cos(angle)).toFloat(),
                                    y = cy + (radius * sin(angle)).toFloat(),
                                )
                            }
                        }
                        nodeCenters = positions

                        // Draw curved directed Bezier edges
                        edges.forEach { edge ->
                            val start = positions[edge.from] ?: return@forEach
                            val end = positions[edge.to] ?: return@forEach
                            val isHighlighted = focusedMember == null ||
                                edge.from == focusedMember ||
                                edge.to == focusedMember
                            val isActiveStepEdge = currentPost != null && edge.lastSeq == currentPost.seq
                            val strokeColor = when {
                                isActiveStepEdge -> colors.paneAgent
                                isHighlighted -> colors.control.copy(alpha = 0.65f)
                                else -> colors.line.copy(alpha = 0.25f)
                            }
                            val dx = end.x - start.x
                            val dy = end.y - start.y
                            val dist = hypot(dx, dy).coerceAtLeast(1f)
                            val nx = -dy / dist
                            val ny = dx / dist
                            val curveOffset = 22f
                            val ctrl = Offset((start.x + end.x) / 2f + nx * curveOffset, (start.y + end.y) / 2f + ny * curveOffset)
                            val path = Path().apply {
                                moveTo(start.x, start.y)
                                quadraticTo(ctrl.x, ctrl.y, end.x, end.y)
                            }
                            drawPath(
                                path = path,
                                color = strokeColor,
                                style = Stroke(
                                    width = (1.5f + edge.count.coerceAtMost(4) * 0.6f).dp.toPx(),
                                    cap = StrokeCap.Round,
                                ),
                            )
                            // Arrowhead near target node
                            val angle = atan2((end.y - ctrl.y).toDouble(), (end.x - ctrl.x).toDouble())
                            val nodeR = 20.dp.toPx()
                            val tip = Offset(
                                end.x - (nodeR * cos(angle)).toFloat(),
                                end.y - (nodeR * sin(angle)).toFloat(),
                            )
                            val arrowLen = 8.dp.toPx()
                            val left = Offset(
                                tip.x - (arrowLen * cos(angle - 0.45)).toFloat(),
                                tip.y - (arrowLen * sin(angle - 0.45)).toFloat(),
                            )
                            val right = Offset(
                                tip.x - (arrowLen * cos(angle + 0.45)).toFloat(),
                                tip.y - (arrowLen * sin(angle + 0.45)).toFloat(),
                            )
                            drawLine(strokeColor, tip, left, strokeWidth = 2.dp.toPx(), cap = StrokeCap.Round)
                            drawLine(strokeColor, tip, right, strokeWidth = 2.dp.toPx(), cap = StrokeCap.Round)
                        }

                        // Draw member nodes
                        members.forEach { m ->
                            val c = positions[m.name] ?: return@forEach
                            val dimmed = focusedMember != null && focusedMember != m.name &&
                                edges.none { (it.from == focusedMember && it.to == m.name) || (it.to == focusedMember && it.from == m.name) }
                            val ringColor = when {
                                m.state == SwarmMemberState.WORKING -> colors.paneAgent
                                m.isCoordinator -> colors.control
                                m.state == SwarmMemberState.KILLED -> colors.faint
                                else -> colors.lineStrong
                            }.copy(alpha = if (dimmed) 0.28f else 1f)
                            drawCircle(color = colors.card, radius = 18.dp.toPx(), center = c)
                            drawCircle(
                                color = ringColor,
                                radius = 18.dp.toPx(),
                                center = c,
                                style = Stroke(width = if (focusedMember == m.name) 3.dp.toPx() else 2.dp.toPx()),
                            )
                            drawCircle(
                                color = ringColor.copy(alpha = if (dimmed) 0.12f else 0.18f),
                                radius = 14.dp.toPx(),
                                center = c,
                            )
                        }
                    }

                    // Member legend strip at bottom of graph card for quick focus / DM jump
                    Row(
                        modifier = Modifier
                            .align(Alignment.BottomCenter)
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState())
                            .padding(horizontal = 4.dp, vertical = 2.dp),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        members.forEach { m ->
                            val focused = focusedMember == m.name
                            SwarmFilterChip(
                                label = "@${m.name}",
                                selected = focused,
                                onClick = {
                                    if (focused) onOpenMember(m.name) else focusedMember = m.name
                                },
                            )
                        }
                    }
                }
            }
        }

        // Active post card for the scrubbed step
        if (currentPost != null) {
            SwarmPostCard(
                post = currentPost,
                memberMap = memberMap,
                onTapAuthor = { onOpenMember(currentPost.from) },
                onTapMention = { m -> focusedMember = m },
                onTapSeq = { seq ->
                    val idx = sortedPosts.indexOfFirst { it.seq == seq }
                    if (idx >= 0) stepIndex = idx + 1
                },
            )
        }
    }
}

@Composable
private fun SwarmFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Box(
        modifier = Modifier
            .clip(CircleShape)
            .background(if (selected) colors.primaryBg else colors.subtle)
            .border(
                0.5.dp,
                if (selected) colors.control.copy(alpha = 0.4f) else colors.line,
                CircleShape,
            )
            .clickable(onClick = onClick)
            .padding(horizontal = 10.dp, vertical = 5.dp),
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
            color = if (selected) colors.primaryInk else colors.ink2,
            maxLines = 1,
        )
    }
}

private fun formatSwarmClock(epochMs: Double): String {
    val fmt = SimpleDateFormat("HH:mm", Locale.US)
    return fmt.format(Date(epochMs.toLong()))
}
