package sh.kettu.kit.model

import kotlinx.serialization.json.Json
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.time.LocalDate
import java.time.ZoneId

class UsageTypesTest {

    private val utcZone = ZoneId.of("UTC")
    private val calendar = UsageCalendar(zoneId = utcZone)

    @Test
    fun sixSegmentRangesMatchMobileHiFiOrder() {
        assertEquals(
            listOf(
                UsageRange.Days(1),
                UsageRange.Days(7),
                UsageRange.Days(30),
                UsageRange.Days(90),
                UsageRange.Days(365),
                UsageRange.All,
            ),
            UsageRange.segments,
        )
    }

    @Test
    fun tokenPartsSupportSixtyFourBitTotalsForLongRanges() {
        val raw = """
            {
              "input": 1800000000,
              "output": 900000000,
              "reasoning": 150000000,
              "cacheRead": 2500000000,
              "cacheWrite": 300000000,
              "requests": 42000,
              "turns": 18000,
              "cost": 1234.56,
              "unpricedTokens": 500000000,
              "cacheSaved": 420.25
            }
        """.trimIndent()
        val decoded = Json.decodeFromString(TokenParts.serializer(), raw)
        assertEquals(5_650_000_000L, decoded.total)
        assertTrue(decoded.total > Int.MAX_VALUE.toLong())

        val doubled = decoded + decoded
        assertEquals(11_300_000_000L, doubled.total)
        assertEquals(84_000L, doubled.requests)
        assertEquals(1_000_000_000L, doubled.unpricedTokens)
    }

    @Test
    fun calendarPresetsCoverAllSixTimeRangeSheetOptions() {
        val todayMs = LocalDate.of(2026, 6, 17).atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val presets = calendar.presets(todayMs)
        assertEquals(
            listOf(
                UsagePreset.Period.YESTERDAY,
                UsagePreset.Period.THIS_WEEK,
                UsagePreset.Period.LAST_WEEK,
                UsagePreset.Period.THIS_MONTH,
                UsagePreset.Period.LAST_MONTH,
                UsagePreset.Period.THIS_YEAR,
            ),
            presets.map { it.period },
        )
        assertTrue(presets.all { it.from <= it.to })
    }

    @Test
    fun ninetyDayYearAndAllRangesComputeExactSpans() {
        val today = LocalDate.of(2026, 6, 17)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val firstMs = LocalDate.of(2024, 3, 10).atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()

        val r90 = calendar.range(UsageRange.Days(90), todayMs, firstMs)
        assertEquals(90, calendar.days(r90.from, r90.to))

        val r365 = calendar.range(UsageRange.Days(365), todayMs, firstMs)
        assertEquals(365, calendar.days(r365.from, r365.to))

        val rAll = calendar.range(UsageRange.All, todayMs, firstMs)
        assertEquals(firstMs, rAll.from)
        assertTrue(calendar.days(rAll.from, rAll.to) > 800)
    }

    @Test
    fun offlineCachedUsagePageDefaultsTodayToSevenDaysAndSlicesLongRanges() {
        val today = LocalDate.of(2026, 6, 17)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val yearAgoMs = today.minusDays(364).atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val fullRange = DayRange(from = yearAgoMs, to = calendar.addDays(1, todayMs))
        val starts = calendar.dayStarts(fullRange)

        val saved = UsagePageSnapshot(
            calendar = calendar,
            todayMs = todayMs,
            starts = starts,
            range = fullRange,
            summary = UsageSummary(
                days = listOf(
                    DayUsage(day = starts.lastIndex - 1, agentId = "claude", parts = TokenParts(input = 1000L)),
                    DayUsage(day = starts.lastIndex - 40, agentId = "claude", parts = TokenParts(input = 5000L)),
                ),
                first = yearAgoMs,
                agents = listOf("claude"),
            ),
            hourly = HourlyUsageSnapshot(starts = listOf(todayMs, calendar.addDays(1, todayMs)), summary = UsageSummary()),
        )

        // Switching to Today offline falls back cleanly to 7d and drops stale hourly data.
        val offlineToday = offlineCachedUsagePage(saved, UsageRange.Days(1))
        assertEquals(7, calendar.days(offlineToday.range.from, offlineToday.range.to))
        assertNull(offlineToday.hourly)

        val offline90 = offlineCachedUsagePage(saved, UsageRange.Days(90))
        assertEquals(90, calendar.days(offline90.range.from, offline90.range.to))

        val offline1y = offlineCachedUsagePage(saved, UsageRange.Days(365))
        assertEquals(365, calendar.days(offline1y.range.from, offline1y.range.to))

        val offlineAll = offlineCachedUsagePage(saved, UsageRange.All)
        assertEquals(yearAgoMs, offlineAll.range.from)
    }

    @Test
    fun mergeUsagePageSnapshotsAlignsDifferentHistorySpansByTimestamp() {
        val today = LocalDate.of(2026, 6, 17)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val endMs = calendar.addDays(1, todayMs)

        // Host A has 10 days of history; Host B has only 3 days of history.
        val rangeA = DayRange(from = calendar.addDays(-9, todayMs), to = endMs)
        val startsA = calendar.dayStarts(rangeA)
        val pageA = UsagePageSnapshot(
            calendar = calendar,
            todayMs = todayMs,
            starts = startsA,
            range = rangeA,
            summary = UsageSummary(
                days = listOf(
                    DayUsage(day = 0, agentId = "claude", parts = TokenParts(input = 100L)),
                    DayUsage(day = 9, agentId = "claude", parts = TokenParts(input = 400L)),
                ),
                first = rangeA.from,
                agents = listOf("claude"),
            ),
        )

        val rangeB = DayRange(from = calendar.addDays(-2, todayMs), to = endMs)
        val startsB = calendar.dayStarts(rangeB)
        val pageB = UsagePageSnapshot(
            calendar = calendar,
            todayMs = todayMs,
            starts = startsB,
            range = rangeB,
            summary = UsageSummary(
                days = listOf(
                    DayUsage(day = 2, agentId = "claude", parts = TokenParts(input = 600L)),
                ),
                first = rangeB.from,
                agents = listOf("claude"),
            ),
        )

        val merged = mergeUsagePageSnapshots(listOf(pageA, pageB), calendar)
        assertNotNull(merged)
        val totals = merged!!.dayTotals(agent = null)
        // Day 0 (9 days ago) should keep Host A's 100 tokens untouched.
        assertEquals(100L, totals.first().total)
        // Today (last day) should sum Host A (400) + Host B (600) = 1000, aligned by timestamp.
        assertEquals(1000L, totals.last().total)
        assertEquals(rangeA.from, merged.summary.first)
    }

    @Test
    fun multiBillionUsageSummaryComputesTotalsCacheShareAndBreakdownsWithoutOverflow() {
        val today = LocalDate.of(2026, 12, 12)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val range = calendar.range(UsageRange.Days(90), todayMs, null)
        val starts = calendar.dayStarts(range)

        // Cumulative cacheRead across days exceeds Int.MAX_VALUE (~2.15B) and single rows exceed 5B.
        val rawSummary = """
            {
              "days": [
                {
                  "day": 10,
                  "agentId": "claude-code",
                  "input": 639700000,
                  "output": 63400000,
                  "cacheRead": 2700000000,
                  "cacheWrite": 13900,
                  "requests": 35128,
                  "turns": 1200,
                  "cost": 1800.5,
                  "cacheSaved": 14926.0
                },
                {
                  "day": 25,
                  "agentId": "codex",
                  "input": 2400000000,
                  "output": 400000000,
                  "reasoning": 100000000,
                  "cacheRead": 5200000000,
                  "cacheWrite": 50000000,
                  "requests": 40000,
                  "turns": 1800,
                  "cost": 2577.5,
                  "cacheSaved": 20000.0
                }
              ],
              "models": [
                {
                  "agentId": "claude-code",
                  "model": "claude-opus-4-6",
                  "input": 639700000,
                  "output": 63400000,
                  "cacheRead": 2700000000,
                  "cacheWrite": 13900,
                  "requests": 35128,
                  "turns": 1200,
                  "cost": 1800.5
                },
                {
                  "agentId": "codex",
                  "model": "gpt-5.3-codex",
                  "input": 2400000000,
                  "output": 400000000,
                  "reasoning": 100000000,
                  "cacheRead": 5200000000,
                  "cacheWrite": 50000000,
                  "requests": 40000,
                  "turns": 1800,
                  "cost": 2577.5
                }
              ],
              "projects": [
                {
                  "agentId": "claude-code",
                  "project": "/work/alpha",
                  "input": 639700000,
                  "output": 63400000,
                  "cacheRead": 2700000000,
                  "cacheWrite": 13900
                },
                {
                  "agentId": "codex",
                  "project": "/work/beta",
                  "input": 2400000000,
                  "output": 400000000,
                  "reasoning": 100000000,
                  "cacheRead": 5200000000,
                  "cacheWrite": 50000000
                }
              ],
              "agents": ["claude-code", "codex"]
            }
        """.trimIndent()

        val summary = Json.decodeFromString(UsageSummary.serializer(), rawSummary)
        val dayTotals = calendar.dayTotals(summary, starts, agent = null)
        val figures = calendar.figures(dayTotals, range, UsageMetric.TOKENS, UsageScope.COMPUTER)

        val expectedTotal = 3_403_113_900L + 8_150_000_000L
        assertEquals(expectedTotal, figures.tokens)
        assertEquals(expectedTotal, figures.parts.total)
        assertEquals(7_900_000_000L, figures.parts.cacheRead)
        assertEquals(3_039_700_000L, figures.parts.input)
        assertEquals(75_128L, figures.parts.requests)

        val expectedInputSide = 3_039_700_000L + 7_900_000_000L + 50_013_900L
        val expectedCacheShare = 7_900_000_000.0 / expectedInputSide.toDouble()
        assertNotNull(figures.cacheShare)
        assertEquals(expectedCacheShare, figures.cacheShare!!, 1e-9)
        assertTrue(figures.cacheShare!! in 0.0..1.0)

        // Breakdown rows preserve 64-bit totals and compute shares summing to 1.0.
        val agents = UsageCalendar.agentRows(summary, agent = null, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertEquals(2, agents.size)
        assertEquals(8_150_000_000L, agents[0].total)
        assertEquals(3_403_113_900L, agents[1].total)
        val shareSum = agents.sumOf { it.total.toDouble() / figures.tokens.toDouble() }
        assertEquals(1.0, shareSum, 1e-9)

        val models = UsageCalendar.modelRows(summary, agent = null, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertEquals(2, models.size)
        assertEquals(8_150_000_000L, models[0].total)

        val projects = UsageCalendar.projectRows(summary, agent = null, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertEquals(2, projects.size)
        assertEquals(expectedTotal, projects.sumOf { it.total })
    }

    @Test
    fun usageTotalAndPromptCacheDecodeMultiBillionLongCounters() {
        val rawUsageTotal = """
            {
              "total": 6400000000,
              "byAgent": {
                "claude-code": 4200000000,
                "codex": 2200000000.0
              },
              "requests": 120000,
              "turns": 45000,
              "cost": 4378.25,
              "unpricedTokens": 3100000000,
              "cacheSaved": 34926.5
            }
        """.trimIndent()
        val usageTotal = Json.decodeFromString(UsageTotal.serializer(), rawUsageTotal)
        assertEquals(6_400_000_000L, usageTotal.total)
        assertEquals(4_200_000_000L, usageTotal.byAgent["claude-code"])
        assertEquals(2_200_000_000L, usageTotal.byAgent["codex"])
        assertEquals(3_100_000_000L, usageTotal.unpricedTokens)
        assertEquals(120_000L, usageTotal.requests)
        assertEquals(45_000L, usageTotal.turns)

        val rawTokenTotals = """
            {
              "total": 6000000000,
              "input": 800000000,
              "output": 200000000,
              "cacheRead": 5000000000,
              "cacheWrite": 100000000
            }
        """.trimIndent()
        val tokenTotals = Json.decodeFromString(TokenTotals.serializer(), rawTokenTotals)
        assertEquals(6_000_000_000L, tokenTotals.total)
        assertEquals(5_000_000_000L, tokenTotals.cacheRead)

        val hit = promptCacheHitOf(tokenTotals)
        assertNotNull(hit)
        assertEquals(5_000_000_000L, hit!!.cacheRead)
        assertEquals(5_900_000_000L, hit.totalInput)
        assertEquals(5_000_000_000.0 / 5_900_000_000.0, hit.share, 1e-9)
        assertEquals(85, hit.percent)

        val rawRequestTokens = """
            {
              "input": 600000000,
              "cacheRead": 2600000000,
              "cacheWrite": 100000000,
              "output": 50000000
            }
        """.trimIndent()
        val reqTokens = Json.decodeFromString(RequestTokens.serializer(), rawRequestTokens)
        assertEquals(3_300_000_000L, reqTokens.inputTotal)
    }

    @Test
    fun figuresClampsCacheShareSafelyAgainstMalformedNegativeInputs() {
        val todayMs = LocalDate.of(2026, 12, 12).atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val range = DayRange(from = todayMs, to = calendar.addDays(1, todayMs))

        val negativeInputDay = DayTotal(
            day = todayMs,
            total = 200L,
            parts = TokenParts(input = -500L, cacheRead = 600L, output = 100L),
        )
        val figures = calendar.figures(listOf(negativeInputDay), range, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertNotNull(figures.cacheShare)
        assertEquals(1.0, figures.cacheShare!!, 1e-9)

        val negativeCacheReadDay = DayTotal(
            day = todayMs,
            total = 500L,
            parts = TokenParts(input = 800L, cacheRead = -300L),
        )
        val figuresNegCache = calendar.figures(listOf(negativeCacheReadDay), range, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertNotNull(figuresNegCache.cacheShare)
        assertEquals(0.0, figuresNegCache.cacheShare!!, 1e-9)
    }

    @Test
    fun offlineCachedUsagePageClearsStaleBreakdownsWhenRangeChangesAndPreservesWhenUnchanged() {
        val today = LocalDate.of(2026, 12, 17)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val fullSpan = calendar.heatmapRange(todayMs)
        val starts = calendar.dayStarts(fullSpan)
        val range30 = calendar.range(UsageRange.Days(30), todayMs, null)

        val saved30 = UsagePageSnapshot(
            calendar = calendar,
            todayMs = todayMs,
            starts = starts,
            range = range30,
            summary = UsageSummary(
                days = listOf(
                    DayUsage(day = starts.lastIndex - 1, agentId = "claude-code", parts = TokenParts(input = 100L)),
                    DayUsage(day = starts.lastIndex - 10, agentId = "claude-code", parts = TokenParts(input = 900L)),
                ),
                clock = listOf(HourUsage(hour = 10, agentId = "claude-code", parts = TokenParts(input = 1000L))),
                models = listOf(ModelUsage(agentId = "claude-code", model = "claude-opus-4-6", parts = TokenParts(input = 1000L))),
                projects = listOf(ProjectUsage(agentId = "claude-code", project = "/work/app", parts = TokenParts(input = 1000L))),
                agents = listOf("claude-code"),
            ),
        )

        // Same range preserves range-scoped models, projects, and clock.
        val sameRange = offlineCachedUsagePage(saved30, UsageRange.Days(30))
        assertEquals(range30, sameRange.range)
        assertEquals(1, sameRange.summary.models.size)
        assertEquals(1, sameRange.summary.projects.size)
        assertEquals(1, sameRange.summary.clock.size)

        // Re-slicing 30d cache to 7d clears stale 30d models/projects/clock while keeping daily rows.
        val sliced7 = offlineCachedUsagePage(saved30, UsageRange.Days(7))
        assertEquals(7, calendar.days(sliced7.range.from, sliced7.range.to))
        assertTrue(sliced7.summary.models.isEmpty())
        assertTrue(sliced7.summary.projects.isEmpty())
        assertTrue(sliced7.summary.clock.isEmpty())
        assertEquals(2, sliced7.summary.days.size)

        // Mixed-host Today slicing (fallbackTodayToSevenDays = false) keeps exact 1-day range and preserves clock (30d clockRange matches).
        val slicedToday = offlineCachedUsagePage(
            saved = saved30,
            requestedRange = UsageRange.Days(1),
            fallbackTodayToSevenDays = false,
            todayMs = todayMs,
        )
        assertEquals(1, calendar.days(slicedToday.range.from, slicedToday.range.to))
        assertTrue(slicedToday.summary.models.isEmpty())
        assertTrue(slicedToday.summary.projects.isEmpty())
        assertEquals(1, slicedToday.summary.clock.size)
    }

    @Test
    fun mergeUsagePageSnapshotsWithTargetRangeDoesNotWidenFixedRangeAndPreservesHourly() {
        val today = LocalDate.of(2026, 12, 18)
        val todayMs = today.atStartOfDay(utcZone).toInstant().toEpochMilli().toDouble()
        val yesterdayMs = calendar.addDays(-1, todayMs)
        val spanToday = calendar.heatmapRange(todayMs)
        val startsToday = calendar.dayStarts(spanToday)
        val spanYesterday = calendar.heatmapRange(yesterdayMs)
        val startsYesterday = calendar.dayStarts(spanYesterday)

        val range1d = calendar.range(UsageRange.Days(1), todayMs, null)
        val hourStarts = calendar.hourStarts(range1d)
        val onlinePage = UsagePageSnapshot(
            calendar = calendar,
            todayMs = todayMs,
            starts = startsToday,
            range = range1d,
            summary = UsageSummary(
                days = listOf(DayUsage(day = startsToday.lastIndex - 1, agentId = "codex", parts = TokenParts(input = 500L))),
                models = listOf(ModelUsage(agentId = "codex", model = "gpt-5.3-codex", parts = TokenParts(input = 500L))),
                agents = listOf("codex"),
            ),
            hourly = HourlyUsageSnapshot(
                starts = hourStarts,
                summary = UsageSummary(
                    days = listOf(DayUsage(day = 9, agentId = "codex", parts = TokenParts(input = 500L))),
                    agents = listOf("codex"),
                ),
            ),
        )

        // Offline host has a wider 7d snapshot; targetRange keeps merged snapshot strictly at Today (1d) with hourly intact.
        val offline7d = UsagePageSnapshot(
            calendar = calendar,
            todayMs = yesterdayMs,
            starts = startsYesterday,
            range = calendar.range(UsageRange.Days(7), yesterdayMs, null),
            summary = UsageSummary(
                days = listOf(DayUsage(day = startsYesterday.lastIndex - 1, agentId = "claude-code", parts = TokenParts(input = 200L))),
                agents = listOf("claude-code"),
            ),
        )

        val merged = mergeUsagePageSnapshots(listOf(onlinePage, offline7d), calendar, targetRange = range1d)
        assertNotNull(merged)
        assertEquals(range1d, merged!!.range)
        assertEquals(1, calendar.days(merged.range.from, merged.range.to))
        assertNotNull(merged.hourly)
        val figures = calendar.figures(merged.dayTotals(null), merged.range, UsageMetric.TOKENS, UsageScope.COMPUTER)
        assertEquals(500L, figures.tokens)
        assertEquals(1, figures.days)
    }

    @Test
    fun usageSummaryAndStatusDecodeNullModelAndFloatEncodedIntegers() {
        val rawSummary = """
            {
              "days": [{ "day": 2.0, "agentId": "claude-code", "input": 100 }],
              "clock": [{ "hour": 14.0, "agentId": "claude-code", "input": 100 }],
              "models": [{ "agentId": "claude-code", "model": null, "input": 100 }],
              "agents": ["claude-code"]
            }
        """.trimIndent()
        val summary = ModelJson.decodeFromString(UsageSummary.serializer(), rawSummary)
        assertEquals(2, summary.days.single().day)
        assertEquals(14, summary.clock.single().hour)
        assertEquals("", summary.models.single().model)

        val rawStatus = """
            {
              "fromComputer": true,
              "scanning": { "files": 12.0, "bytes": 4096.0, "doneFiles": 5.0, "doneBytes": 1024.0 },
              "logs": [{ "agentId": "claude-code", "rows": 250.0, "syncedAt": 1766000000000.0 }]
            }
        """.trimIndent()
        val status = ModelJson.decodeFromString(UsageStatus.serializer(), rawStatus)
        assertEquals(12, status.scanning?.files)
        assertEquals(5, status.scanning?.doneFiles)
        assertEquals(250L, status.logs.single().rows)
    }
}
