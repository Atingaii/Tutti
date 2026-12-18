package sh.kettu.kit.remote

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.Job
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.cancel
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.asStateFlow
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
        if (regionsList.isEmpty()) return null
        return jsonObj(
            "v" to 1,
            "day" to pendingDay.day,
            "app" to app,
            "regions" to JsonArray(regionsList),
            "p2p" to jsonObj("attempts" to 0, "opened" to 0),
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
        const val MAX_REGIONS: Int = 16
        private val DAY_FORMATTER: DateTimeFormatter = DateTimeFormatter.ISO_LOCAL_DATE

        fun localDay(epochMs: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate().format(DAY_FORMATTER)

        fun dayBefore(epochMs: Long, zone: ZoneId = ZoneId.systemDefault()): String =
            Instant.ofEpochMilli(epochMs).atZone(zone).toLocalDate().minusDays(1).format(DAY_FORMATTER)
    }
}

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

    private val mutex = Mutex()
    private val scope = CoroutineScope(SupervisorJob() + Dispatchers.IO)
    private val _changes = MutableSharedFlow<Unit>(extraBufferCapacity = 1)

    private var saved: Saved = Saved()
    private var list: RegionList? = null
    private var features: Set<String>? = null
    private var featuresAtMs: Long? = null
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
    private val hostOwn = HashMap<String, Pair<OwnRelayEndpoint, Int?>>()
    private val drainedUntilMs = HashMap<String, Long>()
    // Per-origin recent connection failure timestamps retained up to 15 minutes.
    private val regionFailures = HashMap<String, MutableList<Long>>()
    // Per-origin 15-minute repeated-failure cooldown deadlines (>= 2 failures within 10 minutes).
    private val regionRepeatedCooldownUntil = HashMap<String, Long>()
    // Verified official regions keyed by normalized origin alongside the highest accepted list serial.
    private val knownByOrigin = LinkedHashMap<String, Pair<Int, ListedRegion>>()
    // Thread-safe mirror of verified official regional origins for synchronous checks (e.g. onKettuRelay).
    private val knownOfficialOrigins = ConcurrentHashMap.newKeySet<String>()
    @Volatile
    private var preference: RelayPreference = initialPreference
    private var active: Boolean = false
    private var activeGeneration: Long = 0L
    // Workspace grants last 90 seconds and come from the account service, independently
    // of the region discovery features advertised by the relay.
    private val workspace = main == sh.kettu.kit.account.TuttiWorkspace.ORIGIN
    // Only display metadata may escape the short-lived grant cache.
    data class WorkspaceNode(val url: String, val name: String, val priority: Int)
    private val nodes = MutableStateFlow<List<WorkspaceNode>>(emptyList())
    val workspaceNodes = nodes.asStateFlow()
    private val choice = MutableStateFlow("")
    val workspaceChoice = choice.asStateFlow()

    fun setWorkspaceChoice(value: String) {
        choice.value = value
    }

    internal fun workspaceTier(origin: String): Int {
        val preferred = choice.value.removePrefix("fixed:")
        if (preferred == origin) return -1
        if (choice.value.startsWith("fixed:")) return Int.MAX_VALUE
        return if (origin == main) 50 else nodes.value.find { it.url == origin }?.priority ?: Int.MAX_VALUE
    }

    private val renewalLead = if (workspace) minOf(20_000L, timing.renewMs) else timing.renewMs
    private var foreground: Boolean = false
    private var tickerJob: Job? = null
    private var readingJob: Job? = null
    private var featuresJob: Job? = null
    private val exchangeMutex = Mutex()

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
                    for (r in verified.regions) {
                        rememberKnownRegionLocked(r, verified.serial)
                    }
                }

                if (dirty) {
                    saveLocked()
                }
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
                recentRelayTokens.clear()
                nodes.value = emptyList()
            }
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
        val normalized = Relay.origin(origin) ?: origin
        if (Relay.isTrusted(normalized, main)) return true
        return normalized in knownOfficialOrigins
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
                next[origin] = OwnRelayEndpoint(url = origin, pin = ep.pin)
            }
            for ((_, pair) in hostOwn) {
                val origin = pair.first.url
                if (!isOfficialOriginLocked(origin) && origin !in next) {
                    next[origin] = pair.first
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
            val removedOwn = hostOwn.remove(hostId)
            var stateChanged = removedRegions || removedOwn != null
            if (removedOwn != null) {
                val origin = removedOwn.first.url
                val stillReferenced = hostOwn.values.any { it.first.url == origin }
                if (!stillReferenced) {
                    if (ownRelays.remove(origin) != null) stateChanged = true
                    if (ownTimes.remove(origin) != null) stateChanged = true
                }
            }
            stateChanged
        }
        if (changed) emitChanged()
    }

    /**
     * Seeds verified active official regions discovered for an offline host so immediate reconnect
     * attempts can dial bare-IP pinned regions before the next welcome arrives.
     */
    suspend fun seedHostRegions(hostId: String, origins: List<String>) {
        if (origins.isEmpty()) return
        val changed = mutex.withLock {
            val normalized = origins.mapNotNull { Relay.origin(it) }.distinct()
            val existing = hosts[hostId].orEmpty()
            val merged = ArrayList<HostLegRegion>(existing.size + normalized.size)
            val seen = HashSet<String>()
            for (origin in normalized) {
                val region = knownByOrigin[origin]?.second ?: list?.regionByOrigin(origin)
                if (region != null && region.state == ListedRegion.State.ACTIVE && seen.add(region.origin)) {
                    val prevRtt = existing.firstOrNull { it.region.origin == region.origin }?.hostRtt
                    merged.add(HostLegRegion(region = region, hostRtt = prevRtt))
                }
            }
            for (entry in existing) {
                if (seen.add(entry.region.origin)) {
                    merged.add(entry)
                }
            }
            if (merged.isEmpty() || merged == existing) {
                false
            } else {
                hosts[hostId] = merged
                true
            }
        }
        if (changed) emitChanged()
    }

    /** Updates a host's active own relay and host-side leg RTT from a `relay.own` message. */
    suspend fun hostOwnRelay(hostId: String, message: RelayOwnMessage) {
        val own = message.own
        if (own == null) {
            val removed = mutex.withLock { hostOwn.remove(hostId) != null }
            if (removed) emitChanged()
            return
        }
        val normalizedUrl = Relay.origin(own.url) ?: own.url
        val normalizedOwn = OwnRelayEndpoint(url = normalizedUrl, pin = own.pin)
        val (accepted, changed) = mutex.withLock {
            if (isOfficialOriginLocked(normalizedUrl)) {
                return@withLock false to false
            }
            val before = hostOwn[hostId]
            val nextPair = normalizedOwn to message.hostRtt
            hostOwn[hostId] = nextPair
            ownRelays[normalizedUrl] = normalizedOwn
            true to (before != nextPair)
        }
        if (!accepted) return
        if (changed) emitChanged()
        measureOwn(listOf(normalizedOwn))
    }

    /** Forces immediate measurement of official regions (when active) and registered own relays. */
    suspend fun measureAll() {
        val (isFg, isAct, officialList, ownList) = mutex.withLock {
            data class State(val fg: Boolean, val act: Boolean, val regions: List<ListedRegion>, val own: List<OwnRelayEndpoint>)
            State(foreground, active, list?.regions ?: emptyList(), ownRelays.values.toList())
        }
        if (!isFg) return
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
        val (reusableRelayToken, refusedWasRelay) = mutex.withLock {
            val current = relay
            val wasCurrentRelay = refused != null && current?.token == refused
            val wasRelay = wasCurrentRelay || (refused != null && refused in recentRelayTokens)
            if (wasCurrentRelay) {
                relay = null
            }
            val kept = if (active && !wasCurrentRelay && current != null &&
                (current.expiresAtMs - nowMs()) > renewalLead
            ) {
                current.token
            } else {
                null
            }
            kept to wasRelay
        }
        if (reusableRelayToken != null) return reusableRelayToken
        if (workspace) return renewRelayToken()?.token

        readFeatures()
        val refreshedRelay = relayTokenNow()
        if (refreshedRelay != null) return refreshedRelay

        return accessToken(if (refusedWasRelay) null else refused)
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
        if (workspace) return
        val shouldTrigger = mutex.withLock {
            if (!active || readingJob?.isActive == true) return@withLock false
            val last = lastReadMs
            last == null || (nowMs() - last) >= timing.retryGapMs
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
            hosts[hostId] = listResolved
            val refsRefreshed = refreshHostRegionRefsLocked()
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

    /**
     * Returns up to [limit] best active verified official regions ordered by tier (healthy first,
     * cooling-down next, draining last) and composite stability score (including bare-IP SPKI-pinned
     * nodes), or empty when no relay token is held.
     */
    suspend fun fastestActiveRegions(
        limit: Int = PAIRING_FASTEST_REGIONS,
        excluding: String? = null,
    ): List<ListedRegion> = mutex.withLock {
        if (!hasRelayTokenLocked() || limit <= 0) return@withLock emptyList()
        val currentList = list ?: return@withLock emptyList()
        val now = nowMs()
        data class Entry(
            val region: ListedRegion,
            val tier: Int,
            val score: Double?,
            val unknownPenalty: Double,
            val order: Int,
        )
        currentList.regions
            .asSequence()
            .map { r ->
                val norm = normalizedOrigin(r.origin)
                knownByOrigin[norm]?.second ?: r
            }
            .filter { it.state == ListedRegion.State.ACTIVE && it.origin != excluding }
            .mapIndexed { order, region ->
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
            }
            .sortedWith { a, b ->
                when {
                    a.tier != b.tier -> a.tier.compareTo(b.tier)
                    a.score != null && b.score != null && a.score != b.score -> a.score.compareTo(b.score)
                    a.score == null && b.score != null -> 1
                    a.score != null && b.score == null -> -1
                    a.unknownPenalty != b.unknownPenalty -> a.unknownPenalty.compareTo(b.unknownPenalty)
                    else -> a.order.compareTo(b.order)
                }
            }
            .take(limit)
            .map { it.region }
            .toList()
    }

    /**
     * Returns combined endpoints to try for `hostId` in priority order, blending official regions
     * and owner-hosted relays under per-host [routePreference], global preference (when healthy),
     * composite stability score, failure cooldowns, and drain status.
     * When [includeFastestRegions] is true (used during QR/link pairing), the top cached active official
     * regions by stability score (including pinned bare-IP nodes) are raced alongside the pairing code's relay URLs.
     */
    suspend fun rankedEndpoints(
        hostId: String,
        hostRelay: HostRelay,
        includeOfficial: Boolean,
        excluding: String? = null,
        routePreference: HostRelayPreference = HostRelayPreference.AUTO,
        includeFastestRegions: Boolean = false,
    ): List<RelayEndpoint> {
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val ownInfo = hostRelay.ownEndpoint(main, isOfficial)
        val hasOfficialConfigured = !hostRelay.isOwn(main, isOfficial)
        val effectiveIncludeOfficial = when (routePreference) {
            HostRelayPreference.OWN -> ownInfo == null && includeOfficial && hasOfficialConfigured
            HostRelayPreference.OFFICIAL, HostRelayPreference.AUTO -> includeOfficial && hasOfficialConfigured
        }
        val effectiveIncludeOwn = when (routePreference) {
            HostRelayPreference.OFFICIAL -> ownInfo != null && !hasOfficialConfigured
            HostRelayPreference.OWN, HostRelayPreference.AUTO -> ownInfo != null
        }

        val official = if (effectiveIncludeOfficial) {
            val rankedOfficial = (ranked(hostId) ?: emptyList()).filter { it.origin != excluding }
            val result = rankedOfficial.map { it.endpoint }.toMutableList()
            if (includeFastestRegions && hostRelay.officialUrls(main, isOfficial).isNotEmpty()) {
                for (region in fastestActiveRegions(limit = PAIRING_FASTEST_REGIONS, excluding = excluding)) {
                    if (result.none { it.origin == region.origin }) {
                        result.add(region.endpoint)
                    }
                }
            }
            val named = Relay.relays(hostRelay, main, null).filter { it != excluding }
            for (origin in allowed(named)) {
                if (result.none { it.origin == origin }) {
                    result.add(
                        RelayEndpoint(
                            origin = origin,
                            pin = pinForOrigin(origin),
                            penaltyMs = regionPenalty(origin),
                        ),
                    )
                }
            }
            result
        } else {
            emptyList()
        }

        val ownEndpoint = if (effectiveIncludeOwn) {
            ownInfo?.takeIf { it.url != excluding }?.let {
                RelayEndpoint(origin = it.url, pin = it.pin, sendsToken = false)
            }
        } else {
            null
        }

        val candidates = ArrayList<RelayEndpoint>(official.size + 1)
        candidates.addAll(official)
        if (ownEndpoint != null && candidates.none { it.origin == ownEndpoint.origin }) {
            candidates.add(ownEndpoint)
        }
        if (candidates.size <= 1) return candidates

        return mutex.withLock {
            val now = nowMs()
            fun tier(ep: RelayEndpoint): Int = when {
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
                    val pushed = hostOwn[hostId]?.takeIf { it.first.url == ep.origin }?.second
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

            val orderedAuto = candidates.withIndex().sortedWith { lhs, rhs ->
                val lt = tier(lhs.value)
                val rt = tier(rhs.value)
                if (lt != rt) return@sortedWith lt.compareTo(rt)
                val (laFull, laDev, laUnknown) = scores(lhs.value)
                val (rbFull, rbDev, rbUnknown) = scores(rhs.value)
                when {
                    laFull != null && rbFull != null && laFull != rbFull -> laFull.compareTo(rbFull)
                    laFull == null && rbFull != null -> 1
                    laFull != null && rbFull == null -> -1
                    laDev != null && rbDev != null && laDev != rbDev -> laDev.compareTo(rbDev)
                    laDev == null && rbDev != null -> 1
                    laDev != null && rbDev == null -> -1
                    laUnknown != rbUnknown -> laUnknown.compareTo(rbUnknown)
                    else -> lhs.index.compareTo(rhs.index)
                }
            }.map { it.value }

            when (val pref = preference) {
                RelayPreference.Automatic -> orderedAuto
                is RelayPreference.Own -> {
                    val idx = orderedAuto.indexOfFirst { !it.sendsToken && it.origin == pref.origin && tier(it) == 0 }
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
                        orderedAuto.indexOfFirst { it.sendsToken && it.origin == targetOrigin && tier(it) == 0 }
                    } else {
                        orderedAuto.indexOfFirst { it.sendsToken && Relay.region(it.origin, main) == pref.id && tier(it) == 0 }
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
    }

    /**
     * Resolves the preferred relay origin scoped to a specific host, returning null whenever
     * the global or per-host preference does not match a healthy available route on that host.
     */
    suspend fun preferredOrigin(
        hostId: String,
        hostRelay: HostRelay?,
        includeOfficial: Boolean,
        routePreference: HostRelayPreference = HostRelayPreference.AUTO,
    ): String? {
        if (hostRelay == null) return null
        val isOfficial: (String) -> Boolean = { isOfficialOrigin(it) }
        val ownOrigin = hostRelay.ownEndpoint(main, isOfficial)?.url?.let { Relay.origin(it) ?: it }
        if (routePreference == HostRelayPreference.OWN) {
            if (ownOrigin == null) return null
            return mutex.withLock {
                val now = nowMs()
                if (isDrainedLocked(ownOrigin, now) || isCoolingDownLocked(ownOrigin, now)) null else ownOrigin
            }
        }
        val officialAvailable = includeOfficial && !hostRelay.isOwn(main, isOfficial)
        val officialOrigins: List<String> = if (officialAvailable) {
            val rankedOrigins = (ranked(hostId) ?: emptyList()).map { Relay.origin(it.origin) ?: it.origin }
            val namedOrigins = allowed(Relay.relays(hostRelay, main, null)).map { Relay.origin(it) ?: it }
            (rankedOrigins + namedOrigins).distinct()
        } else {
            emptyList()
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
                        if (ownOrigin != null && ownOrigin == target) ownOrigin else null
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
        readFeatures()
        relayTokenNow()
        val shouldReadList = mutex.withLock {
            features?.contains(Relay.REGIONS_FEATURE) ?: (list != null)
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
            val supportsTokens = features?.contains(Relay.RELAY_TOKENS_FEATURE) ?: (list != null)
            val ok = active && supportsTokens
            val current = relay
            val valid = if (current != null && (current.expiresAtMs - nowMs()) > renewalLead) current.token else null
            ok to valid
        }
        if (!eligible) return null
        if (existingValid != null) return existingValid
        return renewRelayToken()?.token
    }

    private suspend fun renewRelayToken(): RelayToken? = exchangeMutex.withLock {
        val (eligible, cached, gen) = mutex.withLock {
            val current = relay
            val valid = if (current != null && (current.expiresAtMs - nowMs()) > renewalLead) current else null
            Triple(active, valid, activeGeneration)
        }
        if (!eligible) return@withLock null
        if (cached != null) return@withLock cached
        val fresh = try {
            exchangeRelayToken()
        } catch (e: CancellationException) {
            throw e
        } catch (_: Throwable) {
            null
        }
        val (result, changed) = mutex.withLock {
            // 若换签期间发生登出/切换账号，丢弃旧代数令牌防止跨账号串用
            if (!active || activeGeneration != gen) {
                return@withLock null to false
            }
            val had = relay != null
            if (fresh != null) {
                relay = fresh
                if (workspace) nodes.value = fresh.routes.map { WorkspaceNode(it.url, it.name, it.priority) }
                if (fresh.token !in recentRelayTokens) {
                    recentRelayTokens.addLast(fresh.token)
                    while (recentRelayTokens.size > 4) recentRelayTokens.removeFirst()
                }
            } else {
                val held = relay
                val reserve = if (workspace) 5_000L else timing.retryGapMs
                if (held != null && (held.expiresAtMs - nowMs()) <= reserve) {
                    relay = null
                }
            }
            relay to (had != (relay != null))
        }
        if (changed) emitChanged()
        result
    }

    private suspend fun readFeatures() {
        val existingJob = mutex.withLock {
            val lastAt = featuresAtMs
            val now = nowMs()
            val gap = if (features == null) timing.retryGapMs else timing.checkMs
            if (lastAt != null && (now - lastAt) < gap) return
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
        existingJob.join()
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
        if (saveEtag && resp.statusCode == 304) return true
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
                changedAny = true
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
            if (refreshHostRegionRefsLocked()) stateChanged = true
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
            if (!active || !foreground) return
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

    internal suspend fun workspaceEndpoints(
        host: String,
        currentToken: String,
        excluding: String?,
        last: String?,
    ): List<RelayEndpoint> = mutex.withLock {
        if (!workspace || !active) return@withLock emptyList()
        val candidates = mutableListOf<Pair<RelayEndpoint, Int>>()
        val fresh = relay?.takeIf { it.token == currentToken && it.expiresAtMs > nowMs() }
        val fixed = choice.value.takeIf { it.startsWith("fixed:") }?.removePrefix("fixed:")
        if (main != excluding && (fixed == null || fixed == main)) {
            candidates.add(RelayEndpoint(main, tier = workspaceTier(main)) to (fresh?.mainLegs?.get(host) ?: 100))
        }
        for (edge in fresh?.routes.orEmpty()) {
            val rtt = edge.hosts[host] ?: continue
            if (edge.url == excluding || (fixed != null && fixed != edge.url)) continue
            candidates.add(RelayEndpoint(edge.url, workspaceGrant = edge, tier = workspaceTier(edge.url)) to rtt)
        }
        candidates.sortedWith(compareBy<Pair<RelayEndpoint, Int>> { it.first.tier }
            .thenBy { (ep, cost) -> cost - if (ep.origin == last) 40 else 0 }).map { it.first }
    }

}
