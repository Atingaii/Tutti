package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertThrows
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import java.time.Instant
import java.time.ZoneId
import java.time.ZonedDateTime

class RoutineCronParserTest {

    @Test
    fun `large cron step does not wrap negative or emit phantom runs`() {
        val cron = Cron.parse("0 1/2147483647 * * *")
        assertEquals(listOf(0), cron.minutes)
        assertEquals(listOf(1), cron.hours)

        val utc = ZoneId.of("UTC")
        val now = ZonedDateTime.of(2026, 12, 25, 0, 0, 0, 0, utc).toInstant().toEpochMilli().toDouble()
        val schedule = Schedule.CronExpr("0 1/2147483647 * * *")
        assertNull(schedule.problem(now, utc))

        val runs = schedule.nextRuns(after = now, count = 3, zoneId = utc)
        assertEquals(3, runs.size)
        for (run in runs) {
            val zdt = Instant.ofEpochMilli(run.at.toLong()).atZone(utc)
            assertEquals(1, zdt.hour, "Expected only 01:00 runs, got $zdt")
            assertEquals(0, zdt.minute)
        }
    }

    @Test
    fun `cron step and numeric field validation matches desktop schedule rules`() {
        // Steps larger than Int.MAX_VALUE still yield just the starting value, matching desktop JS Number().
        val hugeStep = Cron.parse("0 1/99999999999999999999 * * *")
        assertEquals(listOf(1), hugeStep.hours)

        val starHugeStep = Cron.parse("0 */2147483647 * * *")
        assertEquals(listOf(0), starHugeStep.hours)

        // All-digit field values exceeding Int.MAX_VALUE report Range (not Format), matching desktop.
        val rangeErr = assertThrows(ScheduleProblem::class.java) {
            Cron.parse("0 99999999999 * * *")
        }
        assertEquals(ScheduleField.HOUR, rangeErr.field)
        assertEquals(ScheduleProblem.Reason.Range("\"99999999999\"", 0, 23), rangeErr.reason)

        // Zero, negative, empty, or non-numeric steps are rejected as Format.
        for (bad in listOf(
            "0 1/0 * * *",
            "0 1/000 * * *",
            "0 1/-1 * * *",
            "0 1/ * * *",
            "0 1/abc * * *",
            "0 5-2/2 * * *",
        )) {
            val err = assertThrows(ScheduleProblem::class.java, { Cron.parse(bad) }, "Should reject $bad")
            assertEquals(ScheduleField.HOUR, err.field)
            assertTrue(err.reason is ScheduleProblem.Reason.Format)
        }
    }
}
