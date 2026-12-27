package cn.sparkon.tutti.app

import cn.sparkon.tutti.ui.common.HostLinkVisual
import sh.kettu.kit.model.RelayRegionStatus
import sh.kettu.kit.remote.HostReach
import sh.kettu.kit.remote.HostRelayPreference
import sh.kettu.kit.remote.OwnRelay
import sh.kettu.kit.remote.Relay
import sh.kettu.kit.remote.RelayGroup
import sh.kettu.kit.remote.RelayPreference
import sh.kettu.kit.remote.RelayRegionService
import sh.kettu.kit.remote.RelayRegions
import sh.kettu.kit.remote.RelayRoutingMode
import sh.kettu.kit.remote.RelayUse
import java.util.Locale

/**
 * Unified privacy-safe relay region resolution, global official-only preference normalization,
 * active-region detection, and connection summary formatting across all Android screens.
 *
 * Official Kettu relays always render localized region names (or generic official labels) and
 * never expose raw official hostnames, bare IP addresses, or unlocalized region identifiers.
 */
object RelayDisplay {

    private val generatedNodeIdRegex = Regex("^node-[a-f0-9]{6,}$", RegexOption.IGNORE_CASE)
    private val rawRegionCodeRegex = Regex("^[a-z]{2,4}(-[a-z0-9]{1,8})+$")

    /** Visual tone for compact route pills in Computers and Connection settings. */
    enum class RoutePillTone {
        Success,
        Primary,
        Neutral,
    }

    /** Compact route badge displayed beside a computer name or route status row. */
    data class RoutePillSpec(
        val label: String,
        val tone: RoutePillTone,
    )

    /** Per-host live route summary row shown in Settings › Connection › Each computer now. */
    data class ConnectionHostRouteSummary(
        val detail: String,
        val pill: RoutePillSpec,
    )

    /** Lightweight projection of a host's connection state used for active-region calculation. */
    data class HostConnectionEntry(
        val linkVisual: HostLinkVisual,
        val reach: HostReach?,
        val ownRelay: String? = null,
        val isOwnRelay: Boolean = false,
        val usesKettuRelay: Boolean = true,
    )

    /** Display model for one cloud relay region row in the Settings › Connection region picker. */
    data class ConnectionRegionRow(
        val regionId: String,
        val origin: String,
        val name: String,
        val pin: String?,
        val rtt: Int?,
        val inUse: Boolean,
        /** Explicit cloud relay group (`official` vs `community`), or null for main / legacy regions. */
        val group: RelayGroup? = null,
    )

    /** Live active route, priority failover status, and RD path summary for Computer Detail. */
    data class HostDetailRouteStatus(
        val activeLabel: String,
        val primaryLabel: String?,
        val activeRank: Int?,
        val isFallback: Boolean,
        val fallbackReason: String?,
        val effectiveMode: RelayRoutingMode,
        val rdAllowed: Boolean,
        val rdStatusText: String,
        val normalPreviewText: String,
        val rdPreviewText: String,
    )

    /** Returns the active BCP-47 language tag aligned with [KettuStrings]'s current display locale. */
    fun activeRegionLanguageTag(): String = when (KettuStrings.currentLocale) {
        "en" -> "en"
        "zh-CN", "zh-Hans", "zh" -> "zh-CN"
        "zh-TW", "zh-HK", "zh-MO", "zh-Hant" -> KettuStrings.currentLocale
        else -> {
            val sysTag = Locale.getDefault().toLanguageTag()
            if (KettuStrings.isChinese()) {
                sysTag.takeIf { it.lowercase(Locale.US).startsWith("zh") } ?: "zh-CN"
            } else {
                "en"
            }
        }
    }

    /** Normalizes any legacy global [RelayPreference.Own] back to [RelayPreference.Automatic]. */
    fun normalizeGlobalOfficialPreference(preference: RelayPreference): RelayPreference =
        preference.normalizeOfficialOnly()

    /** Returns whether [origin] refers to the main Kettu relay after origin normalization. */
    fun isMainRelayOrigin(origin: String, main: String = Relay.MAIN): Boolean {
        val normalizedOrigin = RelayRegions.normalizeOrigin(origin) ?: return false
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        return normalizedOrigin == normalizedMain
    }

    /**
     * Returns true only when [reach] routes through an owner-hosted relay rather than an official
     * Kettu relay (including pinned bare-IP official nodes not yet cached in [snapshot]).
     */
    fun isOwnRelayRoute(
        reach: HostReach.Relay,
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
    ): Boolean {
        reach.own?.let { return it }
        if (snapshot.isKnownOrigin(reach.origin)) return false
        if (isMainRelayOrigin(reach.origin, main)) return false
        val normalizedReach = RelayRegions.normalizeOrigin(reach.origin) ?: reach.origin.trim()
        val normalizedOwn = hostUi.ownRelay?.let { RelayRegions.normalizeOrigin(it) ?: it.trim() }
        if (normalizedOwn != null && normalizedOwn == normalizedReach) return true
        if (hostUi.ownRelays.any { (RelayRegions.normalizeOrigin(it.url) ?: it.url) == normalizedReach }) return true
        if (hostUi.usesKettuRelay) return false
        return RelayUse.isOwnReach(reach.origin, reach.region, main)
    }

    /**
     * Resolves a localized display name for an official Kettu relay [origin] or region ID against
     * the verified signed [snapshot] (falling back to sanitized [regionNames] / [regionHint]),
     * returning null instead of leaking raw hostnames, bare IP addresses, or unlocalized region
     * identifiers when unknown.
     */
    fun resolveOfficialRegionNameOrNull(
        origin: String,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
        regionHint: String? = null,
        regionNames: Map<String, String> = emptyMap(),
        languageTag: String = activeRegionLanguageTag(),
    ): String? {
        val trimmedOrigin = origin.trim()
        val normalizedOrigin = RelayRegions.normalizeOrigin(trimmedOrigin)

        if (trimmedOrigin.equals("main", ignoreCase = true) ||
            (normalizedOrigin != null && isMainRelayOrigin(normalizedOrigin, main))
        ) {
            return KettuStrings.t("Main relay")
        }

        if (trimmedOrigin.isNotEmpty()) {
            snapshot.localizedNameFor(trimmedOrigin, languageTag)?.let { return it }
            snapshot.localizedNameById(trimmedOrigin, languageTag)?.let { return it }
        }

        val hint = regionHint?.trim()?.takeIf { it.isNotEmpty() }
        if (hint != null) {
            if (hint.equals("main", ignoreCase = true)) {
                return KettuStrings.t("Main relay")
            }
            snapshot.localizedNameById(hint, languageTag)?.let { return it }
            snapshot.findRegionByDefaultName(hint)?.let { return it.localizedName(languageTag) }
        }

        if (regionNames.isNotEmpty()) {
            val localized = RelayRegions.localizedName(
                fallback = "",
                names = regionNames,
                languageTag = languageTag,
            ).trim()
            if (localized.isNotEmpty() && isSafeOfficialRegionHint(localized)) {
                return localized
            }
        }

        if (hint != null && isSafeOfficialRegionHint(hint)) {
            return hint
        }

        if (normalizedOrigin != null) {
            val short = Relay.region(normalizedOrigin, main)
            if (short != null) {
                snapshot.localizedNameById(short, languageTag)?.let { return it }
                return KettuStrings.tf("Region %@", short.uppercase(Locale.US))
            }
        }

        return null
    }

    /**
     * Resolves a localized official relay region label, never exposing raw official hostnames,
     * bare IP addresses, or unlocalized region identifiers.
     */
    fun resolveOfficialRelayRegionName(
        origin: String,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
        regionHint: String? = null,
        regionNames: Map<String, String> = emptyMap(),
        languageTag: String = activeRegionLanguageTag(),
    ): String = resolveOfficialRegionNameOrNull(
        origin = origin,
        snapshot = snapshot,
        main = main,
        regionHint = regionHint,
        regionNames = regionNames,
        languageTag = languageTag,
    ) ?: KettuStrings.t("Official relay")

    /**
     * Resolves a relay origin or region ID against the verified signed regions [snapshot] for
     * [languageTag]. Falls back to host / `IP:port` (via [OwnRelay.name]) only for explicit
     * owner-hosted relays; official or bare-IP entries without an own-relay context never leak.
     */
    fun resolveRelayRegionName(
        origin: String,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
        regionHint: String? = null,
        regionNames: Map<String, String> = emptyMap(),
        languageTag: String = activeRegionLanguageTag(),
        allowOwnFallback: Boolean = false,
    ): String {
        resolveOfficialRegionNameOrNull(
            origin = origin,
            snapshot = snapshot,
            main = main,
            regionHint = regionHint,
            regionNames = regionNames,
            languageTag = languageTag,
        )?.let { return it }

        if (allowOwnFallback) {
            val trimmedOrigin = origin.trim()
            val normalizedOrigin = RelayRegions.normalizeOrigin(trimmedOrigin)
            return OwnRelay.name(normalizedOrigin ?: trimmedOrigin)
        }
        return KettuStrings.t("Official relay")
    }

    /**
     * Resolves the display label for one entry in Remote Access -> Automatic regions.
     * Prefers localized names from the signed [snapshot] or host-reported localized labels on
     * [region], and falls back to `"Official relay"` rather than exposing raw node IDs, hostnames,
     * or bare IP addresses.
     */
    fun resolveRemoteAccessRegionName(
        region: RelayRegionStatus,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        val id = region.id.trim()
        val url = region.url.trim()

        if (id.equals("main", ignoreCase = true) || (url.isNotEmpty() && isMainRelayOrigin(url, main))) {
            return KettuStrings.t("Main relay")
        }
        if (id.isNotEmpty()) {
            snapshot.localizedNameById(id, languageTag)?.let { return it }
        }
        if (url.isNotEmpty()) {
            snapshot.localizedNameFor(url, languageTag)?.let { return it }
        }
        region.localizedName(languageTag)?.let { hostLocalized ->
            if (isSafeOfficialRegionHint(hostLocalized)) {
                return hostLocalized
            }
        }
        if (url.isNotEmpty()) {
            val normalizedUrl = RelayRegions.normalizeOrigin(url)
            val short = normalizedUrl?.let { Relay.region(it, main) }
            if (short != null) {
                snapshot.localizedNameById(short, languageTag)?.let { return it }
                return KettuStrings.tf("Region %@", short.uppercase(Locale.US))
            }
        }
        return KettuStrings.t("Official relay")
    }

    /** Resolves an official region identifier (`"main"` or region ID) to its canonical origin when known. */
    fun resolveOfficialOriginForId(
        id: String,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
    ): String? {
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val trimmed = id.trim()
        if (trimmed.isEmpty() || trimmed.equals("main", ignoreCase = true)) {
            return normalizedMain
        }
        snapshot.findRegionById(trimmed)?.origin?.let { return RelayRegions.normalizeOrigin(it) ?: it }
        snapshot.regions.firstOrNull { Relay.region(it.origin, normalizedMain)?.equals(trimmed, ignoreCase = true) == true }
            ?.origin?.let { return RelayRegions.normalizeOrigin(it) ?: it }
        snapshot.knownRegions.firstOrNull { Relay.region(it.origin, normalizedMain)?.equals(trimmed, ignoreCase = true) == true }
            ?.origin?.let { return RelayRegions.normalizeOrigin(it) ?: it }
        snapshot.names.keys.firstOrNull { Relay.region(it, normalizedMain)?.equals(trimmed, ignoreCase = true) == true }
            ?.let { return RelayRegions.normalizeOrigin(it) ?: it }
        return null
    }

    /** Resolves the canonical official region ID (`"main"` or region ID) for an official relay origin. */
    fun officialRegionIdForOrigin(
        origin: String,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
    ): String {
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val normalizedOrigin = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
        if (isMainRelayOrigin(normalizedOrigin, normalizedMain)) return "main"
        return snapshot.findRegionByOrigin(normalizedOrigin)?.id
            ?: Relay.region(normalizedOrigin, normalizedMain)
            ?: "main"
    }

    /**
     * Collects canonical normalized origins of official Kettu relay regions currently carrying at
     * least one online host (including pinned bare-IP regions from the signed list, while strictly
     * excluding owner-hosted relays).
     */
    fun activeOfficialRelayOrigins(
        hosts: List<HostConnectionEntry>,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
    ): Set<String> {
        val result = LinkedHashSet<String>()
        for (entry in hosts) {
            if (entry.linkVisual != HostLinkVisual.Online) continue
            val reach = entry.reach as? HostReach.Relay ?: continue
            val normalizedReach = RelayRegions.normalizeOrigin(reach.origin) ?: reach.origin.trim()
            val normalizedOwn = entry.ownRelay?.let { RelayRegions.normalizeOrigin(it) ?: it.trim() }
            val regionHint = reach.region
            val isKnownOfficial = snapshot.isKnownOrigin(reach.origin) ||
                isMainRelayOrigin(reach.origin, main) ||
                Relay.isTrusted(normalizedReach, main) ||
                (
                    regionHint != null && (
                        snapshot.findRegionById(regionHint) != null ||
                            snapshot.findRegionByDefaultName(regionHint) != null
                        )
                    )
            val isOwn = reach.own ?: when {
                isKnownOfficial -> false
                normalizedOwn != null -> normalizedOwn == normalizedReach
                entry.isOwnRelay -> true
                !entry.usesKettuRelay -> RelayUse.isOwnReach(reach.origin, regionHint, main)
                else -> false
            }
            if (isOwn) continue
            val matched = snapshot.findRegionByOrigin(reach.origin)
                ?: reach.region?.let { hint ->
                    snapshot.findRegionById(hint) ?: snapshot.findRegionByDefaultName(hint)
                }
            val canonical = when {
                matched != null -> RelayRegions.normalizeOrigin(matched.origin) ?: matched.origin
                else -> normalizedReach
            }
            if (canonical.isNotEmpty()) {
                result.add(canonical)
            }
        }
        return result
    }

    /**
     * Builds the sorted pure-official rows for Settings › Connection's region picker sheet:
     * active official regions appear first, then remaining verified official regions ordered by
     * lowest measured round-trip latency. Owner-hosted relays are strictly excluded.
     */
    fun buildConnectionRegionRows(
        snapshot: RelayRegionService.Snapshot,
        inUseOrigins: Set<String>,
        liveMeasuredRtts: Map<String, Int?> = emptyMap(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): List<ConnectionRegionRow> {
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val normalizedInUse = inUseOrigins.mapNotNullTo(LinkedHashSet()) { origin ->
            val known = snapshot.findRegionByOrigin(origin)
            val canonical = known?.origin?.let { RelayRegions.normalizeOrigin(it) ?: it }
                ?: RelayRegions.normalizeOrigin(origin)
                ?: origin.trim()
            val isOfficial = known != null ||
                isMainRelayOrigin(canonical, normalizedMain) ||
                Relay.isTrusted(canonical, normalizedMain)
            canonical.takeIf { it.isNotEmpty() && isOfficial }
        }
        val normalizedLiveRtts = LinkedHashMap<String, Int?>()
        for ((orig, rtt) in liveMeasuredRtts) {
            val key = RelayRegions.normalizeOrigin(orig) ?: orig.trim()
            normalizedLiveRtts[key] = rtt
        }

        val base = if (snapshot.regions.isEmpty()) {
            listOf(
                ConnectionRegionRow(
                    regionId = "main",
                    origin = normalizedMain,
                    name = KettuStrings.t("Main relay"),
                    pin = null,
                    rtt = normalizedLiveRtts[normalizedMain] ?: snapshot.roundTripFor(normalizedMain),
                    inUse = normalizedMain in normalizedInUse,
                ),
            )
        } else {
            snapshot.regions.map { region ->
                val canonical = RelayRegions.normalizeOrigin(region.origin) ?: region.origin
                val isMain = isMainRelayOrigin(canonical, normalizedMain) || region.id.equals("main", ignoreCase = true)
                val label = if (isMain) {
                    KettuStrings.t("Main relay")
                } else {
                    region.localizedName(languageTag)
                }
                ConnectionRegionRow(
                    regionId = if (isMain) "main" else region.id,
                    origin = canonical,
                    name = label,
                    pin = region.pin,
                    rtt = normalizedLiveRtts[canonical] ?: snapshot.roundTripFor(canonical),
                    inUse = canonical in normalizedInUse,
                    group = if (isMain) null else region.group,
                )
            }
        }

        val seenOrigins = base.mapTo(HashSet()) { it.origin }
        val extraInUse = normalizedInUse
            .filter { it.isNotEmpty() && it !in seenOrigins }
            .map { orig ->
                val known = snapshot.findRegionByOrigin(orig)
                ConnectionRegionRow(
                    regionId = officialRegionIdForOrigin(orig, snapshot, normalizedMain),
                    origin = orig,
                    name = resolveOfficialRelayRegionName(
                        origin = orig,
                        snapshot = snapshot,
                        main = normalizedMain,
                        languageTag = languageTag,
                    ),
                    pin = known?.pin,
                    rtt = normalizedLiveRtts[orig] ?: snapshot.roundTripFor(orig),
                    inUse = true,
                    group = if (isMainRelayOrigin(orig, normalizedMain)) null else known?.group,
                )
            }

        return (base + extraInUse).withIndex().sortedWith(
            compareByDescending<IndexedValue<ConnectionRegionRow>> { it.value.inUse }
                .thenBy { it.value.rtt ?: Int.MAX_VALUE }
                .thenBy { it.index },
        ).map { it.value }
    }

    /**
     * Compact one-line summary for Settings › Connection's collapsed Official relay region row.
     * Legacy [RelayPreference.Own] is normalized to [RelayPreference.Automatic].
     */
    fun formatOfficialPreferenceSummary(
        preference: RelayPreference,
        snapshot: RelayRegionService.Snapshot,
        inUseOrigins: Set<String>,
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        val normalizedPref = normalizeGlobalOfficialPreference(preference)
        return when (normalizedPref) {
            RelayPreference.Automatic, is RelayPreference.Own -> {
                val activeOrFastest = activeOrFastestOfficialOrigin(snapshot, inUseOrigins, main)
                if (activeOrFastest != null) {
                    val label = resolveOfficialRelayRegionName(
                        origin = activeOrFastest,
                        snapshot = snapshot,
                        main = main,
                        languageTag = languageTag,
                    )
                    val rtt = snapshot.roundTripFor(activeOrFastest)
                    if (rtt != null) {
                        KettuStrings.tf("Automatic · Current: %@ · %@", label, "$rtt ms")
                    } else {
                        KettuStrings.tf("Automatic · Current: %@", label)
                    }
                } else {
                    KettuStrings.t("Automatic · Picks the fastest official region")
                }
            }
            is RelayPreference.Official -> {
                val origin = resolveOfficialOriginForId(normalizedPref.id, snapshot, main)
                val label = if (normalizedPref.id.equals("main", ignoreCase = true)) {
                    KettuStrings.t("Main relay")
                } else if (origin != null) {
                    resolveOfficialRelayRegionName(
                        origin = origin,
                        snapshot = snapshot,
                        main = main,
                        regionHint = normalizedPref.id,
                        languageTag = languageTag,
                    )
                } else {
                    snapshot.localizedNameById(normalizedPref.id, languageTag)
                        ?: KettuStrings.t("Official relay")
                }
                val rtt = origin?.let { snapshot.roundTripFor(it) }
                if (rtt != null) {
                    KettuStrings.tf("Fixed: %@ · %@", label, "$rtt ms")
                } else {
                    KettuStrings.tf("Fixed: %@", label)
                }
            }
        }
    }

    private fun activeOrFastestOfficialOrigin(
        snapshot: RelayRegionService.Snapshot,
        inUseOrigins: Set<String>,
        main: String,
    ): String? {
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val validActive = inUseOrigins
            .mapNotNull { origin ->
                val known = snapshot.findRegionByOrigin(origin)
                val canonical = known?.origin?.let { RelayRegions.normalizeOrigin(it) ?: it }
                    ?: RelayRegions.normalizeOrigin(origin)
                val isOfficial = canonical != null && (
                    known != null ||
                        isMainRelayOrigin(canonical, normalizedMain) ||
                        Relay.isTrusted(canonical, normalizedMain)
                    )
                canonical?.takeIf { isOfficial }
            }
            .distinct()
            .sortedWith(
                compareBy<String> { snapshot.roundTripFor(it) ?: Int.MAX_VALUE }
                    .thenBy { it },
            )
        if (validActive.isNotEmpty()) return validActive.first()
        val listed = snapshot.regions.map { RelayRegions.normalizeOrigin(it.origin) ?: it.origin }
        return listed.minWithOrNull(
            compareBy<String> { snapshot.roundTripFor(it) ?: Int.MAX_VALUE }
                .thenBy { listed.indexOf(it) },
        )
    }

    /**
     * Compact host route pill displayed beside a computer's name in Computers (Frame 6).
     * Never exposes raw official hostnames, bare IPs, or raw region IDs.
     */
    fun formatHostRoutePill(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): RoutePillSpec? {
        if (hostUi.linkVisual != HostLinkVisual.Online) return null
        return when (val r = hostUi.reach) {
            is HostReach.Direct -> RoutePillSpec(
                label = KettuStrings.t("Local network"),
                tone = RoutePillTone.Success,
            )
            is HostReach.Relay -> {
                if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                    val rtt = snapshot.ownRoundTripFor(r.origin)
                    val label = if (rtt != null) {
                        KettuStrings.tf("Own · %@", "$rtt ms")
                    } else {
                        KettuStrings.t("Own relay")
                    }
                    RoutePillSpec(label = label, tone = RoutePillTone.Primary)
                } else {
                    val regionName = resolveOfficialRegionNameOrNull(
                        origin = r.origin,
                        snapshot = snapshot,
                        main = main,
                        regionHint = r.region,
                        regionNames = r.regionNames,
                        languageTag = languageTag,
                    ) ?: KettuStrings.t("Official relay")
                    val rtt = snapshot.roundTripFor(r.origin)
                    val label = if (rtt != null) "$regionName · $rtt ms" else regionName
                    val tone = if (rtt != null && rtt < 80) RoutePillTone.Success else RoutePillTone.Neutral
                    RoutePillSpec(label = label, tone = tone)
                }
            }
            else -> null
        }
    }

    /**
     * Connection subtitle line for Computers list cards (Frame 6), appending `Dual relay` when
     * both official and owner-hosted relays are configured.
     */
    fun formatHostListConnectionLine(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        if (hostUi.linkVisual != HostLinkVisual.Online && hostUi.isActivelyRestartingForUpdate()) {
            return KettuStrings.t("Restarting to install update…")
        }
        return when (hostUi.linkVisual) {
            HostLinkVisual.Online -> {
                val base = when (val r = hostUi.reach) {
                    is HostReach.Direct -> KettuStrings.t("Local network")
                    is HostReach.Relay -> {
                        if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                            val ownName = hostUi.ownRelays.firstOrNull {
                                (RelayRegions.normalizeOrigin(it.url) ?: it.url) ==
                                    (RelayRegions.normalizeOrigin(r.origin) ?: r.origin)
                            }?.name?.takeIf { it.isNotBlank() } ?: OwnRelay.name(r.origin)
                            if (hostUi.hasDualRelay && hostUi.relayRoutePreference == HostRelayPreference.OWN) {
                                KettuStrings.t("Own relay · Prefer own")
                            } else {
                                KettuStrings.tf("Own relay · %@", ownName)
                            }
                        } else {
                            val regionName = resolveOfficialRegionNameOrNull(
                                origin = r.origin,
                                snapshot = snapshot,
                                main = main,
                                regionHint = r.region,
                                regionNames = r.regionNames,
                                languageTag = languageTag,
                            )
                            val explicitGroup = snapshot.findRegionByOrigin(r.origin)?.group
                            val tierPrefix = if (explicitGroup == RelayGroup.COMMUNITY) {
                                KettuStrings.t("Community pool")
                            } else {
                                KettuStrings.t("Official relay")
                            }
                            if (regionName != null) {
                                "$tierPrefix · $regionName"
                            } else {
                                tierPrefix
                            }
                        }
                    }
                    else -> KettuStrings.t("Online")
                }
                if (hostUi.hasDualRelay) {
                    "$base · ${KettuStrings.t("Dual relay")}"
                } else {
                    base
                }
            }
            HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
            HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
            HostLinkVisual.Failed -> hostUi.displayNotice() ?: KettuStrings.t("Couldn't connect")
            HostLinkVisual.Offline -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
        }
    }

    /**
     * Per-host route summary row for Settings › Connection › Each computer now (Frame 7).
     * Clearly marks official-only hosts as paused/direct-only while own-relay hosts stay connected
     * when the official Kettu relay toggle is switched off.
     */
    fun formatConnectionHostRoute(
        hostUi: HostUiState,
        officialRelayOn: Boolean,
        signedIn: Boolean,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): ConnectionHostRouteSummary {
        val officialPaused = signedIn && !officialRelayOn && hostUi.usesKettuRelay && hostUi.ownRelay == null
        if (hostUi.linkVisual != HostLinkVisual.Online && hostUi.isActivelyRestartingForUpdate()) {
            return ConnectionHostRouteSummary(
                detail = KettuStrings.t("Restarting to install update…"),
                pill = RoutePillSpec(KettuStrings.t("Restarting…"), RoutePillTone.Primary),
            )
        }
        return when (hostUi.linkVisual) {
            HostLinkVisual.Online -> when (val r = hostUi.reach) {
                is HostReach.Direct -> ConnectionHostRouteSummary(
                    detail = KettuStrings.t("Local network"),
                    pill = RoutePillSpec(KettuStrings.t("Local network"), RoutePillTone.Success),
                )
                is HostReach.Relay -> {
                    if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                        val detail = if (hostUi.hasDualRelay && hostUi.relayRoutePreference == HostRelayPreference.OWN) {
                            KettuStrings.t("Own relay · Prefer own")
                        } else {
                            KettuStrings.tf("Own relay · %@", OwnRelay.name(r.origin))
                        }
                        val rtt = snapshot.ownRoundTripFor(r.origin)
                        val pill = if (rtt != null) {
                            RoutePillSpec("$rtt ms", RoutePillTone.Primary)
                        } else {
                            RoutePillSpec(KettuStrings.t("Own relay"), RoutePillTone.Primary)
                        }
                        ConnectionHostRouteSummary(detail = detail, pill = pill)
                    } else {
                        val regionName = resolveOfficialRegionNameOrNull(
                            origin = r.origin,
                            snapshot = snapshot,
                            main = main,
                            regionHint = r.region,
                            regionNames = r.regionNames,
                            languageTag = languageTag,
                        )
                        val detail = if (regionName != null) {
                            KettuStrings.tf("Official relay · %@", regionName)
                        } else {
                            KettuStrings.t("Official relay")
                        }
                        val rtt = snapshot.roundTripFor(r.origin)
                        val pill = if (rtt != null) {
                            RoutePillSpec(
                                label = "$rtt ms",
                                tone = if (rtt < 80) RoutePillTone.Success else RoutePillTone.Neutral,
                            )
                        } else {
                            RoutePillSpec(KettuStrings.t("Official relay"), RoutePillTone.Neutral)
                        }
                        ConnectionHostRouteSummary(detail = detail, pill = pill)
                    }
                }
                else -> ConnectionHostRouteSummary(
                    detail = KettuStrings.t("Online"),
                    pill = RoutePillSpec(KettuStrings.t("Online"), RoutePillTone.Success),
                )
            }
            HostLinkVisual.Connecting -> ConnectionHostRouteSummary(
                detail = KettuStrings.t("Connecting…"),
                pill = RoutePillSpec(KettuStrings.t("Connecting"), RoutePillTone.Primary),
            )
            HostLinkVisual.Reconnecting -> ConnectionHostRouteSummary(
                detail = KettuStrings.t("Reconnecting…"),
                pill = RoutePillSpec(KettuStrings.t("Connecting"), RoutePillTone.Primary),
            )
            HostLinkVisual.Offline, HostLinkVisual.Failed -> {
                if (officialPaused) {
                    ConnectionHostRouteSummary(
                        detail = KettuStrings.t("Official relay off (direct only)"),
                        pill = RoutePillSpec(KettuStrings.t("Paused"), RoutePillTone.Neutral),
                    )
                } else {
                    ConnectionHostRouteSummary(
                        detail = hostUi.displayNotice() ?: KettuStrings.t("Offline"),
                        pill = RoutePillSpec(KettuStrings.t("Offline"), RoutePillTone.Neutral),
                    )
                }
            }
        }
    }

    /**
     * Current route value displayed on Computer Detail (Frame 8), using localized official region
     * names + latency and never exposing raw official hostnames or bare IP addresses.
     */
    fun formatHostDetailCurrentRoute(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        if (hostUi.linkVisual != HostLinkVisual.Online && hostUi.isActivelyRestartingForUpdate()) {
            return KettuStrings.t("Restarting to install update…")
        }
        if (hostUi.linkVisual != HostLinkVisual.Online) {
            return when (hostUi.linkVisual) {
                HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
                HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
                HostLinkVisual.Failed -> hostUi.displayNotice() ?: KettuStrings.t("Couldn't connect")
                HostLinkVisual.Offline -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
                HostLinkVisual.Online -> KettuStrings.t("Online")
            }
        }
        return when (val r = hostUi.reach) {
            is HostReach.Direct -> KettuStrings.t("Local network")
            is HostReach.Relay -> {
                if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                    val rtt = snapshot.ownRoundTripFor(r.origin)
                    if (rtt != null) {
                        KettuStrings.tf("Own relay · %@", "$rtt ms")
                    } else {
                        KettuStrings.tf("Own relay · %@", OwnRelay.name(r.origin))
                    }
                } else {
                    val regionName = resolveOfficialRegionNameOrNull(
                        origin = r.origin,
                        snapshot = snapshot,
                        main = main,
                        regionHint = r.region,
                        regionNames = r.regionNames,
                        languageTag = languageTag,
                    )
                    val rtt = snapshot.roundTripFor(r.origin)
                    when {
                        regionName != null && rtt != null -> KettuStrings.tf("Official relay · %@ (%@)", regionName, "$rtt ms")
                        regionName != null -> KettuStrings.tf("Official relay · %@", regionName)
                        else -> KettuStrings.t("Official relay")
                    }
                }
            }
            else -> KettuStrings.t("Online")
        }
    }

    /** Available transport paths label for Computer Detail (Frame 8). */
    fun formatHostAvailablePaths(hostUi: HostUiState): String {
        val ownCount = hostUi.ownRelays.size
        if (ownCount >= 2 || hostUi.relayGroups != null) {
            val parts = ArrayList<String>()
            if (ownCount == 1) {
                parts.add(hostUi.ownRelays.first().name?.takeIf { it.isNotBlank() } ?: OwnRelay.name(hostUi.ownRelays.first().url))
            } else if (ownCount >= 2) {
                parts.add(KettuStrings.tf("%lld self-hosted relays", ownCount))
            }
            val groups = hostUi.relayGroups
            if (groups != null) {
                if (RelayGroup.OFFICIAL in groups) parts.add(KettuStrings.t("Official relay"))
                if (RelayGroup.COMMUNITY in groups) parts.add(KettuStrings.t("Community pool"))
            } else if (hostUi.usesKettuRelay) {
                parts.add(KettuStrings.t("Official relay"))
            }
            if (parts.isNotEmpty()) return parts.joinToString(" + ")
        }
        val ownName = hostUi.ownRelayName
        if (hostUi.hasDualRelay) {
            return if (hostUi.ownRelayPinned) {
                KettuStrings.t("Official relay + Own relay (pinned)")
            } else {
                KettuStrings.t("Official relay + Own relay")
            }
        }
        if (!ownName.isNullOrBlank()) {
            return if (hostUi.ownRelayPinned) {
                KettuStrings.tf("Own relay · %@ (pinned)", ownName)
            } else {
                KettuStrings.tf("Own relay · %@", ownName)
            }
        }
        if (hostUi.usesKettuRelay) {
            return KettuStrings.t("Official relay")
        }
        return KettuStrings.t("Local network / VPN")
    }

    /** Formats a short label for a host policy slot token (`"official"`, `"community"`, `"own:<origin>"`). */
    fun formatSlotLabel(slot: String, hostUi: HostUiState): String = when {
        slot == "official" -> KettuStrings.t("Official relay")
        slot == "community" -> KettuStrings.t("Community pool")
        slot.startsWith("own:") -> {
            val raw = slot.removePrefix("own:")
            val norm = RelayRegions.normalizeOrigin(raw) ?: raw
            val matched = hostUi.ownRelays.firstOrNull {
                (RelayRegions.normalizeOrigin(it.url) ?: it.url) == norm || it.id == raw
            }
            matched?.name?.takeIf { it.isNotBlank() } ?: OwnRelay.name(matched?.url ?: raw)
        }
        else -> slot
    }

    /**
     * Computes live active route, priority failover state, and Remote Desktop QoS path status
     * for the Computer Detail route section.
     */
    fun computeHostDetailRouteStatus(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): HostDetailRouteStatus {
        val activeLabel = formatHostDetailCurrentRoute(hostUi, snapshot, main, languageTag)
        val baseOrder = buildList {
            for (slot in hostUi.relayPolicy?.order.orEmpty()) {
                if (slot !in this) add(slot)
            }
            for (own in hostUi.ownRelays) {
                val slot = "own:${own.url}"
                if (slot !in this) add(slot)
            }
            val groups = hostUi.relayGroups
            if (groups != null) {
                if (RelayGroup.OFFICIAL in groups && "official" !in this) add("official")
                if (RelayGroup.COMMUNITY in groups && "community" !in this) add("community")
            } else if (hostUi.usesKettuRelay) {
                if ("official" !in this) add("official")
            }
        }
        val (effectiveMode, effectiveOrder) = when (val pref = hostUi.relayRoutePreference) {
            HostRelayPreference.AUTO -> RelayRoutingMode.AUTO to baseOrder
            HostRelayPreference.PREFER_OFFICIAL ->
                RelayRoutingMode.PRIORITY to (listOf("official") + baseOrder.filter { it != "official" })
            HostRelayPreference.PREFER_COMMUNITY ->
                RelayRoutingMode.PRIORITY to (listOf("community") + baseOrder.filter { it != "community" })
            is HostRelayPreference.PreferOwn -> {
                val target = "own:${RelayRegions.normalizeOrigin(pref.origin) ?: pref.origin}"
                RelayRoutingMode.PRIORITY to (listOf(target) + baseOrder.filter { it != target })
            }
            HostRelayPreference.OWN -> {
                val owns = baseOrder.filter { it.startsWith("own:") }
                RelayRoutingMode.PRIORITY to (owns + baseOrder.filter { !it.startsWith("own:") })
            }
            HostRelayPreference.OFFICIAL -> {
                val cloud = baseOrder.filter { it == "official" || it == "community" }
                RelayRoutingMode.PRIORITY to (cloud + baseOrder.filter { it != "official" && it != "community" })
            }
            HostRelayPreference.FOLLOW -> {
                val mode = hostUi.relayPolicy?.mode ?: RelayRoutingMode.AUTO
                mode to baseOrder
            }
        }

        val activeSlot: String? = when (val r = hostUi.reach) {
            is HostReach.Relay -> if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                "own:${RelayRegions.normalizeOrigin(r.origin) ?: r.origin}"
            } else {
                val region = snapshot.findRegionByOrigin(r.origin)
                if (isMainRelayOrigin(r.origin, main)) {
                    "community"
                } else if (region?.group == RelayGroup.OFFICIAL) {
                    "official"
                } else if (region?.group == RelayGroup.COMMUNITY) {
                    "community"
                } else if (hostUi.relayGroups == listOf(RelayGroup.OFFICIAL)) {
                    "official"
                } else {
                    "community"
                }
            }
            else -> null
        }

        val activeIdx = if (activeSlot != null) effectiveOrder.indexOf(activeSlot) else -1
        val activeRank = if (effectiveMode == RelayRoutingMode.PRIORITY && activeIdx >= 0) activeIdx + 1 else null
        val primarySlot = effectiveOrder.firstOrNull()
        val primaryLabel = primarySlot?.let { formatSlotLabel(it, hostUi) }
        val isFallback = hostUi.linkVisual == HostLinkVisual.Online &&
            effectiveMode == RelayRoutingMode.PRIORITY &&
            activeRank != null &&
            activeRank > 1
        val fallbackReason = if (isFallback && primaryLabel != null) {
            KettuStrings.tf("%@ unreachable · auto-failback checks after 60s", primaryLabel)
        } else {
            null
        }

        val rdRelays = effectiveOrder.filter { it != "community" }
        val isDirect = hostUi.reach is HostReach.Direct
        val activeIsRdAllowed = isDirect || activeSlot == null || activeSlot != "community"
        val rdAllowed = isDirect || rdRelays.isNotEmpty()
        val normalPreviewText = if (effectiveOrder.isEmpty()) {
            KettuStrings.t("Local network / VPN")
        } else {
            val sep = if (effectiveMode == RelayRoutingMode.PRIORITY) " → " else " · "
            effectiveOrder.joinToString(sep) { formatSlotLabel(it, hostUi) }
        }
        val rdPreviewText = buildList {
            add(KettuStrings.t("Direct / P2P"))
            for (slot in rdRelays) add(formatSlotLabel(slot, hostUi))
        }.joinToString(" → ")
        val rdStatusText = when {
            isDirect -> KettuStrings.t("Available via direct local network")
            rdRelays.isNotEmpty() && activeIsRdAllowed -> KettuStrings.t("P2P first, then allowed relays (own / official)")
            rdRelays.isNotEmpty() -> KettuStrings.t("Community pool excluded · uses P2P or allowed relays")
            else -> KettuStrings.t("Direct LAN / P2P only · Community pool does not carry video")
        }

        return HostDetailRouteStatus(
            activeLabel = activeLabel,
            primaryLabel = primaryLabel,
            activeRank = activeRank,
            isFallback = isFallback,
            fallbackReason = fallbackReason,
            effectiveMode = effectiveMode,
            rdAllowed = rdAllowed,
            rdStatusText = rdStatusText,
            normalPreviewText = normalPreviewText,
            rdPreviewText = rdPreviewText,
        )
    }

    /**
     * Compact host connection label used in You -> Computers and compact menus.
     * Examples: "Local network", "Official relay · Shanghai", "Own relay · relay.example.com".
     */
    fun formatHostReachShort(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        if (hostUi.linkVisual != HostLinkVisual.Online && hostUi.isActivelyRestartingForUpdate()) {
            return KettuStrings.t("Installing update")
        }
        return when (hostUi.linkVisual) {
            HostLinkVisual.Online -> when (val r = hostUi.reach) {
                is HostReach.Direct -> KettuStrings.t("Local network")
                is HostReach.Relay -> {
                    if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                        KettuStrings.tf("Own relay · %@", OwnRelay.name(r.origin))
                    } else {
                        val regionName = resolveOfficialRegionNameOrNull(
                            origin = r.origin,
                            snapshot = snapshot,
                            main = main,
                            regionHint = r.region,
                            regionNames = r.regionNames,
                            languageTag = languageTag,
                        )
                        if (regionName != null) {
                            KettuStrings.tf("Official relay · %@", regionName)
                        } else {
                            KettuStrings.t("Official relay")
                        }
                    }
                }
                else -> KettuStrings.t("Online")
            }
            HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
            HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
            HostLinkVisual.Failed -> hostUi.displayNotice() ?: KettuStrings.t("Can't connect")
            HostLinkVisual.Offline -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
        }
    }

    /**
     * Detailed host connection subtitle used in Computer Dashboard, Host Switcher, Home project
     * headers, and Remote Access device rows.
     */
    fun formatHostReachLabel(
        hostUi: HostUiState,
        snapshot: RelayRegionService.Snapshot = RelayRegionService.Snapshot(),
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String {
        if (hostUi.linkVisual != HostLinkVisual.Online && hostUi.isActivelyRestartingForUpdate()) {
            return KettuStrings.t("Restarting to install update…")
        }
        return when (val r = hostUi.reach) {
            is HostReach.Direct -> KettuStrings.t("Local network")
            is HostReach.Relay -> {
                if (isOwnRelayRoute(r, hostUi, snapshot, main)) {
                    KettuStrings.tf("Own relay · %@", OwnRelay.name(r.origin))
                } else {
                    val regionName = resolveOfficialRegionNameOrNull(
                        origin = r.origin,
                        snapshot = snapshot,
                        main = main,
                        regionHint = r.region,
                        regionNames = r.regionNames,
                        languageTag = languageTag,
                    )
                    if (regionName != null) {
                        KettuStrings.tf("Official relay · %@", regionName)
                    } else {
                        KettuStrings.t("Official relay")
                    }
                }
            }
            is HostReach.Missed -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
            null -> when (hostUi.linkVisual) {
                HostLinkVisual.Online -> KettuStrings.t("Local network")
                HostLinkVisual.Connecting -> KettuStrings.t("Connecting…")
                HostLinkVisual.Reconnecting -> KettuStrings.t("Reconnecting…")
                HostLinkVisual.Failed -> hostUi.displayNotice() ?: KettuStrings.t("Couldn't connect")
                HostLinkVisual.Offline -> hostUi.displayNotice() ?: KettuStrings.t("Offline")
            }
        }
    }

    /** Summary subtitle for the You -> Connection (Kettu relay) row. */
    fun formatRelaySummary(
        localMode: Boolean,
        relayEnabled: Boolean,
        signedIn: Boolean,
        inUseOrigins: Set<String>,
        snapshot: RelayRegionService.Snapshot,
        main: String = Relay.MAIN,
        languageTag: String = activeRegionLanguageTag(),
    ): String = when {
        localMode -> if (KettuStrings.isChinese()) "仅本地" else "Local only"
        !signedIn -> KettuStrings.t("Needs an account")
        !relayEnabled -> KettuStrings.t("Off")
        inUseOrigins.isNotEmpty() -> {
            val activeOrigin = inUseOrigins.first()
            val regionName = resolveOfficialRelayRegionName(
                origin = activeOrigin,
                snapshot = snapshot,
                main = main,
                languageTag = languageTag,
            )
            val rtt = snapshot.roundTripFor(activeOrigin)
            if (rtt != null) "$regionName · $rtt ms" else regionName
        }
        else -> KettuStrings.t("On")
    }

    /**
     * Returns true only for human-readable region names (rejecting generated node IDs, raw region
     * codes like `sh-1` / `us-west-2`, numeric tokens, hostnames, URLs, and IPv4/IPv6 literals).
     */
    private fun isSafeOfficialRegionHint(hint: String): Boolean {
        val trimmed = hint.trim()
        if (trimmed.isEmpty()) return false
        if (generatedNodeIdRegex.matches(trimmed)) return false
        if (rawRegionCodeRegex.matches(trimmed)) return false
        if (trimmed.all { it.isDigit() }) return false
        if (trimmed.contains('.') || trimmed.contains(':') || trimmed.contains('/') || trimmed.startsWith('[')) {
            return false
        }
        if (RelayRegions.normalizeOrigin(trimmed) != null) return false
        return true
    }
}
