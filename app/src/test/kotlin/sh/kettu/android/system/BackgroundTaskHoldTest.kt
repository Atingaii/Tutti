package cn.sparkon.tutti.system

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class BackgroundTaskHoldTest {
    private val minute = 60_000L
    private val hold = BackgroundTaskHold()
    private val card = BackgroundTaskHold.Waiting("mac", turnOpen = false, hasCard = true)

    private fun hosts(
        vararg waiting: BackgroundTaskHold.Waiting,
        at: Long,
        allowed: Boolean = true,
        inBackground: Boolean = true,
    ) = hold.hosts(waiting.toList(), allowed, inBackground, nowMs = at * minute)

    @Test
    fun `tasks that never end hold the connection for thirty minutes at most`() {
        assertEquals(30 * minute, BackgroundTaskHold.LIMIT_MS)
        assertEquals(setOf("mac"), hosts(card, at = 0))
        assertEquals(30 * minute, hold.remainingMs)
        assertEquals(setOf("mac"), hosts(card, at = 29))
        assertEquals(minute, hold.remainingMs)
        assertEquals(emptySet<String>(), hosts(card, at = 30))
        assertNull(hold.remainingMs)
        assertEquals(emptySet<String>(), hosts(card, at = 500))
    }

    @Test
    fun `the time adds up over replies and starts again once the app was open`() {
        hosts(card, at = 0)
        // Its agent works for an hour, which is not held for the tasks.
        hosts(at = 20)
        assertNull(hold.remainingMs)
        hosts(card, at = 80)
        assertEquals(10 * minute, hold.remainingMs)
        assertEquals(emptySet<String>(), hosts(card.copy(hostId = "other"), at = 90))

        hosts(card, at = 91, inBackground = false)
        assertNull(hold.remainingMs)
        assertEquals(setOf("mac"), hosts(card, at = 92))
        assertEquals(30 * minute, hold.remainingMs)
    }

    @Test
    fun `nothing is held without a card or when the user turned it off`() {
        // Live Updates off, or the card read or put away.
        assertEquals(emptySet<String>(), hosts(card.copy(hasCard = false), at = 0))
        // Notifications or the background connection off, or stopped.
        assertEquals(emptySet<String>(), hosts(card, at = 1, allowed = false))
        assertNull(hold.remainingMs)
        // An open turn still has its end to tell, with the same limit.
        val open = card.copy(turnOpen = true, hasCard = false)
        assertEquals(setOf("mac"), hosts(open, at = 2))
        assertEquals(emptySet<String>(), hosts(open, at = 32))
    }

    @Test
    fun `the service and the connection follow the hold`() {
        fun service(held: Boolean, feature: Boolean = true, notifications: Boolean = true) = KeepAlivePolicy.shouldRun(
            notificationsEnabled = notifications,
            featureEnabled = feature,
            inBackground = true,
            runningSessions = 0,
            waitingRequests = 0,
            holdsForBackgroundTasks = held,
        )
        assertTrue(service(held = true))
        assertFalse(service(held = false))
        assertFalse(service(held = true, feature = false))
        assertFalse(service(held = true, notifications = false))

        fun connection(held: Boolean) = KeepAlivePolicy.shouldKeepHostConnectedInBackground(
            featureEnabled = true,
            hostRunningSessions = 0,
            hostWaitingRequests = 0,
            hostEligible = true,
            holdsForBackgroundTasks = held,
        )
        assertTrue(connection(held = true))
        assertFalse(connection(held = false))
    }
}
