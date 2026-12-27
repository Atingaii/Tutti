package cn.sparkon.tutti.ui.usage

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.TimeoutCancellationException
import kotlinx.coroutines.async
import kotlinx.coroutines.awaitAll
import kotlinx.coroutines.coroutineScope
import kotlinx.coroutines.currentCoroutineContext
import kotlinx.coroutines.delay
import kotlinx.coroutines.ensureActive
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlinx.coroutines.withTimeout
import cn.sparkon.tutti.app.HostModel
import cn.sparkon.tutti.app.KettuStrings
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.usageStatus
import sh.kettu.kit.client.usageSummary
import sh.kettu.kit.client.usageTotal
import sh.kettu.kit.model.ClockRequest
import sh.kettu.kit.model.DayRange
import sh.kettu.kit.model.HourlyUsageSnapshot
import sh.kettu.kit.model.UsageCalendar
import sh.kettu.kit.model.UsageMetric
import sh.kettu.kit.model.UsagePageSnapshot
import sh.kettu.kit.model.UsageRange
import sh.kettu.kit.model.UsageScope
import sh.kettu.kit.model.UsageStatus
import sh.kettu.kit.model.UsageSummary
import sh.kettu.kit.model.UsageTotal
import sh.kettu.kit.model.mergeUsagePageSnapshots
import sh.kettu.kit.model.offlineCachedUsagePage
import kotlin.math.max
import kotlin.math.min

/**
 * Cancellation-safe replacement for stdlib `runCatching` in suspending code: always rethrows
 * [CancellationException] so range-switch cancellations stop immediately instead of issuing
 * follow-up RPCs on a cancelled coroutine.
 */
internal suspend inline fun <T> runSuspendCatching(crossinline block: suspend () -> T): Result<T> =
    try {
        Result.success(block())
    } catch (e: CancellationException) {
        throw e
    } catch (t: Throwable) {
        Result.failure(t)
    }

/** Distinct failure surfaced when a bounded usage RPC exceeds its deadline while still active. */
internal class UsageRpcTimeoutException(
    message: String,
    cause: Throwable? = null,
) : Exception(message, cause)

/**
 * Executes a suspending usage RPC with a bounded timeout while distinguishing local RPC timeouts
 * from parent coroutine cancellation ([TimeoutCancellationException] extends [CancellationException]).
 */
internal suspend inline fun <T> runUsageRpc(
    timeoutMs: Long,
    timeoutErrorMessage: String,
    crossinline block: suspend () -> T,
): Result<T> =
    try {
        Result.success(withTimeout(timeoutMs) { block() })
    } catch (e: TimeoutCancellationException) {
        currentCoroutineContext().ensureActive()
        Result.failure(UsageRpcTimeoutException(timeoutErrorMessage, e))
    } catch (e: CancellationException) {
        throw e
    } catch (t: Throwable) {
        Result.failure(t)
    }

/** Minimal RPC surface required by [UsagePageCoordinator], enabling deterministic unit testing. */
internal interface UsageHostApi {
    suspend fun usageSummary(
        dayStarts: List<Double>,
        from: Double,
        to: Double,
        scope: UsageScope,
        clock: ClockRequest? = null,
    ): UsageSummary

    suspend fun usageTotal(from: Double, to: Double): UsageTotal

    suspend fun usageStatus(): UsageStatus
}

internal class HostClientUsageApi(
    private val client: HostClient,
) : UsageHostApi {
    override suspend fun usageSummary(
        dayStarts: List<Double>,
        from: Double,
        to: Double,
        scope: UsageScope,
        clock: ClockRequest?,
    ): UsageSummary = client.usageSummary(
        dayStarts = dayStarts,
        from = from,
        to = to,
        scope = scope,
        clock = clock,
    )

    override suspend fun usageTotal(from: Double, to: Double): UsageTotal =
        client.usageTotal(from = from, to = to)

    override suspend fun usageStatus(): UsageStatus = client.usageStatus()
}

internal data class UsageHostTarget(
    val id: String,
    val isOnline: Boolean,
    val api: UsageHostApi,
)

internal fun HostModel.toUsageHostTarget(): UsageHostTarget = UsageHostTarget(
    id = id,
    isOnline = isOnline,
    api = HostClientUsageApi(client),
)

/** Logical query identity for a committed [UsagePageSnapshot]. */
internal data class UsageLoadKey(
    val hostIds: List<String>,
    val range: UsageRange,
    val scope: UsageScope,
    val todayMs: Double,
)

/** Per-host cached usage snapshot entry. */
internal data class SavedHostUsage(
    val page: UsagePageSnapshot,
    val status: UsageStatus?,
    val readAtMs: Double,
    val scope: UsageScope = UsageScope.COMPUTER,
    val range: UsageRange? = null,
)

internal data class CachedTodayTotal(
    val dayMs: Double,
    val total: UsageTotal,
)

internal data class UsageCacheKey(
    val hostId: String,
    val scope: UsageScope,
    val range: UsageRange,
)

/**
 * Thread-safe in-memory usage cache preserving per-host/scope/range snapshots, latest status,
 * today's token total, and filter selections across tab visits and offline fallback.
 */
internal class UsageSessionCacheStore(
    private val maxPerRangeEntries: Int = 64,
) {
    private val lock = Any()
    private val latestByHostScope = HashMap<Pair<String, UsageScope>, SavedHostUsage>()
    private val byHostScopeRange = LinkedHashMap<UsageCacheKey, SavedHostUsage>(16, 0.75f, true)
    private val statusByHost = HashMap<String, UsageStatus>()
    private val lastReadAtByHost = HashMap<String, Double>()
    private val todayKept = HashMap<String, CachedTodayTotal>()

    @Volatile
    var keptRange: UsageRange = UsageRange.Days(1)

    @Volatile
    var keptAgent: String? = null

    @Volatile
    var keptScope: UsageScope = UsageScope.COMPUTER

    @Volatile
    var keptMetric: UsageMetric = UsageMetric.TOKENS

    fun saveLivePage(
        hostId: String,
        scope: UsageScope,
        range: UsageRange,
        page: UsagePageSnapshot,
        status: UsageStatus?,
        readAtMs: Double,
    ) {
        synchronized(lock) {
            val resolvedStatus = status ?: statusByHost[hostId]
            val entry = SavedHostUsage(
                page = page,
                status = resolvedStatus,
                readAtMs = readAtMs,
                scope = scope,
                range = range,
            )
            latestByHostScope[hostId to scope] = entry
            val key = UsageCacheKey(hostId = hostId, scope = scope, range = range)
            byHostScopeRange[key] = entry
            while (byHostScopeRange.size > maxPerRangeEntries) {
                val eldest = byHostScopeRange.entries.iterator().next().key
                byHostScopeRange.remove(eldest)
            }
            if (status != null) {
                statusByHost[hostId] = status
            }
            lastReadAtByHost[hostId] = readAtMs
        }
    }

    fun saveStatus(hostId: String, status: UsageStatus) {
        synchronized(lock) {
            statusByHost[hostId] = status
            for (scope in UsageScope.entries) {
                val existing = latestByHostScope[hostId to scope] ?: continue
                latestByHostScope[hostId to scope] = existing.copy(status = status)
            }
        }
    }

    fun saveTodayTotal(hostId: String, todayMs: Double, total: UsageTotal) {
        synchronized(lock) {
            todayKept[hostId] = CachedTodayTotal(todayMs, total)
        }
    }

    fun todayKeptSnapshot(): Map<String, CachedTodayTotal> = synchronized(lock) {
        todayKept.toMap()
    }

    fun lastReadAtMs(hostId: String): Double? = synchronized(lock) {
        lastReadAtByHost[hostId]
    }

    fun statusesForHosts(hostIds: List<String>): List<UsageStatus> = synchronized(lock) {
        hostIds.mapNotNull { statusByHost[it] }
    }

    fun seedFirstForHosts(hostIds: List<String>, scope: UsageScope): Double? = synchronized(lock) {
        hostIds.mapNotNull { latestByHostScope[it to scope]?.page?.summary?.first }
            .filter { it.isFinite() && it > 0.0 }
            .minOrNull()
    }

    /**
     * Returns an exact cached snapshot for [hosts] only when every online host already has a
     * cached entry matching `(scope, requestedRange, todayMs)` so online range switches never
     * present another range's or another day's stale snapshot as the newly selected range.
     */
    fun exactSnapshotForHosts(
        hosts: List<UsageHostTarget>,
        requestedRange: UsageRange,
        scope: UsageScope,
        todayMs: Double,
        cal: UsageCalendar,
    ): UsagePageSnapshot? {
        val pages = synchronized(lock) {
            val collected = mutableListOf<UsagePageSnapshot>()
            for (host in hosts) {
                if (host.isOnline) {
                    val exact = byHostScopeRange[UsageCacheKey(host.id, scope, requestedRange)]
                        ?.takeIf { it.page.todayMs == todayMs }
                        ?: return null
                    collected.add(exact.page)
                } else {
                    offlinePageForMixedHostLocked(host.id, requestedRange, scope, todayMs)?.let {
                        collected.add(it)
                    }
                }
            }
            collected
        }
        val fixedTargetRange = if (requestedRange == UsageRange.All) {
            null
        } else {
            cal.range(requestedRange, todayMs, null)
        }
        return mergeUsagePageSnapshots(pages, cal, targetRange = fixedTargetRange)
    }

    /**
     * Returns an offline cached page for [hostId] when merging alongside online hosts.
     * Preserves [requestedRange] without forcing `Today` -> `7d`, and omits yesterday's cache
     * for `Today` so an offline host never widens or corrupts live `Today` data.
     */
    fun offlinePageForMixedHost(
        hostId: String,
        requestedRange: UsageRange,
        scope: UsageScope,
        todayMs: Double,
    ): UsagePageSnapshot? = synchronized(lock) {
        offlinePageForMixedHostLocked(hostId, requestedRange, scope, todayMs)
    }

    private fun offlinePageForMixedHostLocked(
        hostId: String,
        requestedRange: UsageRange,
        scope: UsageScope,
        todayMs: Double,
    ): UsagePageSnapshot? {
        val saved = byHostScopeRange[UsageCacheKey(hostId, scope, requestedRange)]
            ?.takeIf { it.page.todayMs == todayMs }
            ?: latestByHostScope[hostId to scope]
            ?: return null
        if (requestedRange == UsageRange.Days(1) && saved.page.todayMs != todayMs) {
            return null
        }
        return offlineCachedUsagePage(
            saved = saved.page,
            requestedRange = requestedRange,
            fallbackTodayToSevenDays = false,
            todayMs = todayMs,
        )
    }

    /**
     * Builds an offline-only merged snapshot when every selected host is offline, re-slicing
     * cached 53-week daily arrays cleanly and dropping stale mismatched breakdowns.
     */
    fun offlineSnapshotForHosts(
        hosts: List<UsageHostTarget>,
        requestedRange: UsageRange,
        scope: UsageScope,
        cal: UsageCalendar,
    ): UsagePageSnapshot? {
        val effectiveRange = if (requestedRange == UsageRange.Days(1)) UsageRange.Days(7) else requestedRange
        val rawPages = synchronized(lock) {
            hosts.mapNotNull { host ->
                (byHostScopeRange[UsageCacheKey(host.id, scope, effectiveRange)]
                    ?: latestByHostScope[host.id to scope])?.page
            }
        }
        if (rawPages.isEmpty()) return null
        val anchorTodayMs = rawPages.maxOf { it.todayMs }
        val slicedPages = rawPages.map { page ->
            offlineCachedUsagePage(
                saved = page,
                requestedRange = effectiveRange,
                fallbackTodayToSevenDays = true,
                todayMs = anchorTodayMs,
            )
        }
        val fixedTargetRange = if (effectiveRange == UsageRange.All) {
            null
        } else {
            cal.range(effectiveRange, anchorTodayMs, null)
        }
        return mergeUsagePageSnapshots(slicedPages, cal, targetRange = fixedTargetRange)
    }
}

/** Process-wide Usage session cache shared across Usage screen visits. */
internal val UsageSessionCache = UsageSessionCacheStore()

internal data class UsagePageUiState(
    val pageSnapshot: UsagePageSnapshot? = null,
    val snapshotKey: UsageLoadKey? = null,
    val statuses: List<UsageStatus> = emptyList(),
    val todayByHost: Map<String, CachedTodayTotal> = emptyMap(),
    val loading: Boolean = false,
    val loadError: String? = null,
    val activeGeneration: Long = 0L,
    val effectiveRangeOverride: UsageRange? = null,
) {
    /** True when [pageSnapshot] belongs to [targetKey] rather than an earlier range, scope, or host set. */
    fun snapshotMatches(targetKey: UsageLoadKey): Boolean =
        pageSnapshot != null && snapshotKey == targetKey
}

private data class HostSummaryFetchResult(
    val hostId: String,
    val page: UsagePageSnapshot?,
    val error: String?,
)

private data class LastUsageLoadParams(
    val hosts: List<UsageHostTarget>,
    val range: UsageRange,
    val usageScope: UsageScope,
    val todayMs: Double,
)

/**
 * Coordinates Usage screen data loading with monotonic request generation tracking, structured
 * cancellation (never swallowing [CancellationException]), bounded per-RPC timeouts, decoupled
 * auxiliary fetches (`usage.total` / `usage.status`), and non-starving host event coalescing.
 */
internal class UsagePageCoordinator(
    private val scope: CoroutineScope,
    private val calendar: UsageCalendar = UsageCalendar(),
    private val cache: UsageSessionCacheStore = UsageSessionCache,
    private val summaryTimeoutMs: Long = DEFAULT_SUMMARY_TIMEOUT_MS,
    private val auxiliaryTimeoutMs: Long = DEFAULT_AUXILIARY_TIMEOUT_MS,
    private val eventCoalesceMs: Long = DEFAULT_EVENT_COALESCE_MS,
    private val clockMs: () -> Double = { System.currentTimeMillis().toDouble() },
    private val timeoutErrorMessage: () -> String = { defaultTimeoutErrorMessage() },
    private val fallbackErrorMessage: () -> String = { defaultFallbackErrorMessage() },
) {
    companion object {
        const val DEFAULT_SUMMARY_TIMEOUT_MS: Long = 15_000L
        const val DEFAULT_AUXILIARY_TIMEOUT_MS: Long = 10_000L
        const val DEFAULT_EVENT_COALESCE_MS: Long = 350L

        private fun defaultTimeoutErrorMessage(): String =
            if (KettuStrings.isChinese()) {
                "用量请求超时，请重试。"
            } else {
                "Usage request timed out. Try again."
            }

        private fun defaultFallbackErrorMessage(): String =
            KettuStrings.t("Could not load usage data")
    }

    private val stateLock = Any()
    private val _state = MutableStateFlow(
        UsagePageUiState(todayByHost = cache.todayKeptSnapshot()),
    )
    val state: StateFlow<UsagePageUiState> = _state.asStateFlow()

    private var generation: Long = 0L
    private var activeJob: Job? = null
    private var eventRefreshJob: Job? = null
    private var primaryInFlight: Boolean = false
    private var pendingEventRefresh: Boolean = false
    private var lastRequest: LastUsageLoadParams? = null

    /**
     * Starts a new generation for loading [hosts] at [range] / [usageScope] / [todayMs], cancelling
     * any superseded in-flight generation immediately.
     */
    fun load(
        hosts: List<UsageHostTarget>,
        range: UsageRange,
        usageScope: UsageScope,
        todayMs: Double,
        background: Boolean = false,
    ) {
        val prevActive: Job?
        val prevEvent: Job?
        val gen: Long
        synchronized(stateLock) {
            prevActive = activeJob
            prevEvent = eventRefreshJob
            activeJob = null
            eventRefreshJob = null
            pendingEventRefresh = false
            lastRequest = LastUsageLoadParams(
                hosts = hosts,
                range = range,
                usageScope = usageScope,
                todayMs = todayMs,
            )
            gen = ++generation
            primaryInFlight = false
        }
        prevEvent?.cancel()
        prevActive?.cancel()

        val hostIds = hosts.map { it.id }
        val onlineHosts = hosts.filter { it.isOnline }
        if (onlineHosts.isEmpty()) {
            // Never present yesterday's cached figures as "Today" when all computers are offline.
            val effectiveRange = if (range == UsageRange.Days(1)) UsageRange.Days(7) else range
            val effectiveKey = UsageLoadKey(hostIds, effectiveRange, usageScope, todayMs)
            val offlinePage = cache.offlineSnapshotForHosts(hosts, effectiveRange, usageScope, calendar)
            val offlineStatuses = cache.statusesForHosts(hostIds)
            _state.update { cur ->
                cur.copy(
                    pageSnapshot = offlinePage,
                    snapshotKey = if (offlinePage != null) effectiveKey else null,
                    statuses = offlineStatuses,
                    todayByHost = cache.todayKeptSnapshot(),
                    loading = false,
                    loadError = null,
                    activeGeneration = gen,
                    effectiveRangeOverride = if (effectiveRange != range) effectiveRange else null,
                )
            }
            return
        }

        val requestKey = UsageLoadKey(hostIds, range, usageScope, todayMs)
        val exactCached = cache.exactSnapshotForHosts(hosts, range, usageScope, todayMs, calendar)
        val cachedStatuses = cache.statusesForHosts(hostIds)

        _state.update { cur ->
            val seedSnapshot: UsagePageSnapshot?
            val seedKey: UsageLoadKey?
            when {
                exactCached != null -> {
                    seedSnapshot = exactCached
                    seedKey = requestKey
                }
                cur.pageSnapshot != null &&
                    cur.snapshotKey?.hostIds == requestKey.hostIds &&
                    cur.snapshotKey.scope == requestKey.scope -> {
                    // Keep the previous range visible briefly while loading (with visible loading UI)
                    // to avoid layout jumps on fast switches; snapshotKey stays the previous key so
                    // any failure or timeout clears it instead of freezing on stale previous-range data.
                    seedSnapshot = cur.pageSnapshot
                    seedKey = cur.snapshotKey
                }
                else -> {
                    seedSnapshot = null
                    seedKey = null
                }
            }
            val showLoading = !background || seedKey != requestKey
            cur.copy(
                pageSnapshot = seedSnapshot,
                snapshotKey = seedKey,
                statuses = cachedStatuses,
                todayByHost = cache.todayKeptSnapshot(),
                loading = showLoading,
                loadError = if (background) cur.loadError else null,
                activeGeneration = gen,
                effectiveRangeOverride = null,
            )
        }

        synchronized(stateLock) {
            if (generation != gen) return
            primaryInFlight = true
        }

        val launched = scope.launch(start = CoroutineStart.LAZY) {
            // Launch auxiliary today-total and status RPCs concurrently without blocking pageSnapshot commitment.
            for (host in onlineHosts) {
                launch {
                    val todayRes = runUsageRpc(auxiliaryTimeoutMs, timeoutErrorMessage()) {
                        host.api.usageTotal(from = todayMs, to = calendar.addDays(1, todayMs))
                    }
                    todayRes.getOrNull()?.let { tot ->
                        if (isCurrentGeneration(gen)) {
                            cache.saveTodayTotal(host.id, todayMs, tot)
                            val snap = cache.todayKeptSnapshot()
                            _state.update { cur ->
                                if (cur.activeGeneration != gen) cur
                                else cur.copy(todayByHost = snap)
                            }
                        }
                    }
                }
                launch {
                    val statusRes = runUsageRpc(auxiliaryTimeoutMs, timeoutErrorMessage()) {
                        host.api.usageStatus()
                    }
                    statusRes.getOrNull()?.let { st ->
                        if (isCurrentGeneration(gen)) {
                            cache.saveStatus(host.id, st)
                            val nextStatuses = cache.statusesForHosts(hostIds)
                            _state.update { cur ->
                                if (cur.activeGeneration != gen) cur
                                else cur.copy(statuses = nextStatuses)
                            }
                        }
                    }
                }
            }

            var committed = false
            try {
                val seedFirst = cache.seedFirstForHosts(hostIds, usageScope)
                val initialResults = coroutineScope {
                    onlineHosts.map { host ->
                        async { fetchHostSummaryPage(host, range, usageScope, todayMs, seedFirst) }
                    }.awaitAll()
                }
                if (!isCurrentGeneration(gen)) return@launch

                // Catch-up pass for All time when multiple hosts report different earliest history dates.
                val globalEarliest = initialResults.mapNotNull { it.page?.summary?.first }
                    .filter { it.isFinite() && it > 0.0 }
                    .minOrNull()
                val finalResults = if (range == UsageRange.All && globalEarliest != null) {
                    val wantedFrom = calendar.range(UsageRange.All, todayMs, globalEarliest).from
                    coroutineScope {
                        initialResults.map { res ->
                            val host = onlineHosts.firstOrNull { it.id == res.hostId }
                            if (host != null && res.page != null && res.page.range.from > wantedFrom) {
                                async {
                                    val expanded = fetchHostSummaryPage(host, range, usageScope, todayMs, globalEarliest)
                                    if (expanded.page != null) expanded else res
                                }
                            } else {
                                async { res }
                            }
                        }.awaitAll()
                    }
                } else {
                    initialResults
                }
                if (!isCurrentGeneration(gen)) return@launch

                commitSummaryResults(
                    gen = gen,
                    requestKey = requestKey,
                    hosts = hosts,
                    range = range,
                    usageScope = usageScope,
                    todayMs = todayMs,
                    finalResults = finalResults,
                    background = background,
                )
                committed = true
            } finally {
                val shouldTriggerPendingEvent = synchronized(stateLock) {
                    if (generation == gen) {
                        primaryInFlight = false
                        val pending = pendingEventRefresh
                        pendingEventRefresh = false
                        pending
                    } else {
                        false
                    }
                }
                if (!committed && isCurrentGeneration(gen)) {
                    _state.update { cur ->
                        if (cur.activeGeneration != gen || !cur.loading) cur
                        else cur.copy(loading = false)
                    }
                }
                if (shouldTriggerPendingEvent && isCurrentGeneration(gen)) {
                    scheduleCoalescedEventRefresh(expectedGeneration = gen)
                }
            }
        }

        val shouldStart = synchronized(stateLock) {
            if (generation == gen) {
                activeJob = launched
                true
            } else {
                false
            }
        }
        if (shouldStart) {
            launched.start()
        } else {
            launched.cancel()
        }
    }

    /**
     * Handles `usage.changed` / `usage.status` host push events without cancelling an in-flight
     * user range switch, coalescing bursts into a single follow-up refresh.
     */
    fun notifyHostEvent(eventName: String) {
        if (eventName != "usage.changed" && eventName != "usage.status") return
        val expectedGen: Long? = synchronized(stateLock) {
            val req = lastRequest ?: return
            if (req.hosts.none { it.isOnline }) return
            if (primaryInFlight) {
                pendingEventRefresh = true
                null
            } else {
                generation
            }
        }
        if (expectedGen != null) {
            scheduleCoalescedEventRefresh(expectedGeneration = expectedGen)
        }
    }

    /** Cancels all in-flight and scheduled work (e.g. when the Usage screen leaves composition). */
    fun cancel() {
        val prevActive: Job?
        val prevEvent: Job?
        val gen: Long
        synchronized(stateLock) {
            gen = ++generation
            prevActive = activeJob
            prevEvent = eventRefreshJob
            activeJob = null
            eventRefreshJob = null
            primaryInFlight = false
            pendingEventRefresh = false
        }
        prevEvent?.cancel()
        prevActive?.cancel()
        _state.update { cur ->
            if (!cur.loading) cur.copy(activeGeneration = gen)
            else cur.copy(loading = false, activeGeneration = gen)
        }
    }

    private fun isCurrentGeneration(gen: Long): Boolean = synchronized(stateLock) {
        generation == gen
    }

    private fun scheduleCoalescedEventRefresh(expectedGeneration: Long) {
        val prevEvent: Job?
        val nextEvent = scope.launch(start = CoroutineStart.LAZY) {
            if (eventCoalesceMs > 0L) {
                delay(eventCoalesceMs)
            }
            val req = synchronized(stateLock) {
                if (generation != expectedGeneration || primaryInFlight) return@launch
                lastRequest
            } ?: return@launch
            load(
                hosts = req.hosts,
                range = req.range,
                usageScope = req.usageScope,
                todayMs = req.todayMs,
                background = true,
            )
        }
        val shouldStart = synchronized(stateLock) {
            prevEvent = eventRefreshJob
            if (generation == expectedGeneration) {
                eventRefreshJob = nextEvent
                true
            } else {
                false
            }
        }
        prevEvent?.cancel()
        if (shouldStart) {
            nextEvent.start()
        } else {
            nextEvent.cancel()
        }
    }

    private suspend fun fetchHostSummaryPage(
        host: UsageHostTarget,
        usageRange: UsageRange,
        usageScope: UsageScope,
        todayMs: Double,
        seedFirst: Double?,
    ): HostSummaryFetchResult {
        var first = seedFirst
        var finalPage: UsagePageSnapshot? = null
        var lastErr: String? = null
        val heat = calendar.heatmapRange(todayMs)

        for (pass in 0 until 2) {
            val resolvedRange = calendar.range(usageRange, todayMs, first)
            val fullSpan = DayRange(
                from = min(resolvedRange.from, heat.from),
                to = max(resolvedRange.to, heat.to),
            )
            val starts = calendar.dayStarts(fullSpan)
            val clockR = calendar.clockRange(resolvedRange)
            val clockReq = ClockRequest(
                from = clockR.from,
                to = clockR.to,
                zones = calendar.clockZones(clockR.from, clockR.to),
            )

            // For fixed 1-day ranges (Today or 1-day Custom), run hourly breakdown concurrently with summary.
            val fetchHourlyConcurrently = usageRange != UsageRange.All && calendar.isOneDay(resolvedRange)
            val (sumRes, concurrentHourly) = if (fetchHourlyConcurrently) {
                val hStarts = calendar.hourStarts(resolvedRange)
                coroutineScope {
                    val sumJob = async {
                        runUsageRpc(summaryTimeoutMs, timeoutErrorMessage()) {
                            host.api.usageSummary(
                                dayStarts = starts,
                                from = resolvedRange.from,
                                to = resolvedRange.to,
                                scope = usageScope,
                                clock = clockReq,
                            )
                        }
                    }
                    val hourlyJob = async {
                        runUsageRpc(auxiliaryTimeoutMs, timeoutErrorMessage()) {
                            host.api.usageSummary(
                                dayStarts = hStarts,
                                from = resolvedRange.from,
                                to = resolvedRange.to,
                                scope = usageScope,
                                clock = null,
                            )
                        }.getOrNull()?.let { HourlyUsageSnapshot(starts = hStarts, summary = it) }
                    }
                    val sRes = sumJob.await()
                    val hSnap = if (sRes.isSuccess) {
                        hourlyJob.await()
                    } else {
                        hourlyJob.cancel()
                        null
                    }
                    sRes to hSnap
                }
            } else {
                val sRes = runUsageRpc(summaryTimeoutMs, timeoutErrorMessage()) {
                    host.api.usageSummary(
                        dayStarts = starts,
                        from = resolvedRange.from,
                        to = resolvedRange.to,
                        scope = usageScope,
                        clock = clockReq,
                    )
                }
                sRes to null
            }

            val sum = sumRes.getOrNull()
            if (sum == null) {
                lastErr = sumRes.exceptionOrNull()?.message?.takeIf { it.isNotBlank() }
                    ?: fallbackErrorMessage()
                break
            }
            val knownFirst = listOfNotNull(first, sum.first)
                .filter { it.isFinite() && it > 0.0 }
                .minOrNull()
            if (pass == 0 && calendar.range(usageRange, todayMs, knownFirst).from != resolvedRange.from) {
                first = knownFirst
                continue
            }
            val hourlySnap = if (fetchHourlyConcurrently) {
                concurrentHourly
            } else if (calendar.isOneDay(resolvedRange)) {
                val hStarts = calendar.hourStarts(resolvedRange)
                runUsageRpc(auxiliaryTimeoutMs, timeoutErrorMessage()) {
                    host.api.usageSummary(
                        dayStarts = hStarts,
                        from = resolvedRange.from,
                        to = resolvedRange.to,
                        scope = usageScope,
                        clock = null,
                    )
                }.getOrNull()?.let { HourlyUsageSnapshot(starts = hStarts, summary = it) }
            } else {
                null
            }
            finalPage = UsagePageSnapshot(
                calendar = calendar,
                todayMs = todayMs,
                starts = starts,
                range = resolvedRange,
                summary = sum,
                hourly = hourlySnap,
                clockRange = clockR,
            )
            lastErr = null
            break
        }

        return HostSummaryFetchResult(
            hostId = host.id,
            page = finalPage,
            error = lastErr,
        )
    }

    private fun commitSummaryResults(
        gen: Long,
        requestKey: UsageLoadKey,
        hosts: List<UsageHostTarget>,
        range: UsageRange,
        usageScope: UsageScope,
        todayMs: Double,
        finalResults: List<HostSummaryFetchResult>,
        background: Boolean,
    ) {
        val nowReadMs = clockMs()
        val onlinePagesById = mutableMapOf<String, UsagePageSnapshot>()
        var anyOnlineSuccess = false
        var firstOnlineError: String? = null

        for (res in finalResults) {
            if (res.page != null) {
                anyOnlineSuccess = true
                onlinePagesById[res.hostId] = res.page
                cache.saveLivePage(
                    hostId = res.hostId,
                    scope = usageScope,
                    range = range,
                    page = res.page,
                    status = null,
                    readAtMs = nowReadMs,
                )
            } else if (firstOnlineError == null) {
                firstOnlineError = res.error?.takeIf { it.isNotBlank() }
            }
        }

        val mergedInputs = mutableListOf<UsagePageSnapshot>()
        for (host in hosts) {
            val livePage = onlinePagesById[host.id]
            if (livePage != null) {
                mergedInputs.add(livePage)
            } else if (!host.isOnline) {
                cache.offlinePageForMixedHost(host.id, range, usageScope, todayMs)?.let {
                    mergedInputs.add(it)
                }
            }
        }

        val fixedTargetRange = if (range == UsageRange.All) {
            null
        } else {
            calendar.range(range, todayMs, null)
        }
        val mergedPage = mergeUsagePageSnapshots(mergedInputs, calendar, targetRange = fixedTargetRange)
        val nextStatuses = cache.statusesForHosts(hosts.map { it.id })

        _state.update { cur ->
            if (cur.activeGeneration != gen) return@update cur
            if (!anyOnlineSuccess && finalResults.isNotEmpty()) {
                val errorText = firstOnlineError ?: fallbackErrorMessage()
                if (background && cur.snapshotMatches(requestKey)) {
                    // Do not disrupt an already-loaded matching view on a transient background event refresh.
                    return@update cur.copy(
                        statuses = nextStatuses,
                        loading = false,
                    )
                }
                val nextSnapshot: UsagePageSnapshot?
                val nextSnapshotKey: UsageLoadKey?
                when {
                    mergedPage != null -> {
                        nextSnapshot = mergedPage
                        nextSnapshotKey = requestKey
                    }
                    cur.snapshotMatches(requestKey) -> {
                        // Preserve cached data only when it matches the exact requested range/scope/hosts.
                        nextSnapshot = cur.pageSnapshot
                        nextSnapshotKey = cur.snapshotKey
                    }
                    else -> {
                        // Never leave a previous range's snapshot frozen beneath a newly selected range.
                        nextSnapshot = null
                        nextSnapshotKey = null
                    }
                }
                cur.copy(
                    pageSnapshot = nextSnapshot,
                    snapshotKey = nextSnapshotKey,
                    statuses = nextStatuses,
                    loading = false,
                    loadError = errorText,
                )
            } else {
                cur.copy(
                    pageSnapshot = mergedPage,
                    snapshotKey = if (mergedPage != null) requestKey else null,
                    statuses = nextStatuses,
                    loading = false,
                    loadError = firstOnlineError,
                )
            }
        }
    }
}
