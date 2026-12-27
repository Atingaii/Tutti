package cn.sparkon.tutti.ui.overview

import androidx.compose.foundation.background
import androidx.compose.foundation.border
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.RoundedCornerShape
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
import cn.sparkon.tutti.app.HostUiState
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import sh.kettu.kit.model.Routine

/**
 * On-demand single-line system alert strip for Overview:
 * renders 0dp (completely unmounted) when healthy; surfaces only actionable alerts
 * (expired sign-in, offline host with waiting/running work, plan limit >= 85%, or update ready).
 * Strictly follows neutral hairline styling with zero left vertical accent bars.
 */
@Composable
internal fun OverviewAlertStrip(
    scopedHosts: List<Pair<HostModel, HostUiState>>,
    routinesByHost: Map<String, List<Routine>>,
    dismissedAlertIds: Set<String>,
    nowMs: Long,
    appUpdateReadyVersion: String?,
    onAction: (OverviewAlertAction) -> Unit,
    onDismiss: (List<String>) -> Unit,
    modifier: Modifier = Modifier,
) {
    val alerts = remember(scopedHosts, routinesByHost, dismissedAlertIds, nowMs, appUpdateReadyVersion) {
        computeOverviewSystemAlerts(
            scopedHosts = scopedHosts,
            routinesByHost = routinesByHost,
            dismissedAlertIds = dismissedAlertIds,
            nowMs = nowMs,
            appUpdateReadyVersion = appUpdateReadyVersion,
            formatResetShort = { resetsAtMs, now -> formatOverviewCountdown(resetsAtMs - now) },
        )
    }
    if (alerts.isEmpty()) return

    val colors = Palette.colors
    val primary = alerts.first()
    val secondary = alerts.getOrNull(1)
    val isDanger = primary.tone == OverviewAlertTone.Danger
    val bg = if (isDanger) colors.dangerTint else colors.warningTint
    val border = if (isDanger) colors.dangerBorder else colors.line
    val iconTint = if (isDanger) colors.danger else colors.warning

    Row(
        modifier = modifier
            .fillMaxWidth()
            .padding(horizontal = 16.dp, vertical = 6.dp)
            .clip(RoundedCornerShape(10.dp))
            .background(bg)
            .border(0.5.dp, border, RoundedCornerShape(10.dp))
            .padding(start = 10.dp, end = 6.dp, top = 7.dp, bottom = 7.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(
            icon = KettuIcon.Alert,
            size = 15.dp,
            tint = iconTint,
        )
        Text(
            text = if (secondary != null) "${primary.text} · ${secondary.text}" else primary.text,
            style = KettuType.facts.copy(fontSize = 12.5.sp, fontWeight = FontWeight.Medium),
            color = colors.ink,
            // What is wrong stands at the end of the line, so it must not be the part cut off.
            maxLines = 3,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Box(
            modifier = Modifier
                .clip(RoundedCornerShape(7.dp))
                .background(colors.card)
                .border(0.5.dp, colors.line, RoundedCornerShape(7.dp))
                .clickable { onAction(primary.action) }
                .padding(horizontal = 8.dp, vertical = 4.dp),
        ) {
            Text(
                text = primary.actionLabel,
                style = KettuType.tag.copy(fontWeight = FontWeight.Medium),
                color = colors.ink,
                maxLines = 1,
            )
        }
        Box(
            modifier = Modifier
                .size(26.dp)
                .clip(RoundedCornerShape(6.dp))
                .clickable {
                    val toDismiss = buildList {
                        add(primary.id)
                        secondary?.let { add(it.id) }
                    }
                    onDismiss(toDismiss)
                },
            contentAlignment = Alignment.Center,
        ) {
            KettuIconView(
                icon = KettuIcon.Close,
                size = 13.dp,
                tint = colors.ink3,
                contentDescription = KettuStrings.t("Dismiss"),
            )
        }
    }
}

/** Compact relative countdown string (e.g. "2h 15m" / "2 小时 15 分"). */
internal fun formatOverviewCountdown(remainingMs: Double): String {
    val totalSec = (remainingMs / 1000.0).toLong()
    if (totalSec <= 0L) return ""
    val days = totalSec / 86_400L
    val hours = (totalSec % 86_400L) / 3_600L
    val mins = (totalSec % 3_600L) / 60L
    val isZh = KettuStrings.isChinese()
    return when {
        days > 0L -> if (isZh) "${days}天${if (hours > 0) "${hours}小时" else ""}" else "${days}d${if (hours > 0) " ${hours}h" else ""}"
        hours > 0L -> if (isZh) "${hours}小时${if (mins > 0) "${mins}分" else ""}" else "${hours}h${if (mins > 0) " ${mins}m" else ""}"
        mins > 0L -> if (isZh) "${mins}分钟" else "${mins}m"
        else -> if (isZh) "1分钟内" else "<1m"
    }
}
