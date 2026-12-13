package cn.sparkon.tutti.ui.swarm

import androidx.compose.foundation.background
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuGlassStyle
import cn.sparkon.tutti.ui.common.KettuTag
import cn.sparkon.tutti.ui.common.kettuGlass
import cn.sparkon.tutti.ui.live.TurnDots
import sh.kettu.kit.model.SwarmSnapshot
import sh.kettu.kit.model.SwarmStatus

// ============================================================================
// Floating Swarm Live Dock (exported for Integration to mount in SessionScreen)
// (1:1 parity with hi-fi `g6-live/swarm-dock.html` & iOS SwarmLiveDock.swift)
// ============================================================================

/**
 * Self-contained live Swarm floating dock bar for `SessionScreen` (renders nothing when the
 * session does not belong to an active or completed swarm).
 */
@Composable
fun SessionSwarmLiveDock(
    host: HostModel,
    sessionId: String,
    onOpenSwarm: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val holder = rememberSwarmSessionState(host = host, sessionId = sessionId)
    val swarm = holder.swarm ?: return
    SwarmLiveDock(
        swarm = swarm,
        unreadCount = holder.unreadCount,
        onOpenSwarm = {
            holder.markAllRead()
            onOpenSwarm()
        },
        modifier = modifier,
    )
}

/**
 * Pure floating glass Swarm dock bar displayed directly above the session composer.
 *
 * Shows live active count (`2/5 active`) with native 3x3 [TurnDots], swarm title,
 * latest message board post preview, unread badge, and opens [SwarmPanelScreen] on tap.
 */
@Composable
fun SwarmLiveDock(
    swarm: SwarmSnapshot,
    unreadCount: Int = 0,
    onOpenSwarm: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val colors = Palette.colors
    val activeCount = swarm.activeCount
    val totalCount = swarm.aliveCount.coerceAtLeast(swarm.members.size)
    val isLive = activeCount > 0 && swarm.status == SwarmStatus.ACTIVE
    val latest = swarm.latestPost

    Row(
        modifier = modifier
            .fillMaxWidth()
            .kettuGlass(shape = RoundedCornerShape(16.dp), style = KettuGlassStyle.Tray)
            .clickable(onClick = onOpenSwarm)
            .padding(horizontal = 12.dp, vertical = 9.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(10.dp),
    ) {
        Box(
            modifier = Modifier
                .size(30.dp)
                .clip(RoundedCornerShape(9.dp))
                .background(if (isLive) colors.paneAgent.copy(alpha = 0.14f) else colors.primaryBg),
            contentAlignment = Alignment.Center,
        ) {
            if (isLive) {
                TurnDots(size = 13.dp, color = colors.paneAgent, animated = true)
            } else {
                KettuIconView(icon = KettuIcon.Share, size = 15.dp, tint = colors.primaryInk)
            }
        }

        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(2.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Text(
                    text = swarm.title?.takeIf { it.isNotBlank() }?.let { "${KettuStrings.t("Swarm")} · $it" }
                        ?: KettuStrings.t("Swarm"),
                    style = KettuType.facts.copy(fontWeight = FontWeight.SemiBold),
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                KettuTag(
                    text = when {
                        swarm.status == SwarmStatus.DONE -> KettuStrings.t("Done")
                        isLive -> KettuStrings.tf("%lld/%lld active", activeCount, totalCount)
                        else -> KettuStrings.tf("%lld standby", swarm.standbyCount)
                    },
                    color = when {
                        swarm.status == SwarmStatus.DONE -> colors.ok
                        isLive -> colors.primaryInk
                        else -> colors.ink2
                    },
                    background = when {
                        swarm.status == SwarmStatus.DONE -> colors.ok.copy(alpha = 0.14f)
                        isLive -> colors.primaryBg
                        else -> colors.subtle
                    },
                )
            }

            if (latest != null) {
                Text(
                    text = "@${latest.from}: ${latest.text.replace('\n', ' ')}",
                    style = KettuType.tag,
                    color = colors.ink3,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        if (unreadCount > 0) {
            Box(
                modifier = Modifier
                    .clip(CircleShape)
                    .background(colors.control)
                    .padding(horizontal = 6.dp, vertical = 2.dp),
                contentAlignment = Alignment.Center,
            ) {
                Text(
                    text = unreadCount.toString(),
                    style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
                    color = androidx.compose.ui.graphics.Color.White,
                )
            }
        }

        KettuIconView(icon = KettuIcon.ChevronRight, size = 16.dp, tint = colors.faint)
    }
}
