package cn.sparkon.tutti.ui.swarm

import androidx.compose.animation.AnimatedVisibility
import androidx.compose.animation.animateColorAsState
import androidx.compose.animation.core.LinearEasing
import androidx.compose.animation.core.RepeatMode
import androidx.compose.animation.core.animateFloat
import androidx.compose.animation.core.infiniteRepeatable
import androidx.compose.animation.core.rememberInfiniteTransition
import androidx.compose.animation.core.tween
import androidx.compose.animation.fadeIn
import androidx.compose.animation.fadeOut
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.FlowRow
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.width
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.itemsIndexed
import androidx.compose.foundation.lazy.rememberLazyListState
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.derivedStateOf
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
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import sh.kettu.kit.model.DEFAULT_SWARM_CHANNEL
import sh.kettu.kit.model.SwarmBoardMessage
import sh.kettu.kit.model.SwarmBoardMessageKind
import sh.kettu.kit.model.SubagentNames
import sh.kettu.kit.model.SwarmLaneAgent
import sh.kettu.kit.model.SwarmMemberColorKey
import sh.kettu.kit.model.swarmMemberColorOf
import sh.kettu.kit.model.stripSwarmPostTitle
import java.util.Locale

private fun boardMessageInvolves(message: SwarmBoardMessage, focusId: String): Boolean {
    if (message.from.equals(focusId, ignoreCase = true)) return true
    if (message.to.any { it.equals(focusId, ignoreCase = true) }) return true
    if (message.isToAll && !focusId.equals("you", ignoreCase = true)) return true
    return false
}

/**
 * Shared Swarm collaboration message board: member filter chip bar (`Everyone`, optional `You`,
 * member marks) + trailing `Live` indicator, followed by chronological message cards with
 * quote-reply navigation, recipient badges, expand-on-tap body, and `N new ↓` jump pill.
 */
@Composable
internal fun SwarmBoardSection(
    app: AppModel,
    agents: List<SwarmLaneAgent>,
    messages: List<SwarmBoardMessage>,
    modelByMember: Map<String, SubagentNames>,
    focusedAgentId: String?,
    live: Boolean,
    onSelectFocus: (String?) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val tokens = swarmVisualTokens()
    val scope = rememberCoroutineScope()

    val colorMap = remember(agents) {
        agents.associate { it.id.lowercase(Locale.ROOT) to it.colorKey }
    }
    val hasYouParticipant = remember(messages) {
        messages.any { m ->
            m.from.equals("you", ignoreCase = true) || m.to.any { it.equals("you", ignoreCase = true) }
        }
    }
    val messageById = remember(messages) { messages.associateBy { it.id } }

    val filteredMessages = remember(messages, focusedAgentId) {
        if (focusedAgentId == null) messages else messages.filter { boardMessageInvolves(it, focusedAgentId) }
    }

    var expandedMessageId by remember { mutableStateOf<String?>(null) }
    var flashedMessageId by remember { mutableStateOf<String?>(null) }
    val listState = rememberLazyListState()

    val isAtBottom by remember {
        derivedStateOf {
            val info = listState.layoutInfo
            val lastVisible = info.visibleItemsInfo.lastOrNull()?.index ?: return@derivedStateOf true
            lastVisible >= (info.totalItemsCount - 2).coerceAtLeast(0)
        }
    }

    var seenCount by remember(focusedAgentId) { mutableIntStateOf(filteredMessages.size) }
    val unreadNewCount = (filteredMessages.size - seenCount).coerceAtLeast(0)

    LaunchedEffect(filteredMessages.size, focusedAgentId) {
        if (filteredMessages.isEmpty()) {
            seenCount = 0
            return@LaunchedEffect
        }
        if (isAtBottom) {
            seenCount = filteredMessages.size
            listState.animateScrollToItem(filteredMessages.lastIndex)
        }
    }
    LaunchedEffect(isAtBottom, filteredMessages.size) {
        if (isAtBottom) {
            seenCount = filteredMessages.size
        }
    }

    // Clear flash highlight shortly after jumping to a quoted message.
    LaunchedEffect(flashedMessageId) {
        if (flashedMessageId != null) {
            delay(1300L)
            flashedMessageId = null
        }
    }

    Column(modifier = modifier.fillMaxSize()) {
        // Filter chip bar + trailing Live indicator
        SwarmBoardFilterBar(
            app = app,
            agents = agents,
            showYouChip = hasYouParticipant,
            focusedAgentId = focusedAgentId,
            live = live,
            onSelectFocus = onSelectFocus,
        )

        Box(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
        ) {
            if (filteredMessages.isEmpty()) {
                Box(
                    modifier = Modifier
                        .fillMaxSize()
                        .padding(horizontal = 20.dp, vertical = 28.dp),
                    contentAlignment = Alignment.TopCenter,
                ) {
                    Text(
                        text = if (live) {
                            KettuStrings.t("No messages yet — they'll appear here as the team works.")
                        } else {
                            KettuStrings.t("No messages yet.")
                        },
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            } else {
                val messageKeys = remember(filteredMessages) {
                    LazyListKeyUtils.uniqueScopedKeys("msg", filteredMessages) { it.id }
                }
                LazyColumn(
                    state = listState,
                    modifier = Modifier.fillMaxSize(),
                    contentPadding = PaddingValues(top = 4.dp, bottom = 20.dp),
                    verticalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    itemsIndexed(filteredMessages, key = { idx, _ -> messageKeys[idx] }) { _, msg ->
                        val replyTarget = msg.replyTo?.let { messageById[it] }
                        val expanded = expandedMessageId == msg.id
                        val flashed = flashedMessageId == msg.id
                        SwarmBoardMessageCard(
                            app = app,
                            message = msg,
                            replyTarget = replyTarget,
                            colorMap = colorMap,
                            senderModel = modelByMember[swarmMemberKey(msg.from)]?.text,
                            expanded = expanded,
                            flashed = flashed,
                            tokens = tokens,
                            onToggleExpand = {
                                expandedMessageId = if (expanded) null else msg.id
                            },
                            onJumpToMessage = { targetId ->
                                val idx = filteredMessages.indexOfFirst { it.id == targetId }
                                if (idx >= 0) {
                                    flashedMessageId = targetId
                                    scope.launch { listState.animateScrollToItem(idx) }
                                } else if (focusedAgentId != null) {
                                    // Clear focus so the quoted message becomes visible, then scroll to it.
                                    onSelectFocus(null)
                                    val allIdx = messages.indexOfFirst { it.id == targetId }
                                    if (allIdx >= 0) {
                                        flashedMessageId = targetId
                                        scope.launch { listState.animateScrollToItem(allIdx) }
                                    }
                                }
                            },
                        )
                    }
                }
            }

            // Floating "N new ↓" jump pill when scrolled up and new posts arrive
            androidx.compose.animation.AnimatedVisibility(
                visible = unreadNewCount > 0 && !isAtBottom,
                enter = fadeIn(),
                exit = fadeOut(),
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .padding(bottom = 12.dp),
            ) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(999.dp))
                        .background(colors.inkFill)
                        .clickable {
                            if (filteredMessages.isNotEmpty()) {
                                seenCount = filteredMessages.size
                                scope.launch { listState.animateScrollToItem(filteredMessages.lastIndex) }
                            }
                        }
                        .padding(horizontal = 12.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Text(
                        text = KettuStrings.tf("%d new", unreadNewCount),
                        style = KettuType.tag.tabular.copy(fontSize = 12.sp, fontWeight = FontWeight.Medium),
                        color = colors.onFill,
                    )
                    KettuIconView(
                        icon = KettuIcon.ArrowDown,
                        size = 12.dp,
                        tint = colors.onFill,
                    )
                }
            }
        }
    }
}

@Composable
private fun SwarmBoardFilterBar(
    app: AppModel,
    agents: List<SwarmLaneAgent>,
    showYouChip: Boolean,
    focusedAgentId: String?,
    live: Boolean,
    onSelectFocus: (String?) -> Unit,
) {
    val colors = Palette.colors
    val pulseTransition = rememberInfiniteTransition(label = "swarmBoardLive")
    val liveAlpha by pulseTransition.animateFloat(
        initialValue = 1f,
        targetValue = 0.35f,
        animationSpec = infiniteRepeatable(
            animation = tween(durationMillis = 1000, easing = LinearEasing),
            repeatMode = RepeatMode.Reverse,
        ),
        label = "swarmLiveDotAlpha",
    )

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Row(
            modifier = Modifier
                .weight(1f)
                .horizontalScroll(rememberScrollState()),
            horizontalArrangement = Arrangement.spacedBy(6.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            SwarmFilterChip(
                label = KettuStrings.t("Everyone"),
                selected = focusedAgentId == null,
                onClick = { onSelectFocus(null) },
            )
            if (showYouChip) {
                val isYouSelected = focusedAgentId.equals("you", ignoreCase = true)
                SwarmFilterChip(
                    label = KettuStrings.t("You"),
                    selected = isYouSelected,
                    leading = { SwarmYouMark(app = app, size = 16.dp) },
                    onClick = { onSelectFocus(if (isYouSelected) null else "you") },
                )
            }
            agents.forEach { agent ->
                val isSelected = focusedAgentId.equals(agent.id, ignoreCase = true)
                SwarmFilterChip(
                    label = agent.name,
                    selected = isSelected,
                    leading = {
                        SwarmMemberMark(
                            name = agent.name,
                            colorKey = agent.colorKey,
                            size = 16.dp,
                        )
                    },
                    onClick = { onSelectFocus(if (isSelected) null else agent.id) },
                )
            }
        }

        if (live) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(6.dp)
                        .alpha(liveAlpha)
                        .clip(CircleShape)
                        .background(colors.ok),
                )
                Text(
                    text = KettuStrings.t("Live"),
                    style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink3,
                    maxLines = 1,
                )
            }
        }
    }
}

@Composable
private fun SwarmFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
    leading: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(999.dp)
    val bg = if (selected) colors.selected else colors.card
    val borderColor = if (selected) colors.lineStrong else colors.lineSubtle
    val ink = if (selected) colors.ink else colors.ink2

    Row(
        modifier = Modifier
            .height(28.dp)
            .clip(shape)
            .background(bg)
            .border(0.5.dp, borderColor, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        if (leading != null) leading()
        Text(
            text = label,
            style = KettuType.tag.copy(
                fontSize = 12.sp,
                fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Medium,
            ),
            color = ink,
            maxLines = 1,
        )
    }
}

@Composable
private fun SwarmBoardMessageCard(
    app: AppModel,
    message: SwarmBoardMessage,
    replyTarget: SwarmBoardMessage?,
    colorMap: Map<String, SwarmMemberColorKey>,
    senderModel: String?,
    expanded: Boolean,
    flashed: Boolean,
    tokens: SwarmVisualTokens,
    onToggleExpand: () -> Unit,
    onJumpToMessage: (String) -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    val borderColor by animateColorAsState(
        targetValue = if (flashed) colors.control else colors.lineSubtle,
        animationSpec = tween(durationMillis = 240),
        label = "swarmMsgBorder",
    )
    val bgColor by animateColorAsState(
        targetValue = if (flashed) colors.controlTint else colors.card,
        animationSpec = tween(durationMillis = 240),
        label = "swarmMsgBg",
    )

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .background(bgColor)
            .border(if (flashed) 1.dp else 0.5.dp, borderColor, shape)
            .clickable(onClick = onToggleExpand)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        // Header: sender mark + name + kind pill + right-aligned HH:MM
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            if (message.from.equals("you", ignoreCase = true)) {
                SwarmYouMark(app = app, size = 16.dp)
            } else {
                SwarmMemberMark(
                    name = message.from,
                    colorKey = swarmMemberColorOf(colorMap, message.from),
                    size = 16.dp,
                )
            }
            Text(
                text = if (message.from.equals("you", ignoreCase = true)) KettuStrings.t("You") else message.from,
                style = KettuType.facts.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )

            // Semantic tag: amber "Needs you" ONLY while approval is pending (`QUESTION`); subtle "Handoff" for briefs.
            when (message.kind) {
                SwarmBoardMessageKind.QUESTION -> {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(tokens.waitingBg)
                            .padding(horizontal = 6.dp, vertical = 1.5.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Needs you (swarm)"),
                            style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Medium),
                            color = tokens.waitingFg,
                            maxLines = 1,
                        )
                    }
                }
                SwarmBoardMessageKind.HANDOFF -> {
                    Box(
                        modifier = Modifier
                            .clip(RoundedCornerShape(4.dp))
                            .background(colors.subtle)
                            .padding(horizontal = 6.dp, vertical = 1.5.dp),
                    ) {
                        Text(
                            text = KettuStrings.t("Handoff"),
                            style = KettuType.tag.copy(fontSize = 10.sp, fontWeight = FontWeight.Medium),
                            color = colors.ink3,
                            maxLines = 1,
                        )
                    }
                }
                else -> Unit
            }

            Spacer(modifier = Modifier.weight(1f))

            if (!message.at.isNullOrBlank()) {
                Text(
                    text = message.at!!,
                    style = KettuType.tag.tabular.copy(fontSize = 11.sp),
                    color = colors.faint,
                    maxLines = 1,
                )
            }
        }

        // Quote reply pill (clickable, scrolls to & flashes target post) OR recipient "to [mark] name" row
        if (replyTarget != null) {
            val quoteSnippet = remember(replyTarget.text) {
                stripSwarmPostTitle(replyTarget.text).ifBlank { replyTarget.text.trim() }
            }
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .clip(RoundedCornerShape(6.dp))
                    .background(colors.subtle)
                    .clickable { onJumpToMessage(replyTarget.id) }
                    .padding(horizontal = 8.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(5.dp),
            ) {
                KettuIconView(
                    icon = KettuIcon.Reply,
                    size = 12.dp,
                    tint = colors.ink3,
                )
                if (replyTarget.from.equals("you", ignoreCase = true)) {
                    SwarmYouMark(app = app, size = 14.dp)
                } else {
                    SwarmMemberMark(
                        name = replyTarget.from,
                        colorKey = swarmMemberColorOf(colorMap, replyTarget.from),
                        size = 14.dp,
                    )
                }
                Text(
                    text = if (replyTarget.from.equals("you", ignoreCase = true)) {
                        KettuStrings.t("You")
                    } else {
                        replyTarget.from
                    },
                    style = KettuType.tag.copy(fontSize = 11.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                )
                Text(
                    text = quoteSnippet,
                    style = KettuType.tag.copy(fontSize = 11.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f),
                )
            }
        } else if (message.to.isNotEmpty()) {
            SwarmRecipientLine(
                app = app,
                recipients = message.to,
                colorMap = colorMap,
            )
        }

        // Message body: 3-line preview when collapsed, full text when expanded
        Text(
            text = message.text.trim(),
            style = KettuType.facts.copy(fontSize = 13.5.sp, lineHeight = 19.sp),
            color = colors.ink,
            maxLines = if (expanded) Int.MAX_VALUE else 3,
            overflow = TextOverflow.Ellipsis,
        )

        // Expanded metadata facts (`Post #seq`, optional `Channel`, optional `Model`)
        if (expanded) {
            FlowRow(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(top = 2.dp),
                horizontalArrangement = Arrangement.spacedBy(12.dp),
            ) {
                Text(
                    text = "${KettuStrings.t("Post (swarm)")} #${message.seq}",
                    style = KettuType.tag.tabular.copy(fontSize = 11.sp),
                    color = colors.faint,
                )
                if (message.channel.isNotBlank() && message.channel != DEFAULT_SWARM_CHANNEL) {
                    Text(
                        text = "${KettuStrings.t("Channel (swarm)")} #${message.channel}",
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.faint,
                    )
                }
                if (senderModel != null) {
                    Text(
                        text = "${KettuStrings.t("Model")} $senderModel",
                        style = KettuType.tag.copy(fontSize = 11.sp),
                        color = colors.faint,
                    )
                }
            }
        }
    }
}

@Composable
private fun SwarmRecipientLine(
    app: AppModel,
    recipients: List<String>,
    colorMap: Map<String, SwarmMemberColorKey>,
) {
    val colors = Palette.colors
    if (recipients.size == 1 && recipients[0].equals("all", ignoreCase = true)) {
        Text(
            text = KettuStrings.t("to everyone"),
            style = KettuType.tag.copy(fontSize = 11.5.sp),
            color = colors.ink3,
            maxLines = 1,
        )
        return
    }

    val shown = recipients.take(3)
    val extra = (recipients.size - shown.size).coerceAtLeast(0)

    Row(
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(5.dp),
    ) {
        Text(
            text = KettuStrings.t("to (swarm)"),
            style = KettuType.tag.copy(fontSize = 11.5.sp),
            color = colors.ink3,
            maxLines = 1,
        )
        shown.forEach { recipient ->
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                if (recipient.equals("you", ignoreCase = true)) {
                    SwarmYouMark(app = app, size = 14.dp)
                } else {
                    SwarmMemberMark(
                        name = recipient,
                        colorKey = swarmMemberColorOf(colorMap, recipient),
                        size = 14.dp,
                    )
                }
                Text(
                    text = if (recipient.equals("you", ignoreCase = true)) {
                        KettuStrings.t("You")
                    } else {
                        recipient
                    },
                    style = KettuType.tag.copy(fontSize = 11.5.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                )
            }
        }
        if (extra > 0) {
            Text(
                text = "+$extra",
                style = KettuType.tag.tabular.copy(fontSize = 11.sp),
                color = colors.ink3,
                maxLines = 1,
            )
        }
    }
}
