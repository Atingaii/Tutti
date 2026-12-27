package cn.sparkon.tutti.ui.requests

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import cn.sparkon.tutti.app.HostUiState
import sh.kettu.kit.model.DeviceAccessEntry
import sh.kettu.kit.model.ThreadRequest

class RequestCountdownTest {
    @Test
    fun `a request in a session has the time the computer gave it, whichever clock is ahead`() {
        val now = 1_790_000_000_000L
        for (ahead in listOf(300_000L, -300_000L, 0L)) {
            val hostState = HostUiState(id = "h1", name = "Studio", clockOffsetMs = ahead)
            val request = ThreadRequest.DeviceAccess(
                DeviceAccessEntry(
                    id = "e1",
                    deviceId = "d1",
                    deviceName = "Pixel 9",
                    expiresAt = now - ahead + 120_000.0,
                ),
            )
            val endsAt = requestEndsAt(request, hostState)!!
            assertEquals(120, requestSecondsLeft(endsAt, now))
            assertEquals(1, requestSecondsLeft(endsAt, now + 119_000L))
            assertEquals(0, requestSecondsLeft(endsAt, now + 121_000L))
            assertEquals((now - ahead).toDouble(), hostState.hostNow(now))
        }
    }
}
