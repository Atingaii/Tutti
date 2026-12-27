package cn.sparkon.tutti.ui.tasks

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.KettuStrings

class TaskRoundDurationClockTest {
    @BeforeEach
    fun setEnglish() {
        KettuStrings.currentLocale = "en"
    }

    @Test
    fun `running round ignores phone clock ahead by five minutes`() {
        val computerStartedAt = 1_800_000_000_000.0
        val computerNow = computerStartedAt + 5_000.0
        val offsetMs = 5 * 60_000L // phone is 5 min ahead of computer
        val phoneNow = computerNow + offsetMs

        assertEquals(
            "5s",
            formatRoundDuration(
                startedAt = computerStartedAt,
                endedAt = null,
                clockOffsetMs = offsetMs,
                nowMs = phoneNow,
            ),
        )
    }

    @Test
    fun `running round ignores phone clock behind by five minutes`() {
        val computerStartedAt = 1_800_000_000_000.0
        val computerNow = computerStartedAt + 5_000.0
        val offsetMs = -5 * 60_000L // phone is 5 min behind computer
        val phoneNow = computerNow + offsetMs

        assertEquals(
            "5s",
            formatRoundDuration(
                startedAt = computerStartedAt,
                endedAt = null,
                clockOffsetMs = offsetMs,
                nowMs = phoneNow,
            ),
        )
    }

    @Test
    fun `ended round uses computer timestamps unchanged regardless of phone clock offset`() {
        val computerStartedAt = 1_800_000_000_000.0
        val computerEndedAt = computerStartedAt + 75_000.0
        val phoneNow = computerEndedAt + 600_000.0

        assertEquals(
            "1m 15s",
            formatRoundDuration(
                startedAt = computerStartedAt,
                endedAt = computerEndedAt,
                clockOffsetMs = 5 * 60_000L,
                nowMs = phoneNow,
            ),
        )
        assertEquals(
            "1m 15s",
            formatRoundDuration(
                startedAt = computerStartedAt,
                endedAt = computerEndedAt,
                clockOffsetMs = -5 * 60_000L,
                nowMs = phoneNow,
            ),
        )
    }

    @Test
    fun `running round formats in Chinese using computer clock`() {
        KettuStrings.currentLocale = "zh-Hans"
        val computerStartedAt = 1_800_000_000_000.0
        val computerNow = computerStartedAt + 125_000.0
        val offsetMs = 5 * 60_000L
        val phoneNow = computerNow + offsetMs

        assertEquals(
            "2 分 5 秒",
            formatRoundDuration(
                startedAt = computerStartedAt,
                endedAt = null,
                clockOffsetMs = offsetMs,
                nowMs = phoneNow,
            ),
        )
    }
}
