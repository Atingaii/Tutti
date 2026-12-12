package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.clip
import androidx.compose.ui.semantics.contentDescription
import androidx.compose.ui.semantics.semantics
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuIconView
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import sh.kettu.kit.model.HostBatteryPowerState
import sh.kettu.kit.model.HostPowerLoad
import sh.kettu.kit.model.PrimaryPowerReading

/**
 * Localized presentation strings derived from a [HostPowerLoad] reading.
 */
internal data class HostPowerDisplaySpec(
    val primaryKind: PrimaryPowerReading.Kind?,
    val primaryTitle: String?,
    val primaryWattsText: String?,
    val headerBadgeText: String?,
    val compactChipText: String?,
    val secondaryDetail: String?,
    val batteryPowerDetail: String?,
    val batteryWattsCompact: String?,
)

/**
 * Builds localized display copy for [power], returning null when [power] is null or contains
 * no displayable wattage readings.
 *
 * - Prefers whole-system power labeled as "System power" (localized in Simplified Chinese).
 * - When only CPU power is reported, explicitly labels it as "CPU power" (localized in Simplified Chinese).
 * - Never promotes battery-only wattage into a system or CPU primary reading.
 */
internal fun buildHostPowerDisplaySpec(power: HostPowerLoad?): HostPowerDisplaySpec? {
    if (power == null) return null
    val primary = power.primaryReading
    val batteryWatts = power.batteryWatts?.takeIf { it.isFinite() && it >= 0.0 }
    if (primary == null && batteryWatts == null) return null

    val primaryTitle: String?
    val primaryWattsText: String?
    val headerBadgeText: String?
    val compactChipText: String?
    val secondaryDetail: String?

    if (primary != null) {
        val formatted = HostPowerLoad.formatWatts(primary.watts)
        primaryWattsText = formatted
        when (primary.kind) {
            PrimaryPowerReading.Kind.SYSTEM -> {
                primaryTitle = KettuStrings.t("System power")
                headerBadgeText = KettuStrings.tf("System power %@", formatted)
                compactChipText = formatted
                val cpuExtra = power.cpuWatts?.takeIf { it.isFinite() && it >= 0.0 }
                secondaryDetail = cpuExtra?.let {
                    KettuStrings.tf("CPU power %@", HostPowerLoad.formatWatts(it))
                }
            }
            PrimaryPowerReading.Kind.CPU -> {
                primaryTitle = KettuStrings.t("CPU power")
                headerBadgeText = KettuStrings.tf("CPU power %@", formatted)
                compactChipText = "CPU $formatted"
                secondaryDetail = KettuStrings.t("CPU package power only")
            }
        }
    } else {
        primaryTitle = null
        primaryWattsText = null
        headerBadgeText = null
        compactChipText = null
        secondaryDetail = null
    }

    val batteryWattsCompact = batteryWatts?.let { HostPowerLoad.formatWatts(it) }
    val batteryPowerDetail = batteryWattsCompact?.let { formatted ->
        when (power.batteryState) {
            HostBatteryPowerState.CHARGING -> KettuStrings.tf("Battery charging %@", formatted)
            HostBatteryPowerState.DISCHARGING -> KettuStrings.tf("Battery discharging %@", formatted)
            HostBatteryPowerState.IDLE -> KettuStrings.tf("Battery idle %@", formatted)
            null -> KettuStrings.tf("Battery %@", formatted)
        }
    }

    return HostPowerDisplaySpec(
        primaryKind = primary?.kind,
        primaryTitle = primaryTitle,
        primaryWattsText = primaryWattsText,
        headerBadgeText = headerBadgeText,
        compactChipText = compactChipText,
        secondaryDetail = secondaryDetail,
        batteryPowerDetail = batteryPowerDetail,
        batteryWattsCompact = batteryWattsCompact,
    )
}

/**
 * Compact power pill displayed in the HostLoadScreen header alongside CPU and Memory legends.
 */
@Composable
internal fun PowerHeaderBadge(
    spec: HostPowerDisplaySpec,
    modifier: Modifier = Modifier,
) {
    val label = spec.headerBadgeText ?: return
    val colors = Palette.colors
    Row(
        modifier = modifier
            .clip(RoundedCornerShape(999.dp))
            .background(colors.subtle)
            .padding(horizontal = 8.dp, vertical = 4.dp)
            .semantics(mergeDescendants = true) { contentDescription = label },
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        KettuIconView(icon = KettuIcon.Bolt, size = 12.dp, tint = colors.fox)
        Text(
            text = label,
            style = KettuType.tag.copy(
                fontWeight = FontWeight.SemiBold,
                fontFeatureSettings = "tnum",
            ),
            color = colors.ink2,
            maxLines = 1,
            softWrap = false,
            overflow = TextOverflow.Ellipsis,
        )
    }
}

/**
 * Single-bar power summary shown inside the dashboard [HostLoadOverviewCard].
 * Renders whole-system or CPU-only draw when available, or battery power only when no separate
 * battery status bar is already displayed.
 */
@Composable
internal fun PowerStatusBar(
    power: HostPowerLoad,
    hasBatteryBar: Boolean,
) {
    val spec = buildHostPowerDisplaySpec(power) ?: return
    val colors = Palette.colors

    val title: String
    val valueText: String
    val subtitle: String?
    when {
        spec.primaryKind != null && spec.primaryTitle != null && spec.primaryWattsText != null -> {
            title = spec.primaryTitle
            valueText = spec.primaryWattsText
            subtitle = spec.secondaryDetail?.takeIf { spec.primaryKind == PrimaryPowerReading.Kind.SYSTEM }
        }
        !hasBatteryBar && spec.batteryPowerDetail != null && spec.batteryWattsCompact != null -> {
            title = spec.batteryPowerDetail
            valueText = spec.batteryWattsCompact
            subtitle = null
        }
        else -> return
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(colors.subtle)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        KettuIconView(icon = KettuIcon.Bolt, size = 16.dp, tint = colors.fox)
        Text(
            text = if (subtitle != null) "$title · $subtitle" else title,
            style = KettuType.facts,
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
        Text(
            text = valueText,
            style = KettuType.facts.copy(
                fontWeight = FontWeight.SemiBold,
                fontFeatureSettings = "tnum",
            ),
            color = colors.ink,
            maxLines = 1,
            softWrap = false,
        )
    }
}

/**
 * Detailed power card shown on [HostLoadScreen].
 * Clearly distinguishes whole-system draw ("System power") from CPU-only draw ("CPU power"),
 * and never fabricates missing readings.
 */
@Composable
internal fun PowerDetailCard(
    power: HostPowerLoad,
    hasBatteryCard: Boolean,
) {
    val spec = buildHostPowerDisplaySpec(power) ?: return
    val colors = Palette.colors

    val headerTitle: String
    val headerValue: String
    val detailLines: List<String>

    when {
        spec.primaryKind != null && spec.primaryTitle != null && spec.primaryWattsText != null -> {
            headerTitle = spec.primaryTitle
            headerValue = spec.primaryWattsText
            detailLines = buildList {
                spec.secondaryDetail?.let { add(it) }
                if (!hasBatteryCard) {
                    spec.batteryPowerDetail?.let { add(it) }
                }
            }
        }
        !hasBatteryCard && spec.batteryPowerDetail != null && spec.batteryWattsCompact != null -> {
            headerTitle = KettuStrings.t("Battery power")
            headerValue = spec.batteryWattsCompact
            detailLines = listOf(spec.batteryPowerDetail)
        }
        else -> return
    }

    KettuCard(modifier = Modifier.fillMaxWidth()) {
        Row(
            verticalAlignment = Alignment.CenterVertically,
            horizontalArrangement = Arrangement.spacedBy(8.dp),
        ) {
            KettuIconView(icon = KettuIcon.Bolt, size = 18.dp, tint = colors.fox)
            Text(
                text = headerTitle,
                style = KettuType.rowTitle,
                color = colors.ink,
                modifier = Modifier.weight(1f),
            )
            Text(
                text = headerValue,
                style = KettuType.navTitle.copy(fontFeatureSettings = "tnum"),
                color = colors.ink,
            )
        }
        if (detailLines.isNotEmpty()) {
            Spacer(Modifier.height(6.dp))
            Column(verticalArrangement = Arrangement.spacedBy(2.dp)) {
                detailLines.forEach { line ->
                    Text(
                        text = line,
                        style = KettuType.facts.copy(fontFeatureSettings = "tnum"),
                        color = colors.ink3,
                    )
                }
            }
        }
    }
}

/**
 * Supplementary battery charge/discharge wattage row displayed inside the Battery detail card.
 */
@Composable
internal fun BatteryPowerDetailRow(detailText: String) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .padding(horizontal = 2.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(6.dp),
    ) {
        KettuIconView(icon = KettuIcon.Bolt, size = 14.dp, tint = colors.fox)
        Text(
            text = detailText,
            style = KettuType.facts.copy(fontFeatureSettings = "tnum"),
            color = colors.ink2,
            maxLines = 1,
            overflow = TextOverflow.Ellipsis,
        )
    }
}
