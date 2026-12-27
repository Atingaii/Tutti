package cn.sparkon.tutti.ui.bots

import androidx.compose.foundation.BorderStroke
import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.heightIn
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Surface
import androidx.compose.material3.Text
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
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.draw.shadow
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.AppRoute
import cn.sparkon.tutti.app.HostManagePage
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.SessionRef
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.common.AnswerRow
import cn.sparkon.tutti.ui.common.AttentionDot
import cn.sparkon.tutti.ui.common.DotMatrix
import cn.sparkon.tutti.ui.common.HostLinkVisual
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuGlassIconButton
import cn.sparkon.tutti.ui.common.ModalBottomSheet
import cn.sparkon.tutti.ui.hosts.MemoryDegradedLayerCard
import cn.sparkon.tutti.ui.hosts.MemorySourcePill
import sh.kettu.kit.client.memoryEntries
import sh.kettu.kit.client.memoryOverview
import sh.kettu.kit.client.queryMemory
import sh.kettu.kit.model.BotChat
import sh.kettu.kit.model.BotChatKind
import sh.kettu.kit.model.BotHandoffStatus
import sh.kettu.kit.model.BotMemoryProposal
import sh.kettu.kit.model.BotSpaceList
import sh.kettu.kit.model.BotTaskSections
import sh.kettu.kit.model.BotView
import sh.kettu.kit.model.BotWorkspaceEntry
import sh.kettu.kit.model.MemoryEntry
import sh.kettu.kit.model.MemoryLayer
import sh.kettu.kit.model.MemoryLayerBackendStatus
import sh.kettu.kit.model.MemoryOverview
import sh.kettu.kit.model.MemoryScope
import sh.kettu.kit.model.SessionSummary
import sh.kettu.kit.model.parsePluginMemoryBackendId
import java.time.LocalDate
import java.time.ZoneId

/**
 * Centered Bot A·V profile header shared by [BotPageScreen] and [BotColumnSheet]
 * (aligned 1:1 with Desktop 12-08 A·V and iOS `BotAVProfileHeader`).
 */
@Composable
fun BotAVProfileHeader(
    bot: BotView,
    host: HostModel,
    hostName: String,
    online: Boolean,
    waitingCount: Int,
    activeCount: Int,
    compact: Boolean = false,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val avatarSize = if (compact) 54.dp else 64.dp
    val roleLine = remember(bot.roleMarkdown, bot.name, bot.description) {
        extractRoleFirstSentence(
            roleMarkdown = bot.roleMarkdown,
            botName = bot.name,
            fallbackDescription = bot.description,
        )
    }

    Column(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 20.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.spacedBy(if (compact) 5.dp else 7.dp),
    ) {
        Box(
            modifier = Modifier
                .shadow(
                    elevation = 4.dp,
                    shape = RoundedCornerShape(percent = 26),
                    ambientColor = Color.Black.copy(alpha = 0.08f),
                    spotColor = Color.Black.copy(alpha = 0.08f),
                )
                .alpha(if (bot.paused) 0.58f else 1f),
        ) {
            BotAvatarView(
                avatar = bot.avatar,
                name = bot.name,
                size = avatarSize,
                botId = bot.id,
                host = host,
                status = bot.effectiveStatus,
                showStatusDot = false,
                isPrivate = bot.isPrivate,
                offline = !online,
            )
        }

        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            Text(
                text = bot.name,
                style = KettuType.navTitle.copy(
                    fontSize = if (compact) 17.sp else 19.sp,
                    fontWeight = FontWeight.SemiBold,
                ),
                color = colors.ink,
                maxLines = 1,
                overflow = TextOverflow.Ellipsis,
            )
            if (bot.handle.isNotBlank()) {
                Text(
                    text = "@${bot.handle}",
                    style = KettuType.tag.copy(fontFamily = KettuMonoFont, fontSize = 12.5.sp),
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        // Live status indicator + computer name
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(6.dp),
        ) {
            when {
                !online -> {
                    KettuIconView(icon = KettuIcon.WifiOff, size = 12.dp, tint = colors.ink3)
                    Text(
                        text = KettuStrings.t("Offline"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink3,
                    )
                }
                bot.paused -> {
                    KettuIconView(icon = KettuIcon.Pause, size = 12.dp, tint = colors.warning)
                    Text(
                        text = KettuStrings.t("Paused"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.warning,
                    )
                }
                waitingCount > 0 -> {
                    AttentionDot(size = 7.dp)
                    Text(
                        text = KettuStrings.t("Waiting for you"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.att,
                    )
                }
                activeCount > 0 -> {
                    DotMatrix(size = 11.dp, color = colors.fox, animated = true)
                    Text(
                        text = KettuStrings.t("Working"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.fox,
                    )
                }
                else -> {
                    Box(
                        modifier = Modifier
                            .size(7.dp)
                            .clip(CircleShape)
                            .background(colors.online),
                    )
                    Text(
                        text = KettuStrings.t("Ready"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink2,
                    )
                }
            }

            if (hostName.isNotBlank()) {
                Text(text = "·", style = KettuType.tag, color = colors.faint)
                Text(
                    text = hostName,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        if (roleLine.isNotBlank()) {
            Text(
                text = roleLine,
                style = KettuType.facts.copy(lineHeight = 18.sp),
                color = colors.ink2,
                textAlign = TextAlign.Center,
                maxLines = if (compact) 2 else 3,
                overflow = TextOverflow.Ellipsis,
                modifier = Modifier.widthIn(max = 310.dp),
            )
        }
    }
}

/**
 * 3-segment Bot A·V switcher (`Tasks | Memory | Files`) with fox-soft attention count badges
 * shown ONLY when Tasks are waiting for you or Memory proposals need approval.
 */
@Composable
fun BotAVSegmentedBar(
    selected: BotPanelSection,
    onSelect: (BotPanelSection) -> Unit,
    waitingTasksCount: Int,
    memoryProposalsCount: Int,
    modifier: Modifier = Modifier,
    /** Opens the terminals of the chat on a page of their own; null where there are none to open. */
    onOpenTerminal: (() -> Unit)? = null,
) {
    val colors = Palette.colors
    val containerShape = RoundedCornerShape(12.dp)
    val itemShape = RoundedCornerShape(9.5.dp)

    // Each name keeps the room it needs, on a second row where large text leaves none.
    AnswerRow(
        modifier = modifier
            .fillMaxWidth()
            .clip(containerShape)
            .background(colors.subtle)
            .border(0.5.dp, colors.lineSubtle, containerShape)
            .padding(3.dp),
        spacing = 3.dp,
    ) {
        BotPanelSection.entries.forEach { section ->
            val isSelected = selected == section
            val badgeCount = when (section) {
                BotPanelSection.Tasks -> waitingTasksCount
                BotPanelSection.Memory -> memoryProposalsCount
                BotPanelSection.Space -> 0
            }
            Row(
                modifier = Modifier
                    .weight(1f)
                    .then(if (section == BotPanelSection.Tasks) Modifier.mainAnswer() else Modifier)
                    .clip(itemShape)
                    .background(if (isSelected) colors.card else Color.Transparent)
                    .then(
                        if (isSelected) {
                            Modifier.border(0.5.dp, colors.line, itemShape)
                        } else {
                            Modifier
                        },
                    )
                    .clickable { onSelect(section) }
                    .padding(horizontal = 6.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = section.localizedTitle(),
                    style = KettuType.buttonSmall.copy(
                        fontWeight = if (isSelected) FontWeight.SemiBold else FontWeight.Medium,
                    ),
                    color = if (isSelected) colors.ink else colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
                if (badgeCount > 0) {
                    Spacer(Modifier.size(4.dp))
                    Box(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.attTint)
                            .padding(horizontal = 5.dp, vertical = 1.dp),
                        contentAlignment = Alignment.Center,
                    ) {
                        Text(
                            text = badgeCount.toString(),
                            style = KettuType.tag.copy(
                                fontSize = 10.5.sp,
                                fontWeight = FontWeight.SemiBold,
                            ).tabular,
                            color = colors.att,
                            maxLines = 1,
                        )
                    }
                }
            }
        }
        if (onOpenTerminal != null) {
            Row(
                modifier = Modifier
                    .weight(1f)
                    .clip(itemShape)
                    .clickable(onClick = onOpenTerminal)
                    .padding(horizontal = 6.dp, vertical = 7.dp),
                horizontalArrangement = Arrangement.Center,
                verticalAlignment = Alignment.CenterVertically,
            ) {
                Text(
                    text = KettuStrings.t("Terminal"),
                    style = KettuType.buttonSmall.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
    }
}

/**
 * Compact inline preview for the active Bot A·V segment (`Tasks`, `Memory`, or `Files`),
 * showing top actionable items + a quiet summary footer with `"All ›"` to the full panel.
 */
@Composable
fun BotAVSegmentPreview(
    app: AppModel,
    host: HostModel,
    bot: BotView,
    selected: BotPanelSection,
    taskSections: BotTaskSections,
    memoryEntries: List<MemoryEntry>,
    memoryProposals: List<BotMemoryProposal>,
    memoryOverview: MemoryOverview? = null,
    spaceList: BotSpaceList?,
    isOnline: Boolean,
    onNavigate: ((AppRoute) -> Unit)? = null,
    onOpenFull: (BotPanelSection) -> Unit,
    onOpenTask: (String) -> Unit,
    onOpenChat: (String) -> Unit,
    onOpenSession: (String) -> Unit,
    onOpenPausedCalls: () -> Unit,
    onMemoryChanged: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    var answeringProposalId by remember { mutableStateOf<String?>(null) }

    Column(
        modifier = modifier.fillMaxWidth(),
        verticalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        when (selected) {
            BotPanelSection.Tasks -> {
                val heldCalls = bot.pausedCalls.orEmpty()
                val grantAsks = bot.grantAsks.orEmpty()
                val heldReplies = bot.channelReplies.orEmpty()
                val needsYou = taskSections.needsYou
                val runningReqs = taskSections.running
                val runningHandoffs = bot.handoffs.orEmpty().filter { it.status == BotHandoffStatus.RUNNING }

                if (heldCalls.isNotEmpty()) {
                    Surface(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clip(RoundedCornerShape(14.dp))
                            .clickable(onClick = onOpenPausedCalls),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.warningTint,
                        border = BorderStroke(0.5.dp, colors.warning.copy(alpha = 0.35f)),
                    ) {
                        Row(
                            modifier = Modifier.padding(horizontal = 12.dp, vertical = 10.dp),
                            verticalAlignment = Alignment.CenterVertically,
                            horizontalArrangement = Arrangement.spacedBy(8.dp),
                        ) {
                            KettuIconView(icon = KettuIcon.Pause, size = 15.dp, tint = colors.warning)
                            Text(
                                text = KettuStrings.tf("%lld incoming calls held while paused", heldCalls.size.toLong()),
                                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                                color = colors.ink,
                                maxLines = 1,
                                overflow = TextOverflow.Ellipsis,
                                modifier = Modifier.weight(1f),
                            )
                            KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.ink3)
                        }
                    }
                }

                // Waiting for you block (grant asks, held channel replies, waiting tasks)
                val hasWaiting = grantAsks.isNotEmpty() || heldReplies.isNotEmpty() || needsYou.isNotEmpty()
                if (hasWaiting) {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.attTint,
                        border = BorderStroke(0.5.dp, colors.attRing),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AttentionDot(size = 7.dp)
                                Text(
                                    text = KettuStrings.t("Waiting for you"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.att,
                                )
                            }

                            var shownCount = 0
                            grantAsks.take(2).forEach { ask ->
                                if (shownCount > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.attRing.copy(alpha = 0.5f))
                                shownCount++
                                val matchChat = bot.allChats.firstOrNull { it.sessionId == ask.sessionId }
                                BotAVPreviewRow(
                                    icon = if (ask.ssh != null) KettuIcon.Server else KettuIcon.Shield,
                                    iconTint = colors.att,
                                    title = ask.ssh?.alias
                                        ?: ask.projectName?.takeIf { it.isNotBlank() }
                                        ?: ask.hostName.ifBlank { KettuStrings.t("Access request") },
                                    subtitle = if (ask.registerProjectOnly) {
                                        KettuStrings.t("Register folder as project")
                                    } else {
                                        KettuStrings.t("Waiting for your approval")
                                    },
                                    onClick = {
                                        if (matchChat != null) onOpenChat(matchChat.id) else onOpenSession(ask.sessionId)
                                    },
                                )
                            }

                            heldReplies.take((3 - shownCount).coerceAtLeast(0)).forEach { reply ->
                                if (shownCount > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.attRing.copy(alpha = 0.5f))
                                shownCount++
                                BotAVPreviewRow(
                                    icon = KettuIcon.Reply,
                                    iconTint = colors.att,
                                    title = reply.chatTitle.ifBlank { reply.channelKey },
                                    subtitle = KettuStrings.t("Review reply before posting"),
                                    onClick = { onOpenChat(reply.chatId) },
                                )
                            }

                            needsYou.take((3 - shownCount).coerceAtLeast(0)).forEach { req ->
                                if (shownCount > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.attRing.copy(alpha = 0.5f))
                                shownCount++
                                BotAVPreviewRow(
                                    icon = KettuIcon.TaskDaily,
                                    iconTint = colors.att,
                                    title = req.waitingTitle?.takeIf { it.isNotBlank() }
                                        ?: req.title.ifBlank { req.projectName.ifBlank { KettuStrings.t("Task") } },
                                    subtitle = listOfNotNull(
                                        req.projectName.takeIf { it.isNotBlank() },
                                        req.targetHostName.takeIf { it.isNotBlank() },
                                    ).joinToString(" · ").ifBlank { KettuStrings.t("Waiting for approval") },
                                    onClick = { onOpenTask(req.id) },
                                )
                            }
                        }
                    }
                }

                // Working block (top 2 running tasks / handoffs)
                val hasWorking = runningReqs.isNotEmpty() || runningHandoffs.isNotEmpty()
                if (hasWorking) {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.card,
                        border = BorderStroke(0.5.dp, colors.line),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                DotMatrix(size = 10.dp, color = colors.fox, animated = true)
                                Text(
                                    text = KettuStrings.t("Working"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.ink2,
                                )
                            }
                            var shown = 0
                            runningReqs.take(2).forEach { req ->
                                if (shown > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                shown++
                                BotAVPreviewRow(
                                    icon = KettuIcon.TaskDaily,
                                    iconTint = colors.fox,
                                    title = req.title.ifBlank { req.projectName.ifBlank { KettuStrings.t("Running task") } },
                                    subtitle = listOfNotNull(
                                        req.projectName.takeIf { it.isNotBlank() },
                                        req.targetHostName.takeIf { it.isNotBlank() },
                                    ).joinToString(" · "),
                                    onClick = { onOpenTask(req.id) },
                                )
                            }
                            runningHandoffs.take((2 - shown).coerceAtLeast(0)).forEach { ho ->
                                if (shown > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                shown++
                                BotAVPreviewRow(
                                    icon = KettuIcon.Bot,
                                    iconTint = colors.fox,
                                    title = ho.title.ifBlank { KettuStrings.t("Handoff") },
                                    subtitle = KettuStrings.t("Running"),
                                    onClick = { onOpenFull(BotPanelSection.Tasks) },
                                )
                            }
                        }
                    }
                }

                // Quiet empty state + Today's completed tasks when idle
                if (!hasWaiting && !hasWorking) {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.card,
                        border = BorderStroke(0.5.dp, colors.line),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            if (taskSections.todayDone.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("Nothing running or waiting right now."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                                )
                            } else {
                                taskSections.todayDone.take(2).forEachIndexed { idx, req ->
                                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                    BotAVPreviewRow(
                                        icon = KettuIcon.CheckCircle,
                                        iconTint = colors.success,
                                        title = req.title.ifBlank { req.projectName.ifBlank { KettuStrings.t("Done") } },
                                        subtitle = listOfNotNull(
                                            req.projectName.takeIf { it.isNotBlank() },
                                            BotV2Labels.formatRelativeTime(req.updatedAt).takeIf { it.isNotBlank() },
                                        ).joinToString(" · "),
                                        onClick = { onOpenTask(req.id) },
                                    )
                                }
                            }
                        }
                    }
                }

                val summaryParts = buildList {
                    if (taskSections.queued.isNotEmpty()) {
                        add(KettuStrings.tf("Queued %lld", taskSections.queued.size.toLong()))
                    }
                    if (taskSections.waitingHost.isNotEmpty()) {
                        add(KettuStrings.tf("For a computer %lld", taskSections.waitingHost.size.toLong()))
                    }
                    add(KettuStrings.tf("Today %lld", taskSections.todayDone.size.toLong()))
                }.joinToString(" · ")
                BotAVSegmentFooterRow(
                    summary = summaryParts,
                    onOpenAll = { onOpenFull(BotPanelSection.Tasks) },
                )
            }

            BotPanelSection.Memory -> {
                val botMemoryStatus = memoryOverview?.layerStatus(MemoryLayer.BOT) ?: MemoryLayerBackendStatus.BUILTIN
                val canRememberProposal = isOnline && botMemoryStatus.canWrite

                if (!botMemoryStatus.isBuiltin) {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .padding(horizontal = 2.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.SpaceBetween,
                    ) {
                        Text(
                            text = KettuStrings.t("Memory provider"),
                            style = KettuType.tag,
                            color = colors.ink3,
                        )
                        MemorySourcePill(
                            status = botMemoryStatus,
                            backends = memoryOverview?.availableBackends,
                            onClick = {
                                val nav = onNavigate
                                if (nav != null) {
                                    val parsed = parsePluginMemoryBackendId(botMemoryStatus.backendId)
                                    if (botMemoryStatus.state != "missing" && parsed != null) {
                                        nav(AppRoute.PluginHome(host.id, parsed.pluginId))
                                    } else {
                                        nav(AppRoute.HostManage(host.id, HostManagePage.Memory))
                                    }
                                } else {
                                    onOpenFull(BotPanelSection.Memory)
                                }
                            },
                        )
                    }
                }

                if (memoryProposals.isNotEmpty()) {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.attTint,
                        border = BorderStroke(0.5.dp, colors.attRing),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .padding(horizontal = 12.dp, vertical = 8.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                AttentionDot(size = 7.dp)
                                Text(
                                    text = KettuStrings.t("Waiting for your OK"),
                                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                                    color = colors.att,
                                )
                            }
                            memoryProposals.take(2).forEachIndexed { idx, prop ->
                                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.attRing.copy(alpha = 0.5f))
                                Column(
                                    modifier = Modifier
                                        .fillMaxWidth()
                                        .padding(horizontal = 12.dp, vertical = 9.dp),
                                    verticalArrangement = Arrangement.spacedBy(6.dp),
                                ) {
                                    Text(
                                        text = prop.title.ifBlank { KettuStrings.t("Memory proposal") },
                                        style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                                        color = colors.ink,
                                        maxLines = 1,
                                        overflow = TextOverflow.Ellipsis,
                                    )
                                    if (prop.description.isNotBlank()) {
                                        Text(
                                            text = prop.description,
                                            style = KettuType.tag,
                                            color = colors.ink2,
                                            maxLines = 2,
                                            overflow = TextOverflow.Ellipsis,
                                        )
                                    }
                                    AnswerRow {
                                        val busy = answeringProposalId == prop.id
                                        KettuButton(
                                            text = KettuStrings.t("Remember"),
                                            style = KettuButtonStyle.Primary,
                                            compact = true,
                                            enabled = canRememberProposal && !busy,
                                            onClick = {
                                                answeringProposalId = prop.id
                                                scope.launch {
                                                    host.answerBotMemoryProposal(bot.id, prop.sessionId, prop.entryId, remember = true)
                                                        .onSuccess { onMemoryChanged() }
                                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                                    answeringProposalId = null
                                                }
                                            },
                                            modifier = Modifier.mainAnswer(),
                                        )
                                        KettuButton(
                                            text = KettuStrings.t("Don’t"),
                                            style = KettuButtonStyle.Subtle,
                                            compact = true,
                                            enabled = isOnline && !busy,
                                            onClick = {
                                                answeringProposalId = prop.id
                                                scope.launch {
                                                    host.answerBotMemoryProposal(bot.id, prop.sessionId, prop.entryId, remember = false)
                                                        .onSuccess { onMemoryChanged() }
                                                        .onFailure { app.showToast(it.message ?: KettuStrings.t("Action failed")) }
                                                    answeringProposalId = null
                                                }
                                            },
                                        )
                                    }
                                }
                            }
                        }
                    }
                }

                if (botMemoryStatus.isDegraded && memoryOverview != null && onNavigate != null) {
                    MemoryDegradedLayerCard(
                        app = app,
                        host = host,
                        layer = MemoryLayer.BOT,
                        status = botMemoryStatus,
                        providers = memoryOverview.effectiveProviders,
                        backends = memoryOverview.availableBackends,
                        onNavigate = onNavigate,
                        onSwitchedToBuiltin = onMemoryChanged,
                        compact = true,
                    )
                } else {
                    Surface(
                        modifier = Modifier.fillMaxWidth(),
                        shape = RoundedCornerShape(14.dp),
                        color = colors.card,
                        border = BorderStroke(0.5.dp, colors.line),
                    ) {
                        Column(modifier = Modifier.fillMaxWidth()) {
                            if (memoryEntries.isEmpty()) {
                                Text(
                                    text = KettuStrings.t("No shared memories yet."),
                                    style = KettuType.facts,
                                    color = colors.ink3,
                                    modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                                )
                            } else {
                                memoryEntries.take(2).forEachIndexed { idx, entry ->
                                    if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                    BotAVPreviewRow(
                                        icon = KettuIcon.Idea,
                                        iconTint = colors.ink2,
                                        title = entry.title.ifBlank { entry.id },
                                        subtitle = entry.description.ifBlank { entry.body }.trim(),
                                        trailingTag = if (entry.isReadOnly) KettuStrings.t("Read-only") else null,
                                        onClick = { onOpenFull(BotPanelSection.Memory) },
                                    )
                                }
                            }
                        }
                    }
                }

                val memCount = maxOf(bot.memoryCount, memoryEntries.size)
                val footerSummary = if (botMemoryStatus.isDegraded) {
                    KettuStrings.t("Memory provider needs attention")
                } else {
                    KettuStrings.tf("%lld remembered · shared by every chat", memCount.toLong())
                }
                BotAVSegmentFooterRow(
                    summary = footerSummary,
                    onOpenAll = { onOpenFull(BotPanelSection.Memory) },
                )
            }

            BotPanelSection.Space -> {
                val notes = spaceList?.notes.orEmpty().take(2)
                val inbox = spaceList?.inbox.orEmpty().take(2)
                val todayStart = remember {
                    LocalDate.now().atStartOfDay(ZoneId.systemDefault()).toInstant().toEpochMilli().toDouble()
                }
                val hasFiles = notes.isNotEmpty() || inbox.isNotEmpty()

                Surface(
                    modifier = Modifier.fillMaxWidth(),
                    shape = RoundedCornerShape(14.dp),
                    color = colors.card,
                    border = BorderStroke(0.5.dp, colors.line),
                ) {
                    Column(modifier = Modifier.fillMaxWidth()) {
                        if (!hasFiles) {
                            Text(
                                text = KettuStrings.t("No files yet."),
                                style = KettuType.facts,
                                color = colors.ink3,
                                modifier = Modifier.padding(horizontal = 14.dp, vertical = 12.dp),
                            )
                        } else {
                            val combined: List<Pair<BotWorkspaceEntry, String>> = buildList {
                                notes.forEach { add(it to KettuStrings.t("Notes")) }
                                inbox.forEach { add(it to KettuStrings.t("From you")) }
                            }
                            combined.forEachIndexed { idx, (entry, groupLabel) ->
                                if (idx > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                val isNew = entry.updatedAt >= todayStart && entry.updatedAt > 0.0
                                BotAVPreviewRow(
                                    icon = if (entry.kind == BotWorkspaceEntry.Kind.FOLDER) KettuIcon.Folder else KettuIcon.File,
                                    iconTint = if (entry.kind == BotWorkspaceEntry.Kind.FOLDER) colors.folder else colors.ink2,
                                    title = entry.name,
                                    subtitle = "$groupLabel · ${BotV2Labels.formatBytes(entry.size)}",
                                    trailingTag = if (isNew) KettuStrings.t("NEW") else null,
                                    onClick = { onOpenFull(BotPanelSection.Space) },
                                )
                            }
                        }
                    }
                }

                val totalFiles = spaceList?.totalFileCount ?: 0
                val totalSize = BotV2Labels.formatBytes(spaceList?.totalBytes ?: 0L)
                val tempCount = spaceList?.temp?.size ?: 0
                val filesSummary = if (tempCount > 0) {
                    KettuStrings.tf("%lld files · %@ · %lld temporary", totalFiles.toLong(), totalSize, tempCount.toLong())
                } else {
                    KettuStrings.tf("%lld files · %@", totalFiles.toLong(), totalSize)
                }
                BotAVSegmentFooterRow(
                    summary = filesSummary,
                    onOpenAll = { onOpenFull(BotPanelSection.Space) },
                )
            }
        }
    }
}

@Composable
private fun BotAVPreviewRow(
    icon: KettuIcon,
    iconTint: Color,
    title: String,
    subtitle: String,
    trailingTag: String? = null,
    onClick: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 12.dp, vertical = 10.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(9.dp),
    ) {
        KettuIconView(icon = icon, size = 15.dp, tint = iconTint)
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.5.dp)) {
            Text(
                text = title,
                style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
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
        if (!trailingTag.isNullOrBlank()) {
            BotMiniTag(text = trailingTag, fg = colors.control, bg = colors.controlTint)
        }
        KettuIconView(icon = KettuIcon.ChevronRight, size = 13.dp, tint = colors.faint)
    }
}

@Composable
private fun BotAVSegmentFooterRow(
    summary: String,
    onOpenAll: () -> Unit,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 4.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = summary,
            style = KettuType.tag.tabular,
            color = colors.ink3,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Row(
            modifier = Modifier
                .clip(RoundedCornerShape(8.dp))
                .clickable(onClick = onOpenAll)
                .padding(horizontal = 6.dp, vertical = 3.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(2.dp),
        ) {
            Text(
                text = KettuStrings.t("All"),
                style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                color = colors.control,
            )
            KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
        }
    }
}

/**
 * Top-right status capsule inside [BotChatScreen] (Desktop A·V hidden-column equivalent):
 * priority Offline > Paused > Waiting(count) > Working(count) > Idle icon button.
 * Tapping opens [BotColumnSheet].
 */
@Composable
fun BotStatusCapsuleButton(
    online: Boolean,
    paused: Boolean,
    waitingCount: Int,
    activeCount: Int,
    onClick: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    when (val state = resolveBotStatusCapsule(online, paused, waitingCount, activeCount)) {
        BotStatusCapsuleState.Idle -> {
            KettuGlassIconButton(
                icon = KettuIcon.Panel,
                contentDescription = KettuStrings.t("Bot overview"),
                onClick = onClick,
                iconSize = 17.dp,
                hazeState = null,
                modifier = modifier,
            )
        }

        BotStatusCapsuleState.Offline -> {
            Surface(
                modifier = modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClick),
                shape = CircleShape,
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.WifiOff, size = 12.dp, tint = colors.ink3)
                    Text(
                        text = KettuStrings.t("Offline"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink3,
                    )
                }
            }
        }

        BotStatusCapsuleState.Paused -> {
            Surface(
                modifier = modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClick),
                shape = CircleShape,
                color = colors.warningTint,
                border = BorderStroke(0.5.dp, colors.warning.copy(alpha = 0.4f)),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Pause, size = 12.dp, tint = colors.warning)
                    Text(
                        text = KettuStrings.t("Paused"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.warning,
                    )
                }
            }
        }

        is BotStatusCapsuleState.Waiting -> {
            Surface(
                modifier = modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClick),
                shape = CircleShape,
                color = colors.attTint,
                border = BorderStroke(0.5.dp, colors.attRing),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    AttentionDot(size = 7.dp)
                    Text(
                        text = KettuStrings.tf("Waiting · %lld", state.count.toLong()),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                        color = colors.att,
                    )
                }
            }
        }

        is BotStatusCapsuleState.Working -> {
            Surface(
                modifier = modifier
                    .clip(CircleShape)
                    .clickable(onClick = onClick),
                shape = CircleShape,
                color = colors.subtle,
                border = BorderStroke(0.5.dp, colors.line),
            ) {
                Row(
                    modifier = Modifier.padding(horizontal = 10.dp, vertical = 6.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(6.dp),
                ) {
                    DotMatrix(size = 11.dp, color = colors.fox, animated = true)
                    Text(
                        text = KettuStrings.tf("Working · %lld", state.count.toLong()),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold).tabular,
                        color = colors.ink,
                    )
                }
            }
        }
    }
}

/**
 * Modal sheet opened when tapping the Bot chat title chevron:
 * lets users switch among open chats & channels, create a new chat, browse archived chats,
 * or manage the current chat (rename, set default, archive/restore, delete).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotChatSwitcherSheet(
    host: HostModel,
    bot: BotView,
    currentChatId: String,
    sessionsById: Map<String, SessionSummary>,
    isOnline: Boolean,
    isDefaultChat: Boolean,
    canDismissCurrent: Boolean,
    canDeleteCurrent: Boolean,
    isEmptyCurrent: Boolean,
    onSelectChat: (String) -> Unit,
    onNewChat: () -> Unit,
    onOpenBotPage: () -> Unit,
    onRenameCurrent: () -> Unit,
    onSetDefaultCurrent: () -> Unit,
    onArchiveCurrent: () -> Unit,
    onRestoreCurrent: () -> Unit,
    onDeleteCurrent: () -> Unit,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    var showArchived by remember { mutableStateOf(false) }

    val allChats = remember(bot.chats, bot.defaultChatId, bot.mainSessionId) { bot.allChats }
    val defaultChat = remember(bot.chats, bot.defaultChatId, bot.mainSessionId) { bot.defaultChat }
    val openChats = remember(allChats, defaultChat) {
        val list = allChats.filterNot { it.archived }
        list.sortedWith(
            compareByDescending<BotChat> { it.id == defaultChat?.id }
                .thenByDescending { it.kind != BotChatKind.CHANNEL }
                .thenByDescending { it.updatedAt },
        )
    }
    val archivedChats = remember(allChats) {
        allChats.filter { it.archived }.sortedByDescending { it.updatedAt }
    }
    val currentChat = remember(allChats, currentChatId) {
        allChats.firstOrNull { it.id == currentChatId }
    }

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .heightIn(max = 640.dp)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Header
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(10.dp),
            ) {
                BotAvatarView(
                    avatar = bot.avatar,
                    name = bot.name,
                    size = 34.dp,
                    botId = bot.id,
                    host = host,
                    status = bot.effectiveStatus,
                    offline = !isOnline,
                )
                Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(1.dp)) {
                    Text(
                        text = KettuStrings.tf("%@’s chats", bot.name),
                        style = KettuType.navTitle.copy(fontSize = 16.sp, fontWeight = FontWeight.SemiBold),
                        color = colors.ink,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                    Text(
                        text = KettuStrings.t("One shared memory"),
                        style = KettuType.tag,
                        color = colors.ink3,
                    )
                }
                KettuButton(
                    text = KettuStrings.t("New chat"),
                    icon = KettuIcon.NewSession,
                    style = KettuButtonStyle.Primary,
                    compact = true,
                    enabled = isOnline,
                    onClick = {
                        onDismiss()
                        onNewChat()
                    },
                )
            }

            // Open chats list
            BotFormSectionCard {
                openChats.forEachIndexed { idx, item ->
                    val isCurrent = item.id == currentChatId
                    val isMain = item.id == defaultChat?.id
                    val sess = item.sessionId?.let { sessionsById[it] }
                    val isRunning = sess?.status?.isRunning == true
                    val isWaiting = (sess?.permissionCount ?: 0) > 0
                    val title = chatDisplayTitle(item, bot, sessionsById)

                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable {
                                onDismiss()
                                if (!isCurrent) onSelectChat(item.id)
                            }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(9.dp),
                    ) {
                        when {
                            isWaiting -> AttentionDot(size = 8.dp)
                            isRunning -> DotMatrix(size = 12.dp, color = colors.fox, animated = true)
                            else -> KettuIconView(
                                icon = if (item.kind == BotChatKind.CHANNEL) KettuIcon.Plug else KettuIcon.Chat,
                                size = 15.dp,
                                tint = if (isCurrent) colors.control else colors.ink3,
                            )
                        }
                        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
                            Row(
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(6.dp),
                            ) {
                                Text(
                                    text = title,
                                    style = KettuType.rowTitle.copy(
                                        fontSize = 14.5.sp,
                                        fontWeight = if (isCurrent) FontWeight.SemiBold else FontWeight.Medium,
                                    ),
                                    color = colors.ink,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f, fill = false),
                                )
                                if (isMain) {
                                    BotMiniTag(
                                        text = KettuStrings.t("Main"),
                                        fg = colors.control,
                                        bg = colors.controlTint,
                                    )
                                } else if (item.kind == BotChatKind.CHANNEL) {
                                    val badge = if (item.isOutsideGroup) KettuStrings.t("Group") else KettuStrings.t("DM")
                                    BotMiniTag(text = badge, fg = colors.ink2, bg = colors.subtle)
                                }
                            }
                            val rel = BotV2Labels.formatRelativeTime(item.updatedAt)
                            if (rel.isNotBlank()) {
                                Text(text = rel, style = KettuType.tag, color = colors.ink3)
                            }
                        }
                        if (isCurrent) {
                            KettuIconView(icon = KettuIcon.Check, size = 15.dp, tint = colors.control)
                        }
                    }
                    if (idx < openChats.lastIndex) {
                        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    }
                }
            }

            // Archived chats toggleable sub-list
            if (archivedChats.isNotEmpty()) {
                BotFormSectionCard {
                    Row(
                        modifier = Modifier
                            .fillMaxWidth()
                            .clickable { showArchived = !showArchived }
                            .padding(horizontal = 14.dp, vertical = 11.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(8.dp),
                    ) {
                        KettuIconView(
                            icon = if (showArchived) KettuIcon.ChevronDown else KettuIcon.ChevronRight,
                            size = 13.dp,
                            tint = colors.ink3,
                        )
                        Text(
                            text = KettuStrings.tf("Archived chats (%lld)", archivedChats.size.toLong()),
                            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            modifier = Modifier.weight(1f),
                        )
                    }
                    if (showArchived) {
                        archivedChats.forEach { item ->
                            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                            val isCurrent = item.id == currentChatId
                            Row(
                                modifier = Modifier
                                    .fillMaxWidth()
                                    .clickable {
                                        onDismiss()
                                        if (!isCurrent) onSelectChat(item.id)
                                    }
                                    .padding(horizontal = 14.dp, vertical = 10.dp),
                                verticalAlignment = Alignment.CenterVertically,
                                horizontalArrangement = Arrangement.spacedBy(8.dp),
                            ) {
                                KettuIconView(icon = KettuIcon.Archive, size = 14.dp, tint = colors.ink3)
                                Text(
                                    text = chatDisplayTitle(item, bot, sessionsById),
                                    style = KettuType.facts,
                                    color = colors.ink2,
                                    maxLines = 1,
                                    overflow = TextOverflow.Ellipsis,
                                    modifier = Modifier.weight(1f),
                                )
                                if (isCurrent) {
                                    KettuIconView(icon = KettuIcon.Check, size = 14.dp, tint = colors.control)
                                }
                            }
                        }
                    }
                }
            }

            // This chat actions + Bot home link
            if (currentChat != null) {
                BotFormSectionCard(title = KettuStrings.t("This chat")) {
                    var rows = 0
                    if (isOnline && !currentChat.archived) {
                        BotSwitcherActionRow(
                            icon = KettuIcon.Edit,
                            title = KettuStrings.t("Rename chat"),
                            onClick = {
                                onDismiss()
                                onRenameCurrent()
                            },
                        )
                        rows++
                    }
                    if (isOnline && !isDefaultChat && currentChat.isDefaultCandidate) {
                        if (rows > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotSwitcherActionRow(
                            icon = KettuIcon.Home,
                            title = KettuStrings.t("Set as default chat"),
                            onClick = {
                                onDismiss()
                                onSetDefaultCurrent()
                            },
                        )
                        rows++
                    }
                    if (isOnline && currentChat.archived) {
                        if (rows > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotSwitcherActionRow(
                            icon = KettuIcon.Undo,
                            title = KettuStrings.t("Restore"),
                            onClick = {
                                onDismiss()
                                onRestoreCurrent()
                            },
                        )
                        rows++
                    } else if (isOnline && canDismissCurrent) {
                        if (rows > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotSwitcherActionRow(
                            icon = KettuIcon.Archive,
                            title = when {
                                isEmptyCurrent -> KettuStrings.t("Close empty chat")
                                currentChat.kind == BotChatKind.CHANNEL -> KettuStrings.t("Close chat")
                                else -> KettuStrings.t("Archive this chat")
                            },
                            onClick = {
                                onDismiss()
                                onArchiveCurrent()
                            },
                        )
                        rows++
                    }
                    if (isOnline && canDeleteCurrent) {
                        if (rows > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                        BotSwitcherActionRow(
                            icon = KettuIcon.Trash,
                            title = KettuStrings.t("Delete this chat…"),
                            tint = colors.dangerStrong,
                            onClick = {
                                onDismiss()
                                onDeleteCurrent()
                            },
                        )
                        rows++
                    }
                    if (rows > 0) HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                    BotSwitcherActionRow(
                        icon = KettuIcon.Bot,
                        title = KettuStrings.tf("Open %@’s page", bot.name),
                        tint = colors.control,
                        onClick = {
                            onDismiss()
                            onOpenBotPage()
                        },
                    )
                }
            }
        }
    }
}

@Composable
private fun BotSwitcherActionRow(
    icon: KettuIcon,
    title: String,
    tint: Color = Palette.colors.ink,
    onClick: () -> Unit,
) {
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onClick)
            .padding(horizontal = 14.dp, vertical = 12.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        KettuIconView(icon = icon, size = 16.dp, tint = tint)
        Text(
            text = title,
            style = KettuType.facts.copy(fontWeight = FontWeight.Medium),
            color = tint,
            modifier = Modifier.weight(1f),
        )
    }
}

/**
 * Large modal sheet opened from [BotStatusCapsuleButton] inside [BotChatScreen]
 * (phone equivalent of Desktop's right-hand Bot column).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun BotColumnSheet(
    app: AppModel,
    host: HostModel,
    botId: String,
    waitingCount: Int,
    activeCount: Int,
    onOpenSettings: () -> Unit,
    onOpenPanel: (BotPanelSection) -> Unit,
    onOpenTerminal: (() -> Unit)?,
    onOpenWorkRecord: () -> Unit,
    onOpenTask: (String) -> Unit,
    onOpenChat: (String) -> Unit,
    onOpenSession: (String) -> Unit,
    onOpenPausedCalls: () -> Unit,
    onNavigate: ((AppRoute) -> Unit)? = null,
    onDismiss: () -> Unit,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()
    val hostState by host.state.collectAsState()
    val bot = hostState.bot(botId) ?: return
    val isOnline = hostState.effectiveLinkVisual() == HostLinkVisual.Online

    var selectedSegment by rememberSaveable(host.id, botId) { mutableStateOf(BotPanelSection.Tasks) }
    var spaceList by remember(host.id, botId) { mutableStateOf<BotSpaceList?>(null) }
    var memoryOverview by remember(host.id, botId) { mutableStateOf<MemoryOverview?>(null) }
    var memoryEntries by remember(host.id, botId) { mutableStateOf<List<MemoryEntry>>(emptyList()) }

    suspend fun loadBotMemoryPreview() {
        val ov = runCatching { host.client.memoryOverview() }.getOrNull()
        if (ov != null) memoryOverview = ov
        val botLayer = (ov ?: memoryOverview)?.layerStatus(MemoryLayer.BOT)
        if (botLayer?.isDegraded == true) {
            memoryEntries = emptyList()
            return
        }
        val botScope = MemoryScope.Bot(botId)
        val fetched = if (botLayer != null && !botLayer.isBuiltin) {
            runCatching { host.client.queryMemory(botScope, limit = 5).items }.getOrNull()
        } else {
            runCatching { host.client.memoryEntries(botScope) }.getOrNull()
        }
        if (fetched != null) memoryEntries = fetched
    }

    fun reloadMemories() {
        if (!isOnline) return
        scope.launch {
            host.refreshBotMemoryProposals(botId)
            loadBotMemoryPreview()
            host.refreshBot(botId)
        }
    }

    LaunchedEffect(host.id, botId, isOnline) {
        if (isOnline) {
            host.refreshBotMemoryProposals(botId)
            host.botSpaceList(botId).onSuccess { spaceList = it }
            loadBotMemoryPreview()
        }
    }

    val botRequests = remember(hostState.botRequests, botId) {
        hostState.botRequests.filter { it.botId == botId }
    }
    val taskSections = remember(botRequests) { BotTaskSections.build(botRequests) }
    val memoryProposals = hostState.botMemoryProposals[botId].orEmpty()

    ModalBottomSheet(
        onDismissRequest = onDismiss,
        sheetState = rememberModalBottomSheetState(skipPartiallyExpanded = true),
        containerColor = colors.app,
    ) {
        Column(
            modifier = Modifier
                .fillMaxWidth()
                .navigationBarsPadding()
                .heightIn(max = 680.dp)
                .verticalScroll(rememberScrollState())
                .padding(horizontal = 16.dp)
                .padding(bottom = 20.dp),
            verticalArrangement = Arrangement.spacedBy(12.dp),
        ) {
            // Top bar: Settings gear + Close
            Row(
                modifier = Modifier.fillMaxWidth(),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(10.dp))
                        .clickable {
                            onDismiss()
                            onOpenSettings()
                        }
                        .padding(horizontal = 8.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Settings, size = 16.dp, tint = colors.ink2)
                    Text(
                        text = KettuStrings.t("Settings"),
                        style = KettuType.buttonSmall,
                        color = colors.ink2,
                    )
                }

                Box(
                    modifier = Modifier
                        .size(32.dp)
                        .clip(CircleShape)
                        .background(colors.subtle)
                        .clickable(onClick = onDismiss),
                    contentAlignment = Alignment.Center,
                ) {
                    KettuIconView(icon = KettuIcon.Close, size = 14.dp, tint = colors.ink2)
                }
            }

            BotAVProfileHeader(
                bot = bot,
                host = host,
                hostName = hostState.name,
                online = isOnline,
                waitingCount = waitingCount,
                activeCount = activeCount,
                compact = true,
            )

            BotAVSegmentedBar(
                selected = selectedSegment,
                onSelect = { selectedSegment = it },
                waitingTasksCount = waitingCount,
                memoryProposalsCount = memoryProposals.size,
                onOpenTerminal = onOpenTerminal?.let { open ->
                    {
                        onDismiss()
                        open()
                    }
                },
            )

            BotAVSegmentPreview(
                app = app,
                host = host,
                bot = bot,
                selected = selectedSegment,
                taskSections = taskSections,
                memoryEntries = memoryEntries,
                memoryProposals = memoryProposals,
                memoryOverview = memoryOverview,
                spaceList = spaceList,
                isOnline = isOnline,
                onNavigate = onNavigate?.let { nav ->
                    { route ->
                        onDismiss()
                        nav(route)
                    }
                },
                onOpenFull = { sec ->
                    onDismiss()
                    onOpenPanel(sec)
                },
                onOpenTask = { reqId ->
                    onDismiss()
                    onOpenTask(reqId)
                },
                onOpenChat = { cid ->
                    onDismiss()
                    onOpenChat(cid)
                },
                onOpenSession = { sid ->
                    onDismiss()
                    onOpenSession(sid)
                },
                onOpenPausedCalls = {
                    onDismiss()
                    onOpenPausedCalls()
                },
                onMemoryChanged = ::reloadMemories,
            )

            HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

            Row(
                modifier = Modifier
                    .fillMaxWidth()
                    .padding(horizontal = 4.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.SpaceBetween,
            ) {
                Text(
                    text = KettuStrings.tf(
                        "%lld today · %lld working",
                        taskSections.todayDone.size.toLong(),
                        activeCount.toLong(),
                    ),
                    style = KettuType.tag.tabular,
                    color = colors.ink3,
                )
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(8.dp))
                        .clickable {
                            onDismiss()
                            onOpenWorkRecord()
                        }
                        .padding(horizontal = 6.dp, vertical = 4.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(3.dp),
                ) {
                    Text(
                        text = KettuStrings.t("Work record"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                        color = colors.control,
                    )
                    KettuIconView(icon = KettuIcon.ChevronRight, size = 12.dp, tint = colors.control)
                }
            }
        }
    }
}
