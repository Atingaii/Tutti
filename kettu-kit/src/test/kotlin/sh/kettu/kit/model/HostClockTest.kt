package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class HostClockTest {
    private fun snapshot(hostNow: Double?, status: String = "running"): SessionSnapshot =
        KettuJson.decodeFromString(
            """{"session":{"id":"s","status":"$status"},"entries":[],"seq":1,"older":null,"plan":null""" +
                (if (hostNow == null) "}" else ""","hostNow":$hostNow}"""),
        )

    @Test
    fun `the difference is read from the computer's clock, whichever is ahead`() {
        assertEquals(60_000L, clockOffsetAfter(0L, snapshot(1_000_000.0), 1_060_000L, 1_060_100L))
        assertEquals(-60_000L, clockOffsetAfter(0L, snapshot(1_000_000.0), 940_000L, 940_100L))
    }

    @Test
    fun `a slow answer or ordinary drift is no difference`() {
        // Asked at the computer's own time, and eight seconds on the way.
        assertEquals(0L, clockOffsetAfter(0L, snapshot(1_000_050.0), 1_000_000L, 1_008_000L))
        assertEquals(0L, clockOffsetAfter(0L, snapshot(1_000_000.0), 1_001_500L, 1_001_600L))
    }

    @Test
    fun `a later snapshot that agrees does not move the durations, and one that does not corrects them`() {
        assertEquals(60_000L, clockOffsetAfter(60_000L, snapshot(1_000_000.0), 1_059_000L, 1_063_000L))
        assertEquals(300_000L, clockOffsetAfter(60_000L, snapshot(1_000_000.0), 1_300_000L, 1_300_100L))
        assertEquals(0L, clockOffsetAfter(60_000L, snapshot(1_000_000.0), 1_000_000L, 1_000_100L))
    }

    @Test
    fun `a computer that does not send its clock is not corrected for`() {
        assertEquals(0L, clockOffsetAfter(0L, snapshot(null), 1_060_000L, 1_060_100L))
        assertEquals(0L, clockOffsetAfter(60_000L, snapshot(null, "awaiting_permission"), 1_060_000L, 1_060_100L))
    }

    @Test
    fun `a session that is not live tells nothing and keeps what is known`() {
        assertEquals(60_000L, clockOffsetAfter(60_000L, snapshot(null, "closed"), 1_060_000L, 1_060_100L))
    }

    // What counts down to a time the computer set, with this phone five minutes ahead of it, five
    // behind, and right.
    private val now = 1_790_000_000_000L
    private val differences = listOf(300_000L, -300_000L, 0L)

    private fun request(ahead: Long, remainingMs: String?): DiscoveryConfirm {
        val hostNow = now - ahead
        val left = if (remainingMs == null) "" else ""","remainingMs":$remainingMs"""
        val asked = """{"state":"confirm","device":{"name":"Sam's iPad","model":"iPad Pro","kind":"ios",""" +
            """"platform":"iPadOS 26.1","known":false},"code":"482915","startedAt":$hostNow,""" +
            """"expiresAt":${hostNow + 300_000L},"deviceConfirmed":false$left}"""
        return DiscoveryConfirm.fromJson(KettuJson.parseToJsonElement(asked))!!
    }

    @Test
    fun `a device to confirm ends when the computer ends it`() {
        for (ahead in differences) {
            // Just asked, then heard again with a minute left.
            assertEquals(now + 300_000.0, request(ahead, "300000").endsAt(now))
            assertEquals(now + 60_000.0, request(ahead, "60000").endsAt(now))
            assertEquals(now.toDouble(), request(ahead, "0").endsAt(now))
            // Never longer than a request lasts.
            assertEquals(now + 300_000.0, request(ahead, "900000").endsAt(now))
        }
    }

    @Test
    fun `an older computer's request ends by the computer's time`() {
        for (ahead in differences) {
            for (unsaid in listOf(null, "null", "\"300000\"", "-1")) {
                val confirm = request(ahead, unsaid)
                assertNull(confirm.remainingMs)
                assertEquals(now - ahead + 300_000.0, confirm.endsAt(now))
            }
        }
    }

    @Test
    fun `the prompt cache ends when the computer says`() {
        for (ahead in differences) {
            val hostNow = now - ahead
            val expiry = KnownPromptCacheExpiry(hostNow - 180_000L, 300_000L, hostNow + 120_000L, false)
                .onPhoneClock(ahead)
            assertEquals(120_000L, expiry.remainingMs(now))
            assertEquals(PromptCachePhase.WARM, expiry.phaseAt(now))
            assertEquals(PromptCachePhase.EXPIRED, expiry.phaseAt(now + 120_000L))
        }
    }
}
