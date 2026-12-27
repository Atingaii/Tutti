package cn.sparkon.tutti.ui.hosts

import androidx.compose.foundation.background
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.PaddingValues
import androidx.compose.foundation.layout.Row
import androidx.compose.foundation.layout.Spacer
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.height
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.shape.CircleShape
import androidx.compose.foundation.shape.RoundedCornerShape
import androidx.compose.material3.Text
import androidx.compose.runtime.Composable
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.draw.alpha
import androidx.compose.ui.draw.clip
import androidx.compose.ui.text.font.FontWeight
import androidx.compose.ui.text.style.TextOverflow
import androidx.compose.ui.unit.dp
import cn.sparkon.tutti.app.KettuStrings
import cn.sparkon.tutti.app.RelayDisplay
import cn.sparkon.tutti.theme.KettuIcon
import cn.sparkon.tutti.theme.KettuType
import cn.sparkon.tutti.theme.Palette
import cn.sparkon.tutti.ui.common.KettuCard
import cn.sparkon.tutti.ui.common.KettuSectionHeader
import cn.sparkon.tutti.ui.common.KettuTag
import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.RemoteAccessStatus
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RelayRoutingMode
import sh.kettu.kit.remote.RelayUiModel

/**
 * Read-only three-tier multi-relay host section shown in Remote Access settings when the host
 * advertises `multiRelay == true`:
 * - Current routing mode (`Priority` vs `Auto`) and explanation;
 * - Live normal & Remote Desktop QoS route preview strip;
 * - Read-only Relay Combination list (Official Relay Pro, Community Sponsored Pool, and
 *   configured self-hosted relays) with live status and priority ranks;
 * - Host-side guidance banner, since Desktop rejects `officialRelay`, `communityRelay`,
 *   `addOwnRelay`, `updateOwnRelay`, `removeOwnRelay`, `reorderRelays`, and `setRelayMode`
 *   mutations from Android paired devices (`invalid_params` / `forbidden`).
 */
@Composable
internal fun MultiRelayHostSection(
    displayHostName: String,
    isDaemon: Boolean,
    remote: HostSettings.Remote,
    status: RemoteAccessStatus?,
    hasOfficialEntitlement: Boolean,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String,
) {
    val colors = Palette.colors

    val entries = remember(remote, status, hasOfficialEntitlement) {
        RelayUiModel.buildRelayChainEntries(
            remote = remote,
            status = status,
            hasOfficialEntitlement = hasOfficialEntitlement,
        )
    }
    val mode = remote.relayMode ?: status?.relay?.mode ?: RelayRoutingMode.PRIORITY
    val preview = remember(entries, mode) { RelayUiModel.buildRoutePreview(entries, mode) }

    Column(verticalArrangement = Arrangement.spacedBy(12.dp)) {
        // 1. Read-only routing policy + live normal & RD route preview strip.
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            KettuSectionHeader(title = KettuStrings.t("Routing policy"))
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(14.dp)) {
                HostReadOnlyValueRow(
                    title = KettuStrings.t("Routing policy"),
                    value = if (mode == RelayRoutingMode.PRIORITY) {
                        KettuStrings.t("Priority order")
                    } else {
                        KettuStrings.t("Auto fastest")
                    },
                )
                Spacer(Modifier.height(8.dp))
                Text(
                    text = if (mode == RelayRoutingMode.PRIORITY) {
                        KettuStrings.t("Connects strictly in list order. Instantly fails over when a higher tier is unreachable and auto-fails back after 60 seconds.")
                    } else {
                        KettuStrings.t("Measures latency and stability across all enabled relays and picks the best path automatically.")
                    },
                    style = KettuType.facts,
                    color = colors.ink3,
                )

                Spacer(Modifier.height(10.dp))
                HostCardDivider(startIndent = 0.dp)
                Spacer(Modifier.height(10.dp))

                // Live Route Preview Strip (Normal + Remote Desktop QoS)
                RoutePreviewRow(
                    label = KettuStrings.t("Normal traffic"),
                    chain = if (preview.normalSlots.isEmpty()) {
                        KettuStrings.t("Local network / VPN only")
                    } else {
                        val sep = if (mode == RelayRoutingMode.PRIORITY) " → " else " · "
                        preview.normalSlots.joinToString(sep) { entry ->
                            multiRelayEntryShortName(entry)
                        }
                    },
                    accent = false,
                )
                Spacer(Modifier.height(6.dp))
                RoutePreviewRow(
                    label = KettuStrings.t("Remote Desktop"),
                    chain = buildList {
                        add(KettuStrings.t("Direct / P2P"))
                        for (entry in preview.remoteDesktopRelaySlots) {
                            add(multiRelayEntryShortName(entry))
                        }
                    }.joinToString(" → "),
                    accent = preview.remoteDesktopRelaySlots.isNotEmpty(),
                )
            }
        }

        // 2. Read-only Relay Combination list
        Column(verticalArrangement = Arrangement.spacedBy(6.dp)) {
            KettuSectionHeader(
                title = KettuStrings.t("Relay combination"),
                count = entries.count { it.enabled && !it.locked },
            )
            KettuCard(modifier = Modifier.fillMaxWidth(), padding = PaddingValues(0.dp)) {
                entries.forEachIndexed { index, entry ->
                    if (index > 0) HostCardDivider(startIndent = 0.dp)
                    MultiRelayChainRow(
                        entry = entry,
                        mode = mode,
                        regionSnapshot = regionSnapshot,
                        relayMain = relayMain,
                    )
                }
            }
            Text(
                text = KettuStrings.t("Direct LAN / VPN connections always take highest priority whenever reachable. Community Sponsored Pool does not carry Remote Desktop video."),
                style = KettuType.facts,
                color = colors.ink3,
                modifier = Modifier.padding(horizontal = 4.dp),
            )
            HostBanner(
                text = hostOnlyRelayGuidance(displayHostName, isDaemon),
                icon = KettuIcon.Lock,
                tone = "neutral",
            )
        }
    }
}

@Composable
private fun RoutePreviewRow(
    label: String,
    chain: String,
    accent: Boolean,
) {
    val colors = Palette.colors
    Row(
        modifier = Modifier
            .fillMaxWidth()
            .clip(RoundedCornerShape(10.dp))
            .background(if (accent) colors.primaryBg.copy(alpha = 0.45f) else colors.subtle)
            .padding(horizontal = 10.dp, vertical = 8.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Text(
            text = label,
            style = KettuType.tag.copy(fontWeight = FontWeight.SemiBold),
            color = if (accent) colors.primaryInk else colors.ink2,
        )
        Text(
            text = chain,
            style = KettuType.facts,
            color = colors.ink,
            maxLines = 2,
            overflow = TextOverflow.Ellipsis,
            modifier = Modifier.weight(1f),
        )
    }
}

@Composable
private fun MultiRelayChainRow(
    entry: RelayUiModel.RelayChainEntry,
    mode: RelayRoutingMode,
    regionSnapshot: RelayRegionService.Snapshot,
    relayMain: String,
) {
    val colors = Palette.colors
    val rowTitle = multiRelayEntryTitle(entry)
    val dotColor = when {
        entry.locked || !entry.enabled -> colors.faint
        entry.isConnected -> colors.ok
        entry.isConnecting -> colors.warning
        entry.isFailed -> colors.dangerStrong
        else -> colors.warning
    }

    val statusText = when {
        entry.locked -> KettuStrings.t("Unlock with points · dedicated low-latency nodes with Remote Desktop support")
        !entry.enabled -> when (entry.kind) {
            RelayUiModel.ChainSlotKind.OFFICIAL -> KettuStrings.t("Off · Dedicated Kettu nodes with Remote Desktop support")
            RelayUiModel.ChainSlotKind.COMMUNITY -> KettuStrings.t("Off · Free community pool (no Remote Desktop video)")
            RelayUiModel.ChainSlotKind.OWN -> OwnRelay.name(entry.ownConfig?.url.orEmpty())
        }
        entry.kind == RelayUiModel.ChainSlotKind.OWN -> {
            val hostLabel = OwnRelay.name(entry.ownConfig?.url.orEmpty())
            val state = entry.ownReport?.connection?.state
            val stateLabel = when (state) {
                "connected" -> entry.bestRttMs?.let { "${KettuStrings.t("Connected")} · $it ms" } ?: KettuStrings.t("Connected")
                "connecting", null -> KettuStrings.t("Connecting…")
                else -> KettuStrings.t("Unreachable")
            }
            if (entry.ownConfig?.name.isNullOrBlank()) stateLabel else "$hostLabel · $stateLabel"
        }
        else -> {
            val connectedRegions = entry.cloudRelays.filter { it.connection.state == "connected" }
            val best = connectedRegions.minByOrNull { it.rtt ?: Int.MAX_VALUE }
            val regionLabel = best?.let { RelayDisplay.resolveRemoteAccessRegionName(it, regionSnapshot, relayMain) }
            when {
                regionLabel != null && best.rtt != null -> "$regionLabel · ${best.rtt} ms"
                regionLabel != null -> "${KettuStrings.t("Connected")} · $regionLabel"
                entry.isConnecting -> KettuStrings.t("Connecting…")
                entry.isFailed -> KettuStrings.t("Retrying…")
                else -> KettuStrings.t("Standby")
            }
        }
    }

    Row(
        modifier = Modifier
            .fillMaxWidth()
            .alpha(if (entry.locked) 0.72f else 1f)
            .padding(horizontal = 12.dp, vertical = 11.dp),
        verticalAlignment = Alignment.CenterVertically,
        horizontalArrangement = Arrangement.spacedBy(8.dp),
    ) {
        Column(modifier = Modifier.weight(1f), verticalArrangement = Arrangement.spacedBy(3.dp)) {
            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                if (mode == RelayRoutingMode.PRIORITY && entry.priorityRank != null) {
                    KettuTag(
                        text = "#${entry.priorityRank}",
                        color = if (entry.priorityRank == 1) colors.primaryInk else colors.ink2,
                        background = if (entry.priorityRank == 1) colors.primaryBg else colors.subtle,
                    )
                }
                Text(
                    text = rowTitle,
                    style = KettuType.rowTitle,
                    color = colors.ink,
                    maxLines = 1,
                    overflow = TextOverflow.Ellipsis,
                    modifier = Modifier.weight(1f, fill = false),
                )
                when (entry.kind) {
                    RelayUiModel.ChainSlotKind.OFFICIAL -> Unit
                    RelayUiModel.ChainSlotKind.COMMUNITY -> {
                        KettuTag(
                            text = KettuStrings.t("Free · Unlimited"),
                            color = colors.success,
                            background = colors.successTint,
                        )
                    }
                    RelayUiModel.ChainSlotKind.OWN -> {
                        if (!entry.ownConfig?.pin.isNullOrBlank() || entry.ownReport?.pinned == true) {
                            KettuTag(
                                text = KettuStrings.t("Pinned"),
                                color = colors.ink2,
                                background = colors.subtle,
                            )
                        }
                    }
                }
            }

            Row(
                verticalAlignment = Alignment.CenterVertically,
                horizontalArrangement = Arrangement.spacedBy(6.dp),
            ) {
                Box(
                    modifier = Modifier
                        .size(6.dp)
                        .clip(CircleShape)
                        .background(dotColor),
                )
                Text(
                    text = statusText,
                    style = KettuType.facts,
                    color = if (entry.isFailed && entry.enabled) colors.dangerStrong else colors.ink3,
                    maxLines = 2,
                    overflow = TextOverflow.Ellipsis,
                )
            }
        }

        if (entry.locked) {
            KettuTag(
                text = KettuStrings.t("Locked"),
                color = colors.ink3,
                background = colors.subtle,
            )
        } else {
            KettuTag(
                text = if (entry.enabled) KettuStrings.t("On") else KettuStrings.t("Off"),
                color = if (entry.enabled) colors.success else colors.ink3,
                background = if (entry.enabled) colors.successTint else colors.subtle,
            )
        }
    }
}

internal fun multiRelayEntryTitle(entry: RelayUiModel.RelayChainEntry): String = when (entry.kind) {
    RelayUiModel.ChainSlotKind.OFFICIAL -> KettuStrings.t("Official Relay")
    RelayUiModel.ChainSlotKind.COMMUNITY -> KettuStrings.t("Community Sponsored Pool")
    RelayUiModel.ChainSlotKind.OWN ->
        entry.ownConfig?.name?.takeIf { it.isNotBlank() }
            ?: entry.ownReport?.name?.takeIf { it.isNotBlank() }
            ?: OwnRelay.name(entry.ownConfig?.url ?: entry.ownReport?.url.orEmpty())
}

internal fun multiRelayEntryShortName(entry: RelayUiModel.RelayChainEntry): String = when (entry.kind) {
    RelayUiModel.ChainSlotKind.OFFICIAL -> KettuStrings.t("Official")
    RelayUiModel.ChainSlotKind.COMMUNITY -> KettuStrings.t("Community")
    RelayUiModel.ChainSlotKind.OWN -> multiRelayEntryTitle(entry)
}
