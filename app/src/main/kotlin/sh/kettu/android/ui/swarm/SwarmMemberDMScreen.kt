package cn.sparkon.tutti.ui.swarm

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
import androidx.compose.foundation.layout.imePadding
import androidx.compose.foundation.layout.navigationBarsPadding
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.foundation.text.BasicTextField
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateListOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.rememberCoroutineScope
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.graphics.Color
import androidx.compose.ui.graphics.SolidColor
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import kotlinx.coroutines.launch
import cn.sparkon.tutti.app.AppModel
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuMonoFont
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuButton
import cn.sparkon.tutti.ui.common.KettuButtonStyle
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.live.TurnDots
import cn.sparkon.tutti.ui.main.SecondaryTopBar
import sh.kettu.kit.client.sendSwarmDirectMessage
import sh.kettu.kit.model.SwarmCoordinatorPrompts
import sh.kettu.kit.model.SwarmMember
import sh.kettu.kit.model.SwarmMemberState
import sh.kettu.kit.model.SwarmPost
import sh.kettu.kit.model.SwarmSnapshot

// ============================================================================
// Swarm Member Detail & Direct Message View (hi-fi `g6-live/swarm-dm.html`)
// (1:1 parity with iOS PR #222 SwarmMemberDMView.swift)
// ============================================================================

private data class LocalSentDirectMessage(
    val id: Long,
    val text: String,
)

/**
 * Swarm member detail and direct-message view:
 * - Member identity bar: `@name`, pinned model, workspace mode (`share`/`branch`/`inherit`), state pill
 * - Coordinator brief card (`member.brief`)
 * - Chronological posts authored by or mentioning this member + sent direct message bubbles
 * - Live DM composer (`Direct message · @name`, `Request model switch`, fixed model pill) sending
 *   directly into the member's session via `sessions.send`
 * - Read-only footer with `Back to Coordinator` CTA when the member has been `KILLED`.
 */
@Composable
fun SwarmMemberDMScreen(
    app: AppModel,
    host: HostModel,
    swarm: SwarmSnapshot,
    member: SwarmMember,
    onBack: () -> Unit,
    onOpenMemberSession: ((sessionId: String) -> Unit)? = null,
    onRequestModelSwitch: ((member: SwarmMember) -> Unit)? = null,
    onBackToCoordinator: () -> Unit = onBack,
) {
    val colors = Palette.colors
    val scope = rememberCoroutineScope()

    var draft by remember(member.name) { mutableStateOf("") }
    var sending by remember { mutableStateOf(false) }
    val sentMessages = remember(member.name) { mutableStateListOf<LocalSentDirectMessage>() }

    val relatedPosts: List<SwarmPost> = remember(swarm.posts, member.name) {
        swarm.posts.filter { post ->
            post.from.equals(member.name, ignoreCase = true) ||
                post.resolvedMentions.any { it.equals(member.name, ignoreCase = true) || it.equals("all", ignoreCase = true) }
        }.sortedBy { it.seq }
    }

    val isKilled = member.state == SwarmMemberState.KILLED
    val memberSessionId = member.sessionId

    fun sendMessage() {
        val text = draft.trim()
        if (text.isEmpty() || sending || isKilled || memberSessionId.isNullOrEmpty()) return
        sending = true
        scope.launch {
            runCatching {
                host.client.sendSwarmDirectMessage(memberSessionId, text)
                sentMessages.add(LocalSentDirectMessage(System.currentTimeMillis(), text))
                draft = ""
            }.onFailure { err ->
                app.showToast(err.message ?: KettuStrings.t("Couldn't send message"))
            }
            sending = false
        }
    }

    Column(
        modifier = Modifier
            .fillMaxSize()
            .background(colors.app)
            .navigationBarsPadding()
            .imePadding(),
    ) {
        SecondaryTopBar(
            title = "@${member.name}",
            subtitle = listOfNotNull(
                member.shortModel,
                member.workspace?.rawValue,
            ).joinToString(" · ").ifEmpty { swarm.title ?: KettuStrings.t("Swarm") },
            onBack = onBack,
            trailing = {
                if (!memberSessionId.isNullOrEmpty() && onOpenMemberSession != null) {
                    Row(
                        modifier = Modifier
                            .clip(CircleShape)
                            .background(colors.card)
                            .border(0.5.dp, colors.line, CircleShape)
                            .clickable { onOpenMemberSession(memberSessionId) }
                            .padding(horizontal = 10.dp, vertical = 6.dp),
                        verticalAlignment = Alignment.CenterVertically,
                        horizontalArrangement = Arrangement.spacedBy(5.dp),
                    ) {
                        KettuIconView(icon = KettuIcon.External, size = 14.dp, tint = colors.control)
                        Text(
                            text = KettuStrings.t("Session"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.control,
                        )
                    }
                }
            },
        )

        // Member metadata header strip
        Row(
            modifier = Modifier
                .fillMaxWidth()
                .background(colors.subtle)
                .padding(horizontal = 16.dp, vertical = 8.dp),
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            when (member.state) {
                SwarmMemberState.WORKING -> {
                    TurnDots(size = 12.dp, color = colors.paneAgent, animated = true)
                    KettuTag(
                        text = KettuStrings.t("Working"),
                        color = colors.paneAgentInk,
                        background = colors.paneAgent.copy(alpha = 0.14f),
                    )
                }
                SwarmMemberState.KILLED -> {
                    KettuTag(
                        text = KettuStrings.t("Removed"),
                        color = colors.dangerStrong,
                        background = colors.dangerTint,
                    )
                }
                else -> {
                    KettuTag(
                        text = KettuStrings.t("Standby"),
                        color = colors.ink2,
                        background = colors.card,
                    )
                }
            }
            member.shortModel?.let { m ->
                KettuTag(text = m, color = colors.ink2, background = colors.card)
            }
            member.workspace?.let { ws ->
                KettuTag(text = ws.rawValue, color = colors.primaryInk, background = colors.primaryBg)
            }
            Spacer(Modifier.weight(1f))
            member.branch?.takeIf { it.isNotBlank() }?.let { b ->
                Text(
                    text = b,
                    fontFamily = KettuMonoFont,
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }
        HorizontalDivider(thickness = 0.5.dp, color = colors.lineSubtle)

        LazyColumn(
            modifier = Modifier.weight(1f).fillMaxWidth(),
            contentPadding = PaddingValues(16.dp),
            verticalArrangement = Arrangement.spacedBy(10.dp),
        ) {
            // Coordinator brief card
            member.brief?.takeIf { it.isNotBlank() }?.let { brief ->
                item(key = "brief") {
                    KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(13.dp)) {
                        Text(
                            text = KettuStrings.t("Assignment brief"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                            color = colors.primaryInk,
                        )
                        Spacer(Modifier.height(5.dp))
                        Text(text = brief, style = KettuType.body, color = colors.ink)
                    }
                }
            }

            if (relatedPosts.isEmpty() && sentMessages.isEmpty()) {
                item(key = "empty_dm") {
                    Box(modifier = Modifier.fillMaxWidth().padding(vertical = 28.dp), contentAlignment = Alignment.Center) {
                        Text(
                            text = KettuStrings.tf("No board activity with @%@ yet.", member.name),
                            style = KettuType.facts,
                            color = colors.ink3,
                        )
                    }
                }
            } else {
                items(relatedPosts, key = { "post_${it.seq}" }) { post ->
                    SwarmPostCard(
                        post = post,
                        memberMap = swarm.members.associateBy { it.name },
                        onTapMention = {},
                        onTapSeq = {},
                    )
                }
                items(sentMessages, key = { "dm_${it.id}" }) { msg ->
                    Row(modifier = Modifier.fillMaxWidth(), horizontalArrangement = Arrangement.End) {
                        Column(
                            modifier = Modifier
                                .clip(RoundedCornerShape(14.dp))
                                .background(colors.primaryBg)
                                .padding(horizontal = 12.dp, vertical = 9.dp),
                        ) {
                            Text(
                                text = KettuStrings.t("Sent direct message"),
                                style = KettuType.tag,
                                color = colors.primaryInk,
                            )
                            Text(text = msg.text, style = KettuType.body, color = colors.ink)
                        }
                    }
                }
            }
        }

        // Bottom composer (or read-only Removed footer)
        HorizontalDivider(thickness = 0.5.dp, color = colors.line)
        if (isKilled) {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .padding(14.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
                horizontalAlignment = Alignment.CenterHorizontally,
            ) {
                Text(
                    text = KettuStrings.tf("@%@ was removed from the swarm and cannot receive messages.", member.name),
                    style = KettuType.facts,
                    color = colors.ink3,
                )
                KettuButton(
                    text = KettuStrings.t("Back to Coordinator"),
                    icon = KettuIcon.Back,
                    style = KettuButtonStyle.Subtle,
                    onClick = onBackToCoordinator,
                    modifier = Modifier.fillMaxWidth(),
                )
            }
        } else {
            Column(
                modifier = Modifier
                    .fillMaxWidth()
                    .background(colors.card)
                    .padding(horizontal = 12.dp, vertical = 8.dp),
                verticalArrangement = Arrangement.spacedBy(8.dp),
            ) {
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Text(
                        text = SwarmCoordinatorPrompts.directMessageBanner(member.name),
                        style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                        color = colors.primaryInk,
                        modifier = Modifier.weight(1f),
                    )
                    if (!member.isCoordinator && onRequestModelSwitch != null) {
                        Text(
                            text = KettuStrings.t("Switch model…"),
                            style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                            color = colors.ink2,
                            modifier = Modifier
                                .clip(RoundedCornerShape(7.dp))
                                .background(colors.subtle)
                                .clickable { onRequestModelSwitch(member) }
                                .padding(horizontal = 8.dp, vertical = 4.dp),
                        )
                    }
                }
                Row(
                    modifier = Modifier.fillMaxWidth(),
                    verticalAlignment = Alignment.CenterVertically,
                    horizontalArrangement = Arrangement.spacedBy(8.dp),
                ) {
                    Box(
                        modifier = Modifier
                            .weight(1f)
                            .clip(RoundedCornerShape(12.dp))
                            .background(colors.subtle)
                            .border(0.5.dp, colors.line, RoundedCornerShape(12.dp))
                            .padding(horizontal = 12.dp, vertical = 9.dp),
                    ) {
                        if (draft.isEmpty()) {
                            Text(
                                text = KettuStrings.tf("Message @%@…", member.name),
                                style = KettuType.body,
                                color = colors.faint,
                            )
                        }
                        BasicTextField(
                            value = draft,
                            onValueChange = { draft = it },
                            enabled = !sending && !memberSessionId.isNullOrEmpty(),
                            textStyle = KettuType.body.copy(color = colors.ink),
                            cursorBrush = SolidColor(colors.control),
                            keyboardOptions = KeyboardOptions(imeAction = ImeAction.Send),
                            keyboardActions = KeyboardActions(onSend = { sendMessage() }),
                            maxLines = 4,
                            modifier = Modifier.fillMaxWidth(),
                        )
                    }
                    val canSend = draft.trim().isNotEmpty() && !sending && !memberSessionId.isNullOrEmpty()
                    Box(
                        modifier = Modifier
                            .size(38.dp)
                            .clip(CircleShape)
                            .background(if (canSend) colors.control else colors.subtle)
                            .clickable(enabled = canSend) { sendMessage() },
                        contentAlignment = Alignment.Center,
                    ) {
                        if (sending) {
                            TurnDots(size = 13.dp, color = Color.White, animated = true)
                        } else {
                            KettuIconView(
                                icon = KettuIcon.Send,
                                size = 16.dp,
                                tint = if (canSend) Color.White else colors.disabled,
                            )
                        }
                    }
                }
            }
        }
    }
}
