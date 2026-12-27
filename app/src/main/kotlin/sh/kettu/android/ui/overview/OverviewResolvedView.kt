package cn.sparkon.tutti.ui.overview

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.layout.widthIn
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import androidx.compose.ui.unit.sp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.AgentMark
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.theme.tabular
import cn.sparkon.tutti.ui.bots.BotAvatarView
import sh.kettu.kit.model.AgentInboxAnswer
import sh.kettu.kit.model.AgentInboxItem
import sh.kettu.kit.model.ResolvedDayBucket
import sh.kettu.kit.model.defaultAgentInboxAnswerLabel
import sh.kettu.kit.model.groupResolvedByDay
import java.text.SimpleDateFormat
import java.util.Date
import java.util.Locale

/**
 * View 3 · Resolved history (centered 820dp single column on wide screens):
 * Groups resolved blocking approvals and completed `agentInbox` items by calendar day
 * (`Today` / `Yesterday` / `Earlier`), displaying chosen outcomes, notes, timestamps,
 * one-click Reopen, and Open session.
 */
@Composable
internal fun OverviewResolvedView(
    entries: List<OverviewResolvedEntry>,
    busyItemId: String?,
    showHostName: Boolean,
    nowMs: Long,
    onReopenMessage: (host: HostModel, item: AgentInboxItem) -> Unit,
    onOpenEntry: (OverviewResolvedEntry) -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val grouped = remember(entries, nowMs) {
        groupResolvedByDay(items = entries, nowMs = nowMs) { it.atMs }
    }

    if (entries.isEmpty()) {
        Box(
            modifier = modifier
                .fillMaxSize()
                .padding(32.dp),
            contentAlignment = Alignment.Center,
        ) {
            Column(
                horizontalAlignment = Alignment.CenterHorizontally,
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                KettuIconView(icon = KettuIcon.History, size = 32.dp, tint = colors.faint)
                Text(
                    text = KettuStrings.t("Nothing resolved yet"),
                    style = KettuType.rowTitle,
                    color = colors.ink2,
                )
                Text(
                    text = KettuStrings.t("Permissions, decisions, and deliveries you resolve appear here with what you chose."),
                    style = KettuType.facts,
                    color = colors.ink3,
                    textAlign = androidx.compose.ui.text.style.TextAlign.Center,
                )
            }
        }
        return
    }

    Box(
        modifier = modifier.fillMaxSize(),
        contentAlignment = Alignment.TopCenter,
    ) {
        LazyColumn(
            modifier = Modifier
                .fillMaxSize()
                .widthIn(max = 820.dp),
            contentPadding = PaddingValues(horizontal = 16.dp, vertical = 14.dp),
            verticalArrangement = Arrangement.spacedBy(14.dp),
        ) {
            item(key = "resolved_header") {
                Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                    Text(
                        text = KettuStrings.t("Resolved history"),
                        style = KettuType.navTitle,
                        color = colors.ink,
                    )
                    Text(
                        text = KettuStrings.tf("%lld decisions recorded", entries.size.toLong()),
                        style = KettuType.facts,
                        color = colors.ink3,
                    )
                }
            }

            grouped.forEach { dayGroup ->
                item(key = "day_${dayGroup.bucket.name}") {
                    Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
                        val dayTitle = when (dayGroup.bucket) {
                            ResolvedDayBucket.TODAY -> KettuStrings.t("Today")
                            ResolvedDayBucket.YESTERDAY -> KettuStrings.t("Yesterday")
                            ResolvedDayBucket.EARLIER -> KettuStrings.t("Earlier")
                        }
                        Text(
                            text = dayTitle,
                            style = KettuType.tag.copy(fontSize = 12.sp, fontWeight = FontWeight.SemiBold),
                            color = colors.ink3,
                            modifier = Modifier.padding(start = 2.dp),
                        )

                        Column(
                            modifier = Modifier
                                .fillMaxWidth()
                                .clip(RoundedCornerShape(12.dp))
                                .background(colors.card)
                                .border(0.5.dp, colors.line, RoundedCornerShape(12.dp)),
                        ) {
                            dayGroup.items.forEachIndexed { idx, entry ->
                                if (idx > 0) {
                                    HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)
                                }
                                ResolvedHistoryRow(
                                    entry = entry,
                                    isToday = dayGroup.bucket == ResolvedDayBucket.TODAY,
                                    showHostName = showHostName,
                                    busy = entry is OverviewResolvedEntry.InboxMessage && busyItemId == entry.item.id,
                                    onReopen = {
                                        if (entry is OverviewResolvedEntry.InboxMessage) {
                                            onReopenMessage(entry.host, entry.item)
                                        }
                                    },
                                    onOpen = { onOpenEntry(entry) },
                                )
                            }
                        }
                    }
                }
            }

            item(key = "bottom_spacer") {
                Spacer(Modifier.height(20.dp))
            }
        }
    }
}

@Composable
private fun ResolvedHistoryRow(
    entry: OverviewResolvedEntry,
    isToday: Boolean,
    showHostName: Boolean,
    busy: Boolean,
    onReopen: () -> Unit,
    onOpen: () -> Unit,
) {
    val colors = Palette.colors
    val isInbox = entry is OverviewResolvedEntry.InboxMessage

    val title: String
    val outcomeLabel: String
    val declined: Boolean
    val note: String?
    val agentId: String?
    val botId: String?
    val agentLabel: String
    val projectLabel: String
    val hostName: String?

    when (entry) {
        is OverviewResolvedEntry.InboxMessage -> {
            val msg = entry.item
            val bot = msg.botId?.let { entry.hostState.bot(it) }
            title = msg.title
            outcomeLabel = msg.done?.label?.takeIf { it.isNotBlank() }
                ?: defaultAgentInboxAnswerLabel(msg, msg.done?.answer ?: AgentInboxAnswer.Archive)
            declined = msg.done?.answer is AgentInboxAnswer.Decline
            note = (msg.done?.answer as? AgentInboxAnswer.Response)?.text
            agentId = msg.agentId
            botId = msg.botId
            agentLabel = bot?.name
                ?: msg.agentName?.takeIf { it.isNotBlank() }
                ?: msg.agentId?.let { entry.hostState.agentName(it) }
                ?: ""
            projectLabel = msg.projectPath?.takeIf { it.isNotBlank() }?.let { entry.hostState.projectName(it) }
                ?: KettuStrings.t("No project")
            hostName = if (showHostName) entry.hostState.name else null
        }
        is OverviewResolvedEntry.DoneBlocking -> {
            val rec = entry.record
            val bot = rec.botId?.let { entry.hostState?.bot(it) }
            title = rec.title
            outcomeLabel = rec.answerLabel
            declined = rec.declined
            note = rec.note
            agentId = rec.agentId
            botId = rec.botId
            agentLabel = bot?.name
                ?: rec.agentId?.let { entry.hostState?.agentName(it) }
                ?: ""
            projectLabel = rec.projectPath?.takeIf { it.isNotBlank() }?.let { entry.hostState?.projectName(it) ?: it }
                ?: KettuStrings.t("No project")
            hostName = if (showHostName) entry.hostState?.name else null
        }
    }

    val timeLabel = remember(entry.atMs, isToday) {
        val pattern = if (isToday) "HH:mm" else "MM-dd HH:mm"
        SimpleDateFormat(pattern, Locale.getDefault()).format(Date(entry.atMs))
    }

    Column(
        modifier = Modifier
            .fillMaxWidth()
            .clickable(onClick = onOpen)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        Row(
            modifier = Modifier.fillMaxWidth(),
            verticalAlignment = Alignment.Top,
            horizontalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            Box(modifier = Modifier.padding(top = 2.dp)) {
                val hostState = when (entry) {
                    is OverviewResolvedEntry.InboxMessage -> entry.hostState
                    is OverviewResolvedEntry.DoneBlocking -> entry.hostState
                }
                val host = (entry as? OverviewResolvedEntry.InboxMessage)?.host
                val bot = botId?.let { hostState?.bot(it) }
                when {
                    bot != null -> BotAvatarView(
                        avatar = bot.avatar,
                        name = bot.name,
                        size = 20.dp,
                        botId = bot.id,
                        host = host,
                    )
                    !agentId.isNullOrBlank() -> AgentMark(agentId = agentId, size = 18.dp)
                    else -> KettuIconView(icon = KettuIcon.Layers, size = 16.dp, tint = colors.ink3)
                }
            }

            Column(
                modifier = Modifier.weight(1f),
                verticalArrangement = Arrangement.spacedBy(3.dp),
            ) {
                Text(
                    text = title,
                    style = KettuType.rowTitle.copy(fontSize = 14.sp, fontWeight = FontWeight.Medium),
                    color = colors.ink,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )

                Row(
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(5.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .size(6.dp)
                            .clip(CircleShape)
                            .background(if (declined) colors.danger else colors.ok),
                    )
                    val meta = buildList {
                        add(outcomeLabel)
                        if (agentLabel.isNotBlank()) add(agentLabel)
                        if (projectLabel.isNotBlank()) add(projectLabel)
                        if (!hostName.isNullOrBlank()) add(hostName)
                        add(timeLabel)
                    }.joinToString(" · ")
                    Text(
                        text = meta,
                        style = KettuType.facts.copy(fontSize = 12.sp).tabular,
                        color = colors.ink3,
                        maxLines = 1,
                        overflow = TextOverflow.Ellipsis,
                    )
                }

                if (!note.isNullOrBlank()) {
                    Text(
                        text = KettuStrings.tf("Note: %@", note),
                        style = KettuType.facts.copy(fontSize = 12.sp),
                        color = colors.ink2,
                        maxLines = 2,
                        overflow = TextOverflow.Ellipsis,
                    )
                }
            }
        }

        Row(
            modifier = Modifier
                .fillMaxWidth()
                .padding(start = 30.dp),
            horizontalArrangement = Arrangement.spacedBy(8.dp),
            verticalAlignment = Alignment.CenterVertically,
        ) {
            if (isInbox) {
                Row(
                    modifier = Modifier
                        .clip(RoundedCornerShape(7.dp))
                        .background(colors.subtle)
                        .border(0.5.dp, colors.line, RoundedCornerShape(7.dp))
                        .clickable(enabled = !busy, onClick = onReopen)
                        .padding(horizontal = 9.dp, vertical = 5.dp),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(4.dp),
                ) {
                    KettuIconView(icon = KettuIcon.Undo, size = 12.dp, tint = colors.ink2)
                    Text(
                        text = KettuStrings.t("Reopen"),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.ink,
                    )
                }
            }
            Row(
                modifier = Modifier
                    .clip(RoundedCornerShape(7.dp))
                    .clickable(onClick = onOpen)
                    .padding(horizontal = 8.dp, vertical = 5.dp),
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(4.dp),
            ) {
                Text(
                    text = KettuStrings.t("Open session"),
                    style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                    color = colors.ink2,
                )
                KettuIconView(icon = KettuIcon.External, size = 11.dp, tint = colors.ink3)
            }
        }
    }
}
