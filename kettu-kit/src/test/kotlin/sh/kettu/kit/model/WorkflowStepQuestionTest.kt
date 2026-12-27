package sh.kettu.kit.model

import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.JsonObject
import kotlinx.serialization.json.decodeFromJsonElement
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.client.FixtureChannel
import sh.kettu.kit.client.HostClient
import sh.kettu.kit.client.task
import sh.kettu.kit.client.taskSessions
import sh.kettu.kit.client.tasks
import sh.kettu.kit.core.KettuJson
import sh.kettu.kit.core.str

class WorkflowStepQuestionTest {

    @Test
    fun `decodes 0_1_103 step question fields in TaskView, TaskSummary, RoundView, and TaskNeed`() {
        val raw = """
            {
              "id": "task-q1",
              "projectPath": "/work/app",
              "title": "Refine compact bar",
              "workflowId": "wf-ui",
              "workflowName": "Design & Implement",
              "status": "running",
              "steps": [
                {
                  "id": "design",
                  "name": "Design Review",
                  "state": "needs_you",
                  "question": "Keep the bottom bar height on compact phones,\nor collapse labels above 1.5x?",
                  "rounds": 1,
                  "agentId": "claude-code",
                  "sessionId": "sess-design-1",
                  "startedAt": 1000
                }
              ],
              "at": 1,
              "needsYou": true,
              "needKinds": ["question"],
              "error": false,
              "running": false,
              "createdAt": 1000,
              "updatedAt": 2000,
              "text": "Review compact layout",
              "pace": "balanced",
              "workflow": {
                "name": "Design & Implement",
                "steps": [
                  { "id": "design", "name": "Design Review" }
                ]
              },
              "workflowHash": "h1",
              "rounds": [
                {
                  "id": "r1",
                  "stepId": "design",
                  "n": 1,
                  "state": "working",
                  "sessionId": "sess-design-1",
                  "asking": true,
                  "awaitingUser": true,
                  "question": "Keep the bottom bar height on compact phones,\nor collapse labels above 1.5x?",
                  "startedAt": 1000
                }
              ],
              "needs": [
                {
                  "kind": "asking",
                  "stepId": "design",
                  "roundId": "r1",
                  "sessionId": "sess-design-1",
                  "question": "Keep the bottom bar height on compact phones,\nor collapse labels above 1.5x?"
                }
              ]
            }
        """.trimIndent()

        val view = KettuJson.decodeFromString<TaskView>(raw)
        assertEquals(listOf("question"), view.summary.needKinds)
        assertEquals(
            "Keep the bottom bar height on compact phones,\nor collapse labels above 1.5x?",
            view.summary.steps.single().question,
        )
        assertEquals("design", view.summary.askingQuestionStep?.id)
        assertEquals(
            "Keep the bottom bar height on compact phones, or collapse labels above 1.5x?",
            formatWorkflowQuestionPreview(view.summary.askingQuestionStep!!.question!!),
        )

        val round = view.rounds.single()
        assertTrue(round.asking)
        assertTrue(round.awaitingUser)
        assertEquals(view.summary.steps.single().question, round.question)

        val need = view.needs.single() as TaskNeed.Asking
        assertEquals("sess-design-1", need.sessionId)
        assertEquals(view.summary.steps.single().question, need.question)
        assertTrue(need.isOwnTaskNeed)
    }

    @Test
    fun `keeps pre-0_1_103 payloads without question identical to legacy asking behavior`() {
        val raw = """
            {
              "id": "task-old",
              "projectPath": "/work/app",
              "title": "Legacy permission wait",
              "workflowId": "wf-old",
              "workflowName": "Build",
              "status": "running",
              "steps": [
                {
                  "id": "impl",
                  "name": "Implement",
                  "state": "needs_you",
                  "rounds": 1,
                  "agentId": "codex",
                  "sessionId": "sess-old-1",
                  "startedAt": 1000
                }
              ],
              "needsYou": true,
              "error": false,
              "running": false,
              "createdAt": 1000,
              "updatedAt": 2000,
              "text": "Build",
              "pace": "balanced",
              "workflow": {
                "name": "Build",
                "steps": [
                  { "id": "impl", "name": "Implement" }
                ]
              },
              "workflowHash": "h-old",
              "rounds": [
                {
                  "id": "r1",
                  "stepId": "impl",
                  "n": 1,
                  "state": "working",
                  "sessionId": "sess-old-1",
                  "asking": true,
                  "startedAt": 1000
                }
              ],
              "needs": [
                {
                  "kind": "asking",
                  "stepId": "impl",
                  "roundId": "r1",
                  "sessionId": "sess-old-1"
                }
              ]
            }
        """.trimIndent()

        val view = KettuJson.decodeFromString<TaskView>(raw)
        assertNull(view.summary.needKinds)
        assertNull(view.summary.steps.single().question)
        assertNull(view.summary.askingQuestionStep)
        assertFalse(view.rounds.single().awaitingUser)
        assertNull(view.rounds.single().question)

        val need = view.needs.single() as TaskNeed.Asking
        assertNull(need.question)
        assertFalse(need.isOwnTaskNeed)
    }

    @Test
    fun `isOwnTaskNeed distinguishes step question asking from permission asking and unknown`() {
        assertTrue(TaskNeed.Asking(stepId = "s", roundId = "r", sessionId = "sid", question = "Which layout?").isOwnTaskNeed)
        assertFalse(TaskNeed.Asking(stepId = "s", roundId = "r", sessionId = "sid", question = null).isOwnTaskNeed)
        assertFalse(TaskNeed.Asking(stepId = "s", roundId = "r", sessionId = "sid", question = "   ").isOwnTaskNeed)
        assertTrue(TaskNeed.Review(stepId = "s", roundId = "r").isOwnTaskNeed)
        assertTrue(TaskNeed.Person(stepId = "s", roundId = "r").isOwnTaskNeed)
        assertTrue(TaskNeed.Stuck(stepId = "s", roundId = "r", reason = StuckReason.NO_REPORT).isOwnTaskNeed)
        assertTrue(TaskNeed.Blocked(stepId = "s", reason = BlockedReason.NoAgent).isOwnTaskNeed)
        assertTrue(TaskNeed.EndMerge(stepId = "s").isOwnTaskNeed)
        assertTrue(
            TaskNeed.CircuitBreaker(
                stepId = "s",
                reason = CircuitBreakerKind.MAX_ROUNDS,
                rounds = 5,
                elapsedMs = 1000.0,
                limit = 5,
            ).isOwnTaskNeed,
        )
        assertFalse(TaskNeed.Unknown.isOwnTaskNeed)
    }

    @Test
    fun `offline demo workflow question fixture exposes step question and report_step next user card`() = runTest {
        val client = HostClient(FixtureChannel.demo(includeInboxSamples = true))
        val tasks = client.tasks()
        val questionTask = tasks.firstOrNull { it.id == "task-demo-workflow-question" }
        assertNotNull(questionTask)
        assertEquals(TaskStatus.RUNNING, questionTask!!.status)
        assertTrue(questionTask.needsYou)
        assertEquals(listOf("question"), questionTask.needKinds)
        assertNotNull(questionTask.askingQuestionStep?.question)

        val view = client.task("task-demo-workflow-question")
        val need = view.needs.single() as TaskNeed.Asking
        assertEquals("sess-wf-question", need.sessionId)
        assertTrue(need.isOwnTaskNeed)
        assertNotNull(need.question)

        val sessions = client.taskSessions("task-demo-workflow-question")
        assertTrue(sessions.any { it.id == "sess-wf-question" })

        val opened = client.open("sess-wf-question")
        val thread = ThreadState.fromSnapshot(opened)
        val reportStepEntry = thread.entries
            .filterIsInstance<ThreadEntry.Tool>()
            .map { it.entry }
            .firstOrNull { it.title == "mcp__kettu__report_step" }
        assertNotNull(reportStepEntry)
        assertNull(reportStepEntry!!.permission)
        val structured = reportStepEntry.structured as? JsonObject
        assertNotNull(structured)
        val nextObj = structured!!["next"] as? JsonObject
        assertEquals("user", nextObj?.str("kind"))
        val rawInputObj = KettuJson.decodeFromString<JsonObject>(reportStepEntry.rawInput!!)
        assertEquals(need.question, rawInputObj.str("waiting_for_user"))
    }
}
