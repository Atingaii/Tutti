package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/** The same cases as the iOS app's `SessionWorkTests`. */
class SessionWorkTest {
    private fun work(status: String = "ready", still: String? = null, more: String = ""): SessionWork =
        ModelJson.decodeFromString<SessionSummary>(
            """{"id":"s","agentId":"a","projectPath":"/p","status":"$status"
            ${still?.let { ""","stillRunning":$it""" }.orEmpty()}$more}""",
        ).work

    private val held = ""","phase":"waiting_background""""

    @Test
    fun `goes by the status alone when the host does not tell`() {
        assertEquals(SessionWork.Ended, work())
        assertEquals(SessionWork.Running, work("running"))
        assertEquals(SessionWork.Running, work("awaiting_permission"))
        assertEquals(SessionWork.Running, work("running", more = held))
    }

    @Test
    fun `counts every kind of task but scheduled wake-ups`() {
        assertEquals(
            SessionWork.Background(10),
            work(still = """{"commands":1,"subagents":2,"monitors":3,"workflows":4,"scheduled":5}"""),
        )
        assertEquals(SessionWork.Ended, work(still = """{"commands":0,"subagents":0,"scheduled":2}"""))
        assertEquals(SessionWork.Background(1), work(still = """{"commands":0,"subagents":1}"""))
    }

    @Test
    fun `ends with the last task and runs again when one wakes the agent`() {
        assertEquals(SessionWork.Background(2), work(still = """{"commands":2}"""))
        assertEquals(SessionWork.Ended, work(still = """{"commands":0}"""))
        assertEquals(SessionWork.Ended, work(still = "null"))
        assertEquals(SessionWork.Running, work("running", """{"commands":1}""", ""","phase":"thinking""""))
        assertEquals(SessionWork.Running, work("awaiting_permission", """{"commands":1}"""))
    }

    @Test
    fun `waits while the turn is held open`() {
        assertEquals(SessionWork.Background(2), work("running", """{"subagents":2}""", held))
        assertEquals(SessionWork.Background(null), work("running", """{"unnamed":true}""", held))
        assertEquals(SessionWork.Ended, work("running", """{"scheduled":1}""", held))
        assertEquals(SessionWork.Running, work("running", "null", held))
    }

    @Test
    fun `a failure is not a reply`() {
        val still = """{"commands":1}"""
        assertEquals(SessionWork.Ended, work(still = still, more = ""","attention":"error""""))
        assertEquals(SessionWork.Ended, work("failed", still))
        assertEquals(SessionWork.Ended, work(still = still, more = ""","lastTurn":{"reason":"limit","endedAt":5}"""))
    }
}
