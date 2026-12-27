package cn.sparkon.tutti.app

import sh.kettu.kit.remote.AccountHost
import sh.kettu.kit.remote.HostRelay
import sh.kettu.kit.remote.KnownHostStore
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RemoteChannel

/**
 * Heals offline already-paired hosts using fresh same-account discovery results from `GET /v1/hosts`.
 * Updates stored official relay URLs/id while preserving any configured own relay endpoint, seeds
 * discovered active regional nodes into [RelayRegionService], and wakes disconnected channels.
 */
object OfflineRelayAutoHeal {

    /** Minimal runtime channel handle so pure JVM unit tests can exercise auto-heal cleanly. */
    interface ChannelHandle {
        val isOnline: Boolean
        fun healOfflineRelay(relay: HostRelay, lastRelay: String?): Boolean
        fun healOfflineRelay(relay: HostRelay, lastRelay: String?, hasNewRegional: Boolean): Boolean =
            healOfflineRelay(relay, lastRelay)
    }

    /** Builds the merged [HostRelay] and preferred `lastRelay` for a paired host from discovery. */
    fun mergeRelay(
        existing: HostRelay?,
        discovered: AccountHost,
        main: String = Relay.MAIN,
        isOfficialOrigin: (String) -> Boolean = { Relay.isTrusted(it, main) },
    ): Pair<HostRelay, String?> {
        val normalizedMain = Relay.origin(main) ?: main
        val preservedOwns = existing?.ownEndpoints(normalizedMain, isOfficialOrigin).orEmpty()
        val preservedOwn = preservedOwns.firstOrNull()
        val allowMain = existing?.groups?.let { RelayGroup.COMMUNITY in it } ?: true
        val discoveredOrigins = discovered.relays.mapNotNull { Relay.origin(it) }.distinct()
        val trustedUrls = discoveredOrigins.filter { origin ->
            Relay.isTrusted(origin, normalizedMain) && (allowMain || origin != normalizedMain)
        }
        val officialUrls = if (allowMain) {
            (trustedUrls + normalizedMain).distinct().take(4)
        } else {
            trustedUrls.distinct().take(4)
        }
        val merged = HostRelay(
            id = discovered.relayId,
            urls = officialUrls,
            pin = null,
            own = preservedOwn,
            owns = preservedOwns.takeIf { it.isNotEmpty() },
            groups = existing?.groups,
            policy = existing?.policy,
        )
        val candidateOrigins = if (allowMain) discoveredOrigins else discoveredOrigins.filter { it != normalizedMain }
        val preferredLast = candidateOrigins.firstOrNull { it != normalizedMain }
            ?: candidateOrigins.firstOrNull()
        return merged to preferredLast
    }

    /**
     * Reconciles discovered same-account hosts against [knownHostStore], updating any matching
     * offline or disconnected paired host and waking its channel. Returns healed host IDs.
     */
    suspend fun heal(
        discovered: List<AccountHost>,
        knownHostStore: KnownHostStore,
        regions: RelayRegionService?,
        main: String = regions?.main ?: Relay.MAIN,
        channelFor: (hostId: String) -> ChannelHandle?,
    ): List<String> {
        if (discovered.isEmpty()) return emptyList()
        val knownHosts = knownHostStore.hosts
        if (knownHosts.isEmpty()) return emptyList()

        val healedIds = ArrayList<String>()
        for (entry in discovered) {
            // 严禁把自建中继发现结果混入官方中继自愈路径，防止污染官方路由或区域缓存。
            if (entry.ownRelay != null) continue
            val matched = knownHosts.firstOrNull { it.publicKey.contentEquals(entry.publicKey) } ?: continue
            if (matched.wasRemoved) continue

            val handle = channelFor(matched.id)
            if (handle != null && handle.isOnline) continue

            val isOfficial: (String) -> Boolean = { origin ->
                Relay.isTrusted(origin, main) || regions?.isOfficialOrigin(origin) == true
            }
            val (nextRelay, lastRelay) = mergeRelay(
                existing = matched.relay,
                discovered = entry,
                main = main,
                isOfficialOrigin = isOfficial,
            )
            val discoveredOrigins = entry.relays.mapNotNull { Relay.origin(it) }.distinct()
            val seededNewRegional = if (regions != null && discoveredOrigins.isNotEmpty()) {
                regions.seedHostRegions(matched.id, discoveredOrigins)
            } else {
                false
            }

            if (handle != null) {
                if (handle.healOfflineRelay(nextRelay, lastRelay, seededNewRegional)) {
                    healedIds.add(matched.id)
                }
            } else {
                val updated = matched.copy(relay = nextRelay, lastRelay = lastRelay ?: matched.lastRelay)
                if (updated != matched) {
                    knownHostStore.save(updated)
                }
                healedIds.add(matched.id)
            }
        }
        return healedIds
    }

    /** Wraps a live [RemoteChannel] into a [ChannelHandle]. */
    fun handle(channel: RemoteChannel, isOnline: () -> Boolean): ChannelHandle = object : ChannelHandle {
        override val isOnline: Boolean
            get() = isOnline()

        override fun healOfflineRelay(relay: HostRelay, lastRelay: String?): Boolean =
            channel.healOfflineRelay(relay = relay, lastRelay = lastRelay)

        override fun healOfflineRelay(relay: HostRelay, lastRelay: String?, hasNewRegional: Boolean): Boolean =
            channel.healOfflineRelay(relay = relay, lastRelay = lastRelay, hasNewRegional = hasNewRegional)
    }
}
