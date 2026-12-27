// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.NonCancellable
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableSharedFlow
import kotlinx.coroutines.flow.asSharedFlow
import kotlinx.coroutines.launch
import kotlinx.coroutines.sync.Mutex
import kotlinx.coroutines.sync.Semaphore
import kotlinx.coroutines.sync.withLock
import kotlinx.coroutines.sync.withPermit
import kotlinx.coroutines.withContext
import kotlinx.serialization.Serializable
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.JsonPrimitive
import okhttp3.MediaType.Companion.toMediaType
import okhttp3.OkHttpClient
import okhttp3.Request
import okhttp3.RequestBody.Companion.toRequestBody
import sh.kettu.kit.account.AccountHttpFetcher
import sh.kettu.kit.account.AccountHttpRequest
import sh.kettu.kit.account.AccountHttpResponse
import sh.kettu.kit.account.RelayToken
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.jsonObj
import sh.kettu.kit.core.jsonObjNullable
import sh.kettu.kit.core.str
import java.io.File
import java.nio.file.Files
import java.nio.file.StandardCopyOption
import java.time.Instant
import java.time.LocalDate
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.util.concurrent.ConcurrentHashMap
import java.util.concurrent.TimeUnit

/**
 * Anonymous daily P2P punch counters included in `POST /v1/reports` (no IPs, host IDs, or device IDs).
 */
@Serializable
data class P2pDayStats(
    var attempts: Int = 0,
    var opened: Int = 0,
    var failedTimeout: Int? = null,
    var failedSymmetricNat: Int? = null,
    var failedUdpBlocked: Int? = null,
) {
    /**
     * Clamps every counter to `0..MAX_COUNT`, ensures `opened + failed* <= attempts`, and omits
     * zero failure buckets so the wire JSON stays strictly compliant with the report schema.
     */
    fun normalized(): P2pDayStats {
        val clampedAttempts = attempts.coerceIn(0, MAX_COUNT)
        var remaining = clampedAttempts
        fun take(raw: Int?): Int {
            val value = (raw ?: 0).coerceIn(0, MAX_COUNT)
            val taken = minOf(value, remaining)
            remaining -= taken
            return taken
        }
        val clampedOpened = take(opened)
        val clampedTimeout = take(failedTimeout)
        val clampedSymmetric = take(failedSymmetricNat)
        val clampedUdpBlocked = take(failedUdpBlocked)
        return P2pDayStats(
            attempts = clampedAttempts,
            opened = clampedOpened,
            failedTimeout = clampedTimeout.takeIf { it > 0 },
            failedSymmetricNat = clampedSymmetric.takeIf { it > 0 },
            failedUdpBlocked = clampedUdpBlocked.takeIf { it > 0 },
        )
    }

    fun toJson(): JsonObject {
        val norm = normalized()
        val map = LinkedHashMap<String, JsonElement>(5)
        map["attempts"] = JsonPrimitive(norm.attempts)
        map["opened"] = JsonPrimitive(norm.opened)
        norm.failedTimeout?.let { map["failedTimeout"] = JsonPrimitive(it) }
        norm.failedSymmetricNat?.let { map["failedSymmetricNat"] = JsonPrimitive(it) }
        norm.failedUdpBlocked?.let { map["failedUdpBlocked"] = JsonPrimitive(it) }
        return JsonObject(map)
    }

    companion object {
        const val MAX_COUNT: Int = 1_000_000
    }
}

/**
 * 每日中继往返延迟与连接成功率统计（对照 iOS `Remote/RelayStats.swift` 与主机端 `relay-report.ts`）。
 * 按本地自然日累计各区域 RTT 样本、成功次数与失败次数，次日生成一份匿名汇总报告发往主中继 `POST /v1/reports`。
 */
@Serializable
data class RelayStats(
    var current: Day? = null,
    var pending: Day? = null,
    var sentOn: String? = null,
) {
    @Serializable
    data class Region(
        val rtts: MutableList<Int> = mutableListOf(),
        var connects: Int = 0,
        var failures: Int = 0,
    )

    @Serializable
    data class Day(
        val day: String,
        val regions: MutableMap<String, Region> = LinkedHashMap(),
        var p2p: P2pDayStats = P2pDayStats(),
    )

    /** 记录某区域的一次往返耗时（毫秒）。 */
    fun sample(id: String, rtt: Int, atMs: Long, zone: ZoneId = ZoneId.systemDefault()) {
        update(id, atMs, zone) { region ->
            region.rtts.add(rtt)
            if (region.rtts.size > MAX_SAMPLES) {
                region.rtts.removeAt(0)
            }
        }
    }

    /** 记录通过某区域的一次连接尝试结果。 */
    fun connected(id: String, ok: Boolean, atMs: Long, zone: ZoneId = ZoneId.systemDefault()) {
        update(id, atMs, zone) { region ->
            if (ok) region.connects += 1 else region.failures += 1
        }
    }

    /** Records an anonymous WebRTC P2P punch attempt outcome for the current local day. */
    fun punched(
        opened: Boolean,
        reason: P2pFailureReason? = null,
        atMs: Long,
        zone: ZoneId = ZoneId.systemDefault(),
    ) {
        roll(atMs, zone)
        val day = current ?: Day(day = localDay(atMs, zone)).also { current = it }
        if (day.p2p.attempts >= P2pDayStats.MAX_COUNT) return
        day.p2p.attempts += 1
        if (opened) {
            day.p2p.opened += 1
        } else {
            when (reason) {
                P2pFailureReason.TIMEOUT -> day.p2p.failedTimeout = (day.p2p.failedTimeout ?: 0) + 1
                P2pFailureReason.SYMMETRIC_NAT -> day.p2p.failedSymmetricNat = (day.p2p.failedSymmetricNat ?: 0) + 1
                P2pFailureReason.UDP_BLOCKED -> day.p2p.failedUdpBlocked = (day.p2p.failedUdpBlocked ?: 0) + 1
                P2pFailureReason.ICE_FAILED,
                P2pFailureReason.RATE_LIMITED,
                P2pFailureReason.UNSUPPORTED,
                P2pFailureReason.CLOSED,
                null,
                -> Unit
            }
        }
        day.p2p = day.p2p.normalized()
    }

    /** 若昨日存在待上报数据且今日尚未上报，返回待提交的 JSON 报文，否则返回 null。 */
    fun due(
        atMs: Long,
        app: String = "android",
        zone: ZoneId = ZoneId.systemDefault(),
    ): JsonObject? {
        roll(atMs, zone)
        val pendingDay = pending ?: return null
        if (sentOn == localDay(atMs, zone)) return null
        val regionsList = ArrayList<JsonElement>(pendingDay.regions.size)
        for ((id, region) in pendingDay.regions.entries.sortedBy { it.key }) {
            val pct = RelayRegions.percentiles(region.rtts)
            regionsList.add(
                jsonObjNullable(
                    "id" to id,
                    "rttMedian" to pct?.first,
                    "rttP90" to pct?.second,
                    "connects" to region.connects,
                    "failures" to region.failures,
                ),
            )
        }
        val p2p = pendingDay.p2p.normalized()
        if (regionsList.isEmpty() && p2p.attempts <= 0) return null
        return jsonObj(
            "v" to 1,
            "day" to pendingDay.day,
            "app" to app,
            "regions" to JsonArray(regionsList),
            "p2p" to p2p.toJson(),
        )
    }

    /** 标记某日报告已上报（或服务端明确拒绝无需重试），当日不再重复发送。 */
    fun sent(day: String, atMs: Long, zone: ZoneId = ZoneId.systemDefault()) {
        if (pending?.day == day) pending = null
        sentOn = localDay(atMs, zone)
    }

    private fun update(id: String, atMs: Long, zone: ZoneId, change: (Region) -> Unit) {
        if (!RelayRegions.isRegionId(id)) return
        roll(atMs, zone)
        val day = current ?: Day(day = localDay(atMs, zone)).also { current = it }
        if (id !in day.regions && day.regions.size >= MAX_REGIONS) return
        val region = day.regions.getOrPut(id) { Region() }
        change(region)
    }

    private fun roll(atMs: Long, zone: ZoneId) {
        val today = localDay(atMs, zone)
        val yesterday = dayBefore(atMs, zone)
        if (pending != null && pending?.day != yesterday) {
            pending = null
        }
        val cur = current ?: return
        if (cur.day == today) return
        pending = if (cur.day == yesterday) cur else null
        current = null
    }

    companion object {
        const val MAX_SAMPLES: Int = 500
        const val MAX_REGIONS: Int = 48
        private val DAY_FORMATTER: DateTimeFormatter = DateTimeFormatter.ISO_LOCAL_DATE

        fun localDay(epochMs: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate().format(DAY_FORMATTER)

        fun dayBefore(epochMs: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate().minusDays(1).format(DAY_FORMATTER)
    }
}

/** Cloud relay tier classification for a non-self-hosted Kettu relay origin. */
enum class CloudRelayTier {
    /** Paid Official Relay tier (Pro; permitted for Remote Desktop). */
    OFFICIAL,

    /** Free Community Sponsored Pool tier (blocked for Remote Desktop). */
    COMMUNITY,

    /** Primary fallback main relay (blocked for Remote Desktop). */
    MAIN,
}

/** Resolved effective relay routing policy combining host policy and per-host client override. */
data class EffectiveRelayPolicy(
    val mode: RelayRoutingMode,
    val order: List<String>,
    val hasHostPolicy: Boolean,
)

/** Relay candidates and routing mode selected for dialing an independent Data Lane. */
data class DataLaneRelaySelection(
    val endpoints: List<RelayEndpoint>,
    val mode: RelayRoutingMode,
    val excludedBlockedRelay: Boolean,
)

/**
 * 中继区域调度与测速服务（对照 iOS `Remote/RelayRegionService.swift`）：
 * - 每 10 分钟凭 ETag 刷新主中继签名区域列表，并在节点失败时立即刷新（防抖 30s）；
 * - 前台每 4 小时并发（最多 4 路）对各区域执行两次热连接 `GET /v1/ping` 测速；
 * - 汇总主机上报的 `relay.regions` 与本机测速结果，按全路径 RTT 排序并生成 `relay.prefer`；
 * - 管理短期中继令牌（到期前 10 分钟提前续签），并在无中继令牌时限制访问令牌仅发给主中继；
 * - 每日向主中继上报一次昨日匿名测速与连通统计。
 */
class RelayRegionService(
    val main: String = Relay.MAIN,
    private val keys: Map<String, String> = RelayRegions.KEYS,
    private val file: File? = null,
    private val accessToken: suspend (refused: String?) -> String?,
    private val exchangeRelayToken: suspend () -> RelayToken,
    private val fetcher: AccountHttpFetcher = defaultFetcher,
    private val pinger: suspend (RelayEndpoint) -> Int? = { endpoint -> defaultPing(endpoint) },
    private val timing: Timing = Timing(),
    private val nowMs: () -> Long = System::currentTimeMillis,
    private val zone: ZoneId = ZoneId.systemDefault(),
    initialPreference: RelayPreference = RelayPreference.Automatic,
) {
    /** 服务调度与过期时间参数配置（毫秒）。 */
    data class Timing(
        /** 定期检查主中继能力与签名区域列表间隔（10 分钟）。 */
        val checkMs: Long = 10 * 60_000L,
        /** 节点失败后触发重新拉取列表的最小防抖间隔（30 秒）。 */
        val retryGapMs: Long = 30_000L,
        /** 区域 RTT 重测间隔（4 小时）。 */
        val measureEveryMs: Long = 4 * 60 * 60_000L,
        /** 测速失败后的最短重试间隔（5 分钟），避免短暂网络抖动导致节点长时间不重测。 */
        val retryMeasureMs: Long = 5 * 60_000L,
        /** 收到节点 `drain` 后降级排到最后的时长（2 分钟）。 */
        val drainedMs: Long = 2 * 60_000L,
        /** 中继令牌提前续签窗口（10 分钟）。 */
        val renewMs: Long = 10 * 60_000L,
        /** 启动后首次尝试发送昨日统计报告的延迟（60 秒）。 */
        val firstReportMs: Long = 60_000L,
    )

    /** Snapshot rendered by UI screens: official regions, known forwarded regions, own relays, RTTs, and preference. */
    data class Snapshot(
        val workspaceLabels: Map<String,String> = emptyMap(),
        val regions: List<ListedRegion> = emptyList(),
        val roundTrips: Map<String, Int> = emptyMap(),
        val ownRoundTrips: Map<String, Int> = emptyMap(),
        val names: Map<String, String> = emptyMap(),
        /** Localized names by origin for all known regions. */
        val localizedNames: Map<String, Map<String, String>> = emptyMap(),
        val serial: Int? = null,
        /** All verified regions known from both the device list and host-forwarded signed lists. */
        val knownRegions: List<ListedRegion> = emptyList(),
        val preference: RelayPreference = RelayPreference.Automatic,
    ) {
        /** Looks up a known region by origin, normalizing scheme, casing, default ports, and trailing slashes. */
        fun findRegionByOrigin(origin: String): ListedRegion? {
            val trimmed = origin.trim()
            if (trimmed.isEmpty()) return null
            val target = RelayRegions.normalizeOrigin(trimmed) ?: trimmed
            regions.firstOrNull { sameOrigin(it.origin, target) }?.let { return it }
            return knownRegions.firstOrNull { sameOrigin(it.origin, target) }
        }

        /** Looks up a known region by region ID (exact match first, then case-insensitive). */
        fun findRegionById(id: String): ListedRegion? {
            val trimmed = id.trim()
            if (trimmed.isEmpty()) return null
            regions.firstOrNull { it.id == trimmed }?.let { return it }
            knownRegions.firstOrNull { it.id == trimmed }?.let { return it }
            regions.firstOrNull { it.id.equals(trimmed, ignoreCase = true) }?.let { return it }
            return knownRegions.firstOrNull { it.id.equals(trimmed, ignoreCase = true) }
        }

        /** Looks up a known region by its default (fallback) display name. */
        fun findRegionByDefaultName(name: String): ListedRegion? {
            val trimmed = name.trim()
            if (trimmed.isEmpty()) return null
            regions.firstOrNull { it.name.equals(trimmed, ignoreCase = true) }?.let { return it }
            return knownRegions.firstOrNull { it.name.equals(trimmed, ignoreCase = true) }
        }

        /** Returns the measured round-trip latency in ms for the given relay origin, if available. */
        fun roundTripFor(origin: String): Int? {
            roundTrips[origin]?.let { return it }
            val target = RelayRegions.normalizeOrigin(origin) ?: return null
            roundTrips[target]?.let { return it }
            return roundTrips.entries.firstOrNull { sameOrigin(it.key, target) }?.value
        }

        /** Returns the measured round-trip latency in ms for an owner-hosted relay origin, if available. */
        fun ownRoundTripFor(origin: String): Int? {
            ownRoundTrips[origin]?.let { return it }
            val target = RelayRegions.normalizeOrigin(origin) ?: return null
            ownRoundTrips[target]?.let { return it }
            return ownRoundTrips.entries.firstOrNull { sameOrigin(it.key, target) }?.value
        }

        /** Returns whether the given origin matches any verified region in this snapshot. */
        fun isKnownOrigin(origin: String): Boolean {
            if (findRegionByOrigin(origin) != null) return true
            val target = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
            return names.keys.any { sameOrigin(it, target) } ||
                localizedNames.keys.any { sameOrigin(it, target) }
        }

        /** Resolves the localized display name for a relay origin from this snapshot, or null if unknown. */
        fun localizedNameFor(origin: String, languageTag: String): String? {
            workspaceLabels[origin]?.let { return it }
            findRegionByOrigin(origin)?.let { return it.localizedName(languageTag) }
            val trimmed = origin.trim()
            if (trimmed.isEmpty()) return null
            val target = RelayRegions.normalizeOrigin(trimmed) ?: trimmed
            val fallback = names[trimmed]
                ?: names[target]
                ?: names.entries.firstOrNull { sameOrigin(it.key, target) }?.value
            val localized = localizedNames[trimmed]
                ?: localizedNames[target]
                ?: localizedNames.entries.firstOrNull { sameOrigin(it.key, target) }?.value
                ?: emptyMap()
            if (fallback != null) {
                return RelayRegions.localizedName(fallback = fallback, names = localized, languageTag = languageTag)
            }
            if (localized.isNotEmpty()) {
                val resolved = RelayRegions.localizedName(fallback = "", names = localized, languageTag = languageTag)
                if (resolved.isNotEmpty()) return resolved
            }
            return null
        }

        /** Resolves the localized display name for a region ID from this snapshot, or null if unknown. */
        fun localizedNameById(id: String, languageTag: String): String? =
            findRegionById(id)?.localizedName(languageTag)

        private fun sameOrigin(candidate: String, normalizedTarget: String): Boolean {
            if (candidate == normalizedTarget) return true
            val normalizedCandidate = RelayRegions.normalizeOrigin(candidate) ?: candidate.trim()
            return normalizedCandidate == normalizedTarget
        }
    }

    @Serializable
    private data class Saved(
        var version: Int = 1,
        var signed: SignedRegionList? = null,
        var etag: String? = null,
        var serial: Int = -1,
        var forwarded: List<SignedRegionList> = emptyList(),
        var stats: RelayStats = RelayStats(),
    )

    private data class TimedSample(val rtt: Int?, val atMs: Long)
    private data class VerifiedForward(val list: RegionList, val stateChanged: Boolean)
    private data class HostOwnLiveState(
        val owns: List<RelayOwnEntry>,
        val groups: List<RelayGroup>? = null,
        val policy: RelayPolicy? = null,
    )

    private val mutex = Mutex()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _changes = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    private var saved: Saved = Saved()
    private var list: RegionList? = null
    private var features: Set<String>? = null
    private var featuresAtMs: Long? = null
    internal val workspace = main == sh.kettu.kit.account.TuttiWorkspace.ORIGIN
    data class WorkspaceNode(val url:String,val name:String,val priority:Int,val online:Boolean,val bulk:Boolean,val penalty:Int)
    private val nodes = MutableStateFlow<List<WorkspaceNode>>(emptyList())
    val workspaceNodes = nodes.asStateFlow()
    private val choice = MutableStateFlow("")
    val workspaceChoice = choice.asStateFlow()
    private val overrides = MutableStateFlow<Map<String,String>>(emptyMap())
    val workspaceOverrides = overrides.asStateFlow()
    fun setWorkspaceChoice(value:String, host:String?=null) {
        if (host == null) choice.value=value
        else overrides.value=if(value.isEmpty()) overrides.value-host else overrides.value+(host to value)
    }
    fun resetWorkspaceChoices() { overrides.value=emptyMap(); choice.value="" }
    fun workspaceSelection(host:String):String=(overrides.value[host] ?: choice.value).let { if(it=="auto") "" else it }
    internal fun workspaceTier(host:String,origin:String):Int {
        val selected=workspaceSelection(host)
        if(origin==selected.removePrefix("fixed:"))return 0
        if(selected.startsWith("fixed:"))return 1000
        val entry=nodes.value.find{it.url==origin}
        if(origin!=main && entry==null)return 999
        if(entry?.online==false)return 100
        if(selected.startsWith("order:"))return selected.removePrefix("order:").split(',').indexOf(origin).let { if(it<0) 9 else it }
        return if(selected.isEmpty())0 else 1
    }
    private val renewalLead get()=if(workspace) minOf(20000L,timing.renewMs) else timing.renewMs
    private var relay: RelayToken? = null
    // Tracks recently issued relay tokens so concurrent rejections of an already-cleared relay
    // token do not treat it as an account access token and trigger unnecessary OAuth refreshes.
    private val recentRelayTokens = ArrayDeque<String>()
    private var lastReadMs: Long? = null
    private val times = HashMap<String, TimedSample>()
    private val measuring = HashSet<String>()
    private var ownRelays = HashMap<String, OwnRelayEndpoint>()
    private val ownTimes = HashMap<String, TimedSample>()
    private val measuringOwn = HashSet<String>()
    private val hosts = HashMap<String, List<HostLegRegion>>()
    // Discovered origins queued when seedHostRegions() runs before the signed region list arrives.
    private val pendingSeededOrigins = HashMap<String, LinkedHashSet<String>>()
    private val hostOwnState = HashMap<String, HostOwnLiveState>()
    private val drainedUntilMs = HashMap<String, Long>()
    // Per-origin recent connection failure timestamps retained up to 15 minutes.
    private val regionFailures = HashMap<String, MutableList<Long>>()
    // Per-origin 15-minute repeated-failure cooldown deadlines (>= 2 failures within 10 minutes).
    private val regionRepeatedCooldownUntil = HashMap<String, Long>()
    // Verified official regions keyed by normalized origin alongside the highest accepted list serial.
    private val knownByOrigin = LinkedHashMap<String, Pair<Int, ListedRegion>>()
    // Verified host-forwarded region lists kept newest-serial-first so STUN endpoints survive when main hasn't loaded yet.
    private val verifiedForwardedLists = ArrayList<RegionList>()
    // Thread-safe mirror of verified official regional origins for synchronous checks (e.g. onKettuRelay).
    private val knownOfficialOrigins = ConcurrentHashMap.newKeySet<String>()
    // Thread-safe mirror of verified region cloud groups (`official` vs `community`) for synchronous routing checks.
    private val knownRegionGroups = ConcurrentHashMap<String, RelayGroup>()
    // Thread-safe mirror of per-host live own-relay state for synchronous routing/failback checks.
    private val hostOwnSnapshot = ConcurrentHashMap<String, HostOwnLiveState>()
    // Lock-free wake mirrors used by RemoteChannel.regionWatchJob to detect positive readiness transitions.
    @Volatile
    private var latestActive: Boolean = false
    @Volatile
    private var latestListSerial: Int? = null
    @Volatile
    private var latestRelayExpiresAtMs: Long = 0L
    private val hostRegionVersions = ConcurrentHashMap<String, Int>()
    @Volatile
    private var preference: RelayPreference = initialPreference
    private var active: Boolean = false
    private var activeGeneration: Long = 0L
    private var foreground: Boolean = false
    private var tickerJob: Job? = null
    private var readingJob: Job? = null
    private var seedRetry: Job? = null
    private var featuresJob: Job? = null
    private var relayTokenJob: CompletableDeferred<RelayToken?>? = null
    private var relayTokenJobGen: Long = -1L

    /** Lightweight readiness snapshot observed by offline channels to wake from backoff without wake storms. */
    internal data class WakeState(
        val active: Boolean,
        val listSerial: Int?,
        val hasValidRelayToken: Boolean,
        val hostRegionsVersion: Int,
    )

    internal fun wakeStateNow(hostId: String): WakeState = WakeState(
        active = latestActive,
        listSerial = latestListSerial,
        hasValidRelayToken = latestActive && latestRelayExpiresAtMs > nowMs(),
        hostRegionsVersion = hostRegionVersions[hostId] ?: 0,
    )

    private fun syncWakeMirrorsLocked() {
        latestActive = active
        latestListSerial = list?.serial ?: verifiedForwardedLists.firstOrNull()?.serial
        latestRelayExpiresAtMs = relay?.expiresAtMs ?: 0L
    }

    private fun bumpHostRegionVersionLocked(hostId: String) {
        hostRegionVersions[hostId] = (hostRegionVersions[hostId] ?: 0) + 1
    }

    init {
        if (file != null && file.exists()) {
            try {
                val kept = KettuJson.decodeFromString(Saved.serializer(), file.readText(Charsets.UTF_8))
                saved = kept
                var dirty = false

                // Re-verify persisted forwarded lists so cold starts retain cross-region official bare-IP nodes.
                val verifiedForwarded = ArrayList<Pair<SignedRegionList, RegionList>>()
                val seenForwarded = HashSet<String>()
                for (entry in kept.forwarded) {
                    if (!seenForwarded.add(entry.payload)) {
                        dirty = true
                        continue
                    }
                    val verified = RelayRegions.verify(entry, main, keys)
                    if (verified != null) {
                        verifiedForwarded.add(entry to verified)
                    } else {
                        dirty = true
                    }
                }
                if (verifiedForwarded.size > MAX_FORWARDED_LISTS) {
                    dirty = true
                }
                val boundedForwarded = verifiedForwarded.take(MAX_FORWARDED_LISTS)
                if (dirty) {
                    saved.forwarded = boundedForwarded.map { it.first }
                }

                // Re-verify the local signed list. When a higher-serial forwarded list previously
                // advanced `saved.serial` ahead of `saved.signed`, keep the verified local list as
                // fallback and clear `etag` to force a refresh instead of discarding cached regions.
                val signed = kept.signed
                val verifiedLocal = signed?.let { RelayRegions.verify(it, main, keys) }
                if (verifiedLocal != null) {
                    list = verifiedLocal
                    if (verifiedLocal.serial < kept.serial && saved.etag != null) {
                        saved.etag = null
                        dirty = true
                    }
                    for (r in verifiedLocal.regions) {
                        rememberKnownRegionLocked(r, verifiedLocal.serial)
                    }
                } else if (signed != null) {
                    saved.signed = null
                    saved.etag = null
                    dirty = true
                }

                // Merge forwarded lists using latest-serial-wins semantics so stale lists never downgrade newer entries.
                for ((_, verified) in boundedForwarded) {
                    verifiedForwardedLists.add(verified)
                    for (r in verified.regions) {
                        rememberKnownRegionLocked(r, verified.serial)
                    }
                }
                verifiedForwardedLists.sortByDescending { it.serial }

                if (dirty) {
                    saveLocked()
                }
                syncWakeMirrorsLocked()
            } catch (_: Exception) {
                saved = Saved()
            }
        }
    }

    /** 订阅列表、RTT、主机区域或中继令牌状态变更通知。 */
    fun changes(): Flow<Unit> = _changes.asSharedFlow()

    /** 开启或关闭中继服务（登录且未开启纯本地模式时为 true；关闭时立即清除中继令牌并停止轮询）。 */
    suspend fun setActive(active: Boolean) {
        mutex.withLock {
            if (this.active == active) return
            this.active = active
            activeGeneration += 1L
            if (!active) {
                relay = null
                seedRetry?.cancel()
                seedRetry = null
                workspaceLatencies.value=emptyMap()
                nodes.value=emptyList()
                relayTokenJob = null
                recentRelayTokens.clear()
            }
            syncWakeMirrorsLocked()
            rescheduleLocked()
        }
        emitChanged()
    }

    /** Transitions foreground/background mode; triggers due measurements in the foreground. */
    suspend fun setForeground(foreground: Boolean) {
        val ownToMeasure = mutex.withLock {
            if (this.foreground == foreground) return
            this.foreground = foreground
            rescheduleLocked()
            if (foreground) ownRelays.values.toList() else emptyList()
        }
        if (ownToMeasure.isNotEmpty()) {
            scope.launch { measureOwn(ownToMeasure) }
        }
    }

    /** Updates the user's preferred relay selection across official regions and own relays. */
    suspend fun setPreference(next: RelayPreference) {
        val changed = mutex.withLock {
            if (preference == next) false else {
                preference = next
                true
            }
        }
        if (changed) emitChanged()
    }

    /** Returns the current user relay preference. */
    suspend fun currentPreference(): RelayPreference = mutex.withLock { preference }

    /** Lock-free read of the current relay preference for immediate SharedFlow subscription setup. */
    internal fun currentPreferenceNow(): RelayPreference = preference

    /** Returns whether [origin] is a trusted Kettu relay or a verified signed regional node (including bare-IP). */
    fun isOfficialOrigin(origin: String): Boolean {
        if(workspace)return origin==main||nodes.value.any{it.url==origin}
        val normalized = Relay.origin(origin) ?: origin
        if (Relay.isTrusted(normalized, main)) return true
        return normalized in knownOfficialOrigins
    }

    /**
     * Synchronously classifies a cloud relay origin into [CloudRelayTier.MAIN],
     * [CloudRelayTier.OFFICIAL], or [CloudRelayTier.COMMUNITY] (defaulting to COMMUNITY when omitted).
     */
    fun cloudRelayTier(origin: String): CloudRelayTier {
        val normalized = Relay.origin(origin) ?: origin
        val normalizedMain = Relay.origin(main) ?: main
        if (normalized == normalizedMain) return CloudRelayTier.MAIN
        return when (knownRegionGroups[normalized]) {
            RelayGroup.OFFICIAL -> CloudRelayTier.OFFICIAL
            RelayGroup.COMMUNITY, null -> CloudRelayTier.COMMUNITY
        }
    }

    /** Synchronously resolves the effective routing policy for [hostId] combining host policy and per-host override. */
    fun resolveEffectivePolicy(
        hostId: String?,
        hostRelay: HostRelay?,
        routePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
    ): EffectiveRelayPolicy {
        val live = hostId?.let { hostOwnSnapshot[it] }
        val hostPolicy = live?.policy ?: hostRelay?.policy
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val owns = resolvedOwnEndpointsSync(hostId, hostRelay, isOfficial)
        val ownById = owns.mapNotNull { ep -> ep.id?.let { it to ep.url } }.toMap()
        val defaultOrder = buildList {
            for (rawSlot in hostPolicy?.order.orEmpty()) {
                val canonical = when {
                    rawSlot == "official" || rawSlot == "community" -> rawSlot
                    rawSlot.startsWith("own:") -> {
                        val ref = rawSlot.removePrefix("own:")
                        val mappedUrl = ownById[ref] ?: Relay.origin(ref) ?: ref
                        "own:$mappedUrl"
                    }
                    ownById.containsKey(rawSlot) -> "own:${ownById[rawSlot]}"
                    else -> rawSlot
                }
                if (canonical !in this) add(canonical)
            }
            for (own in owns) {
                val slot = "own:${own.url}"
                if (slot !in this) add(slot)
            }
            if ("official" !in this) add("official")
            if ("community" !in this) add("community")
        }
        return when (routePreference) {
            HostRelayPreference.AUTO -> EffectiveRelayPolicy(
                mode = RelayRoutingMode.AUTO,
                order = defaultOrder,
                hasHostPolicy = hostPolicy != null,
            )
            HostRelayPreference.PREFER_OFFICIAL -> EffectiveRelayPolicy(
                mode = RelayRoutingMode.PRIORITY,
                order = listOf("official") + defaultOrder.filter { it != "official" },
                hasHostPolicy = true,
            )
            HostRelayPreference.PREFER_COMMUNITY -> EffectiveRelayPolicy(
                mode = RelayRoutingMode.PRIORITY,
                order = listOf("community") + defaultOrder.filter { it != "community" },
                hasHostPolicy = true,
            )
            is HostRelayPreference.PreferOwn -> {
                val targetSlot = "own:${Relay.origin(routePreference.origin) ?: routePreference.origin}"
                EffectiveRelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = listOf(targetSlot) + defaultOrder.filter { it != targetSlot },
                    hasHostPolicy = true,
                )
            }
            HostRelayPreference.OWN -> {
                val ownSlots = owns.map { "own:${it.url}" }
                val rest = defaultOrder.filter { !it.startsWith("own:") }
                EffectiveRelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = ownSlots + rest,
                    hasHostPolicy = true,
                )
            }
            HostRelayPreference.OFFICIAL -> {
                val cloudSlots = defaultOrder.filter { it == "official" || it == "community" }
                val rest = defaultOrder.filter { it != "official" && it != "community" }
                EffectiveRelayPolicy(
                    mode = RelayRoutingMode.PRIORITY,
                    order = cloudSlots + rest,
                    hasHostPolicy = true,
                )
            }
            HostRelayPreference.FOLLOW -> {
                if (hostPolicy != null) {
                    EffectiveRelayPolicy(
                        mode = hostPolicy.mode,
                        order = defaultOrder,
                        hasHostPolicy = true,
                    )
                } else {
                    EffectiveRelayPolicy(
                        mode = RelayRoutingMode.AUTO,
                        order = defaultOrder,
                        hasHostPolicy = false,
                    )
                }
            }
        }
    }

    /**
     * Synchronously computes the 0-based priority tier index for [origin] under the host's effective
     * policy, or null when the effective routing mode is [RelayRoutingMode.AUTO].
     */
    fun relayTierFor(
        hostId: String?,
        hostRelay: HostRelay?,
        routePreference: HostRelayPreference,
        origin: String,
        isOwn: Boolean,
    ): Int? {
        val effective = resolveEffectivePolicy(hostId, hostRelay, routePreference)
        if (effective.mode != RelayRoutingMode.PRIORITY) return null
        return slotTierIndex(origin = origin, isOwn = isOwn, order = effective.order)
    }

    /** Returns live own-relay connection status advertised by the host in `relay.own`, or null if unknown. */
    fun ownRelayConnected(hostId: String, origin: String): Boolean? {
        val normalized = Relay.origin(origin) ?: origin
        return hostOwnSnapshot[hostId]?.owns?.firstOrNull { it.url == normalized }?.connected
    }

    private fun slotTierIndex(origin: String, isOwn: Boolean, order: List<String>): Int {
        val normalized = Relay.origin(origin) ?: origin
        if (isOwn) {
            val idx = order.indexOf("own:$normalized")
            return if (idx >= 0) idx else order.size
        }
        val slot = when (cloudRelayTier(normalized)) {
            CloudRelayTier.OFFICIAL -> "official"
            CloudRelayTier.COMMUNITY, CloudRelayTier.MAIN -> "community"
        }
        val idx = order.indexOf(slot)
        return if (idx >= 0) idx else order.size
    }

    private fun resolvedOwnEndpointsSync(
        hostId: String?,
        hostRelay: HostRelay?,
        isOfficial: (String) -> Boolean,
    ): List<OwnRelayEndpoint> {
        if (hostRelay != null) {
            return hostRelay.ownEndpoints(main, isOfficial)
        }
        val live = hostId?.let { hostOwnSnapshot[it] }
        if (live != null && live.owns.isNotEmpty()) {
            return live.owns
                .filter { !isOfficial(it.url) }
                .take(Relay.MAX_ENABLED_OWN_RELAYS)
                .map { it.toEndpoint() }
        }
        return emptyList()
    }

    /** Returns all known verified official relay origins (including primary main and bare-IP regional nodes). */
    suspend fun officialOrigins(): Set<String> = mutex.withLock {
        val set = LinkedHashSet<String>(knownByOrigin.size + 1)
        set.add(Relay.origin(main) ?: main)
        set.addAll(knownByOrigin.keys)
        set
    }

    /**
     * Returns signed STUN server entries (`host:port` / `[ipv6]:port`) from the verified region list.
     * Returns empty when relay access is inactive (e.g. Local-only mode or signed out).
     */
    suspend fun stunServers(): List<String> = mutex.withLock {
        if (!active) return@withLock emptyList()
        val primary = list?.stun
        if (!primary.isNullOrEmpty()) return@withLock primary
        verifiedForwardedLists.firstOrNull { it.stun.isNotEmpty() }?.stun ?: emptyList()
    }

    /** Records an anonymous WebRTC P2P punch outcome into daily stats when relay service is active. */
    suspend fun recordP2pPunch(opened: Boolean, reason: P2pFailureReason? = null) {
        mutex.withLock {
            if (!active) return
            saved.stats.punched(opened = opened, reason = reason, atMs = nowMs(), zone = zone)
            saveLocked()
        }
    }

    /** Returns the verified SPKI pin for [origin] when it matches a known signed official region. */
    suspend fun pinForOrigin(origin: String): String? = mutex.withLock {
        val normalized = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
        if (normalized.isEmpty()) return@withLock null
        knownByOrigin[normalized]?.second?.pin ?: list?.regionByOrigin(normalized)?.pin
    }

    /** Returns the latest verified [ListedRegion] metadata for [origin], or null when unknown. */
    suspend fun regionMeta(origin: String): ListedRegion? = mutex.withLock {
        val normalized = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
        if (normalized.isEmpty()) return@withLock null
        knownByOrigin[normalized]?.second ?: list?.regionByOrigin(normalized)
    }

    /** Registers owner-hosted relays declared by paired hosts, prunes removed relays, and probes due endpoints. */
    suspend fun registerOwnRelays(endpoints: List<OwnRelayEndpoint>) {
        val (listToMeasure, changed) = mutex.withLock {
            val next = HashMap<String, OwnRelayEndpoint>()
            for (ep in endpoints) {
                val origin = Relay.origin(ep.url) ?: ep.url
                if (isOfficialOriginLocked(origin)) continue
                next[origin] = ep.copy(url = origin)
            }
            for ((_, state) in hostOwnState) {
                for (entry in state.owns) {
                    val origin = entry.url
                    if (!isOfficialOriginLocked(origin) && origin !in next) {
                        next[origin] = entry.toEndpoint()
                    }
                }
            }
            val relaysChanged = ownRelays != next
            ownRelays = next
            val staleTimesRemoved = ownTimes.keys.retainAll(next.keys)
            next.values.toList() to (relaysChanged || staleTimesRemoved)
        }
        if (changed) emitChanged()
        if (listToMeasure.isNotEmpty()) {
            measureOwn(listToMeasure)
        }
    }

    /** Clears cached regional and own-relay state for a removed or no-longer-visible host. */
    suspend fun removeHost(hostId: String) {
        val changed = mutex.withLock {
            val removedRegions = hosts.remove(hostId) != null
            pendingSeededOrigins.remove(hostId)
            hostRegionVersions.remove(hostId)
            val removedOwn = hostOwnState.remove(hostId)
            hostOwnSnapshot.remove(hostId)
            var stateChanged = removedRegions || removedOwn != null
            if (removedOwn != null) {
                for (entry in removedOwn.owns) {
                    val origin = entry.url
                    val stillReferenced = hostOwnState.values.any { state -> state.owns.any { it.url == origin } }
                    if (!stillReferenced) {
                        if (ownRelays.remove(origin) != null) stateChanged = true
                        if (ownTimes.remove(origin) != null) stateChanged = true
                    }
                }
            }
            stateChanged
        }
        if (changed) emitChanged()
    }

    /**
     * Seeds verified active official regions discovered for an offline host so immediate reconnect
     * attempts can dial bare-IP pinned regions before the next welcome arrives.
     * Unknown origins (e.g. discovered before the latest signed list arrives) are retained as
     * pending and promoted once verified, triggering a debounced region-list refresh.
     * Returns true when the host's verified region list changed.
     */
    suspend fun seedHostRegions(hostId: String, origins: List<String>): Boolean {
        if (origins.isEmpty()) return false
        val (changed, hasPendingUnknown) = mutex.withLock {
            val normalized = origins.mapNotNull { Relay.origin(it) }.distinct()
            val existing = hosts[hostId].orEmpty()
            val merged = ArrayList<HostLegRegion>(existing.size + normalized.size)
            val seen = HashSet<String>()
            var unknownFound = false
            val pending = pendingSeededOrigins[hostId]
            for (origin in normalized) {
                val region = knownByOrigin[origin]?.second ?: list?.regionByOrigin(origin)
                if (region != null && region.state == ListedRegion.State.ACTIVE && seen.add(region.origin)) {
                    val prevRtt = existing.firstOrNull { it.region.origin == region.origin }?.hostRtt
                    merged.add(HostLegRegion(region = region, hostRtt = prevRtt))
                    pending?.remove(origin)
                } else if (region == null) {
                    val bucket = pendingSeededOrigins.getOrPut(hostId) { LinkedHashSet() }
                    if (bucket.size < Relay.MAX_REGIONS) {
                        bucket.add(origin)
                    }
                    unknownFound = true
                }
            }
            if (pending != null && pending.isEmpty()) {
                pendingSeededOrigins.remove(hostId)
            }
            for (entry in existing) {
                if (seen.add(entry.region.origin)) {
                    merged.add(entry)
                }
            }
            val updated = if (merged.isEmpty() || merged == existing) {
                false
            } else {
                hosts[hostId] = merged
                bumpHostRegionVersionLocked(hostId)
                true
            }
            updated to unknownFound
        }
        if (changed) emitChanged()
        if (hasPendingUnknown) failed()
        return changed
    }

    /** Updates a host's active own relay(s), groups, policy, and host-side leg RTTs from a `relay.own` message. */
    suspend fun hostOwnRelay(hostId: String, message: RelayOwnMessage) {
        val rawEntries = message.resolvedEntries()
        val hasMultiMetadata = message.groups != null || message.policy != null
        if (rawEntries.isEmpty() && !hasMultiMetadata) {
            val removed = mutex.withLock {
                hostOwnSnapshot.remove(hostId)
                hostOwnState.remove(hostId) != null
            }
            if (removed) emitChanged()
            return
        }
        val (toMeasure, changed) = mutex.withLock {
            val normalizedEntries = ArrayList<RelayOwnEntry>(rawEntries.size)
            for (entry in rawEntries) {
                if (normalizedEntries.size >= Relay.MAX_ENABLED_OWN_RELAYS) break
                val normalizedUrl = Relay.origin(entry.url) ?: entry.url
                if (isOfficialOriginLocked(normalizedUrl)) continue
                if (normalizedEntries.any { it.url == normalizedUrl }) continue
                val cleanEntry = entry.copy(url = normalizedUrl)
                normalizedEntries.add(cleanEntry)
                ownRelays[normalizedUrl] = cleanEntry.toEndpoint()
            }
            val nextState = HostOwnLiveState(
                owns = normalizedEntries,
                groups = message.groups,
                policy = message.policy,
            )
            val before = hostOwnState[hostId]
            hostOwnState[hostId] = nextState
            hostOwnSnapshot[hostId] = nextState
            normalizedEntries.map { it.toEndpoint() } to (before != nextState)
        }
        if (changed) emitChanged()
        if (toMeasure.isNotEmpty()) {
            measureOwn(toMeasure)
        }
    }

    /** Forces immediate measurement of official regions (when active) and registered own relays. */
    suspend fun measureAll() {
        val (isFg, isAct, officialList, ownList) = mutex.withLock {
            data class State(val fg: Boolean, val act: Boolean, val regions: List<ListedRegion>, val own: List<OwnRelayEndpoint>)
            State(foreground, active, list?.regions ?: emptyList(), ownRelays.values.toList())
        }
        if (!isFg) return
        if (isAct && workspace)measureWorkspace(activeGeneration,nodes.value)
        if (isAct && !workspace) {
            readFeatures()
            val shouldReadList = mutex.withLock {
                features?.contains(Relay.REGIONS_FEATURE) ?: (list != null)
            }
            if (shouldReadList) readList()
            val refreshedRegions = mutex.withLock { list?.regions ?: officialList }
            measure(refreshedRegions, all = true)
        }
        if (ownList.isNotEmpty()) {
            measureOwn(ownList, all = true)
        }
    }

    /** 停止后台协程，释放资源。 */
    fun close() {
        tickerJob?.cancel()
        scope.cancel()
    }

    /**
     * 获取当前可用于连接中继的令牌（优先复用本地有效短期中继令牌，主中继不支持时回退账号访问令牌）。
     * 若 [refused] 刚被中继拒绝，则放弃该令牌并重新申请；已有未临期中继令牌时绝不无谓触发账号 OAuth 刷新。
     */
    suspend fun token(refused: String? = null): String? {
        val (reusableRelayToken, refusedWasRelay, isActive, explicitlyUnsupported) = mutex.withLock {
            val current = relay
            val wasCurrentRelay = refused != null && current?.token == refused
            val wasRelay = wasCurrentRelay || (refused != null && refused in recentRelayTokens)
            if (wasCurrentRelay) {
                relay = null
                syncWakeMirrorsLocked()
            }
            val kept = if (active && !wasCurrentRelay && current != null &&
                (current.expiresAtMs - nowMs()) > renewalLead
            ) {
                current.token
            } else {
                null
            }
            val unsupported = features?.let { Relay.RELAY_TOKENS_FEATURE !in it } == true
            TokenCheck(kept, wasRelay, active, unsupported)
        }
        if (reusableRelayToken != null) return reusableRelayToken
        if(workspace)return if(isActive) renewRelayToken()?.token else null

        if (isActive) {
            // Probe GET /v1 in the background so cold-start token exchange does not wait serially on it.
            startReadFeaturesAsync()
            if (!explicitlyUnsupported) {
                val refreshedRelay = renewRelayToken()?.token
                val stillSupported = mutex.withLock {
                    features?.let { Relay.RELAY_TOKENS_FEATURE !in it } != true
                }
                if (refreshedRelay != null && stillSupported) return refreshedRelay
            }
        }

        return accessToken(if (refusedWasRelay) null else refused)
    }

    private data class TokenCheck(
        val reusable: String?,
        val refusedWasRelay: Boolean,
        val active: Boolean,
        val explicitlyUnsupported: Boolean,
    )

    /**
     * Clears stale per-region failure cooldowns and `/v1` probe failure suppression (for example on
     * a real network transition or manual Retry). When [refreshRegions] is true and the service is
     * active, also clears the region-list debounce and triggers an immediate list refresh.
     */
    suspend fun clearTransientCooldowns(refreshRegions: Boolean = false) {
        val (changed, shouldRefresh) = mutex.withLock {
            val hadCooldowns = regionFailures.isNotEmpty() || regionRepeatedCooldownUntil.isNotEmpty()
            regionFailures.clear()
            regionRepeatedCooldownUntil.clear()
            if (features == null || refreshRegions) {
                featuresAtMs = null
            }
            if (refreshRegions) {
                lastReadMs = null
            }
            hadCooldowns to (refreshRegions && active)
        }
        if (changed) emitChanged()
        if (shouldRefresh && workspace){workspaceLatencies.value=emptyMap();measureWorkspace(activeGeneration,nodes.value)}
        else if(shouldRefresh) failed()
    }

    /** Resets transient cooldowns and refreshes regions after a real network switch or recovery. */
    suspend fun onNetworkRecovered() {
        clearTransientCooldowns(refreshRegions = true)
    }

    /**
     * 过滤某主机声明的中继源地址列表：持有中继令牌或主中继不支持 relay-tokens 时全部放行，
     * 否则仅允许向主中继本身发送账号访问令牌。
     */
    suspend fun allowed(origins: List<String>): List<String> = mutex.withLock {
        if (hasRelayTokenLocked()) return@withLock origins
        val feat = features
        if (feat != null && Relay.RELAY_TOKENS_FEATURE !in feat) return@withLock origins
        origins.filter { it == main }
    }

    /** Triggers a 30s-debounced refresh of the signed region list after an unreachable/draining node. */
    suspend fun failed() {
        val shouldTrigger = mutex.withLock {
            if (!active || workspace) return@withLock false
            val reading = readingJob?.takeIf { it.isActive }
            val last = lastReadMs
            if (reading == null && (last == null || nowMs() - last >= timing.retryGapMs)) {
                seedRetry?.cancel()
                seedRetry = null
                return@withLock true
            }
            // Do not lose a new seed that arrived during a failed read or its debounce window.
            if (pendingSeededOrigins.isNotEmpty() && seedRetry?.isActive != true) {
                val generation = activeGeneration
                seedRetry = scope.launch {
                    reading?.join()
                    val wait = mutex.withLock {
                        val elapsed = lastReadMs?.let { (nowMs() - it).coerceAtLeast(0) }
                        if (elapsed == null) 0L else (timing.retryGapMs - elapsed).coerceAtLeast(0)
                    }
                    if (wait > 0) delay(wait)
                    val pending = mutex.withLock {
                        active && generation == activeGeneration && pendingSeededOrigins.isNotEmpty()
                    }
                    if (pending) tick(reporting = false)
                }
            }
            false
        }
        if (shouldTrigger) {
            scope.launch { tick(reporting = false) }
        }
    }

    /**
     * Records an unexpected drop or dial/probe failure on [origin], activating the 90-second
     * single-drop cooldown and (after >= 2 failures within 10 minutes) the 15-minute repeated-failure
     * cooldown. Notifies listeners when an official region enters repeated-failure cooldown or
     * changes [preferMessage].
     */
    suspend fun failed(origin: String) {
        val shouldNotify = mutex.withLock {
            val normalized = normalizedOrigin(origin)
            val now = nowMs()
            val official = isOfficialOriginLocked(normalized)
            val wasRepeated = if (official) isRepeatedFailureCoolingDownLocked(normalized, now) else false
            val preferBefore = if (official) preferMessageLocked(now) else null
            val existingUntil = regionRepeatedCooldownUntil[normalized]
            if (existingUntil != null && now >= existingUntil) {
                regionRepeatedCooldownUntil.remove(normalized)
            }
            val kept = retainedFailuresLocked(normalized, now).toMutableList()
            kept.add(now)
            regionFailures[normalized] = kept
            val inWindow = kept.count { recorded ->
                val age = now - recorded
                age in 0L..PathTimes.FAILURE_WINDOW_MS
            }
            if (inWindow >= 2) {
                val until = now + PathTimes.REPEATED_FAILURE_COOLDOWN_MS
                val prev = regionRepeatedCooldownUntil[normalized]
                regionRepeatedCooldownUntil[normalized] = if (prev != null) maxOf(prev, until) else until
            }
            if (official) {
                val nowRepeated = isRepeatedFailureCoolingDownLocked(normalized, now)
                val preferAfter = preferMessageLocked(now)
                (!wasRepeated && nowRepeated) || preferBefore != preferAfter
            } else {
                false
            }
        }
        if (shouldNotify) emitChanged()
    }

    /** Returns the number of failures recorded for [origin] within the 10-minute failure window. */
    suspend fun recentFailureCount(origin: String): Int = mutex.withLock {
        recentFailureCountLocked(origin, nowMs())
    }

    /** Returns whether [origin] is in 90-second single-drop or 15-minute repeated-failure cooldown. */
    suspend fun isCoolingDown(origin: String): Boolean = mutex.withLock {
        isCoolingDownLocked(origin, nowMs())
    }

    /** Returns whether [origin] is currently in 15-minute repeated-failure cooldown. */
    suspend fun isRepeatedFailureCoolingDown(origin: String): Boolean = mutex.withLock {
        isRepeatedFailureCoolingDownLocked(origin, nowMs())
    }

    /** Returns whether [origin] is currently marked as draining. */
    suspend fun isDrained(origin: String): Boolean = mutex.withLock {
        isDrainedLocked(origin, nowMs())
    }

    /** Returns the server-reported load penalty (ms) for an official region, or 0 for own/unknown relays. */
    suspend fun regionPenalty(origin: String): Int = mutex.withLock {
        regionPenaltyLocked(origin)
    }

    /** Returns verified server-reported load penalties (ms) keyed by normalized official origin. */
    suspend fun regionPenalties(): Map<String, Int> = mutex.withLock {
        val result = LinkedHashMap<String, Int>()
        for ((origin, entry) in knownByOrigin) {
            val penalty = maxOf(0, entry.second.penaltyMs)
            if (penalty > 0) result[origin] = penalty
        }
        for (region in list?.regions.orEmpty()) {
            val normalized = normalizedOrigin(region.origin)
            if (normalized !in result) {
                val penalty = maxOf(0, region.penaltyMs)
                if (penalty > 0) result[normalized] = penalty
            }
        }
        result
    }

    /** Processes a host's `relay.regions` message, verifies its signature, merges regions, and probes new nodes. */
    suspend fun hostRegions(hostId: String, messageJson: JsonElement) {
        val isActive = mutex.withLock { active }
        if (!isActive) return
        val message = RelayRegionsMessage.fromJson(messageJson) ?: return
        val forwardResult = verifyForwarded(message.list)
        val forwarded = forwardResult?.list
        val (resolved, changed) = mutex.withLock {
            val candidateLists = listOfNotNull(forwarded, list).sortedByDescending { it.serial }
            var knownChanged = forwardResult?.stateChanged == true
            val listResolved = ArrayList<HostLegRegion>()
            for (entry in message.regions) {
                val matched = candidateLists.firstNotNullOfOrNull { candidate ->
                    candidate.regionById(entry.id)?.let { candidate.serial to it }
                } ?: continue
                val normalizedOrigin = Relay.origin(matched.second.origin) ?: matched.second.origin
                val region = knownByOrigin[normalizedOrigin]?.second ?: matched.second
                if (region.state != ListedRegion.State.ACTIVE) continue
                listResolved.add(HostLegRegion(region = region, hostRtt = entry.rtt))
                if (rememberKnownRegionLocked(matched.second, matched.first)) knownChanged = true
            }
            if (listResolved.isEmpty() && forwarded == null) {
                return@withLock emptyList<HostLegRegion>() to knownChanged
            }
            val before = hosts[hostId]
            if (listResolved.isNotEmpty()) {
                pendingSeededOrigins.remove(hostId)
            }
            hosts[hostId] = listResolved
            if (before != listResolved) {
                bumpHostRegionVersionLocked(hostId)
            }
            val refsRefreshed = refreshHostRegionRefsLocked()
            syncWakeMirrorsLocked()
            listResolved to (before != listResolved || knownChanged || refsRefreshed)
        }
        if (changed) emitChanged()
        if (resolved.isNotEmpty()) {
            measure(resolved.map { it.region })
        }
    }

    /**
     * Returns the host's regions ordered best-first: healthy (non-draining & non-cooling-down) first,
     * cooling-down next, draining last, sorted by composite stability score within each tier;
     * returns null without a relay token or before the host reports regions.
     */
    suspend fun ranked(hostId: String): List<ListedRegion>? = mutex.withLock {
        if (!hasRelayTokenLocked()) return@withLock null
        val hostList = hosts[hostId] ?: return@withLock null
        val now = nowMs()
        val ordered = RelayRegions.rank(
            regions = withLatestPenaltyLocked(hostList),
            deviceRtt = { times[it.origin]?.rtt },
            failures = { recentFailureCountLocked(it.origin, now) },
        )
        val healthy = ArrayList<ListedRegion>(ordered.size)
        val coolingDown = ArrayList<ListedRegion>()
        val drained = ArrayList<ListedRegion>()
        for (region in ordered) {
            when {
                isDrainedLocked(region.origin, now) -> drained.add(region)
                isCoolingDownLocked(region.origin, now) -> coolingDown.add(region)
                else -> healthy.add(region)
            }
        }
        healthy + coolingDown + drained
    }

    private fun sortedActiveVerifiedRegionsLocked(
        excluding: String?,
        excludeMain: Boolean,
        permitted: (String) -> Boolean,
    ): List<ListedRegion> {
        val now = nowMs()
        val normalizedMain = normalizedOrigin(main)
        val normalizedExcl = excluding?.let { normalizedOrigin(it) }
        val pool = ArrayList<ListedRegion>()
        val seen = HashSet<String>()
        fun consider(candidate: ListedRegion) {
            val norm = normalizedOrigin(candidate.origin)
            val latest = knownByOrigin[norm]?.second ?: candidate
            if (latest.state != ListedRegion.State.ACTIVE) return
            if (excludeMain && norm == normalizedMain) return
            if (normalizedExcl != null && norm == normalizedExcl) return
            if (!permitted(latest.origin)) return
            if (seen.add(norm)) {
                pool.add(latest)
            }
        }
        list?.regions?.forEach(::consider)
        for ((_, entry) in knownByOrigin) {
            consider(entry.second)
        }
        data class Entry(
            val region: ListedRegion,
            val tier: Int,
            val score: Double?,
            val unknownPenalty: Double,
            val order: Int,
        )
        return pool.mapIndexed { order, region ->
            val penalty = maxOf(0, region.penaltyMs).toDouble()
            val failPenalty = PathTimes.failurePenalty(recentFailureCountLocked(region.origin, now))
            val score = times[region.origin]?.rtt?.let {
                PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty
            }
            val tier = when {
                isDrainedLocked(region.origin, now) -> 2
                isCoolingDownLocked(region.origin, now) -> 1
                else -> 0
            }
            Entry(region, tier, score, penalty + failPenalty, order)
        }.sortedWith { a, b ->
            when {
                a.tier != b.tier -> a.tier.compareTo(b.tier)
                a.score != null && b.score != null && a.score != b.score -> a.score.compareTo(b.score)
                a.score == null && b.score != null -> 1
                a.score != null && b.score == null -> -1
                a.unknownPenalty != b.unknownPenalty -> a.unknownPenalty.compareTo(b.unknownPenalty)
                else -> a.order.compareTo(b.order)
            }
        }.map { it.region }
    }

    /**
     * Returns up to [limit] best active verified official regions ordered by tier (healthy first,
     * cooling-down next, draining last) and composite stability score (including bare-IP SPKI-pinned
     * nodes), or empty when no relay token is held.
     */
    suspend fun fastestActiveRegions(
        limit: Int = PAIRING_FASTEST_REGIONS,
        excluding: String? = null,
        permitted: (String) -> Boolean = { true },
    ): List<ListedRegion> = mutex.withLock {
        if (!hasRelayTokenLocked() || limit <= 0) return@withLock emptyList()
        sortedActiveVerifiedRegionsLocked(
            excluding = excluding,
            excludeMain = false,
            permitted = permitted,
        ).take(limit)
    }

    /**
     * Cold-start active region fallback mirroring Desktop `coldStartActiveRegions`: when a host
     * has no in-memory ranked region list yet, includes up to [Relay.MAX_REGIONS] permitted
     * `official` nodes and up to [PAIRING_FASTEST_REGIONS] fastest permitted `community` nodes
     * (including verified bare-IP SPKI-pinned regions from both local and forwarded signed lists).
     */
    private suspend fun coldStartActiveRegions(
        excluding: String?,
        permitted: (String) -> Boolean,
    ): List<ListedRegion> = mutex.withLock {
        if (!hasRelayTokenLocked()) return@withLock emptyList()
        val sorted = sortedActiveVerifiedRegionsLocked(
            excluding = excluding,
            excludeMain = true,
            permitted = permitted,
        )
        val out = ArrayList<ListedRegion>(Relay.MAX_REGIONS + PAIRING_FASTEST_REGIONS)
        var officialCount = 0
        var communityCount = 0
        for (region in sorted) {
            when (cloudRelayTier(region.origin)) {
                CloudRelayTier.OFFICIAL -> {
                    if (officialCount < Relay.MAX_REGIONS) {
                        out.add(region)
                        officialCount += 1
                    }
                }
                CloudRelayTier.COMMUNITY -> {
                    if (communityCount < PAIRING_FASTEST_REGIONS) {
                        out.add(region)
                        communityCount += 1
                    }
                }
                CloudRelayTier.MAIN -> Unit
            }
        }
        out
    }

    /**
     * Returns combined endpoints to try for `hostId` in effective routing order, blending official
     * relays, community pool relays, and 0..5 owner-hosted relays under host policy + per-host
     * [routePreference], global preference (when healthy), composite stability score, failure
     * cooldowns, and drain status.
     */
    suspend fun rankedEndpoints(
        hostId: String,
        hostRelay: HostRelay,
        includeOfficial: Boolean,
        excluding: String? = null,
        routePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
        includeFastestRegions: Boolean = false,
        lastRelay: String? = null,
    ): List<RelayEndpoint> {
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val live = hostOwnSnapshot[hostId]
        val activeGroups = live?.groups ?: hostRelay.groups
        val ownList = resolvedOwnEndpointsSync(hostId, hostRelay, isOfficial)
        val hasCloudConfigured = if (activeGroups != null) {
            activeGroups.isNotEmpty()
        } else {
            !hostRelay.isOwn(main, isOfficial)
        }
        val (tokenGroups, hasRelayToken) = mutex.withLock {
            relay?.relayGroups to hasRelayTokenLocked()
        }

        fun cloudGroupPermitted(origin: String): Boolean {
            val tier = cloudRelayTier(origin)
            if (activeGroups != null) {
                val allowedByHost = when (tier) {
                    CloudRelayTier.OFFICIAL -> RelayGroup.OFFICIAL in activeGroups
                    CloudRelayTier.COMMUNITY, CloudRelayTier.MAIN -> RelayGroup.COMMUNITY in activeGroups
                }
                if (!allowedByHost) return false
            }
            if (tokenGroups != null && tier == CloudRelayTier.OFFICIAL && RelayGroup.OFFICIAL !in tokenGroups) {
                return false
            }
            return true
        }

        val official = if (includeOfficial && hasCloudConfigured) {
            val rankedOfficial = (ranked(hostId) ?: emptyList())
                .filter { it.origin != excluding && cloudGroupPermitted(it.origin) }
            val result = rankedOfficial.map { it.endpoint }.toMutableList()
            val normalizedExcl = excluding?.let { Relay.origin(it) ?: it }
            val normalizedLast = lastRelay?.let { Relay.origin(it) ?: it }

            // Preserve persisted lastRelay (including verified bare-IP pinned regions) and place it
            // ahead of unmeasured cold-start peers when the host has no in-memory ranked list yet.
            if (normalizedLast != null &&
                normalizedLast != normalizedExcl &&
                isOfficial(normalizedLast) &&
                cloudGroupPermitted(normalizedLast)
            ) {
                val allowedLast = allowed(listOf(normalizedLast))
                if (normalizedLast in allowedLast && result.none { it.origin == normalizedLast }) {
                    val lastMeta = regionMeta(normalizedLast)
                    val usable = if (Relay.isTrusted(normalizedLast, main)) {
                        lastMeta == null || lastMeta.state == ListedRegion.State.ACTIVE
                    } else {
                        hasRelayToken &&
                            lastMeta != null &&
                            lastMeta.state == ListedRegion.State.ACTIVE &&
                            lastMeta.pin != null
                    }
                    if (usable) {
                        val tier = cloudRelayTier(normalizedLast)
                        val ep = lastMeta?.endpoint ?: RelayEndpoint(
                            origin = normalizedLast,
                            pin = pinForOrigin(normalizedLast),
                            penaltyMs = regionPenalty(normalizedLast),
                            group = when (tier) {
                                CloudRelayTier.OFFICIAL -> RelayGroup.OFFICIAL
                                CloudRelayTier.COMMUNITY -> RelayGroup.COMMUNITY
                                CloudRelayTier.MAIN -> null
                            },
                        )
                        if (rankedOfficial.isEmpty()) {
                            result.add(0, ep)
                        } else {
                            result.add(ep)
                        }
                    }
                }
            }

            // Retain verified bare-IP SPKI-pinned official URLs advertised in hostRelay.urls
            // (which Relay.relays() drops because they are not trusted main-domain subdomains).
            if (hasRelayToken) {
                for (rawUrl in hostRelay.officialUrls(main, isOfficial)) {
                    val norm = Relay.origin(rawUrl) ?: rawUrl
                    if (norm == normalizedExcl || !cloudGroupPermitted(norm)) continue
                    if (Relay.isTrusted(norm, main)) continue
                    if (result.any { it.origin == norm }) continue
                    val meta = regionMeta(norm)
                    if (meta != null && meta.state == ListedRegion.State.ACTIVE && meta.pin != null) {
                        result.add(meta.endpoint)
                    }
                }
            }

            // Cold-start & pairing fallback: when no host-reported ranked list is in memory yet
            // (including cold start for already-paired hosts), fill permitted active verified regions.
            if (hasRelayToken && (rankedOfficial.isEmpty() || includeFastestRegions)) {
                val extraRegions = if (rankedOfficial.isEmpty()) {
                    coldStartActiveRegions(
                        excluding = excluding,
                        permitted = ::cloudGroupPermitted,
                    )
                } else {
                    fastestActiveRegions(
                        limit = PAIRING_FASTEST_REGIONS,
                        excluding = excluding,
                        permitted = ::cloudGroupPermitted,
                    )
                }
                for (region in extraRegions) {
                    if (cloudGroupPermitted(region.origin) && result.none { it.origin == region.origin }) {
                        result.add(region.endpoint)
                    }
                }
            }

            val named = Relay.relays(hostRelay, main, normalizedLast)
                .filter { it != normalizedExcl && cloudGroupPermitted(it) }
            for (origin in allowed(named)) {
                if (result.none { it.origin == origin }) {
                    val tier = cloudRelayTier(origin)
                    result.add(
                        RelayEndpoint(
                            origin = origin,
                            pin = pinForOrigin(origin),
                            penaltyMs = regionPenalty(origin),
                            group = when (tier) {
                                CloudRelayTier.OFFICIAL -> RelayGroup.OFFICIAL
                                CloudRelayTier.COMMUNITY -> RelayGroup.COMMUNITY
                                CloudRelayTier.MAIN -> null
                            },
                        ),
                    )
                }
            }
            result
        } else {
            emptyList()
        }

        val ownEndpoints = ownList
            .filter { it.url != excluding }
            .map { RelayEndpoint(origin = it.url, pin = it.pin, sendsToken = false) }

        val candidates = ArrayList<RelayEndpoint>(official.size + ownEndpoints.size)
        candidates.addAll(official)
        for (ownEp in ownEndpoints) {
            if (candidates.none { it.origin == ownEp.origin }) {
                candidates.add(ownEp)
            }
        }
        if (candidates.isEmpty()) return emptyList()

        val effective = resolveEffectivePolicy(hostId, hostRelay, routePreference)
        return orderEndpointsLocked(
            hostId = hostId,
            candidates = candidates,
            effective = effective,
        )
    }

    /**
     * Builds ordered relay endpoints for an independent Data Lane honoring [policy]
     * (`NO_COMMUNITY` for Remote Desktop allows own + paid official relays ONLY and strictly
     * excludes community-relay & main-relay; `NO_OFFICIAL` allows own relays ONLY).
     */
    suspend fun rankedDataLaneEndpoints(
        hostId: String,
        hostRelay: HostRelay,
        includeOfficial: Boolean,
        policy: DataLaneRelayPolicy,
        routePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
    ): DataLaneRelaySelection {
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val live = hostOwnSnapshot[hostId]
        val activeGroups = live?.groups ?: hostRelay.groups
        val ownList = resolvedOwnEndpointsSync(hostId, hostRelay, isOfficial)
        val hasCloudConfigured = if (activeGroups != null) {
            activeGroups.isNotEmpty()
        } else {
            !hostRelay.isOwn(main, isOfficial)
        }
        val allowOfficialGroup = policy != DataLaneRelayPolicy.NO_OFFICIAL
        val allowCommunityGroup = policy == DataLaneRelayPolicy.ANY || policy == DataLaneRelayPolicy.NO_MAIN
        val allowMainRelay = policy == DataLaneRelayPolicy.ANY
        val tokenGroups = mutex.withLock { relay?.relayGroups }

        var excludedBlockedRelay = false
        val cloudCandidates = ArrayList<RelayEndpoint>()
        val seenCloud = HashSet<String>()

        if (hasCloudConfigured && !allowOfficialGroup) {
            excludedBlockedRelay = true
        } else if (includeOfficial && hasCloudConfigured) {
            fun considerCloud(origin: String, pin: String?, penaltyMs: Int) {
                val norm = Relay.origin(origin) ?: origin
                if (norm in seenCloud) return
                val tier = cloudRelayTier(norm)
                if (activeGroups != null) {
                    val hostAllows = when (tier) {
                        CloudRelayTier.OFFICIAL -> RelayGroup.OFFICIAL in activeGroups
                        CloudRelayTier.COMMUNITY, CloudRelayTier.MAIN -> RelayGroup.COMMUNITY in activeGroups
                    }
                    if (!hostAllows) return
                }
                if (tokenGroups != null && tier == CloudRelayTier.OFFICIAL && RelayGroup.OFFICIAL !in tokenGroups) {
                    return
                }
                when (tier) {
                    CloudRelayTier.MAIN -> {
                        if (!allowMainRelay) {
                            if (policy == DataLaneRelayPolicy.NO_COMMUNITY || policy == DataLaneRelayPolicy.NO_OFFICIAL) {
                                excludedBlockedRelay = true
                            }
                            return
                        }
                    }
                    CloudRelayTier.COMMUNITY -> {
                        if (!allowCommunityGroup) {
                            excludedBlockedRelay = true
                            return
                        }
                    }
                    CloudRelayTier.OFFICIAL -> {
                        if (!allowOfficialGroup) {
                            excludedBlockedRelay = true
                            return
                        }
                    }
                }
                seenCloud.add(norm)
                cloudCandidates.add(
                    RelayEndpoint(
                        origin = norm,
                        pin = pin,
                        sendsToken = true,
                        penaltyMs = penaltyMs,
                        group = when (tier) {
                            CloudRelayTier.OFFICIAL -> RelayGroup.OFFICIAL
                            CloudRelayTier.COMMUNITY -> RelayGroup.COMMUNITY
                            CloudRelayTier.MAIN -> null
                        },
                    ),
                )
            }

            val hasRelayToken = mutex.withLock { hasRelayTokenLocked() }
            val rankedOfficial = ranked(hostId) ?: emptyList()
            for (r in rankedOfficial.filter { it.bulk }) {
                considerCloud(r.origin, r.pin, r.penaltyMs)
            }
            for (r in rankedOfficial.filter { !it.bulk }) {
                considerCloud(r.origin, r.pin, r.penaltyMs)
            }
            if (hasRelayToken) {
                for (rawUrl in hostRelay.officialUrls(main, isOfficial)) {
                    val norm = Relay.origin(rawUrl) ?: rawUrl
                    if (Relay.isTrusted(norm, main)) continue
                    val meta = regionMeta(norm)
                    if (meta != null && meta.state == ListedRegion.State.ACTIVE && meta.pin != null) {
                        considerCloud(meta.origin, meta.pin, meta.penaltyMs)
                    }
                }
                if (rankedOfficial.isEmpty()) {
                    val coldStart = coldStartActiveRegions(excluding = null, permitted = { true })
                    for (r in coldStart.filter { it.bulk }) {
                        considerCloud(r.origin, r.pin, r.penaltyMs)
                    }
                    for (r in coldStart.filter { !it.bulk }) {
                        considerCloud(r.origin, r.pin, r.penaltyMs)
                    }
                }
            }
            val named = Relay.relays(hostRelay, main, null)
            for (origin in allowed(named)) {
                considerCloud(origin, pinForOrigin(origin), regionPenalty(origin))
            }
        }

        val ownCandidates = ownList.map { own ->
            RelayEndpoint(origin = own.url, pin = own.pin, sendsToken = false)
        }
        val combined = ArrayList<RelayEndpoint>(cloudCandidates.size + ownCandidates.size)
        combined.addAll(cloudCandidates)
        for (ownEp in ownCandidates) {
            if (combined.none { it.origin == ownEp.origin }) combined.add(ownEp)
        }
        val effective = resolveEffectivePolicy(hostId, hostRelay, routePreference)
        val ordered = if (combined.isEmpty()) {
            emptyList()
        } else {
            orderEndpointsLocked(hostId = hostId, candidates = combined, effective = effective)
        }
        return DataLaneRelaySelection(
            endpoints = ordered,
            mode = effective.mode,
            excludedBlockedRelay = excludedBlockedRelay,
        )
    }

    /**
     * Lightweight, non-network check for whether cloud relays may be permitted for a Data Lane
     * under [policy] once a relay token is fetched or refreshed.
     */
    suspend fun mayHaveCloudDataLaneRelays(
        hostId: String,
        hostRelay: HostRelay,
        includeOfficial: Boolean,
        policy: DataLaneRelayPolicy,
    ): Boolean {
        if (!includeOfficial || policy == DataLaneRelayPolicy.NO_OFFICIAL) return false
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val live = hostOwnSnapshot[hostId]
        val activeGroups = live?.groups ?: hostRelay.groups
        val hasCloudConfigured = if (activeGroups != null) {
            activeGroups.isNotEmpty()
        } else {
            !hostRelay.isOwn(main, isOfficial)
        }
        if (!hasCloudConfigured) return false
        if (policy == DataLaneRelayPolicy.NO_COMMUNITY &&
            activeGroups != null &&
            RelayGroup.OFFICIAL !in activeGroups
        ) {
            return false
        }
        val (hasFreshToken, tokenGroups) = mutex.withLock {
            val current = relay
            val fresh = current != null && (current.expiresAtMs - nowMs()) > timing.renewMs
            fresh to current?.relayGroups
        }
        if (hasFreshToken &&
            policy == DataLaneRelayPolicy.NO_COMMUNITY &&
            tokenGroups != null &&
            RelayGroup.OFFICIAL !in tokenGroups
        ) {
            return false
        }
        return true
    }

    /**
     * Lightweight, non-network check for whether [hostId] has any self-hosted or potentially
     * permitted cloud relays under [policy]. Used before Stage 1 direct dialing so direct probe
     * timeout capping does not block on a cloud token exchange.
     */
    suspend fun hasPotentialDataLaneRelays(
        hostId: String,
        hostRelay: HostRelay,
        includeOfficial: Boolean,
        policy: DataLaneRelayPolicy,
        routePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
    ): Boolean {
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        if (resolvedOwnEndpointsSync(hostId, hostRelay, isOfficial).isNotEmpty()) {
            return true
        }
        if (!mayHaveCloudDataLaneRelays(hostId, hostRelay, includeOfficial, policy)) {
            return false
        }
        val hasValidToken = mutex.withLock { hasRelayTokenLocked() }
        if (!hasValidToken) {
            return true
        }
        return rankedDataLaneEndpoints(
            hostId = hostId,
            hostRelay = hostRelay,
            includeOfficial = includeOfficial,
            policy = policy,
            routePreference = routePreference,
        ).endpoints.isNotEmpty()
    }

    private suspend fun orderEndpointsLocked(
        hostId: String,
        candidates: List<RelayEndpoint>,
        effective: EffectiveRelayPolicy,
    ): List<RelayEndpoint> = mutex.withLock {
        val now = nowMs()
        val normalizedMain = Relay.origin(main) ?: main
        val liveOwns = hostOwnState[hostId]?.owns.orEmpty()

        fun healthTier(ep: RelayEndpoint): Int = when {
            isDrainedLocked(ep.origin, now) -> 2
            isCoolingDownLocked(ep.origin, now) -> 1
            else -> 0
        }

        fun scores(ep: RelayEndpoint): Triple<Double?, Double?, Double> {
            val penalty = if (ep.sendsToken) {
                maxOf(0, verifiedRegionLocked(ep.origin)?.penaltyMs ?: ep.penaltyMs).toDouble()
            } else {
                0.0
            }
            val failPenalty = PathTimes.failurePenalty(recentFailureCountLocked(ep.origin, now))
            val device: Int?
            val full: Int?
            if (!ep.sendsToken) {
                device = ownTimes[ep.origin]?.rtt
                val pushed = liveOwns.firstOrNull { it.url == ep.origin }?.rtt
                full = if (device != null && pushed != null) device + pushed else null
            } else {
                device = times[ep.origin]?.rtt
                val hostLeg = hosts[hostId]?.firstOrNull { it.region.origin == ep.origin }?.hostRtt
                full = if (device != null && hostLeg != null) device + hostLeg else null
            }
            val fullScore = full?.let { PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty }
            val deviceScore = device?.let { PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty }
            return Triple(fullScore, deviceScore, penalty + failPenalty)
        }

        fun compareHealthAndScore(lhsIdx: Int, lhs: RelayEndpoint, rhsIdx: Int, rhs: RelayEndpoint): Int {
            val lt = healthTier(lhs)
            val rt = healthTier(rhs)
            if (lt != rt) return lt.compareTo(rt)
            val (laFull, laDev, laUnknown) = scores(lhs)
            val (rbFull, rbDev, rbUnknown) = scores(rhs)
            return when {
                laFull != null && rbFull != null && laFull != rbFull -> laFull.compareTo(rbFull)
                laFull == null && rbFull != null -> 1
                laFull != null && rbFull == null -> -1
                laDev != null && rbDev != null && laDev != rbDev -> laDev.compareTo(rbDev)
                laDev == null && rbDev != null -> 1
                laDev != null && rbDev == null -> -1
                laUnknown != rbUnknown -> laUnknown.compareTo(rbUnknown)
                else -> lhsIdx.compareTo(rhsIdx)
            }
        }

        if (effective.mode == RelayRoutingMode.PRIORITY) {
            val pref = preference
            val preferredOfficialOrigin = if (pref is RelayPreference.Official) {
                officialOriginLocked(pref.id)?.let { Relay.origin(it) ?: it }
            } else {
                null
            }
            return@withLock candidates.withIndex().map { (idx, ep) ->
                val isOwn = !ep.sendsToken
                val hTier = healthTier(ep)
                val slotTier = slotTierIndex(ep.origin, isOwn = isOwn, order = effective.order)
                val isMain = !isOwn && (Relay.origin(ep.origin) ?: ep.origin) == normalizedMain
                Triple(idx, ep.copy(tier = slotTier, coolingDown = hTier > 0), Pair(hTier, isMain))
            }.sortedWith { a, b ->
                val aHealth = a.third.first
                val bHealth = b.third.first
                if (aHealth != bHealth) return@sortedWith aHealth.compareTo(bHealth)
                val aSlot = a.second.tier ?: Int.MAX_VALUE
                val bSlot = b.second.tier ?: Int.MAX_VALUE
                if (aSlot != bSlot) return@sortedWith aSlot.compareTo(bSlot)
                if (preferredOfficialOrigin != null && a.second.sendsToken && b.second.sendsToken) {
                    val aMatch = (Relay.origin(a.second.origin) ?: a.second.origin) == preferredOfficialOrigin
                    val bMatch = (Relay.origin(b.second.origin) ?: b.second.origin) == preferredOfficialOrigin
                    if (aMatch != bMatch) return@sortedWith if (aMatch) -1 else 1
                }
                val aMain = a.third.second
                val bMain = b.third.second
                if (a.second.sendsToken && b.second.sendsToken && aMain != bMain) {
                    return@sortedWith if (aMain) 1 else -1
                }
                compareHealthAndScore(a.first, a.second, b.first, b.second)
            }.map { it.second }
        }

        val orderedAuto = candidates.withIndex().sortedWith { lhs, rhs ->
            compareHealthAndScore(lhs.index, lhs.value, rhs.index, rhs.value)
        }.map { (_, ep) ->
            ep.copy(tier = null, coolingDown = healthTier(ep) > 0)
        }

        when (val pref = preference) {
            RelayPreference.Automatic -> orderedAuto
            is RelayPreference.Own -> {
                val idx = orderedAuto.indexOfFirst { !it.sendsToken && it.origin == pref.origin && !it.coolingDown }
                if (idx > 0) {
                    val copy = orderedAuto.toMutableList()
                    val chosen = copy.removeAt(idx)
                    copy.add(0, chosen)
                    copy
                } else {
                    orderedAuto
                }
            }
            is RelayPreference.Official -> {
                val targetOrigin = officialOriginLocked(pref.id)
                val idx = if (targetOrigin != null) {
                    orderedAuto.indexOfFirst { it.sendsToken && it.origin == targetOrigin && !it.coolingDown }
                } else {
                    orderedAuto.indexOfFirst { it.sendsToken && Relay.region(it.origin, main) == pref.id && !it.coolingDown }
                }
                if (idx > 0) {
                    val copy = orderedAuto.toMutableList()
                    val chosen = copy.removeAt(idx)
                    copy.add(0, chosen)
                    copy
                } else {
                    orderedAuto
                }
            }
        }
    }

    /**
     * Resolves the preferred relay origin scoped to a specific host, returning null whenever
     * the global or per-host preference does not match a healthy available route on that host,
     * or when following a host's explicit priority policy (which uses tiered priority failover
     * and 60s failback instead of hard-locking a single global URL).
     */
    suspend fun preferredOrigin(
        hostId: String,
        hostRelay: HostRelay?,
        includeOfficial: Boolean,
        routePreference: HostRelayPreference = HostRelayPreference.FOLLOW,
    ): String? {
        if (hostRelay == null) return null
        val effective = resolveEffectivePolicy(hostId, hostRelay, routePreference)
        if (routePreference == HostRelayPreference.FOLLOW &&
            effective.hasHostPolicy &&
            effective.mode == RelayRoutingMode.PRIORITY
        ) {
            return null
        }
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val ownOrigins = resolvedOwnEndpointsSync(hostId, hostRelay, isOfficial).map { Relay.origin(it.url) ?: it.url }
        val primaryOwn = ownOrigins.firstOrNull()
        if (routePreference is HostRelayPreference.PreferOwn) {
            val target = Relay.origin(routePreference.origin) ?: routePreference.origin
            if (target !in ownOrigins) return null
            return mutex.withLock {
                val now = nowMs()
                if (isDrainedLocked(target, now) || isCoolingDownLocked(target, now)) null else target
            }
        }
        if (routePreference == HostRelayPreference.OWN) {
            if (primaryOwn == null) return null
            return mutex.withLock {
                val now = nowMs()
                if (isDrainedLocked(primaryOwn, now) || isCoolingDownLocked(primaryOwn, now)) null else primaryOwn
            }
        }
        val officialAvailable = includeOfficial && hostRelay.hasCloudRelays(main, isOfficial)
        val officialOrigins: List<String> = if (officialAvailable) {
            val rankedOrigins = (ranked(hostId) ?: emptyList()).map { Relay.origin(it.origin) ?: it.origin }
            val namedOrigins = allowed(Relay.relays(hostRelay, main, null)).map { Relay.origin(it) ?: it }
            (rankedOrigins + namedOrigins).distinct()
        } else {
            emptyList()
        }

        if (routePreference == HostRelayPreference.PREFER_OFFICIAL) {
            val matching = officialOrigins.filter { cloudRelayTier(it) == CloudRelayTier.OFFICIAL }
            return mutex.withLock {
                val now = nowMs()
                matching.firstOrNull { !isDrainedLocked(it, now) && !isCoolingDownLocked(it, now) }
            }
        }
        if (routePreference == HostRelayPreference.PREFER_COMMUNITY) {
            val matching = officialOrigins.filter {
                val t = cloudRelayTier(it)
                t == CloudRelayTier.COMMUNITY || t == CloudRelayTier.MAIN
            }
            return mutex.withLock {
                val now = nowMs()
                matching.firstOrNull { !isDrainedLocked(it, now) && !isCoolingDownLocked(it, now) }
            }
        }

        return mutex.withLock {
            val now = nowMs()
            val resolved: String? = when (val pref = preference) {
                RelayPreference.Automatic -> null
                is RelayPreference.Own -> {
                    if (routePreference == HostRelayPreference.OFFICIAL && officialAvailable) {
                        null
                    } else {
                        val target = Relay.origin(pref.origin) ?: pref.origin
                        if (target in ownOrigins) target else null
                    }
                }
                is RelayPreference.Official -> {
                    if (!officialAvailable || officialOrigins.isEmpty()) {
                        null
                    } else {
                        val targetOrigin = officialOriginLocked(pref.id)?.let { Relay.origin(it) ?: it }
                        if (targetOrigin != null) {
                            officialOrigins.firstOrNull { it == targetOrigin }
                        } else {
                            officialOrigins.firstOrNull { Relay.region(it, main) == pref.id }
                        }
                    }
                }
            }
            if (resolved == null || isDrainedLocked(resolved, now) || isCoolingDownLocked(resolved, now)) {
                null
            } else {
                resolved
            }
        }
    }

    private fun officialOriginLocked(id: String): String? {
        if (id == "main") return main
        return list?.regionById(id)?.origin
            ?: knownByOrigin.values
                .filter { it.second.id == id }
                .maxByOrNull { it.first }
                ?.second
                ?.origin
    }

    /** Whether a connected `HostReach` satisfies the user's explicit node preference. */
    suspend fun matchesPreference(reach: HostReach, hostRelay: HostRelay?): Boolean = mutex.withLock {
        val relayReach = reach as? HostReach.Relay ?: return@withLock false
        val normalizedReach = Relay.origin(relayReach.origin) ?: relayReach.origin
        val normalizedMain = Relay.origin(main) ?: main
        val ownUrl = hostRelay?.ownEndpoint(main) { isOfficialOriginLocked(it) }?.url
            ?.let { Relay.origin(it) ?: it }
        val isOwn = relayReach.own ?: when {
            isOfficialOriginLocked(normalizedReach) -> false
            ownUrl != null -> ownUrl == normalizedReach
            !relayReach.region.isNullOrEmpty() -> false
            else -> Relay.isOwn(normalizedReach, main)
        }
        when (val pref = preference) {
            RelayPreference.Automatic -> false
            is RelayPreference.Own -> {
                val prefOrigin = Relay.origin(pref.origin) ?: pref.origin
                isOwn && normalizedReach == prefOrigin && ownUrl == prefOrigin
            }
            is RelayPreference.Official -> {
                if (isOwn) return@withLock false
                if (pref.id == "main") return@withLock normalizedReach == normalizedMain
                knownByOrigin[normalizedReach]?.second?.id == pref.id ||
                    (list?.regionById(pref.id)?.origin?.let { Relay.origin(it) ?: it } == normalizedReach) ||
                    Relay.region(normalizedReach, main) == pref.id
            }
        }
    }

    /**
     * Generates `relay.prefer` with the best healthy regional nodes by `effectiveRtt(deviceRtt) + penaltyMs`,
     * excluding regions in 15-minute repeated-failure cooldown (falling back if all active regions are
     * cooling down) and prioritizing the user's selected official region when healthy.
     * Never spends one of the regional slots on "main", which hosts already connect to directly.
     */
    suspend fun preferMessage(): JsonObject? = mutex.withLock {
        preferMessageLocked(nowMs())
    }

    private fun preferMessageLocked(now: Long): JsonObject? {
        if (!hasRelayTokenLocked()) return null
        val currentList = list ?: return null
        val signed = saved.signed ?: return null
        // Wait for the refreshed list when a peer already advanced the serial floor past our cached copy.
        if (currentList.serial < saved.serial) return null
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val regionalOnly = currentList.copy(
            regions = currentList.regions.filter { r ->
                r.id != "main" && (RelayRegions.normalizeOrigin(r.origin) ?: r.origin) != normalizedMain
            },
        )
        var selected = RelayRegions.fastest(
            list = regionalOnly,
            deviceRtt = { times[it.origin]?.rtt },
            isCoolingDown = { isRepeatedFailureCoolingDownLocked(it.origin, now) },
        )
        val pref = preference
        if (pref is RelayPreference.Official && pref.id != "main") {
            val target = regionalOnly.regionById(pref.id)
            if (target != null &&
                target.state == ListedRegion.State.ACTIVE &&
                !isRepeatedFailureCoolingDownLocked(target.origin, now)
            ) {
                selected = (listOf(target.id) + selected.filter { it != target.id }).take(RelayRegions.PREFERRED)
            }
        }
        return if (selected.isEmpty()) null else RelayRegions.preferMessage(selected, signed)
    }

    /** Records an official relay dial outcome (including bare-IP pinned regions) into daily stats, cooldowns, and stale-list refresh. */
    suspend fun dialed(origin: String, attempt: RelayAttempt, official: Boolean? = null) {
        val normalized = Relay.origin(origin) ?: origin
        val isOfficial = official ?: mutex.withLock {
            isOfficialOriginLocked(normalized)
        }
        if (!isOfficial) return
        when (attempt) {
            RelayAttempt.ANSWERED -> return
            RelayAttempt.JOINED -> countStat(normalized) { stats, id, now -> stats.connected(id, ok = true, atMs = now, zone = zone) }
            RelayAttempt.UNREACHABLE -> {
                countStat(normalized) { stats, id, now -> stats.connected(id, ok = false, atMs = now, zone = zone) }
                failed(normalized)
                failed()
            }
        }
    }

    /** Marks a relay origin as draining for 2 minutes; refreshes the official list only for official origins. */
    suspend fun drained(origin: String) {
        val normalized = Relay.origin(origin) ?: origin
        val isOfficial = mutex.withLock {
            drainedUntilMs[normalized] = nowMs() + timing.drainedMs
            isOfficialOriginLocked(normalized)
        }
        if (isOfficial) {
            failed()
        }
    }

    /** Looks up a human-readable region name by relay origin; returns null for the main relay or unknown origins. */
    suspend fun name(origin: String): String? = mutex.withLock {
        if(workspace) return@withLock nodes.value.find{it.url==origin}?.name
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val normalizedOrigin = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
        if (normalizedOrigin == normalizedMain) null else knownByOrigin[normalizedOrigin]?.second?.name
    }

    /** Returns a UI snapshot of official regions, known forwarded regions, own relays, latencies, and preference. */
    suspend fun snapshot(): Snapshot = mutex.withLock {
        val activeRegions = (list?.regions ?: emptyList()).mapNotNull { r ->
            val norm = Relay.origin(r.origin) ?: r.origin
            val latest = knownByOrigin[norm]?.second ?: r
            latest.takeIf { it.state == ListedRegion.State.ACTIVE }
        }
        val rtts = LinkedHashMap<String, Int>()
        for ((origin, sample) in times) {
            if (sample.rtt != null) rtts[origin] = sample.rtt
        }
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val ownRtts = LinkedHashMap<String, Int>()
        for ((origin, sample) in ownTimes) {
            if (sample.rtt != null) ownRtts[origin] = sample.rtt
        }
        val namesMap = LinkedHashMap<String, String>()
        val localizedNamesMap = LinkedHashMap<String, Map<String, String>>()
        val knownRegionsList = ArrayList<ListedRegion>(knownByOrigin.size)
        for ((origin, entry) in knownByOrigin) {
            val region = entry.second
            knownRegionsList.add(region)
            val normalizedOrigin = RelayRegions.normalizeOrigin(origin) ?: origin
            if (normalizedOrigin != normalizedMain) {
                namesMap[origin] = region.name
                if (region.names.isNotEmpty()) localizedNamesMap[origin] = region.names
            }
        }
        Snapshot(
            workspaceLabels=nodes.value.associate{it.url to it.name},
            regions = activeRegions,
            roundTrips = rtts,
            ownRoundTrips = ownRtts,
            names = namesMap,
            localizedNames = localizedNamesMap,
            serial = list?.serial,
            knownRegions = knownRegionsList,
            preference = preference,
        )
    }

    private fun hasRelayTokenLocked(): Boolean {
        val current = relay ?: return false
        return current.expiresAtMs > nowMs()
    }

    private fun rescheduleLocked() {
        tickerJob?.cancel()
        tickerJob = null
        if (!active || !foreground || workspace) return
        tickerJob = scope.launch {
            tick(reporting = false)
            delay(timing.firstReportMs)
            report()
            while (true) {
                delay(timing.checkMs)
                tick(reporting = true)
            }
        }
    }

    private suspend fun tick(reporting: Boolean) {
        coroutineScope {
            val featuresDeferred = async { readFeatures() }
            val tokenDeferred = async { relayTokenNow() }
            featuresDeferred.await()
            tokenDeferred.await()
        }
        val shouldReadList = mutex.withLock {
            features?.contains(Relay.REGIONS_FEATURE) != false
        }
        if (shouldReadList) {
            readList()
        }
        val ownRegions = mutex.withLock { list?.regions ?: emptyList() }
        measure(ownRegions)
        if (reporting) {
            report()
        }
    }

    private suspend fun relayTokenNow(): String? {
        val (eligible, existingValid) = mutex.withLock {
            val explicitlyUnsupported = features?.let { Relay.RELAY_TOKENS_FEATURE !in it } == true
            val ok = active && !explicitlyUnsupported
            val current = relay
            val valid = if (current != null && (current.expiresAtMs - nowMs()) > renewalLead) current.token else null
            ok to valid
        }
        if (!eligible) return null
        if (existingValid != null) return existingValid
        return renewRelayToken()?.token
    }

    /**
     * Exchanges a short-lived relay token single-flight on [scope] (matching `readFeatures()` and
     * `KettuAccount.accessTokenOrThrow()`), so cancelling or timing out a single channel dial
     * never aborts an in-flight `POST /api/v1/relay/token` exchange.
     */
    private suspend fun renewRelayToken(): RelayToken? {
        val deferred: CompletableDeferred<RelayToken?> = mutex.withLock {
            if (!active) return null
            val current = relay
            if (current != null && (current.expiresAtMs - nowMs()) > renewalLead) {
                return current
            }
            val existing = relayTokenJob
            if (existing != null && relayTokenJobGen == activeGeneration) {
                existing
            } else {
                val gen = activeGeneration
                val created = CompletableDeferred<RelayToken?>()
                relayTokenJob = created
                relayTokenJobGen = gen
                scope.launch {
                    var result: RelayToken? = null
                    var changed = false
                    try {
                        val fresh = try {
                            exchangeRelayToken()
                        } catch (e: CancellationException) {
                            throw e
                        } catch (_: Throwable) {
                            null
                        }
                        val settled = withContext(NonCancellable) {
                            mutex.withLock {
                                if (relayTokenJob === created) {
                                    relayTokenJob = null
                                }
                                // 若换签期间发生登出/切换账号，丢弃旧代数令牌防止跨账号串用
                                if (!active || activeGeneration != gen) {
                                    return@withLock null to false
                                }
                                val hadValid = hasRelayTokenLocked()
                                if (fresh != null) {
                                    relay = fresh
                                    if(workspace) nodes.value=fresh.routes.map { WorkspaceNode(it.url,it.name,it.priority,it.online,it.bulk,it.penalty) }
                                    if(workspace && foreground) measureWorkspace(gen,nodes.value)
                                    if (fresh.token !in recentRelayTokens) {
                                        recentRelayTokens.addLast(fresh.token)
                                        while (recentRelayTokens.size > 4) recentRelayTokens.removeFirst()
                                    }
                                } else {
                                    val held = relay
                                    if (held != null && (held.expiresAtMs - nowMs()) <= (if(workspace)5000L else timing.retryGapMs)) {
                                        relay = null
                                    }
                                }
                                syncWakeMirrorsLocked()
                                val hasValidNow = hasRelayTokenLocked()
                                relay to (hadValid != hasValidNow)
                            }
                        }
                        result = settled.first
                        changed = settled.second || workspace
                    } finally {
                        if (!created.isCompleted) {
                            withContext(NonCancellable) {
                                mutex.withLock {
                                    if (relayTokenJob === created) {
                                        relayTokenJob = null
                                    }
                                }
                            }
                            created.complete(result)
                        }
                    }
                    if (changed) emitChanged()
                }
                created
            }
        }
        return deferred.await()
    }

    private suspend fun startReadFeaturesAsync(): Job? = mutex.withLock {
        val lastAt = featuresAtMs
        val now = nowMs()
        val gap = if (features == null) minOf(timing.retryGapMs, FEATURES_FAILURE_RETRY_MS) else timing.checkMs
        if (lastAt != null && (now - lastAt) < gap) return@withLock null
        featuresJob?.takeIf { it.isActive } ?: scope.launch {
            val resp = try {
                fetcher.fetch(
                    AccountHttpRequest(
                        url = main + Relay.route(main, Relay.INFO_PATH),
                        method = "GET",
                        headers = mapOf("Accept" to "application/json"),
                        timeoutMs = INFO_TIMEOUT_MS,
                    ),
                )
            } catch (_: Throwable) {
                null
            }
            val parsed = if (resp != null && resp.statusCode == 200) {
                RelayInfo.fromJsonBytes(resp.body)?.features
            } else {
                null
            }
            mutex.withLock {
                if (parsed != null) features = parsed
                featuresAtMs = nowMs()
                featuresJob = null
            }
        }.also { featuresJob = it }
    }

    private suspend fun readFeatures() {
        startReadFeaturesAsync()?.join()
    }

    private suspend fun readList() {
        val job = mutex.withLock {
            readingJob?.takeIf { it.isActive } ?: run {
                lastReadMs = nowMs()
                scope.launch { fetchList() }.also { readingJob = it }
            }
        }
        job.join()
    }

    private suspend fun fetchList() {
        val mainHeaders = LinkedHashMap<String, String>()
        mainHeaders["Accept"] = "application/json"
        val mirrors: List<ListedRegion> = mutex.withLock {
            val etag = saved.etag
            if (etag != null && list != null) {
                mainHeaders["If-None-Match"] = etag
            }
            regionMirrorsLocked()
        }
        try {
            if (tryFetchListFrom(origin = main, pin = null, headers = mainHeaders, saveEtag = true)) {
                return
            }
            // Fall back to cached active regional mirrors (with verified SPKI pins) when main fails.
            val mirrorHeaders = mapOf("Accept" to "application/json")
            for (mirror in mirrors) {
                if (tryFetchListFrom(
                        origin = mirror.origin,
                        pin = mirror.pin,
                        headers = mirrorHeaders,
                        saveEtag = false,
                    )
                ) {
                    return
                }
            }
        } finally {
            mutex.withLock { readingJob = null }
        }
    }

    private suspend fun tryFetchListFrom(
        origin: String,
        pin: String?,
        headers: Map<String, String>,
        saveEtag: Boolean,
    ): Boolean {
        val resp = try {
            fetcher.fetch(
                AccountHttpRequest(
                    url = origin + Relay.route(origin, Relay.REGIONS_PATH),
                    method = "GET",
                    headers = headers,
                    timeoutMs = if (saveEtag) null else INFO_TIMEOUT_MS,
                    pin = pin,
                ),
            )
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            return false
        }
        if (saveEtag && resp.statusCode == 304) {
            return mutex.withLock {
                val cur = list
                cur != null && cur.serial >= saved.serial
            }
        }
        if (resp.statusCode != 200) return false
        val json = try {
            strictJson.parseToJsonElement(resp.body.toString(Charsets.UTF_8))
        } catch (_: Throwable) {
            return false
        }
        val signed = SignedRegionList.fromJson(json) ?: return false
        val verified = RelayRegions.verify(signed, main, keys) ?: return false

        val (accepted, changed, ownRegions) = mutex.withLock {
            if (verified.serial < saved.serial) return@withLock Triple(false, false, emptyList())
            saved.serial = verified.serial
            val same = saved.signed == signed
            list = verified
            saved.signed = signed
            saved.etag = if (saveEtag) {
                resp.headers.entries.firstOrNull { it.key.equals("ETag", ignoreCase = true) }?.value
            } else {
                null
            }
            var knownChanged = false
            for (r in verified.regions) {
                if (rememberKnownRegionLocked(r, verified.serial)) knownChanged = true
            }
            val refsRefreshed = refreshHostRegionRefsLocked()
            syncWakeMirrorsLocked()
            saveLocked()
            Triple(true, !same || knownChanged || refsRefreshed, verified.regions)
        }
        if (!accepted) return false
        if (changed) {
            emitChanged()
            scope.launch { measure(ownRegions, all = true) }
        }
        return true
    }

    private fun regionMirrorsLocked(): List<ListedRegion> {
        val normalizedMain = RelayRegions.normalizeOrigin(main) ?: main
        val candidates = ArrayList<ListedRegion>()
        val seen = HashSet<String>()
        for (r in list?.regions.orEmpty()) {
            val norm = RelayRegions.normalizeOrigin(r.origin) ?: r.origin
            val latest = knownByOrigin[norm]?.second ?: r
            if (latest.state == ListedRegion.State.ACTIVE && norm != normalizedMain && seen.add(norm)) {
                candidates.add(latest)
            }
        }
        for ((_, entry) in knownByOrigin) {
            val r = entry.second
            val norm = RelayRegions.normalizeOrigin(r.origin) ?: r.origin
            if (r.state == ListedRegion.State.ACTIVE && norm != normalizedMain && seen.add(norm)) {
                candidates.add(r)
            }
        }
        val now = nowMs()
        data class MirrorEntry(
            val region: ListedRegion,
            val tier: Int,
            val score: Double?,
            val unknownPenalty: Double,
            val order: Int,
        )
        return candidates.mapIndexed { order, region ->
            val penalty = maxOf(0, region.penaltyMs).toDouble()
            val failPenalty = PathTimes.failurePenalty(recentFailureCountLocked(region.origin, now))
            val score = times[region.origin]?.rtt?.let {
                PathTimes.effectiveRtt(it.toDouble()) + penalty + failPenalty
            }
            val tier = when {
                isDrainedLocked(region.origin, now) -> 2
                isCoolingDownLocked(region.origin, now) -> 1
                else -> 0
            }
            MirrorEntry(region, tier, score, penalty + failPenalty, order)
        }.sortedWith { a, b ->
            when {
                a.tier != b.tier -> a.tier.compareTo(b.tier)
                a.score != null && b.score != null && a.score != b.score -> a.score.compareTo(b.score)
                a.score == null && b.score != null -> 1
                a.score != null && b.score == null -> -1
                a.unknownPenalty != b.unknownPenalty -> a.unknownPenalty.compareTo(b.unknownPenalty)
                else -> a.order.compareTo(b.order)
            }
        }.map { it.region }
    }

    private fun normalizedOrigin(origin: String): String = Relay.origin(origin) ?: origin

    private fun verifiedRegionLocked(origin: String): ListedRegion? {
        val normalized = RelayRegions.normalizeOrigin(origin) ?: origin.trim()
        if (normalized.isEmpty()) return null
        return knownByOrigin[normalized]?.second ?: list?.regionByOrigin(normalized)
    }

    private fun regionPenaltyLocked(origin: String): Int {
        val normalized = normalizedOrigin(origin)
        if (!isOfficialOriginLocked(normalized)) return 0
        return maxOf(0, verifiedRegionLocked(normalized)?.penaltyMs ?: 0)
    }

    private fun withLatestPenaltyLocked(regions: List<HostLegRegion>): List<HostLegRegion> =
        regions.map { leg ->
            val latest = verifiedRegionLocked(leg.region.origin)
            if (latest != null && latest.penaltyMs != leg.region.penaltyMs) {
                leg.copy(region = leg.region.copy(penaltyMs = latest.penaltyMs))
            } else {
                leg
            }
        }

    private fun retainedFailuresLocked(origin: String, now: Long): List<Long> {
        val normalized = normalizedOrigin(origin)
        val existing = regionFailures[normalized] ?: return emptyList()
        return existing.filter { recorded ->
            val age = now - recorded
            age in 0L..PathTimes.REPEATED_FAILURE_COOLDOWN_MS
        }
    }

    private fun recentFailureCountLocked(origin: String, now: Long): Int =
        retainedFailuresLocked(origin, now).count { recorded ->
            val age = now - recorded
            age in 0L..PathTimes.FAILURE_WINDOW_MS
        }

    private fun isRepeatedFailureCoolingDownLocked(origin: String, now: Long): Boolean {
        val normalized = normalizedOrigin(origin)
        val until = regionRepeatedCooldownUntil[normalized] ?: return false
        return now < until
    }

    private fun isCoolingDownLocked(origin: String, now: Long): Boolean {
        if (isRepeatedFailureCoolingDownLocked(origin, now)) return true
        val last = retainedFailuresLocked(origin, now).lastOrNull() ?: return false
        val age = now - last
        return age in 0L until PathTimes.RECENT_DROP_COOLDOWN_MS
    }

    private fun isOfficialOriginLocked(origin: String): Boolean {
        val normalized = Relay.origin(origin) ?: origin
        return Relay.isTrusted(normalized, main) || normalized in knownByOrigin
    }

    private fun isDrainedLocked(origin: String, now: Long): Boolean {
        val normalized = Relay.origin(origin) ?: origin
        return (drainedUntilMs[normalized] ?: Long.MIN_VALUE) > now
    }

    private fun rememberKnownRegionLocked(region: ListedRegion, serial: Int): Boolean {
        val normalized = Relay.origin(region.origin) ?: region.origin
        val existing = knownByOrigin[normalized]
        if (existing != null && serial < existing.first) {
            return false
        }
        knownOfficialOrigins.add(normalized)
        val effectiveGroup = region.effectiveGroup
        if (effectiveGroup != null) {
            knownRegionGroups[normalized] = effectiveGroup
        } else {
            knownRegionGroups.remove(normalized)
        }
        val next = serial to region
        return knownByOrigin.put(normalized, next) != next
    }

    private fun refreshHostRegionRefsLocked(): Boolean {
        var changedAny = false
        for ((hostId, legs) in hosts) {
            var hostChanged = false
            val refreshed = legs.map { leg ->
                val normalized = Relay.origin(leg.region.origin) ?: leg.region.origin
                val latest = knownByOrigin[normalized]?.second
                if (latest != null && latest != leg.region) {
                    hostChanged = true
                    leg.copy(region = latest)
                } else {
                    leg
                }
            }
            if (hostChanged) {
                hosts[hostId] = refreshed
                bumpHostRegionVersionLocked(hostId)
                changedAny = true
            }
        }
        if (pendingSeededOrigins.isNotEmpty()) {
            val iter = pendingSeededOrigins.entries.iterator()
            while (iter.hasNext()) {
                val (hostId, pendingOrigins) = iter.next()
                val existing = hosts[hostId].orEmpty()
                val merged = ArrayList<HostLegRegion>(existing.size + pendingOrigins.size)
                val seen = HashSet<String>()
                val resolvedOrigins = ArrayList<String>()
                for (origin in pendingOrigins) {
                    val region = knownByOrigin[origin]?.second ?: list?.regionByOrigin(origin)
                    if (region != null) {
                        resolvedOrigins.add(origin)
                        if (region.state == ListedRegion.State.ACTIVE && seen.add(region.origin)) {
                            val prevRtt = existing.firstOrNull { it.region.origin == region.origin }?.hostRtt
                            merged.add(HostLegRegion(region = region, hostRtt = prevRtt))
                        }
                    }
                }
                for (entry in existing) {
                    if (seen.add(entry.region.origin)) {
                        merged.add(entry)
                    }
                }
                for (resolved in resolvedOrigins) {
                    pendingOrigins.remove(resolved)
                }
                if (pendingOrigins.isEmpty()) {
                    iter.remove()
                }
                if (merged.isNotEmpty() && merged != existing) {
                    hosts[hostId] = merged
                    bumpHostRegionVersionLocked(hostId)
                    changedAny = true
                }
            }
        }
        return changedAny
    }

    private suspend fun verifyForwarded(signed: SignedRegionList): VerifiedForward? {
        val verified = RelayRegions.verify(signed, main, keys) ?: return null
        val (result, needRefresh) = mutex.withLock {
            if (verified.serial < saved.serial) return null
            var stateChanged = false
            saved.serial = verified.serial
            for (r in verified.regions) {
                if (rememberKnownRegionLocked(r, verified.serial)) stateChanged = true
            }
            val nextForwarded = buildList(minOf(MAX_FORWARDED_LISTS, saved.forwarded.size + 1)) {
                add(signed)
                for (existing in saved.forwarded) {
                    if (size >= MAX_FORWARDED_LISTS) break
                    if (existing != signed && existing.payload != signed.payload) {
                        add(existing)
                    }
                }
            }
            if (saved.forwarded != nextForwarded) {
                saved.forwarded = nextForwarded
            }
            verifiedForwardedLists.removeAll { it.serial == verified.serial && it.stun == verified.stun }
            verifiedForwardedLists.add(0, verified)
            verifiedForwardedLists.sortByDescending { it.serial }
            while (verifiedForwardedLists.size > MAX_FORWARDED_LISTS) {
                verifiedForwardedLists.removeAt(verifiedForwardedLists.lastIndex)
            }
            if (refreshHostRegionRefsLocked()) stateChanged = true
            syncWakeMirrorsLocked()
            val cur = list
            val refresh = cur == null || verified.serial > cur.serial
            if (refresh && saved.etag != null) {
                saved.etag = null
            }
            saveLocked()
            VerifiedForward(list = verified, stateChanged = stateChanged) to refresh
        }
        if (needRefresh) failed()
        return result
    }

    private suspend fun measure(regions: List<ListedRegion>, all: Boolean = false) {
        val due = mutex.withLock {
            if (!active || !foreground || workspace) return
            val now = nowMs()
            val filtered = regions.filter { region ->
                if (region.origin in measuring) return@filter false
                val last = times[region.origin]
                val cooldown = if (last?.rtt == null) timing.retryMeasureMs else timing.measureEveryMs
                if (last == null || all) true else (now - last.atMs) >= cooldown
            }
            for (r in filtered) measuring.add(r.origin)
            filtered
        }
        if (due.isEmpty()) return

        val semaphore = Semaphore(4)
        val results = coroutineScope {
            due.map { region ->
                async {
                    semaphore.withPermit {
                        region to try {
                            pinger(region.endpoint)
                        } catch (_: Throwable) {
                            null
                        }
                    }
                }
            }.awaitAll()
        }

        val differs = mutex.withLock {
            var changed = false
            val now = nowMs()
            for ((region, rtt) in results) {
                measuring.remove(region.origin)
                if (times[region.origin]?.rtt != rtt) changed = true
                times[region.origin] = TimedSample(rtt = rtt, atMs = now)
                val id = regionIdForStatsLocked(region.origin)
                if (id != null && rtt != null) {
                    saved.stats.sample(id, rtt, now, zone)
                }
            }
            saveLocked()
            changed
        }
        if (differs) emitChanged()
    }

    /** Probes due owner-hosted relay endpoints in the foreground without writing official stats. */
    private suspend fun measureOwn(endpoints: List<OwnRelayEndpoint>, all: Boolean = false) {
        val due = mutex.withLock {
            if (!foreground) return
            val now = nowMs()
            val filtered = endpoints.distinctBy { Relay.origin(it.url) ?: it.url }.filter { ep ->
                val origin = Relay.origin(ep.url) ?: ep.url
                if (origin in measuringOwn) return@filter false
                val last = ownTimes[origin]
                val cooldown = if (last?.rtt == null) timing.retryMeasureMs else timing.measureEveryMs
                if (last == null || all) true else (now - last.atMs) >= cooldown
            }
            for (ep in filtered) {
                measuringOwn.add(Relay.origin(ep.url) ?: ep.url)
            }
            filtered
        }
        if (due.isEmpty()) return

        val semaphore = Semaphore(4)
        val results = coroutineScope {
            due.map { ep ->
                val origin = Relay.origin(ep.url) ?: ep.url
                async {
                    semaphore.withPermit {
                        origin to try {
                            pinger(RelayEndpoint(origin = origin, pin = ep.pin, sendsToken = false))
                        } catch (_: Throwable) {
                            null
                        }
                    }
                }
            }.awaitAll()
        }

        val differs = mutex.withLock {
            var changed = false
            val now = nowMs()
            for ((origin, rtt) in results) {
                measuringOwn.remove(origin)
                if (ownTimes[origin]?.rtt != rtt) changed = true
                ownTimes[origin] = TimedSample(rtt = rtt, atMs = now)
            }
            changed
        }
        if (differs) emitChanged()
    }

    private suspend fun report() {
        val canReport = mutex.withLock { active && features?.contains(Relay.REPORTS_FEATURE) == true }
        if (!canReport) return
        val token = relayTokenNow() ?: return
        val (body, day) = mutex.withLock {
            val due = saved.stats.due(nowMs(), zone = zone) ?: return@withLock null to null
            saveLocked()
            due to due.str("day")
        }
        if (body == null || day == null) return

        try {
            val payload = KettuJson.encodeToString(JsonObject.serializer(), body).toByteArray(Charsets.UTF_8)
            val resp = fetcher.fetch(
                AccountHttpRequest(
                    url = main + Relay.route(main, Relay.REPORTS_PATH),
                    method = "POST",
                    headers = mapOf(
                        "Authorization" to "Bearer $token",
                        "Content-Type" to "application/json",
                    ),
                    body = payload,
                    contentType = "application/json",
                ),
            )
            // 非 5xx、非 401/429 视为处理完成，当日不再重传。
            if (resp.statusCode < 500 && resp.statusCode != 401 && resp.statusCode != 429) {
                mutex.withLock {
                    saved.stats.sent(day, nowMs(), zone)
                    saveLocked()
                }
            }
        } catch (_: Throwable) {
        }
    }

    private suspend fun countStat(origin: String, change: (RelayStats, String, Long) -> Unit) {
        mutex.withLock {
            val id = regionIdForStatsLocked(origin) ?: return
            change(saved.stats, id, nowMs())
            saveLocked()
        }
    }

    private fun regionIdForStatsLocked(origin: String): String? {
        val normalized = Relay.origin(origin) ?: origin
        val normalizedMain = Relay.origin(main) ?: main
        return if (normalized == normalizedMain) {
            knownByOrigin[normalized]?.second?.id ?: "main"
        } else {
            knownByOrigin[normalized]?.second?.id
        }
    }

    private fun saveLocked() {
        val target = file ?: return
        try {
            target.parentFile?.mkdirs()
            val encoded = KettuJson.encodeToString(Saved.serializer(), saved)
            val tmp = File(target.parentFile, "${target.name}.tmp")
            tmp.writeText(encoded, Charsets.UTF_8)
            try {
                Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.ATOMIC_MOVE, StandardCopyOption.REPLACE_EXISTING)
            } catch (_: Exception) {
                Files.move(tmp.toPath(), target.toPath(), StandardCopyOption.REPLACE_EXISTING)
            }
        } catch (_: Exception) {
        }
    }

    private fun emitChanged() {
        _changes.tryEmit(Unit)
    }

    companion object {
        const val PAIRING_FASTEST_REGIONS: Int = 3
        private const val MAX_FORWARDED_LISTS: Int = 8
        private const val INFO_TIMEOUT_MS: Long = 5_000L
        /** Shorter retry cooldown after a cold-start `GET /v1` probe fails (5 s instead of 30 s). */
        private const val FEATURES_FAILURE_RETRY_MS: Long = 5_000L
        private val strictJson = Json { ignoreUnknownKeys = true; isLenient = false }

        @Volatile
        private var baseHttpClientInitialized: Boolean = false

        private val baseHttpClient: OkHttpClient by lazy {
            baseHttpClientInitialized = true
            OkHttpClient.Builder()
                .connectTimeout(10, TimeUnit.SECONDS)
                .readTimeout(15, TimeUnit.SECONDS)
                .writeTimeout(15, TimeUnit.SECONDS)
                .build()
        }

        /** Evicts idle pooled connections after a network transition. */
        fun evictConnections() {
            if (baseHttpClientInitialized) {
                baseHttpClient.connectionPool.evictAll()
            }
        }

        private val defaultFetcher: AccountHttpFetcher = AccountHttpFetcher { req ->
            val builder = Request.Builder().url(req.url)
            for ((k, v) in req.headers) builder.header(k, v)
            if (req.method.equals("POST", ignoreCase = true)) {
                val body = (req.body ?: ByteArray(0)).toRequestBody(
                    (req.contentType ?: "application/json").toMediaType(),
                )
                builder.post(body)
            } else {
                builder.get()
            }
            val timedClient = req.timeoutMs?.let { ms ->
                baseHttpClient.newBuilder()
                    .connectTimeout(ms, TimeUnit.MILLISECONDS)
                    .readTimeout(ms, TimeUnit.MILLISECONDS)
                    .writeTimeout(ms, TimeUnit.MILLISECONDS)
                    .callTimeout(ms, TimeUnit.MILLISECONDS)
                    .build()
            } ?: baseHttpClient
            val client = RelayPin.applyPin(timedClient, req.pin)
            client.executeCancellable(builder.build()) { resp ->
                val hdrs = LinkedHashMap<String, String>()
                for (name in resp.headers.names()) {
                    resp.headers[name]?.let { hdrs[name] = it }
                }
                AccountHttpResponse(
                    statusCode = resp.code,
                    body = resp.body?.bytes() ?: ByteArray(0),
                    headers = hdrs,
                )
            }
        }

        /** Measures regional RTT via two `GET /v1/ping` requests (warm-up then timed), honoring optional SPKI pin. */
        private suspend fun defaultPing(endpoint: RelayEndpoint): Int? {
            val client = RelayPin.applyPin(
                baseHttpClient.newBuilder()
                    .connectTimeout(5, TimeUnit.SECONDS)
                    .readTimeout(5, TimeUnit.SECONDS)
                    .callTimeout(5, TimeUnit.SECONDS)
                    .build(),
                endpoint.pin,
            )
            val request = Request.Builder().url(endpoint.origin + Relay.route(endpoint.origin, Relay.PING_PATH)).get().build()
            suspend fun once(): Boolean = try {
                client.executeCancellable(request) { resp -> resp.code in 200..299 }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                false
            }
            if (!once()) return null
            val startNs = System.nanoTime()
            if (!once()) return null
            val elapsedMs = (System.nanoTime() - startNs) / 1_000_000.0
            return kotlin.math.round(elapsedMs).toInt()
        }
    }

    internal suspend fun workspaceEndpoints(host:String,currentToken:String,excluding:String?,last:String?,bulk:Boolean=false):List<RelayEndpoint> = mutex.withLock {
        if(!workspace || !active)return@withLock emptyList()
        val token=relay?.takeIf{it.token==currentToken && it.expiresAtMs>nowMs()}?:return@withLock emptyList()
        val selected=workspaceSelection(host)
        val candidates=mutableListOf<Pair<RelayEndpoint,Int>>()
        fun add(origin:String,edge:sh.kettu.kit.account.WorkspaceGrant?,rtt:Int?) {
            if(origin==excluding || (selected.startsWith("fixed:") && selected!="fixed:$origin"))return
            val tier=workspaceTier(host,origin) + if(bulk && selected.isEmpty() && edge?.bulk!=true)10 else 0
            val load=edge?.penalty?:0
            val latency=workspaceLatencies.value[origin]
            val score = if (latency != null && rtt != null) {
                PathTimes.effectiveRtt((latency + rtt).toDouble()).toInt() + load
            } else 100000 + (edge?.priority ?: 50) + load
            candidates.add(RelayEndpoint(origin,workspaceGrant=edge,tier=tier,penaltyMs=load) to (score-if(origin==last) 4 else 0))
        }
        add(main,null,token.mainLegs[host])
        for(edge in token.routes) add(edge.url,edge,edge.hosts[host]?:continue)
        candidates.sortedWith(compareBy<Pair<RelayEndpoint,Int>>{it.first.tier}.thenBy{it.second}).map{it.first}
    }
    private fun measureWorkspace(gen:Long,endpoints:List<WorkspaceNode>){
        scope.launch {
            val samples=coroutineScope {
                (listOf(main)+endpoints.filter{it.online}.map{it.url}).map{url->
                    async { val ms=try { pinger(RelayEndpoint(url)) } catch(e:CancellationException){throw e} catch(_:Exception){null}
                        ms?.let{url to it}
                    }
                }.awaitAll().filterNotNull().toMap()
            }
            mutex.withLock {
                if(active && activeGeneration==gen) workspaceLatencies.value=samples
            }
            emitChanged()
        }
    }
    val workspaceLatencies = MutableStateFlow<Map<String,Int>>(emptyMap())
}
