package cn.sparkon.tutti.ui.usage

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.SupervisorJob
import kotlinx.coroutines.cancel
import kotlinx.coroutines.delay
import kotlinx.coroutines.flow.Flow
import kotlinx.coroutines.flow.emptyFlow
import kotlinx.coroutines.runBlocking
import kotlinx.coroutines.withTimeout
import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.core.HostChannel
import sh.kettu.kit.core.HostEvent
import sh.kettu.kit.core.HostRpcException
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.model.ClockRequest
import sh.kettu.kit.model.DayUsage
import sh.kettu.kit.model.ModelUsage
import sh.kettu.kit.model.ProjectUsage
import sh.kettu.kit.model.TokenParts
import sh.kettu.kit.model.UsageCalendar
import sh.kettu.kit.model.UsageLogStatus
import sh.kettu.kit.model.UsageMetric
import sh.kettu.kit.model.UsageRange
import sh.kettu.kit.model.UsageScope
import sh.kettu.kit.model.UsageStatus
import sh.kettu.kit.model.UsageSummary
import sh.kettu.kit.model.UsageTotal
import java.time.LocalDate
import java.time.ZoneId
import java.util.Collections
import java.util.concurrent.atomic.AtomicInteger

class UsagePageCoordinatorTest {

    private val utcZone = ZoneId.of("UTC")
    private val calendar = UsageCalendar(zoneId = utcZone)
    private val todayMs = LocalDate.of(2026, 12, 17)
        .atStartOfDay(utcZone)
        .toInstant()
        .toEpochMilli()
        .toDouble()

    private fun summaryForRange(
        dayStarts: List<Double>,
        from: Double,
        to: Double,
        tokens: Long,
        modelName: String = "claude-opus-4-6",
        first: Double? = null,
    ): UsageSummary {
        val targetIndex = dayStarts.indexOfLast { it >= from && it < to }.coerceAtLeast(0)
        return UsageSummary(
            days = listOf(
                DayUsage(
                    day = targetIndex,
                    agentId = "claude-code",
                    parts = TokenParts(input = tokens, requests = 10L, turns = 2L, cost = 1.5),
                ),
            ),
            models = listOf(
                ModelUsage(
                    agentId = "claude-code",
                    model = modelName,
                    parts = TokenParts(input = tokens, requests = 10L, turns = 2L, cost = 1.5),
                ),
            ),
            projects = listOf(
                ProjectUsage(
                    agentId = "claude-code",
                    project = "/work/kettu",
                    parts = TokenParts(input = tokens, requests = 10L, turns = 2L, cost = 1.5),
                ),
            ),
            first = first ?: calendar.addDays(-120, todayMs),
            agents = listOf("claude-code"),
            pricesAsOf = "2026-12-01",
        )
    }

    private fun statusAt(syncedAtMs: Double): UsageStatus = UsageStatus(
        fromComputer = true,
        logs = listOf(UsageLogStatus(agentId = "claude-code", rows = 100L, syncedAt = syncedAtMs)),
    )

    private suspend fun awaitState(
        coordinator: UsagePageCoordinator,
        timeoutMs: Long = 2_000L,
        predicate: (UsagePageUiState) -> Boolean,
    ): UsagePageUiState = withTimeout(timeoutMs) {
        while (!predicate(coordinator.state.value)) {
            delay(5L)
        }
        coordinator.state.value
    }

    private class FakeUsageApi(
        private val onSummary: suspend (List<Double>, Double, Double, UsageScope, ClockRequest?) -> UsageSummary,
        private val onTotal: suspend (Double, Double) -> UsageTotal = { _, _ -> UsageTotal(total = 1_000L) },
        private val onStatus: suspend () -> UsageStatus = { UsageStatus(fromComputer = true) },
    ) : UsageHostApi {
        val summaryCalls = AtomicInteger(0)
        val totalCalls = AtomicInteger(0)
        val statusCalls = AtomicInteger(0)

        override suspend fun usageSummary(
            dayStarts: List<Double>,
            from: Double,
            to: Double,
            scope: UsageScope,
            clock: ClockRequest?,
        ): UsageSummary {
            summaryCalls.incrementAndGet()
            return onSummary(dayStarts, from, to, scope, clock)
        }

        override suspend fun usageTotal(from: Double, to: Double): UsageTotal {
            totalCalls.incrementAndGet()
            return onTotal(from, to)
        }

        override suspend fun usageStatus(): UsageStatus {
            statusCalls.incrementAndGet()
            return onStatus()
        }
    }

    @Test
    fun `switching time ranges updates snapshot and refreshes stale cached 30d snapshot`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            var generation30d = 1
            var syncedAt = 1_766_001_000_000.0
            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, clock ->
                    val spanDays = calendar.days(from, to)
                    if (clock == null) {
                        // Hourly summary for Today.
                        UsageSummary(
                            days = listOf(DayUsage(day = 9, agentId = "claude-code", parts = TokenParts(input = 196_200_000L))),
                            agents = listOf("claude-code"),
                        )
                    } else {
                        val tokens = when (spanDays) {
                            1 -> 196_200_000L
                            7 -> 837_600_000L
                            30 -> if (generation30d == 1) 2_540_000_000L else 2_570_000_000L
                            90 -> 5_990_000_000L
                            else -> 9_000_000_000L
                        }
                        summaryForRange(starts, from, to, tokens)
                    }
                },
                onStatus = { statusAt(syncedAt) },
            )
            val host = UsageHostTarget(id = "host-win", isOnline = true, api = api)

            // Initial visit at 23:10 caches 30d (2.54B, Synced 23:10).
            val firstVisit = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)
            firstVisit.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            val initial = awaitState(firstVisit) { !it.loading && it.pageSnapshot != null && it.statuses.isNotEmpty() }
            assertEquals(2_540_000_000L, calendar.figures(initial.pageSnapshot!!.dayTotals(null), initial.pageSnapshot!!.range).tokens)
            assertEquals(1_766_001_000_000.0, initial.statuses.single().syncedAt)
            firstVisit.cancel()

            // Re-entry 38 minutes later with fresh host data (2.57B, Synced 23:37) and range switches.
            generation30d = 2
            syncedAt = 1_766_002_620_000.0
            val revisit = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)
            revisit.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            val refreshed30 = awaitState(revisit) {
                !it.loading &&
                    it.pageSnapshot != null &&
                    calendar.figures(it.pageSnapshot!!.dayTotals(null), it.pageSnapshot!!.range).tokens == 2_570_000_000L &&
                    it.statuses.firstOrNull()?.syncedAt == 1_766_002_620_000.0
            }
            assertNull(refreshed30.loadError)
            assertEquals(30, calendar.days(refreshed30.pageSnapshot!!.range.from, refreshed30.pageSnapshot!!.range.to))

            // Switch to 90d -> Today -> 7d.
            revisit.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            val state90 = awaitState(revisit) { !it.loading && it.snapshotKey?.range == UsageRange.Days(90) }
            assertEquals(90, calendar.days(state90.pageSnapshot!!.range.from, state90.pageSnapshot!!.range.to))
            assertEquals(5_990_000_000L, calendar.figures(state90.pageSnapshot!!.dayTotals(null), state90.pageSnapshot!!.range).tokens)

            revisit.load(listOf(host), UsageRange.Days(1), UsageScope.COMPUTER, todayMs)
            val stateToday = awaitState(revisit) { !it.loading && it.snapshotKey?.range == UsageRange.Days(1) }
            assertEquals(1, calendar.days(stateToday.pageSnapshot!!.range.from, stateToday.pageSnapshot!!.range.to))
            assertEquals(196_200_000L, calendar.figures(stateToday.pageSnapshot!!.dayTotals(null), stateToday.pageSnapshot!!.range).tokens)
            assertNotNull(stateToday.pageSnapshot!!.hourly)

            revisit.load(listOf(host), UsageRange.Days(7), UsageScope.COMPUTER, todayMs)
            val state7 = awaitState(revisit) { !it.loading && it.snapshotKey?.range == UsageRange.Days(7) }
            assertEquals(7, calendar.days(state7.pageSnapshot!!.range.from, state7.pageSnapshot!!.range.to))
            assertEquals(837_600_000L, calendar.figures(state7.pageSnapshot!!.dayTotals(null), state7.pageSnapshot!!.range).tokens)
            revisit.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `loading stays true while refreshing non-empty cached snapshot and while switching ranges`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val gate = CompletableDeferred<Unit>()
            var blockSummary = false
            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    if (blockSummary) gate.await()
                    summaryForRange(starts, from, to, tokens = 2_540_000_000L)
                },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)

            // Seed 30d with non-zero tokens.
            coordinator.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            awaitState(coordinator) { !it.loading && it.pageSnapshot != null }

            // Start a slow switch to 90d while prior 30d snapshot has > 0 tokens.
            blockSummary = true
            coordinator.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            assertTrue(coordinator.state.value.loading)
            assertNotNull(coordinator.state.value.pageSnapshot)
            assertNull(coordinator.state.value.loadError)

            gate.complete(Unit)
            val settled = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(90) }
            assertFalse(settled.loading)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `slow or hung usage status and total never block pageSnapshot commitment`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val statusGate = CompletableDeferred<UsageStatus>()
            val totalGate = CompletableDeferred<UsageTotal>()
            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    val span = calendar.days(from, to)
                    summaryForRange(starts, from, to, tokens = span * 1_000_000L)
                },
                onTotal = { _, _ -> totalGate.await() },
                onStatus = { statusGate.await() },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(
                scope = scope,
                calendar = calendar,
                cache = cache,
                summaryTimeoutMs = 2_000L,
                auxiliaryTimeoutMs = 2_000L,
            )

            // Even while usage.status and usage.total are suspended, usage.summary commits immediately.
            coordinator.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            val committed = awaitState(coordinator, timeoutMs = 500L) {
                !it.loading && it.snapshotKey?.range == UsageRange.Days(90)
            }
            assertNull(committed.loadError)
            assertEquals(90_000_000L, calendar.figures(committed.pageSnapshot!!.dayTotals(null), committed.pageSnapshot!!.range).tokens)
            assertTrue(committed.statuses.isEmpty())

            // Late usage.status & usage.total update state progressively without touching pageSnapshot.
            statusGate.complete(statusAt(1_766_002_620_000.0))
            totalGate.complete(UsageTotal(total = 42_000L))
            val updated = awaitState(coordinator, timeoutMs = 500L) {
                it.statuses.firstOrNull()?.syncedAt == 1_766_002_620_000.0 &&
                    it.todayByHost["host-1"]?.total?.total == 42_000L
            }
            assertEquals(90_000_000L, calendar.figures(updated.pageSnapshot!!.dayTotals(null), updated.pageSnapshot!!.range).tokens)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `hung usage summary times out clears stale previous-range snapshot and surfaces error`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            var hangNext = false
            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    if (hangNext) {
                        CompletableDeferred<UsageSummary>().await()
                    } else {
                        summaryForRange(starts, from, to, tokens = 2_540_000_000L)
                    }
                },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(
                scope = scope,
                calendar = calendar,
                cache = cache,
                summaryTimeoutMs = 80L,
                auxiliaryTimeoutMs = 80L,
                timeoutErrorMessage = { "Usage request timed out" },
                fallbackErrorMessage = { "Could not load usage data" },
            )

            // Seed 30d snapshot first.
            coordinator.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            val loaded30 = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(30) }
            assertNotNull(loaded30.pageSnapshot)

            // Switch to 90d while host hangs -> timeout must surface error and clear stale 30d snapshot.
            hangNext = true
            coordinator.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            val timedOut = awaitState(coordinator, timeoutMs = 1_500L) { !it.loading }
            assertEquals("Usage request timed out", timedOut.loadError)
            assertNull(timedOut.pageSnapshot)
            assertNull(timedOut.snapshotKey)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `failed range switch clears mismatched snapshot while failed same-range refresh preserves matching cache`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            var failAll = false
            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    if (failAll) throw HostRpcException("internal", "usage db busy")
                    summaryForRange(starts, from, to, tokens = 2_540_000_000L)
                },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(
                scope = scope,
                calendar = calendar,
                cache = cache,
                fallbackErrorMessage = { "Could not load usage data" },
            )

            // Load 30d successfully.
            coordinator.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(30) }

            // Switch to Today and fail -> mismatched 30d snapshot must be cleared and error shown.
            failAll = true
            coordinator.load(listOf(host), UsageRange.Days(1), UsageScope.COMPUTER, todayMs)
            val failedToday = awaitState(coordinator) { !it.loading }
            assertEquals("usage db busy", failedToday.loadError)
            assertNull(failedToday.pageSnapshot)

            // Switch back to 30d (exact cache exists) and fail -> matching 30d snapshot stays alongside error.
            coordinator.load(listOf(host), UsageRange.Days(30), UsageScope.COMPUTER, todayMs)
            val failed30 = awaitState(coordinator) { !it.loading }
            assertEquals("usage db busy", failed30.loadError)
            assertNotNull(failed30.pageSnapshot)
            assertEquals(30, calendar.days(failed30.pageSnapshot!!.range.from, failed30.pageSnapshot!!.range.to))
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `rapid range switches cancel prior fetches promptly without swallowing cancellation and commit latest generation`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val started90 = CompletableDeferred<Unit>()
            val cancelled90 = CompletableDeferred<Boolean>()
            val gate90 = CompletableDeferred<UsageSummary>()
            val gate7 = CompletableDeferred<UsageSummary>()
            val cancelledEvents = Collections.synchronizedList(mutableListOf<Int>())

            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    val span = calendar.days(from, to)
                    when (span) {
                        90 -> {
                            started90.complete(Unit)
                            try {
                                gate90.await()
                            } catch (e: CancellationException) {
                                cancelledEvents.add(90)
                                cancelled90.complete(true)
                                throw e
                            }
                        }
                        7 -> gate7.await()
                        else -> summaryForRange(starts, from, to, tokens = span * 100L)
                    }
                },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)

            // Start 90d and wait until its usage.summary RPC is in flight.
            coordinator.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            withTimeout(1_000L) { started90.await() }
            val gen90 = coordinator.state.value.activeGeneration

            // Switch immediately to 7d -> 90d must be cancelled cleanly while loading stays true for 7d.
            coordinator.load(listOf(host), UsageRange.Days(7), UsageScope.COMPUTER, todayMs)
            assertTrue(withTimeout(1_000L) { cancelled90.await() })
            assertTrue(coordinator.state.value.loading)
            assertTrue(coordinator.state.value.activeGeneration > gen90)

            // Even if 90d's deferred resolves late, 7d remains in control and commits cleanly.
            val span7 = calendar.range(UsageRange.Days(7), todayMs, null)
            val starts = calendar.dayStarts(calendar.heatmapRange(todayMs))
            gate90.complete(summaryForRange(starts, calendar.range(UsageRange.Days(90), todayMs, null).from, span7.to, tokens = 999L))
            gate7.complete(summaryForRange(starts, span7.from, span7.to, tokens = 777L))

            val finalState = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(7) }
            assertEquals(7, calendar.days(finalState.pageSnapshot!!.range.from, finalState.pageSnapshot!!.range.to))
            assertEquals(777L, calendar.figures(finalState.pageSnapshot!!.dayTotals(null), finalState.pageSnapshot!!.range).tokens)
            assertEquals(listOf(90), cancelledEvents)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `mixed online and offline hosts never widen Today to 7d and drop stale offline breakdowns`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val yesterdayMs = calendar.addDays(-1, todayMs)
            val fullYesterday = calendar.heatmapRange(yesterdayMs)
            val startsYesterday = calendar.dayStarts(fullYesterday)
            val range30Yesterday = calendar.range(UsageRange.Days(30), yesterdayMs, null)
            val offlineSavedYesterday = sh.kettu.kit.model.UsagePageSnapshot(
                calendar = calendar,
                todayMs = yesterdayMs,
                starts = startsYesterday,
                range = range30Yesterday,
                summary = summaryForRange(startsYesterday, range30Yesterday.from, range30Yesterday.to, tokens = 5_000L, modelName = "stale-30d-model"),
            )
            cache.saveLivePage(
                hostId = "host-offline",
                scope = UsageScope.COMPUTER,
                range = UsageRange.Days(30),
                page = offlineSavedYesterday,
                status = statusAt(1_765_900_000_000.0),
                readAtMs = 1_765_900_000_000.0,
            )

            val onlineApi = FakeUsageApi(
                onSummary = { starts, from, to, _, clock ->
                    if (clock == null) {
                        UsageSummary(
                            days = listOf(DayUsage(day = 10, agentId = "codex", parts = TokenParts(input = 300L))),
                            agents = listOf("codex"),
                        )
                    } else {
                        summaryForRange(starts, from, to, tokens = 300L, modelName = "live-today-model")
                    }
                },
                onStatus = { statusAt(1_766_002_620_000.0) },
            )
            val hosts = listOf(
                UsageHostTarget(id = "host-online", isOnline = true, api = onlineApi),
                UsageHostTarget(id = "host-offline", isOnline = false, api = FakeUsageApi(onSummary = { _, _, _, _, _ -> error("offline") })),
            )

            val coordinator = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)

            // On Today, yesterday's offline cache is omitted so range stays 1d with online hourly bars preserved.
            coordinator.load(hosts, UsageRange.Days(1), UsageScope.COMPUTER, todayMs)
            val todayState = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(1) }
            val todaySnap = todayState.pageSnapshot!!
            assertEquals(1, calendar.days(todaySnap.range.from, todaySnap.range.to))
            assertNotNull(todaySnap.hourly)
            assertEquals(listOf("live-today-model"), todaySnap.summary.models.map { it.model })

            // On 7d, offline cache from yesterday slices to exact 7d relative to todayMs (not 8d) and drops stale 30d models.
            coordinator.load(hosts, UsageRange.Days(7), UsageScope.COMPUTER, todayMs)
            val state7d = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.Days(7) }
            val snap7d = state7d.pageSnapshot!!
            assertEquals(7, calendar.days(snap7d.range.from, snap7d.range.to))
            assertEquals(listOf("live-today-model"), snap7d.summary.models.map { it.model })
            val figs7d = calendar.figures(snap7d.dayTotals(null), snap7d.range, UsageMetric.TOKENS, UsageScope.COMPUTER)
            assertEquals(5_300L, figs7d.tokens)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `all offline hosts fall back Today to 7d and clear stale breakdowns`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val full = calendar.heatmapRange(todayMs)
            val starts = calendar.dayStarts(full)
            val range30 = calendar.range(UsageRange.Days(30), todayMs, null)
            cache.saveLivePage(
                hostId = "host-1",
                scope = UsageScope.COMPUTER,
                range = UsageRange.Days(30),
                page = sh.kettu.kit.model.UsagePageSnapshot(
                    calendar = calendar,
                    todayMs = todayMs,
                    starts = starts,
                    range = range30,
                    summary = summaryForRange(starts, range30.from, range30.to, tokens = 12_000L),
                ),
                status = statusAt(1_766_001_000_000.0),
                readAtMs = 1_766_001_000_000.0,
            )

            val offlineHost = UsageHostTarget(
                id = "host-1",
                isOnline = false,
                api = FakeUsageApi(onSummary = { _, _, _, _, _ -> error("must not call offline") }),
            )
            val coordinator = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)
            coordinator.load(listOf(offlineHost), UsageRange.Days(1), UsageScope.COMPUTER, todayMs)

            val st = coordinator.state.value
            assertFalse(st.loading)
            assertNull(st.loadError)
            assertEquals(UsageRange.Days(7), st.effectiveRangeOverride)
            assertNotNull(st.pageSnapshot)
            assertEquals(7, calendar.days(st.pageSnapshot!!.range.from, st.pageSnapshot!!.range.to))
            assertTrue(st.pageSnapshot!!.summary.models.isEmpty())
            assertTrue(st.pageSnapshot!!.summary.projects.isEmpty())
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `host usage events coalesce without cancelling an in-flight range switch`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val firstSummaryStarted = CompletableDeferred<Unit>()
            val firstSummaryGate = CompletableDeferred<Unit>()
            val summaryCount = AtomicInteger(0)

            val api = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    val callNum = summaryCount.incrementAndGet()
                    if (callNum == 1) {
                        firstSummaryStarted.complete(Unit)
                        firstSummaryGate.await()
                    }
                    summaryForRange(starts, from, to, tokens = callNum * 1_000L)
                },
            )
            val host = UsageHostTarget(id = "host-1", isOnline = true, api = api)
            val coordinator = UsagePageCoordinator(
                scope = scope,
                calendar = calendar,
                cache = cache,
                eventCoalesceMs = 30L,
            )

            coordinator.load(listOf(host), UsageRange.Days(90), UsageScope.COMPUTER, todayMs)
            withTimeout(1_000L) { firstSummaryStarted.await() }

            // Burst of usage.status / usage.changed events while 90d is in flight must not cancel it.
            coordinator.notifyHostEvent("usage.status")
            coordinator.notifyHostEvent("usage.changed")
            coordinator.notifyHostEvent("usage.status")
            assertEquals(1, summaryCount.get())

            // Release the first summary; it commits first, then triggers exactly one coalesced refresh.
            firstSummaryGate.complete(Unit)
            val refreshed = awaitState(coordinator, timeoutMs = 1_500L) {
                !it.loading &&
                    it.pageSnapshot != null &&
                    calendar.figures(it.pageSnapshot!!.dayTotals(null), it.pageSnapshot!!.range).tokens == 2_000L
            }
            assertEquals(2, summaryCount.get())
            assertNull(refreshed.loadError)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `All range two-pass expansion and catch-up preserve valid host snapshot when catch-up fails`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val cache = UsageSessionCacheStore()
            val earliestA = calendar.addDays(-180, todayMs)
            val earliestB = calendar.addDays(-20, todayMs)
            val hostBCalls = AtomicInteger(0)

            val apiA = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    summaryForRange(starts, from, to, tokens = 10_000L, first = earliestA)
                },
            )
            val apiB = FakeUsageApi(
                onSummary = { starts, from, to, _, _ ->
                    val n = hostBCalls.incrementAndGet()
                    // Pass 0 (initial) & Pass 1 (own 20d) succeed; catch-up pass (to 180d) fails.
                    if (n >= 3) throw HostRpcException("internal", "temporary catch-up failure")
                    summaryForRange(starts, from, to, tokens = 4_000L, first = earliestB)
                },
            )
            val hosts = listOf(
                UsageHostTarget(id = "host-a", isOnline = true, api = apiA),
                UsageHostTarget(id = "host-b", isOnline = true, api = apiB),
            )
            val coordinator = UsagePageCoordinator(scope = scope, calendar = calendar, cache = cache)
            coordinator.load(hosts, UsageRange.All, UsageScope.COMPUTER, todayMs)

            val settled = awaitState(coordinator) { !it.loading && it.snapshotKey?.range == UsageRange.All }
            assertNull(settled.loadError)
            val snap = settled.pageSnapshot!!
            assertEquals(earliestA, snap.range.from)
            assertEquals(14_000L, calendar.figures(snap.dayTotals(null), snap.range).tokens)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }

    @Test
    fun `HostClientUsageApi decodes real wire payloads and surfaces cancellation cleanly`(): Unit = runBlocking {
        val scope = CoroutineScope(SupervisorJob() + Dispatchers.Default)
        try {
            val fakeChannel = object : HostChannel {
                override val events: Flow<HostEvent> = emptyFlow()

                override suspend fun request(method: String, params: JsonObject): JsonElement = when (method) {
                    "usage.summary" -> KettuJson.parseToJsonElement(
                        """
                        {
                          "days": [{ "day": 0, "agentId": "claude-code", "input": 4200, "requests": 3 }],
                          "clock": [{ "hour": 8, "agentId": "claude-code", "input": 4200 }],
                          "models": [{ "agentId": "claude-code", "model": null, "input": 4200 }],
                          "projects": [{ "agentId": "claude-code", "project": "/work/repo", "input": 4200 }],
                          "agents": ["claude-code"],
                          "pricesAsOf": "2026-12-01"
                        }
                        """.trimIndent(),
                    )
                    "usage.total" -> KettuJson.parseToJsonElement(
                        """{ "total": 4200, "byAgent": { "claude-code": 4200 }, "requests": 3, "turns": 1 }""",
                    )
                    "usage.status" -> KettuJson.parseToJsonElement(
                        """{ "fromComputer": true, "logs": [{ "agentId": "claude-code", "rows": 3, "syncedAt": 1766002620000 }] }""",
                    )
                    else -> error("unexpected method $method")
                }
            }
            val host = UsageHostTarget(
                id = "wire-host",
                isOnline = true,
                api = HostClientUsageApi(HostClient(fakeChannel)),
            )
            val coordinator = UsagePageCoordinator(
                scope = scope,
                calendar = calendar,
                cache = UsageSessionCacheStore(),
            )
            coordinator.load(listOf(host), UsageRange.Days(7), UsageScope.COMPUTER, todayMs)

            val st = awaitState(coordinator) {
                !it.loading && it.pageSnapshot != null && it.statuses.isNotEmpty() && it.todayByHost.containsKey("wire-host")
            }
            assertNull(st.loadError)
            assertEquals(1, st.pageSnapshot!!.summary.models.size)
            assertEquals("", st.pageSnapshot!!.summary.models.single().model)
            assertEquals(4_200L, st.todayByHost["wire-host"]?.total?.total)
            assertEquals(1_766_002_620_000.0, st.statuses.single().syncedAt)
            coordinator.cancel()
        } finally {
            scope.cancel()
        }
    }
}
