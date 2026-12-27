package cn.sparkon.tutti.ui.bots
import cn.sparkon.tutti.ui.common.topSafeInsetPadding

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.horizontalScroll
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.rememberModalBottomSheetState
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.collectAsState
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.platform.LocalClipboardManager
import androidx.compose.ui.text.AnnotatedString
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.app.formatModelChoiceLabel
import cn.sparkon.tutti.app.work
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.HostSystemIcon
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.LocalLanguageVersion
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuSegmentedControl
import cn.sparkon.tutti.ui.common.LazyListKeyUtils
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.common.SwipeRevealRow
import cn.sparkon.tutti.ui.common.SwipeRowAction
import cn.sparkon.tutti.ui.common.swipeRevealSemantics
import cn.sparkon.tutti.ui.session.SessionBackButton
import sh.kettu.kit.model.BotChannelReplyWait
import sh.kettu.kit.model.BotGrantAsk
import sh.kettu.kit.model.BotHandoffStatus
import sh.kettu.kit.model.BotHandoffView
import sh.kettu.kit.model.BotRequest
import sh.kettu.kit.model.BotRequestSourceKind
import sh.kettu.kit.model.BotRequestStatus
import sh.kettu.kit.model.BotTargetAuthorization
import sh.kettu.kit.model.BotTaskSections
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.awaitsDeliveryAction
import sh.kettu.kit.model.canArchive
import sh.kettu.kit.model.endTimestampMs
import sh.kettu.kit.model.groupDoneByChat
import sh.kettu.kit.model.groupDoneByDay
import sh.kettu.kit.model.notDoneBuckets
import sh.kettu.kit.model.oneLineError

// ============================================================================
// 1. BotTasksView (Live forward-flow tasks + bottom floating Not-Done dock)
// ============================================================================

@Composable
fun BotTasksView(
    app: AppModel,
    host: HostModel,
    bot: BotView,
    onNavigate: (AppRoute) -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val sessionsById = remember(hostState.sessions) { hostState.sessions.associateBy { it.id } }

    var selectedChatId by rememberSaveable(host.id, bot.id) { mutableStateOf<String?>(null) }
    var openedSwipeKey by remember { mutableStateOf<String?>(null) }
    var movingRequest by remember { mutableStateOf<BotRequest?>(null) }
    var showNotDoneSheet by remember { mutableStateOf(false) }

    val allBotRequests = remember(hostState.botRequests, bot.id) {
        hostState.botRequests.filter { it.botId == bot.id }
    }

    // Build per-chat filter options from requests carrying a source sessionId/chatId
    val chatFilters = remember(allBotRequests, bot.chats, sessionsById) {
        val seen = LinkedHashMap<String, String>()
        allBotRequests.forEach { req ->
            val chat = req.source.sessionId?.let { bot.chatForSessionId(it) }
                ?: req.source.chatId?.let { bot.chat(it) }
            if (chat != null && !seen.containsKey(chat.id)) {
                seen[chat.id] = chatDisplayTitle(chat, bot, sessionsById)
            }
        }
        seen.entries.map { it.key to it.value }
    }

    val filteredRequests = remember(allBotRequests, selectedChatId, bot.chats) {
        val cid = selectedChatId ?: return@remember allBotRequests
        val targetChat = bot.chat(cid)
        allBotRequests.filter { req ->
            req.source.chatId == cid ||
                (targetChat?.sessionId != null && req.source.sessionId == targetChat.sessionId)
        }
    }

    val sections = remember(filteredRequests) { BotTaskSections.build(filteredRequests) }
    val grantAsks = remember(bot.grantAsks, selectedChatId) {
        val asks = bot.grantAsks.orEmpty()
        if (selectedChatId == null) asks
        else {
            val sid = bot.chat(selectedChatId!!)?.sessionId
            asks.filter { it.sessionId == sid }
        }
    }
    val channelReplies = remember(bot.channelReplies, selectedChatId) {
        val waits = bot.channelReplies.orEmpty()
        if (selectedChatId == null) waits
        else waits.filter { it.chatId == selectedChatId }
    }
    val runningHandoffs = remember(bot.handoffs) {
        bot.handoffs.orEmpty().filter { it.status == BotHandoffStatus.RUNNING }
    }

    fun dismissRequestsWithUndo(ids: List<String>) {
        if (ids.isEmpty() || !isOnline) return
        scope.launch {
            host.archiveBotRequests(ids)
                .onSuccess {
                    val msg = if (ids.size == 1) {
                        KettuStrings.t("Task dismissed")
                    } else {
                        KettuStrings.tf("Dismissed %lld tasks", ids.size.toLong())
                    }
                    app.showAsyncToast(
                        message = msg,
                        actionLabel = KettuStrings.t("Undo"),
                        onAction = {
                            host.unarchiveBotRequests(ids)
                                .onFailure { err ->
                                    app.showToast(
                                        err.message?.takeIf { it.isNotBlank() } ?: KettuStrings.t("Undo failed"),
                                    )
                                }
                        },
                    )
                }
                .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
        }
    }

    val hasAnyActiveContent = grantAsks.isNotEmpty() ||
        channelReplies.isNotEmpty() ||
        sections.needsYou.isNotEmpty() ||
        sections.running.isNotEmpty() ||
        runningHandoffs.isNotEmpty() ||
        sections.queued.isNotEmpty() ||
        sections.waitingHost.isNotEmpty() ||
        sections.todayDone.isNotEmpty()

    val bottomDockPadding = if (sections.notDone.isNotEmpty()) 116.dp else 28.dp

    Box(modifier = Modifier.fillMaxSize()) {
        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(
                start = 16.dp,
                end = 16.dp,
                top = 12.dp,
                bottom = bottomDockPadding,
            ),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Slot & daily usage meter
            item(key = "tasks_meter") {
                BotQuotaMeterCard(bot = bot, activeCount = sections.running.size + sections.needsYou.count { it.status == BotRequestStatus.WaitingUser })
            }

            // Per-chat filter chips
            if (chatFilters.size >= 2) {
                item(key = "tasks_chat_filter") {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .horizontalScroll(rememberScrollState()),
                        horizontalArrangement = Arrangement.spacedBy(6.dp),
                    ) {
                        BotFilterChip(
                            label = KettuStrings.t("All chats"),
                            selected = selectedChatId == null,
                            onClick = { selectedChatId = null },
                        )
                        chatFilters.forEach { (cid, title) ->
                            BotFilterChip(
                                label = title,
                                selected = selectedChatId == cid,
                                onClick = { selectedChatId = cid },
                            )
                        }
                    }
                }
            }

            if (!hasAnyActiveContent) {
                item(key = "tasks_empty") {
                    BotDetailEmptyStage(
                        icon = KettuIcon.TaskDaily,
                        title = KettuStrings.t("No active tasks"),
                        subtitle = KettuStrings.tf(
                            "Background jobs %@ runs across your computers appear here.",
                            bot.name,
                        ),
                    )
                }
            }

            // 1. Needs you (grant asks + channel reply waits + waiting requests/deliveries)
            if (grantAsks.isNotEmpty() || channelReplies.isNotEmpty() || sections.needsYou.isNotEmpty()) {
                item(key = "sec_needs_you") {
                    val total = grantAsks.size + channelReplies.size + sections.needsYou.size
                    BotTaskSectionHeader(
                        title = KettuStrings.t("Needs you"),
                        count = total,
                        tint = colors.att,
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(grantAsks) { it.id }, key = { "grant_${it.id}" }) { ask ->
                    BotGrantAskRow(
                        ask = ask,
                        onClick = {
                            val chat = bot.chatForSessionId(ask.sessionId)
                            if (chat != null) {
                                onNavigate(AppRoute.BotChat(host.id, bot.id, chat.id))
                            } else {
                                onNavigate(AppRoute.Session(SessionRef(host.id, ask.sessionId)))
                            }
                        },
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(channelReplies) { it.id }, key = { "creply_${it.id}" }) { reply ->
                    BotChannelReplyWaitRow(
                        wait = reply,
                        onClick = { onNavigate(AppRoute.BotChat(host.id, bot.id, reply.chatId)) },
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(sections.needsYou) { it.id }, key = { "needs_${it.id}" }) { req ->
                    BotTaskRequestRow(
                        req = req,
                        highlight = true,
                        onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id)) },
                    )
                }
            }

            // 2. Running (+ active inter-Bot handoffs)
            if (sections.running.isNotEmpty() || runningHandoffs.isNotEmpty()) {
                item(key = "sec_running") {
                    BotTaskSectionHeader(
                        title = KettuStrings.t("Running"),
                        count = sections.running.size + runningHandoffs.size,
                        tint = colors.fox,
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(sections.running) { it.id }, key = { "run_${it.id}" }) { req ->
                    BotTaskRequestRow(
                        req = req,
                        onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id)) },
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(runningHandoffs) { it.id }, key = { "ho_${it.id}" }) { handoff ->
                    BotRunningHandoffRow(
                        handoff = handoff,
                        targetBotName = hostState.bot(handoff.toBotId)?.name ?: handoff.toBotId,
                        onClick = {
                            if (handoff.toBotId.isNotBlank()) {
                                onNavigate(AppRoute.BotPage(host.id, handoff.toBotId))
                            }
                        },
                    )
                }
            }

            // 3. Queued
            if (sections.queued.isNotEmpty()) {
                item(key = "sec_queued") {
                    BotTaskSectionHeader(title = KettuStrings.t("Queued"), count = sections.queued.size)
                }
                items(LazyListKeyUtils.deduplicateByKey(sections.queued) { it.id }, key = { "q_${it.id}" }) { req ->
                    BotTaskRequestRow(
                        req = req,
                        onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id)) },
                        inlineActions = if (isOnline) {
                            {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    KettuButton(
                                        text = KettuStrings.t("Move to front"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = {
                                            scope.launch {
                                                host.moveBotRequestToFront(req.id)
                                                    .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                            }
                                        },
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Cancel"),
                                        style = KettuButtonStyle.Ghost,
                                        compact = true,
                                        onClick = { host.cancelBotRequest(req.id) },
                                    )
                                }
                            }
                        } else null,
                    )
                }
            }

            // 4. Waiting for computer
            if (sections.waitingHost.isNotEmpty()) {
                item(key = "sec_waiting_host") {
                    BotTaskSectionHeader(
                        title = KettuStrings.t("Waiting for computer"),
                        count = sections.waitingHost.size,
                    )
                }
                items(LazyListKeyUtils.deduplicateByKey(sections.waitingHost) { it.id }, key = { "wh_${it.id}" }) { req ->
                    BotTaskRequestRow(
                        req = req,
                        onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id)) },
                        inlineActions = if (isOnline) {
                            {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    KettuButton(
                                        text = KettuStrings.t("Move computer"),
                                        icon = KettuIcon.Swap,
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = { movingRequest = req },
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Retry"),
                                        style = KettuButtonStyle.Subtle,
                                        compact = true,
                                        onClick = { host.retryPendingBotRequest(req.id) },
                                    )
                                    KettuButton(
                                        text = KettuStrings.t("Cancel"),
                                        style = KettuButtonStyle.Ghost,
                                        compact = true,
                                        onClick = { host.cancelBotRequest(req.id) },
                                    )
                                }
                            }
                        } else null,
                    )
                }
            }

            // 5. Done today (swipe Dismiss + Undo)
            if (sections.todayDone.isNotEmpty()) {
                item(key = "sec_done_today") {
                    BotTaskSectionHeader(title = KettuStrings.t("Done today"), count = sections.todayDone.size)
                }
                items(LazyListKeyUtils.deduplicateByKey(sections.todayDone) { it.id }, key = { "done_${it.id}" }) { req ->
                    val cardShape = RoundedCornerShape(14.dp)
                    val actions = if (isOnline && req.canArchive) {
                        listOf(
                            SwipeRowAction(
                                icon = KettuIcon.Archive,
                                label = KettuStrings.t("Dismiss"),
                                backgroundColor = colors.info,
                                onClick = { dismissRequestsWithUndo(listOf(req.id)) },
                            ),
                        )
                    } else emptyList()

                    SwipeRevealRow(
                        itemKey = "done_${req.id}",
                        openedKey = openedSwipeKey,
                        onOpenedKeyChange = { openedSwipeKey = it },
                        trailingActions = actions,
                        contentBackground = colors.card,
                        idleBackground = Color.Transparent,
                        modifier = Modifier.clip(cardShape),
                    ) { isRevealed, close ->
                        BotTaskRequestRow(
                            req = req,
                            onClick = {
                                if (isRevealed) close()
                                else onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id))
                            },
                        )
                    }
                }
            }

            // 7-day grouped history entry row
            if (sections.weekCount > 0) {
                item(key = "last_7_days_link") {
                    Surface(
                        shape = RoundedCornerShape(14.dp),
                        color = colors.card,
                        border = BorderStroke(0.5.dp, colors.line),
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .clickable { onNavigate(AppRoute.BotDoneIssues(host.id, bot.id)) },
                    ) {
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Calendar, size = 16.dp, tint = colors.ink2)
                            Text(
                                text = KettuStrings.t("Last 7 days"),
                                style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                                color = colors.ink,
                                modifier = Modifier.weight(1f),
                            )
                            Text(
                                text = sections.weekCount.toString(),
                                style = KettuType.tag,
                                color = colors.ink3,
                            )
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                        }
                    }
                }
            }
        }

        // Bottom floating Not-Done dock (1 item direct; 2+ collapsed bar -> BotNotDoneSheet)
        if (sections.notDone.isNotEmpty()) {
            BotNotDoneFloatingDock(
                items = sections.notDone,
                isOnline = isOnline,
                onOpenTask = { req -> onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id)) },
                onRetry = { req -> host.retryPendingBotRequest(req.id) },
                onDismissItem = { req -> dismissRequestsWithUndo(listOf(req.id)) },
                onOpenSheet = { showNotDoneSheet = true },
                modifier = Modifier
                    .align(Alignment.BottomCenter)
                    .navigationBarsPadding()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
            )
        }
    }

    if (showNotDoneSheet && sections.notDone.isNotEmpty()) {
        BotNotDoneSheet(
            items = sections.notDone,
            isOnline = isOnline,
            onOpenTask = { req ->
                showNotDoneSheet = false
                onNavigate(AppRoute.BotTaskDetail(host.id, bot.id, req.id))
            },
            onRetry = { req -> host.retryPendingBotRequest(req.id) },
            onDismissOne = { req -> dismissRequestsWithUndo(listOf(req.id)) },
            onDismissAll = {
                val ids = sections.notDone.filter { it.canArchive }.map { it.id }
                showNotDoneSheet = false
                dismissRequestsWithUndo(ids)
            },
            onDismiss = { showNotDoneSheet = false },
        )
    }

    movingRequest?.let { target ->
        BotMoveRequestSheet(
            host = host,
            bot = bot,
            request = target,
            onMoved = {
                movingRequest = null
                app.showToast(KettuStrings.t("Task moved"))
            },
            onError = { app.showToast(it) },
            onDismiss = { movingRequest = null },
        )
    }
}

@Composable
private fun BotQuotaMeterCard(
    bot: BotView,
    activeCount: Int,
) {
    val colors = Palette.colors
    // 仅在用户主动设置上限时展示「当前 / 上限」，默认无限制只展示计数
    val maxSlots = bot.limits.maxConcurrent?.takeIf { it > 0 }
    val maxDaily = bot.limits.maxDaily?.takeIf { it > 0 }
    Surface(
        modifier = Modifier.fillMaxWidth(),
        shape = RoundedCornerShape(14.dp),
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.line),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 14.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = if (maxSlots != null) KettuStrings.t("Active slots") else KettuStrings.t("Running"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
                Text(
                    text = if (maxSlots != null) "$activeCount / $maxSlots" else "$activeCount",
                    style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    color = if (maxSlots != null && activeCount >= maxSlots) colors.att else colors.ink,
                )
            }
            Box(
                modifier = Modifier
                    .size(width = 0.5.dp, height = 28.dp)
                    .background(colors.line),
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(text = KettuStrings.t("Today"), style = KettuType.tag, color = colors.ink3)
                Text(
                    text = if (maxDaily != null) "${bot.todayCount} / $maxDaily" else "${bot.todayCount}",
                    style = KettuType.rowTitle.copy(fontSize = 15.sp, fontWeight = FontWeight.SemiBold),
                    color = if (maxDaily != null && bot.todayCount >= maxDaily) colors.dangerStrong else colors.ink,
                )
            }
        }
    }
}

@Composable
private fun BotTaskSectionHeader(
    title: String,
    count: Int,
    tint: Color = Palette.colors.ink3,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 4.dp)
            .padding(top = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Text(
            text = title,
            style = KettuType.section.copy(fontSize = 13.sp, fontWeight = FontWeight.SemiBold),
            color = tint,
        )
        Text(text = count.toString(), style = KettuType.tag, color = Palette.colors.faint)
    }
}

@Composable
private fun BotFilterChip(
    label: String,
    selected: Boolean,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(10.dp)
    Box(
        modifier = Modifier
            .clip(shape)
            .background(if (selected) colors.primaryInk else colors.card)
            .border(0.5.dp, if (selected) colors.primaryInk else colors.line, shape)
            .clickable(onClick = onClick)
            .padding(horizontal = 11.dp, vertical = 6.dp),
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontSize = 12.5.sp, fontWeight = if (selected) FontWeight.SemiBold else FontWeight.Normal),
            color = if (selected) Color.White else colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

@Composable
private fun BotGrantAskRow(
    ask: BotGrantAsk,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(
                icon = when {
                    ask.ssh != null -> KettuIcon.Server
                    ask.registerProjectOnly -> KettuIcon.FolderAdd
                    else -> KettuIcon.FolderOpen
                },
                size = 17.dp,
                tint = colors.att,
            )
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = ask.ssh?.alias ?: ask.projectName ?: ask.hostName.ifBlank { KettuStrings.t("Resource access") },
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = if (ask.registerProjectOnly) {
                        KettuStrings.t("Register folder as project · tap to review in chat")
                    } else {
                        KettuStrings.t("Asking for access · tap to review in chat")
                    },
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            if (ask.ssh != null) {
                BotSshLevelPill(ask.ssh!!.level)
            } else {
                BotGrantLevelPill(ask.level)
            }
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

@Composable
private fun BotChannelReplyWaitRow(
    wait: BotChannelReplyWait,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = colors.card,
        border = BorderStroke(1.dp, colors.attRing),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            KettuIconView(icon = KettuIcon.Send, size = 16.dp, tint = colors.att)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = wait.chatTitle.ifBlank { KettuStrings.t("Channel reply") },
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = KettuStrings.t("Reply waiting for review · tap to open chat"),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

@Composable
private fun BotRunningHandoffRow(
    handoff: BotHandoffView,
    targetBotName: String,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Surface(
        shape = RoundedCornerShape(14.dp),
        color = colors.card,
        border = BorderStroke(0.5.dp, colors.line),
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(14.dp))
            .clickable(onClick = onClick),
    ) {
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            DotMatrix(size = 14.dp, color = colors.fox, animated = true)
            Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                Text(
                    text = handoff.title.ifBlank { KettuStrings.tf("Handed off to %@", targetBotName) },
                    style = KettuType.rowTitle.copy(fontSize = 14.5.sp),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                Text(
                    text = KettuStrings.tf("Handoff · %@", targetBotName),
                    style = KettuType.tag,
                    color = colors.ink3,
                )
            }
            KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
        }
    }
}

@Composable
private fun BotTaskRequestRow(
    req: BotRequest,
    highlight: Boolean = false,
    onClick: () -> Unit,
    inlineActions: (@Composable () -> Unit)? = null,
) {
    val colors = Palette.colors
    val shape = RoundedCornerShape(14.dp)
    val subtitle = buildList {
        val target = when {
            req.workspace == true -> KettuStrings.t("Bot space")
            req.projectName.isNotBlank() -> req.projectName
            req.projectPath.isNotBlank() -> BotV2Labels.shortenGrantPath(req.projectPath)
            else -> ""
        }
        if (target.isNotBlank()) add(target)
        if (req.targetHostName.isNotBlank()) add(req.targetHostName)
        val rel = BotV2Labels.formatRelativeTime(req.endTimestampMs.takeIf { it > 0.0 } ?: req.createdAt)
        if (rel.isNotBlank()) add(rel)
    }.joinToString(" · ")

    Surface(
        shape = shape,
        color = colors.card,
        border = BorderStroke(if (highlight) 1.dp else 0.5.dp, if (highlight) colors.attRing else colors.line),
        modifier = Modifier
            .fillMaxWidth()
            .clip(shape)
            .swipeRevealSemantics()
            .clickable(onClick = onClick),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 13.dp, vertical = 11.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                Box(modifier = Modifier.size(20.dp), contentAlignment = Alignment.Center) {
                    when {
                        req.status == BotRequestStatus.Running -> DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                        req.status == BotRequestStatus.WaitingUser || req.awaitsDeliveryAction ->
                            KettuIconView(icon = KettuIcon.AlertCircle, size = 16.dp, tint = colors.att)
                        req.status == BotRequestStatus.Delivered ->
                            KettuIconView(icon = KettuIcon.CheckCircle, size = 16.dp, tint = colors.success)
                        req.status == BotRequestStatus.Failed || req.status == BotRequestStatus.ApprovalTimeout ->
                            KettuIconView(icon = KettuIcon.XCircle, size = 16.dp, tint = colors.dangerStrong)
                        req.status == BotRequestStatus.WaitingHost ->
                            KettuIconView(icon = KettuIcon.WifiOff, size = 15.dp, tint = colors.ink3)
                        else ->
                            KettuIconView(icon = KettuIcon.Clock, size = 15.dp, tint = colors.ink3)
                    }
                }
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = req.title.ifBlank { KettuStrings.t("Bot task") },
                        style = KettuType.rowTitle.copy(fontSize = 14.5.sp, fontWeight = FontWeight.Medium),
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
                    val detailLine = when {
                        req.awaitsDeliveryAction && req.delivery != null -> BotV2Labels.deliveryHeadline(req.delivery!!)
                        !req.oneLineError.isNullOrBlank() -> req.oneLineError!!
                        !req.summary.isNullOrBlank() -> req.summary!!
                        else -> null
                    }
                    if (!detailLine.isNullOrBlank()) {
                        Text(
                            text = detailLine,
                            style = KettuType.tag,
                            color = if (!req.oneLineError.isNullOrBlank()) colors.dangerStrong else colors.ink2,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                req.level?.let { BotGrantLevelPill(it) }
                KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
            }
            inlineActions?.invoke()
        }
    }
}

@Composable
private fun BotNotDoneFloatingDock(
    items: List<BotRequest>,
    isOnline: Boolean,
    onOpenTask: (BotRequest) -> Unit,
    onRetry: (BotRequest) -> Unit,
    onDismissItem: (BotRequest) -> Unit,
    onOpenSheet: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    if (items.size == 1) {
        val single = items.first()
        Surface(
            modifier = modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .clickable { onOpenTask(single) },
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            border = BorderStroke(1.dp, colors.dangerBorder),
            shadowElevation = if (colors.isDark) 2.dp else 6.dp,
        ) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(12.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    KettuIconView(icon = KettuIcon.XCircle, size = 16.dp, tint = colors.dangerStrong)
                    Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                        Text(
                            text = single.title.ifBlank { KettuStrings.t("Task did not finish") },
                            style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.ink,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                        val reason = single.oneLineError ?: BotV2Labels.requestStatusLabel(single.status)
                        Text(
                            text = reason,
                            style = KettuType.tag,
                            color = colors.dangerStrong,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                    KettuButton(
                        text = KettuStrings.t("Retry"),
                        icon = KettuIcon.Refresh,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        enabled = isOnline,
                        modifier = Modifier.weight(1f),
                        onClick = { onRetry(single) },
                    )
                    if (single.canArchive) {
                        KettuButton(
                            text = KettuStrings.t("Dismiss"),
                            style = KettuButtonStyle.Subtle,
                            compact = true,
                            enabled = isOnline,
                            modifier = Modifier.weight(1f),
                            onClick = { onDismissItem(single) },
                        )
                    }
                }
            }
        }
    } else {
        val buckets = remember(items) { BotRequest.notDoneBuckets(items, maxBuckets = 3) }
        val summary = buckets.joinToString(" · ") { b ->
            "${BotV2Labels.notDoneCategoryLabel(b.category)} ${b.count}"
        }
        Surface(
            modifier = modifier
                .fillMaxWidth()
                .clip(RoundedCornerShape(16.dp))
                .clickable(onClick = onOpenSheet),
            shape = RoundedCornerShape(16.dp),
            color = colors.card,
            border = BorderStroke(1.dp, colors.dangerBorder),
            shadowElevation = if (colors.isDark) 2.dp else 6.dp,
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                KettuIconView(icon = KettuIcon.AlertCircle, size = 18.dp, tint = colors.dangerStrong)
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = KettuStrings.tf("%lld tasks did not finish", items.size.toLong()),
                        style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    if (summary.isNotBlank()) {
                        Text(
                            text = summary,
                            style = KettuType.tag,
                            color = colors.ink3,
                            maxLines = 1,
                            overflow = TextOverflow.Ellipsis,
                        )
                    }
                }
                KettuIconView(icon = KettuIcon.ChevronUp, size = 15.dp, tint = colors.ink3)
            }
        }
    }
}

@OptIn(ExperimentalMaterial3Api::class)
@Composable
private fun BotNotDoneSheet(
    items: List<BotRequest>,
    isOnline: Boolean,
    onOpenTask: (BotRequest) -> Unit,
    onRetry: (BotRequest) -> Unit,
    onDismissOne: (BotRequest) -> Unit,
    onDismissAll: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.tf("Not done (%lld)", items.size.toLong()),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                if (isOnline && items.any { it.canArchive }) {
                    TextButton(onClick = onDismissAll) {
                        Text(KettuStrings.t("Dismiss all"), color = colors.control)
                    }
                }
                TextButton(onClick = onDismiss) {
                    Text(KettuStrings.t("Done"), color = colors.ink2)
                }
            }
            LazyColumn(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(340.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                items(LazyListKeyUtils.deduplicateByKey(items) { it.id }, key = { "waiting_host_${it.id}" }) { req ->
                    BotTaskRequestRow(
                        req = req,
                        onClick = { onOpenTask(req) },
                        inlineActions = if (isOnline) {
                            {
                                Row(horizontalArrangement = Arrangement.spacedBy(8.dp)) {
                                    KettuButton(
                                        text = KettuStrings.t("Retry"),
                                        icon = KettuIcon.Refresh,
                                        style = KettuButtonStyle.Primary,
                                        compact = true,
                                        onClick = { onRetry(req) },
                                    )
                                    if (req.canArchive) {
                                        KettuButton(
                                            text = KettuStrings.t("Dismiss"),
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            onClick = { onDismissOne(req) },
                                        )
                                    }
                                }
                            }
                        } else null,
                    )
                }
            }
        }
    }
}

// ============================================================================
// 2. BotMoveRequestSheet (`bots.moveRequest`)
// ============================================================================

@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotMoveRequestSheet(
    host: HostModel,
    bot: BotView,
    request: BotRequest,
    onMoved: () -> Unit,
    onError: (String) -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    var moving by remember { mutableStateOf(false) }

    LaunchedEffect(host.id, bot.id) {
        host.refreshBotTargets(bot.id)
    }

    val targets = remember(hostState.botTargets, bot, host.id) {
        BotTargetAuthorization.authorizedTargets(bot, hostState.botTargets, host.id)
            .filter { target ->
                val targetId = if (target.isSelf) null else target.hostId
                targetId != request.targetHostId
            }
    }

    ModalBottomSheet(
        onDismissRequest = { if (!moving) onDismiss() },
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Move to another computer"),
                    style = KettuType.navTitle.copy(fontSize = 17.sp),
                    color = colors.ink,
                    modifier = Modifier.weight(1f),
                )
                TextButton(enabled = !moving, onClick = onDismiss) {
                    Text(KettuStrings.t("Cancel"), color = colors.ink2)
                }
            }

            if (targets.isEmpty()) {
                Text(
                    text = KettuStrings.t("No other authorized computers are available for this Bot."),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
            } else {
                BotFormSectionCard {
                    targets.forEachIndexed { idx, target ->
                        val targetId = if (target.isSelf) null else target.hostId
                        Row(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clickable(enabled = !moving) {
                                    moving = true
                                    scope.launch {
                                        host.moveBotRequest(request.id, targetId)
                                            .onSuccess {
                                                moving = false
                                                onMoved()
                                            }
                                            .onFailure { err ->
                                                moving = false
                                                onError(err.message ?: KettuStrings.t("Move failed"))
                                            }
                                    }
                                }
                                .padding(horizontal = 14.dp, vertical = 12.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(10.dp),
                        ) {
                            HostSystemIcon(system = target.platform, size = 18.dp, tint = colors.ink2)
                            Column(modifier = Modifier.weight(1f)) {
                                Text(
                                    text = target.name,
                                    style = KettuType.rowTitle.copy(fontSize = 15.sp),
                                    color = colors.ink,
                                )
                                Text(
                                    text = if (target.online) KettuStrings.t("Online") else KettuStrings.t("Offline"),
                                    style = KettuType.tag,
                                    color = if (target.online) colors.success else colors.ink3,
                                )
                            }
                            if (moving) {
                                DotMatrix(size = 14.dp, color = colors.fox, animated = true)
                            } else {
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 14.dp, tint = colors.faint)
                            }
                        }
                        if (idx < targets.lastIndex) {
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        }
                    }
                }
            }
        }
    }
}

// ============================================================================
// 3. BotDoneIssuesScreen (Last 7 days grouped by day or by chat)
// ============================================================================

private enum class DoneFilterMode { All, NotDone }
private enum class DoneGroupMode { ByDay, ByChat }

@Composable
fun BotDoneIssuesScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)
    val sessionsById = remember(hostState.sessions) { hostState.sessions.associateBy { it.id } }

    var filterMode by rememberSaveable(host.id, botId) { mutableStateOf(DoneFilterMode.All) }
    var groupMode by rememberSaveable(host.id, botId) { mutableStateOf(DoneGroupMode.ByDay) }

    val weekRequests = remember(hostState.botRequests, botId, filterMode) {
        val cutoff = System.currentTimeMillis().toDouble() - 7.0 * 24.0 * 60.0 * 60.0 * 1000.0
        val rows = BotRequest.groupedAttempts(hostState.botRequests.filter { it.botId == botId }).first
        rows.filter { req ->
            val ended = req.status.isTerminal || req.status == BotRequestStatus.ApprovalTimeout
            ended && req.endTimestampMs >= cutoff
        }.filter { req ->
            when (filterMode) {
                DoneFilterMode.All -> true
                DoneFilterMode.NotDone -> req.status != BotRequestStatus.Delivered
            }
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Last 7 days"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    if (bot != null) {
                        Text(text = bot.name, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            Row(
                modifier = Modifier.fillMaxWidth(),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuSegmentedControl(
                    options = listOf(
                        DoneFilterMode.All to KettuStrings.t("All"),
                        DoneFilterMode.NotDone to KettuStrings.t("Not done"),
                    ),
                    selected = filterMode,
                    onSelect = { filterMode = it },
                    modifier = Modifier.weight(1f),
                )
                KettuSegmentedControl(
                    options = listOf(
                        DoneGroupMode.ByDay to KettuStrings.t("By day"),
                        DoneGroupMode.ByChat to KettuStrings.t("By chat"),
                    ),
                    selected = groupMode,
                    onSelect = { groupMode = it },
                    modifier = Modifier.weight(1f),
                )
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (weekRequests.isEmpty()) {
                item(key = "week_empty") {
                    BotDetailEmptyStage(
                        icon = KettuIcon.Calendar,
                        title = KettuStrings.t("No finished tasks"),
                        subtitle = KettuStrings.t("Completed or failed tasks from the past 7 days appear here."),
                    )
                }
            } else if (groupMode == DoneGroupMode.ByDay) {
                val daySections = BotRequest.groupDoneByDay(weekRequests)
                daySections.forEach { sec ->
                    item(key = "day_${sec.dayStartMs}") {
                        BotTaskSectionHeader(
                            title = BotV2Labels.formatDayHeader(sec.dayStartMs),
                            count = sec.requests.size,
                        )
                    }
                    items(LazyListKeyUtils.deduplicateByKey(sec.requests) { it.id }, key = { "day_${sec.dayStartMs}_${it.id}" }) { req ->
                        BotTaskRequestRow(
                            req = req,
                            onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, botId, req.id)) },
                        )
                    }
                }
            } else {
                val chatSections = BotRequest.groupDoneByChat(weekRequests) { req ->
                    val b = bot
                    val chat = b?.let {
                        req.source.sessionId?.let { sid -> it.chatForSessionId(sid) }
                            ?: req.source.chatId?.let { cid -> it.chat(cid) }
                    }
                    if (chat != null) {
                        chat.id to chatDisplayTitle(chat, b, sessionsById)
                    } else {
                        val kindKey = "src:${req.source.kind.rawValue}"
                        kindKey to botSourceShortLabel(req.source.kind, req.source.badgeLabel)
                    }
                }
                chatSections.forEach { sec ->
                    item(key = "chatgrp_${sec.id}") {
                        BotTaskSectionHeader(title = sec.title, count = sec.requests.size)
                    }
                    items(LazyListKeyUtils.deduplicateByKey(sec.requests) { it.id }, key = { "chatgrp_${sec.id}_${it.id}" }) { req ->
                        BotTaskRequestRow(
                            req = req,
                            onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, botId, req.id)) },
                        )
                    }
                }
            }
        }
    }
}

// ============================================================================
// 4. BotTaskDetailScreen (Full detail + error copy + delivery + actions)
// ============================================================================

@Composable
fun BotTaskDetailScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    requestId: String,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val clipboard = LocalClipboardManager.current
    val hostState by host.state.collectAsState()
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online
    val bot = hostState.bot(botId)
    val req = remember(hostState.botRequests, requestId) {
        hostState.botRequests.firstOrNull { it.id == requestId }
    }
    var movingOpen by remember { mutableStateOf(false) }

    val earlierAttempts = remember(hostState.botRequests, req?.groupTaskId, requestId) {
        val gid = req?.groupTaskId ?: return@remember emptyList()
        hostState.botRequests
            .filter { it.botId == botId && it.groupTaskId == gid && it.id != requestId }
            .sortedByDescending { it.attempt ?: 1 }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Task details"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    if (bot != null) {
                        Text(text = bot.name, style = KettuType.tag, color = colors.ink3)
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        if (req == null) {
            BotDetailEmptyStage(
                icon = KettuIcon.TaskDaily,
                title = KettuStrings.t("Task not found"),
            )
            return
        }

        LazyColumn(
            modifier = Modifier
                .weight(1f)
                .fillMaxWidth(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Header card
            item(key = "detail_hdr") {
                BotFormSectionCard {
                    Column(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(14.dp),
                        verticalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        Row(
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            BotMiniTag(
                                text = BotV2Labels.requestStatusLabel(req.status),
                                fg = when (req.status) {
                                    BotRequestStatus.WaitingUser -> colors.att
                                    BotRequestStatus.Running -> colors.fox
                                    BotRequestStatus.Delivered -> colors.success
                                    BotRequestStatus.Failed, BotRequestStatus.ApprovalTimeout -> colors.dangerStrong
                                    else -> colors.ink2
                                },
                                bg = when (req.status) {
                                    BotRequestStatus.WaitingUser -> colors.attTint
                                    BotRequestStatus.Running -> colors.controlTint
                                    BotRequestStatus.Delivered -> colors.successTint
                                    BotRequestStatus.Failed, BotRequestStatus.ApprovalTimeout -> colors.dangerTint
                                    else -> colors.subtle
                                },
                            )
                            req.level?.let { BotGrantLevelPill(it) }
                            req.attempt?.takeIf { it > 1 }?.let { att ->
                                BotMiniTag(
                                    text = KettuStrings.tf("Attempt %lld", att.toLong()),
                                    fg = colors.ink2,
                                    bg = colors.subtle,
                                )
                            }
                        }
                        Text(
                            text = req.title.ifBlank { KettuStrings.t("Bot task") },
                            style = KettuType.navTitle.copy(fontSize = 18.sp),
                            color = colors.ink,
                        )
                        if (!req.summary.isNullOrBlank()) {
                            Text(text = req.summary!!, style = KettuType.facts, color = colors.ink2)
                        }
                    }
                }
            }

            // Error card with copy button
            if (!req.error.isNullOrBlank()) {
                item(key = "detail_err") {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.dangerTint,
                        border = BorderStroke(0.5.dp, colors.dangerBorder),
                    ) {
                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .padding(13.dp),
                            verticalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            Row(
                                modifier = Modifier.fillMaxWidth(),
                                verticalAlignment = Alignment.CenterVertically,
                            ) {
                                Text(
                                    text = KettuStrings.t("Error"),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.dangerStrong,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = KettuStrings.t("Copy"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.dangerStrong,
                                    modifier = Modifier
                                        .clip(RoundedCornerShape(6.dp))
                                        .clickable {
                                            clipboard.setText(AnnotatedString(req.error!!))
                                            app.showToast(KettuStrings.t("Copied"))
                                        }
                                        .padding(horizontal = 6.dp, vertical = 2.dp),
                                )
                            }
                            SelectionContainer {
                                Text(
                                    text = req.error!!,
                                    style = KettuType.code.copy(fontSize = 12.sp),
                                    color = colors.dangerStrong,
                                )
                            }
                        }
                    }
                }
            }

            // Delivery detail block
            req.delivery?.let { delivery ->
                item(key = "detail_delivery") {
                    BotFormSectionCard(title = KettuStrings.t("Code delivery")) {
                        Box(modifier = Modifier.padding(14.dp)) {
                            BotDeliveryDetailBlock(
                                delivery = delivery,
                                work = req.work(host),
                            )
                        }
                    }
                }
            }

            // Metadata rows
            item(key = "detail_meta") {
                BotFormSectionCard(title = KettuStrings.t("Details")) {
                    val targetLabel = when {
                        req.workspace == true -> KettuStrings.t("Bot space")
                        req.projectName.isNotBlank() -> req.projectName
                        req.projectPath.isNotBlank() -> req.projectPath
                        else -> "—"
                    }
                    BotDetailKeyValueRow(KettuStrings.t("Target"), targetLabel)
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotDetailKeyValueRow(
                        KettuStrings.t("Computer"),
                        req.targetHostName.ifBlank { hostState.name },
                    )
                    if (!req.branch.isNullOrBlank()) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotDetailKeyValueRow(KettuStrings.t("Branch"), req.branch!!, mono = true)
                    }
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotDetailKeyValueRow(
                        KettuStrings.t("Agent"),
                        listOfNotNull(req.agentId, hostState.formatModelChoiceLabel(req.agentId, req.model)).joinToString(" · "),
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotDetailKeyValueRow(
                        KettuStrings.t("Source"),
                        botSourceShortLabel(req.source.kind, req.source.badgeLabel),
                    )
                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotDetailKeyValueRow(
                        KettuStrings.t("Created"),
                        BotV2Labels.formatDateTime(req.createdAt),
                    )
                    if (req.workedMs != null && req.workedMs!! > 0.0) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotDetailKeyValueRow(
                            KettuStrings.t("Duration"),
                            BotV2Labels.formatDurationMs(req.workedMs),
                        )
                    }
                }
            }

            // Prompt instruction
            if (req.prompt.isNotBlank()) {
                item(key = "detail_prompt") {
                    BotFormSectionCard(title = KettuStrings.t("Instruction")) {
                        SelectionContainer {
                            Text(
                                text = req.prompt,
                                style = KettuType.facts,
                                color = colors.ink,
                                modifier = Modifier.padding(14.dp),
                            )
                        }
                    }
                }
            }

            // Earlier retry attempts
            if (earlierAttempts.isNotEmpty()) {
                item(key = "detail_attempts") {
                    BotFormSectionCard(title = KettuStrings.tf("Earlier attempts (%lld)", earlierAttempts.size.toLong())) {
                        earlierAttempts.forEachIndexed { idx, old ->
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable { onNavigate(AppRoute.BotTaskDetail(host.id, botId, old.id)) }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                Text(
                                    text = KettuStrings.tf("Attempt %lld", (old.attempt ?: 1).toLong()),
                                    style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                    color = colors.ink,
                                )
                                Text(
                                    text = BotV2Labels.requestStatusLabel(old.status),
                                    style = KettuType.tag,
                                    color = colors.ink3,
                                    modifier = Modifier.weight(1f),
                                )
                                Text(
                                    text = BotV2Labels.formatRelativeTime(old.endTimestampMs),
                                    style = KettuType.tag,
                                    color = colors.faint,
                                )
                                KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
                            }
                            if (idx < earlierAttempts.lastIndex) {
                                HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            }
                        }
                    }
                }
            }
        }

        // Bottom action bar
        Surface(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding(),
            color = colors.card,
            border = BorderStroke(0.5.dp, colors.line),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 14.dp, vertical = 10.dp),
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                if (!req.sessionId.isNullOrBlank()) {
                    KettuButton(
                        text = KettuStrings.t("Work session"),
                        icon = KettuIcon.External,
                        style = KettuButtonStyle.Primary,
                        compact = true,
                        modifier = Modifier.weight(1f),
                        onClick = {
                            onNavigate(AppRoute.Session(SessionRef(req.targetHostId ?: host.id, req.sessionId!!)))
                        },
                    )
                }
                if (req.status == BotRequestStatus.WaitingHost && isOnline && bot != null) {
                    KettuButton(
                        text = KettuStrings.t("Move"),
                        icon = KettuIcon.Swap,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = { movingOpen = true },
                    )
                }
                if (isOnline && (req.status == BotRequestStatus.Failed || req.status == BotRequestStatus.WaitingHost || req.status == BotRequestStatus.ApprovalTimeout)) {
                    KettuButton(
                        text = KettuStrings.t("Retry"),
                        icon = KettuIcon.Refresh,
                        style = KettuButtonStyle.Subtle,
                        compact = true,
                        onClick = { host.retryPendingBotRequest(req.id) },
                    )
                }
                if (isOnline && (req.status == BotRequestStatus.Queued || req.status == BotRequestStatus.Running || req.status == BotRequestStatus.WaitingHost)) {
                    KettuButton(
                        text = KettuStrings.t("Cancel"),
                        style = KettuButtonStyle.Danger,
                        compact = true,
                        onClick = { host.cancelBotRequest(req.id) },
                    )
                }
            }
        }
    }

    if (movingOpen && bot != null && req != null) {
        BotMoveRequestSheet(
            host = host,
            bot = bot,
            request = req,
            onMoved = {
                movingOpen = false
                app.showToast(KettuStrings.t("Task moved"))
            },
            onError = { app.showToast(it) },
            onDismiss = { movingOpen = false },
        )
    }
}

@Composable
private fun BotDetailKeyValueRow(
    label: String,
    value: String,
    mono: Boolean = false,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 14.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(12.dp),
    ) {
        Text(text = label, style = KettuType.facts, color = colors.ink3)
        Spacer(Modifier.weight(1f))
        Text(
            text = value,
            style = if (mono) KettuType.code.copy(fontSize = 12.5.sp) else KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = colors.ink,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

// ============================================================================
// 5. BotWorkRecordScreen (Search + Source/Result filters + groupedAttempts)
// ============================================================================

@Composable
fun BotWorkRecordScreen(
    app: AppModel,
    host: HostModel,
    botId: String,
    onNavigate: (AppRoute) -> Unit,
    onBack: () -> Unit,
) {
    val _lang = LocalLanguageVersion.current
    val colors = Palette.colors
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId)

    var query by rememberSaveable(host.id, botId) { mutableStateOf("") }
    var statusFilter by rememberSaveable(host.id, botId) { mutableStateOf("all") }
    var sourceFilter by rememberSaveable(host.id, botId) { mutableStateOf("all") }

    val (groupedRows, earlierMap) = remember(hostState.botRequests, botId) {
        BotRequest.groupedAttempts(
            hostState.botRequests
                .filter { it.botId == botId }
                .sortedByDescending { it.updatedAt },
        )
    }

    val filtered = remember(groupedRows, query, statusFilter, sourceFilter) {
        val q = query.trim()
        groupedRows.filter { req ->
            val matchQuery = q.isEmpty() ||
                req.title.contains(q, ignoreCase = true) ||
                req.projectName.contains(q, ignoreCase = true) ||
                req.prompt.contains(q, ignoreCase = true)
            val matchStatus = when (statusFilter) {
                "done" -> req.status == BotRequestStatus.Delivered
                "failed" -> req.status == BotRequestStatus.Failed || req.status == BotRequestStatus.ApprovalTimeout || req.status == BotRequestStatus.Expired
                "active" -> !req.status.isTerminal
                else -> true
            }
            val matchSource = when (sourceFilter) {
                "main" -> req.source.kind == BotRequestSourceKind.Main
                "channel" -> req.source.kind == BotRequestSourceKind.Channel
                "webhook" -> req.source.kind == BotRequestSourceKind.Webhook
                "handoff" -> req.source.kind == BotRequestSourceKind.Handoff
                else -> true
            }
            matchQuery && matchStatus && matchSource
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app),
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.app)
                .topSafeInsetPadding(),
        ) {
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(54.dp)
                    .padding(horizontal = 8.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                SessionBackButton(otherWaitingCount = 0, onClick = onBack)
                Column(modifier = Modifier.weight(1f)) {
                    Text(
                        text = KettuStrings.t("Work record"),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                    )
                    if (bot != null) {
                        Text(
                            text = KettuStrings.tf("%@ · %lld records", bot.name, filtered.size.toLong()),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                    }
                }
            }
            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
        }

        Column(
            modifier = Modifier
                .fillMaxWidth()
                .padding(horizontal = 16.dp, vertical = 10.dp),
            verticalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            val shape = RoundedCornerShape(12.dp)
            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .height(40.dp)
                    .clip(shape)
                    .background(colors.card)
                    .border(0.5.dp, colors.line, shape)
                    .padding(horizontal = 12.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.Search, size = 15.dp, tint = colors.faint)
                Box(modifier = Modifier.weight(1f)) {
                    if (query.isEmpty()) {
                        Text(
                            text = KettuStrings.t("Search tasks…"),
                            style = KettuType.facts.copy(fontSize = 14.5.sp),
                            color = colors.faint,
                        )
                    }
                    BasicTextField(
                        value = query,
                        onValueChange = { query = it },
                        singleLine = true,
                        textStyle = KettuType.facts.copy(fontSize = 14.5.sp, color = colors.ink),
                        cursorBrush = SolidColor(colors.control),
                        modifier = Modifier.fillMaxWidth(),
                    )
                }
                if (query.isNotEmpty()) {
                    KettuIconView(
                        icon = KettuIcon.XCircle,
                        size = 15.dp,
                        tint = colors.faint,
                        modifier = Modifier.clickable { query = "" },
                    )
                }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                BotFilterChip(KettuStrings.t("All"), statusFilter == "all") { statusFilter = "all" }
                BotFilterChip(KettuStrings.t("Active (tasks)"), statusFilter == "active") { statusFilter = "active" }
                BotFilterChip(KettuStrings.t("Done"), statusFilter == "done") { statusFilter = "done" }
                BotFilterChip(KettuStrings.t("Not done"), statusFilter == "failed") { statusFilter = "failed" }
            }

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .horizontalScroll(rememberScrollState()),
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                BotFilterChip(KettuStrings.t("All sources"), sourceFilter == "all") { sourceFilter = "all" }
                BotFilterChip(KettuStrings.t("Chat"), sourceFilter == "main") { sourceFilter = "main" }
                BotFilterChip(KettuStrings.t("Channel"), sourceFilter == "channel") { sourceFilter = "channel" }
                BotFilterChip(KettuStrings.t("Webhook"), sourceFilter == "webhook") { sourceFilter = "webhook" }
                BotFilterChip(KettuStrings.t("Handoff"), sourceFilter == "handoff") { sourceFilter = "handoff" }
            }
        }

        LazyColumn(
            modifier = Modifier.fillMaxSize(),
            contentPadding = PaddingValues(start = 16.dp, end = 16.dp, bottom = 28.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            if (filtered.isEmpty()) {
                item(key = "rec_empty") {
                    BotDetailEmptyStage(
                        icon = KettuIcon.History,
                        title = KettuStrings.t("No matching records"),
                        subtitle = KettuStrings.t("Try adjusting the search or filters."),
                    )
                }
            } else {
                items(LazyListKeyUtils.deduplicateByKey(filtered) { it.id }, key = { "rec_${it.id}" }) { req ->
                    val earlierCount = earlierMap[req.id]?.size ?: 0
                    Column(verticalArrangement = Arrangement.spacedBy(4.dp)) {
                        BotTaskRequestRow(
                            req = req,
                            onClick = { onNavigate(AppRoute.BotTaskDetail(host.id, botId, req.id)) },
                        )
                        if (earlierCount > 0) {
                            Text(
                                text = KettuStrings.tf("+%lld earlier attempts", earlierCount.toLong()),
                                style = KettuType.tag,
                                color = colors.ink3,
                                modifier = Modifier.padding(start = 14.dp),
                            )
                        }
                    }
                }
            }
        }
    }
}
