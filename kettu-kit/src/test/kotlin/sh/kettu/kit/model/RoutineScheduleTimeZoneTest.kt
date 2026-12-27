package sh.kettu.kit.model

import kotlinx.serialization.decodeFromString
import kotlinx.serialization.encodeToString
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime

class RoutineScheduleTimeZoneTest {

    @Test
    fun `RoutineList decodes host timeZone and falls back cleanly for legacy hosts`() {
        val modern = KettuJson.decodeFromString<RoutineList>(
            """{"routines":[],"problem":null,"timeZone":"Europe/Berlin"}""",
        )
        assertEquals("Europe/Berlin", modern.timeZone)

        val legacy = KettuJson.decodeFromString<RoutineList>(
            """{"routines":[],"problem":null}""",
        )
        assertNull(legacy.timeZone)
    }

    @Test
    fun `Once expiry and Weekly preview evaluate in host time zone rather than phone time zone`() {
        val shanghai = ZoneId.of("Asia/Shanghai")
        val berlin = ZoneId.of("Europe/Berlin")
        val resolved = resolveScheduleEvaluationZone(
            scheduleTimeZone = null,
            hostTimeZone = "Europe/Berlin",
            phoneZone = shanghai,
        )
        assertEquals(berlin, resolved.zoneId)
        assertEquals(ScheduleZoneSource.HOST, resolved.source)

        // Instant: 2026-12-26T10:00:00+08:00 (Shanghai) == 2026-12-26T03:00:00+01:00 (Berlin).
        // A "Once" routine for 2026-12-26T09:00 is ALREADY PAST in Shanghai (10:00 > 09:00),
        // but 6 HOURS IN THE FUTURE in Berlin (03:00 < 09:00)!
        val nowMs = Instant.parse("2026-12-26T02:00:00Z").toEpochMilli().toDouble()
        val onceNineAm = Schedule.Once("2026-12-26T09:00")

        assertNotNull(onceNineAm.problem(nowMs, shanghai), "In phone zone (Shanghai), 09:00 is already past")
        assertNull(onceNineAm.problem(nowMs, resolved.zoneId), "In host zone (Berlin), 09:00 is still valid")

        val nextBerlin = onceNineAm.nextThreeRuns(nowMs, resolved.zoneId)
        assertEquals(1, nextBerlin.size)
        val expectedBerlinInstant = ZonedDateTime.of(2026, 12, 26, 9, 0, 0, 0, berlin).toInstant().toEpochMilli().toDouble()
        assertEquals(expectedBerlinInstant, nextBerlin[0].at)

        // Conversely, 2026-12-26T02:30 is already past in Berlin (03:00) even if phone were in America/New_York (21:00 prev day).
        val newYork = ZoneId.of("America/New_York")
        val oncePastInBerlin = Schedule.Once("2026-12-26T02:30")
        assertNull(oncePastInBerlin.problem(nowMs, newYork))
        assertEquals(ScheduleProblem.Reason.Past, oncePastInBerlin.problem(nowMs, berlin)?.reason)
    }

    @Test
    fun `DST spring-forward gap and fall-back overlap are evaluated in host time zone across continents`() {
        val shanghai = ZoneId.of("Asia/Shanghai") // No DST
        val berlin = ZoneId.of("Europe/Berlin") // DST transitions: 2026-03-29 02:00->03:00, 2026-10-25 03:00->02:00

        // 1. Spring-forward gap in Berlin: 2026-03-29 02:30 does not exist in Europe/Berlin (shifts to 03:00 CEST = 01:00Z with Shift.GAP),
        //    whereas Asia/Shanghai has no DST and would report shift = null.
        val beforeSpringGapMs = Instant.parse("2026-03-28T12:00:00Z").toEpochMilli().toDouble()
        val springGapOnce = Schedule.Once("2026-03-29T02:30")

        val berlinSpringRun = springGapOnce.nextRuns(beforeSpringGapMs, count = 1, zoneId = berlin).single()
        assertEquals(ScheduledRun.Shift.GAP, berlinSpringRun.shift)
        assertEquals(Instant.parse("2026-03-29T01:00:00Z").toEpochMilli().toDouble(), berlinSpringRun.at)

        val shanghaiSpringRun = springGapOnce.nextRuns(beforeSpringGapMs, count = 1, zoneId = shanghai).single()
        assertNull(shanghaiSpringRun.shift)

        // 2. Fall-back overlap in Berlin: 2026-10-25 02:30 occurs twice in Europe/Berlin (picks first occurrence = 00:30Z with Shift.OVERLAP).
        val beforeFallOverlapMs = Instant.parse("2026-10-24T12:00:00Z").toEpochMilli().toDouble()
        val fallOverlapOnce = Schedule.Once("2026-10-25T02:30")

        val berlinFallRun = fallOverlapOnce.nextRuns(beforeFallOverlapMs, count = 1, zoneId = berlin).single()
        assertEquals(ScheduledRun.Shift.OVERLAP, berlinFallRun.shift)
        assertEquals(Instant.parse("2026-10-25T00:30:00Z").toEpochMilli().toDouble(), berlinFallRun.at)

        // 3. Weekly routine crossing Europe/Berlin spring-forward shifts UTC instant by 1 hour between winter (CET +01) and summer (CEST +02).
        val dailyNineAm = Schedule.Weekly(days = listOf(0, 1, 2, 3, 4, 5, 6), time = "09:00")
        val runsAcrossDst = dailyNineAm.nextThreeRuns(
            after = Instant.parse("2026-03-28T07:00:00Z").toEpochMilli().toDouble(),
            zoneId = berlin,
        )
        assertEquals(3, runsAcrossDst.size)
        // Mar 28 09:00 CET = 08:00Z; Mar 29 09:00 CEST = 07:00Z (23h gap!); Mar 30 09:00 CEST = 07:00Z (24h gap)
        assertEquals(Instant.parse("2026-03-28T08:00:00Z").toEpochMilli().toDouble(), runsAcrossDst[0].at)
        assertEquals(Instant.parse("2026-03-29T07:00:00Z").toEpochMilli().toDouble(), runsAcrossDst[1].at)
        assertEquals(Instant.parse("2026-03-30T07:00:00Z").toEpochMilli().toDouble(), runsAcrossDst[2].at)
    }

    @Test
    fun `explicit schedule timeZone round-trips in JSON and overrides host timeZone`() {
        val zonedWeekly = Schedule.Weekly(days = listOf(1, 3, 5), time = "09:00", timeZone = "America/New_York")
        val encoded = KettuJson.encodeToString<Schedule>(zonedWeekly)
        val decoded = KettuJson.decodeFromString<Schedule>(encoded)
        assertEquals(zonedWeekly, decoded)

        val resolved = resolveScheduleEvaluationZone(
            scheduleTimeZone = decoded.timeZone,
            hostTimeZone = "Europe/Berlin",
            phoneZone = ZoneId.of("Asia/Shanghai"),
        )
        assertEquals(ZoneId.of("America/New_York"), resolved.zoneId)
        assertEquals(ScheduleZoneSource.SCHEDULE, resolved.source)

        // Legacy host with neither schedule.timeZone nor hostTimeZone falls back to phone zone explicitly.
        val legacyResolved = resolveScheduleEvaluationZone(
            scheduleTimeZone = null,
            hostTimeZone = null,
            phoneZone = ZoneId.of("Asia/Shanghai"),
        )
        assertEquals(ZoneId.of("Asia/Shanghai"), legacyResolved.zoneId)
        assertEquals(ScheduleZoneSource.PHONE_FALLBACK, legacyResolved.source)
    }
}
