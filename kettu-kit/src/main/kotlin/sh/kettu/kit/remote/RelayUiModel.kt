package sh.kettu.kit.remote

import sh.kettu.kit.model.HostSettings
import sh.kettu.kit.model.OwnRelayReport
import sh.kettu.kit.model.PairedDevice
import sh.kettu.kit.model.RelayRegionStatus
import sh.kettu.kit.model.RelayReport
import sh.kettu.kit.model.RemoteAccessStatus

/** Pure view-model helpers shared by Host Remote Settings, Computer Detail, and Connection screens. */
object RelayUiModel {

    enum class ChainSlotKind {
        OWN,
        OFFICIAL,
        COMMUNITY,
    }

    /** One row in the host's unified sortable Relay Combination list. */
    data class RelayChainEntry(
        val slot: String,
        val kind: ChainSlotKind,
        val enabled: Boolean,
        /** True when the tier requires an entitled plan (e.g. Official Relay on a Free account). */
        val locked: Boolean = false,
        /** 1-based active rank in Priority mode when enabled and unlocked; null otherwise. */
        val priorityRank: Int? = null,
        val ownConfig: HostSettings.OwnRelayConfig? = null,
        val ownReport: OwnRelayReport? = null,
        val cloudRelays: List<RelayRegionStatus> = emptyList(),
        val bestRttMs: Int? = null,
        /** True when this tier is permitted to carry Remote Desktop video traffic. */
        val rdAllowed: Boolean = kind != ChainSlotKind.COMMUNITY,
    ) {
        val isConnected: Boolean
            get() = when (kind) {
                ChainSlotKind.OWN -> ownReport?.connection?.state == "connected"
                ChainSlotKind.OFFICIAL, ChainSlotKind.COMMUNITY ->
                    cloudRelays.any { it.connection.state == "connected" }
            }

        val isConnecting: Boolean
            get() = when (kind) {
                ChainSlotKind.OWN -> ownReport?.connection?.state == "connecting"
                ChainSlotKind.OFFICIAL, ChainSlotKind.COMMUNITY ->
                    cloudRelays.any { it.connection.state == "connecting" }
            }

        val isFailed: Boolean
            get() = when (kind) {
                ChainSlotKind.OWN -> ownReport?.connection?.state in setOf("retrying", "refused", "conflict")
                ChainSlotKind.OFFICIAL, ChainSlotKind.COMMUNITY ->
                    cloudRelays.isNotEmpty() &&
                        cloudRelays.none { it.connection.state == "connected" } &&
                        cloudRelays.any { it.connection.state in setOf("retrying", "refused", "conflict") }
            }
    }

    /** Preview of normal control/session routing vs QoS Remote Desktop routing. */
    data class RoutePreview(
        val mode: RelayRoutingMode,
        /** Ordered enabled slot keys for normal traffic (e.g. `own:home`, `official`, `community`). */
        val normalSlots: List<RelayChainEntry>,
        /** Ordered enabled RD-permitted relay slots (`own` and `official` only; excludes `community`). */
        val remoteDesktopRelaySlots: List<RelayChainEntry>,
    )

    /** Warning raised before disabling or removing a relay that may impact reachability or offline devices. */
    data class MultiRelayWarning(
        val disablesLastRelay: Boolean,
        val offlineDevices: List<PairedDevice>,
    )

    /** Grouped client-side cloud relay nodes for Connection & Region Picker screens. */
    data class GroupedCloudRegions(
        val official: List<ListedRegion>,
        val community: List<ListedRegion>,
        val main: ListedRegion?,
    )

    /** Splits verified regions into paid Official, free Community Sponsored Pool, and fallback Main. */
    fun groupCloudRegions(regions: List<ListedRegion>): GroupedCloudRegions {
        val official = ArrayList<ListedRegion>()
        val community = ArrayList<ListedRegion>()
        var main: ListedRegion? = null
        for (region in regions) {
            if (region.id == "main") {
                main = region
            } else if (region.effectiveGroup == RelayGroup.OFFICIAL) {
                official.add(region)
            } else {
                community.add(region)
            }
        }
        return GroupedCloudRegions(official = official, community = community, main = main)
    }

    /**
     * Builds the unified ordered Relay Combination list from host settings, live runtime status,
     * and account entitlement (`hasOfficialEntitlement`).
     */
    fun buildRelayChainEntries(
        remote: HostSettings.Remote?,
        status: RemoteAccessStatus?,
        hasOfficialEntitlement: Boolean,
    ): List<RelayChainEntry> {
        val report = status?.relay
        val ownConfigs = remote?.effectiveOwnRelays.orEmpty()
        val ownReports = status?.allOwnRelays.orEmpty()
        val ownById = ownConfigs.associateBy { it.id }
        val ownReportById = ownReports.mapNotNull { r -> r.id?.let { it to r } }.toMap()
        val ownReportByUrl = ownReports.associateBy { Relay.origin(it.url) ?: it.url }

        val order = HostSettings.normalizeRelayOrder(
            order = remote?.relayOrder ?: report?.order,
            ownRelays = ownConfigs,
        )
        val officialEnabled = remote?.officialRelay
            ?: report?.officialEnabled
            ?: false
        val communityEnabled = remote?.communityRelay
            ?: report?.communityEnabled
            ?: remote?.kettuRelayEnabled
            ?: (report is RelayReport.On)

        val allCloud = (report as? RelayReport.On)?.relays.orEmpty()
        val officialRelays = report?.officialRelays?.takeIf { it.isNotEmpty() }
            ?: allCloud.filter { it.group == RelayGroup.OFFICIAL }
        val communityRelays = report?.communityRelays?.takeIf { it.isNotEmpty() }
            ?: allCloud.filter { it.group != RelayGroup.OFFICIAL }

        val mode = remote?.relayMode ?: report?.mode ?: RelayRoutingMode.PRIORITY
        var rankCounter = 0

        return order.mapNotNull { slot ->
            when {
                slot == "official" -> {
                    val locked = !hasOfficialEntitlement && !officialEnabled
                    val activeEnabled = officialEnabled && (hasOfficialEntitlement || officialRelays.isNotEmpty())
                    val rank = if (mode == RelayRoutingMode.PRIORITY && activeEnabled && !locked) {
                        ++rankCounter
                    } else {
                        null
                    }
                    RelayChainEntry(
                        slot = slot,
                        kind = ChainSlotKind.OFFICIAL,
                        enabled = officialEnabled,
                        locked = locked,
                        priorityRank = rank,
                        cloudRelays = officialRelays,
                        bestRttMs = officialRelays.mapNotNull { it.rtt }.minOrNull(),
                        rdAllowed = true,
                    )
                }
                slot == "community" -> {
                    val rank = if (mode == RelayRoutingMode.PRIORITY && communityEnabled) {
                        ++rankCounter
                    } else {
                        null
                    }
                    RelayChainEntry(
                        slot = slot,
                        kind = ChainSlotKind.COMMUNITY,
                        enabled = communityEnabled,
                        locked = false,
                        priorityRank = rank,
                        cloudRelays = communityRelays,
                        bestRttMs = communityRelays.mapNotNull { it.rtt }.minOrNull(),
                        rdAllowed = false,
                    )
                }
                slot.startsWith("own:") -> {
                    val id = slot.removePrefix("own:")
                    val cfg = ownById[id] ?: return@mapNotNull null
                    val normUrl = Relay.origin(cfg.url) ?: cfg.url
                    val rep = ownReportById[id] ?: ownReportByUrl[normUrl]
                    val rank = if (mode == RelayRoutingMode.PRIORITY && cfg.enabled) {
                        ++rankCounter
                    } else {
                        null
                    }
                    RelayChainEntry(
                        slot = slot,
                        kind = ChainSlotKind.OWN,
                        enabled = cfg.enabled,
                        locked = false,
                        priorityRank = rank,
                        ownConfig = cfg,
                        ownReport = rep,
                        bestRttMs = rep?.rtt,
                        rdAllowed = true,
                    )
                }
                else -> null
            }
        }
    }

    /** Moves [slot] up (`delta = -1`) or down (`delta = +1`) inside [order], returning null if unchanged. */
    fun moveRelaySlotByDelta(order: List<String>, slot: String, delta: Int): List<String>? {
        val from = order.indexOf(slot)
        if (from < 0) return null
        val to = (from + delta).coerceIn(0, order.lastIndex)
        if (from == to) return null
        val mutable = order.toMutableList()
        val item = mutable.removeAt(from)
        mutable.add(to, item)
        return mutable
    }

    /** Builds normal and Remote Desktop live route previews from the ordered chain entries. */
    fun buildRoutePreview(
        entries: List<RelayChainEntry>,
        mode: RelayRoutingMode,
    ): RoutePreview {
        val enabled = entries.filter { it.enabled && !it.locked }
        return RoutePreview(
            mode = mode,
            normalSlots = enabled,
            remoteDesktopRelaySlots = enabled.filter { it.rdAllowed },
        )
    }

    /** Evaluates whether disabling or removing [targetSlot] disables the last relay or risks offline devices. */
    fun evaluateMultiRelayDisableWarning(
        entries: List<RelayChainEntry>,
        targetSlot: String,
        status: RemoteAccessStatus?,
        excludingDeviceId: String? = null,
    ): MultiRelayWarning? {
        val activeEnabled = entries.filter { it.enabled && !it.locked }
        if (activeEnabled.none { it.slot == targetSlot }) return null
        val remainingCount = activeEnabled.count { it.slot != targetSlot }
        val offline = status?.offlinePairedDevices(excludingDeviceId).orEmpty()
        if (remainingCount > 0 && offline.isEmpty()) return null
        return MultiRelayWarning(
            disablesLastRelay = remainingCount == 0,
            offlineDevices = offline,
        )
    }

    /** Converts a host policy slot token (`"official"`, `"community"`, `"own:<origin>"`) into a [HostRelayPreference]. */
    fun hostPreferenceFromSlot(slot: String): HostRelayPreference = when {
        slot == "official" -> HostRelayPreference.PREFER_OFFICIAL
        slot == "community" -> HostRelayPreference.PREFER_COMMUNITY
        slot.startsWith("own:") -> {
            val origin = Relay.origin(slot.removePrefix("own:"))
            if (origin != null) HostRelayPreference.PreferOwn(origin) else HostRelayPreference.FOLLOW
        }
        else -> HostRelayPreference.FOLLOW
    }
}
