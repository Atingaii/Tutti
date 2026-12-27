package sh.kettu.kit.model

import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.buildJsonObject
import kotlinx.serialization.json.put
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.core.KettuJson

class WorkflowSessionSyncTest {

    private fun sampleWorkflow(name: String = "Release Flow"): Workflow = Workflow(
        name = name,
        steps = listOf(WorkflowStep(id = "build", name = "Build")),
    )

    private fun sampleSuggestion(
        id: String = "wfs-abcdefghijkl",
        sessionId: String = "sess-1",
        purpose: WorkflowSuggestion.Purpose = WorkflowSuggestion.Purpose.START,
        answer: WorkflowSuggestion.Answer = WorkflowSuggestion.Answer.Waiting,
        createdAt: Double = 1_000.0,
    ): WorkflowSuggestion = WorkflowSuggestion(
        id = id,
        sessionId = sessionId,
        purpose = purpose,
        workflow = sampleWorkflow(),
        task = "Ship the feature",
        answer = answer,
        createdAt = createdAt,
    )

    private fun sampleTask(
        id: String = "task-1",
        status: TaskStatus = TaskStatus.RUNNING,
        end: TaskEnd? = null,
        archivedAt: Double? = null,
    ): TaskSummary = TaskSummary(
        id = id,
        projectPath = "/work/app",
        title = "Release task",
        workflowId = "wf-1",
        workflowName = "Release Flow",
        status = status,
        end = end,
        archivedAt = archivedAt,
        createdAt = 1_000.0,
        updatedAt = 1_000.0,
    )

    private fun userEntry(
        id: String,
        text: String = "next message",
        at: Double? = null,
        approval: Boolean? = null,
        divider: Boolean = false,
    ): ThreadEntry.User = ThreadEntry.User(
        UserEntry(
            id = id,
            content = listOf(UserContent.Text(text)),
            at = at,
            approval = approval,
            kettuEvent = if (divider) FromKettuEvent.Retried else null,
        ),
    )

    private fun suggestToolEntry(
        id: String = "tool-1",
        cardId: String? = "wfs-abcdefghijkl",
        structured: Boolean = true,
        digested: Boolean = false,
    ): ThreadEntry.Tool = ThreadEntry.Tool(
        ToolEntry(
            id = id,
            title = "suggest_workflow",
            status = ToolEntry.Status.COMPLETED,
            structured = if (structured && cardId != null) {
                buildJsonObject {
                    put("suggestion", buildJsonObject { put("id", cardId) })
                }
            } else {
                null
            },
            content = when {
                digested -> listOf(ToolContent.Digest(ContentDigest(of = ContentDigest.Of.MARKDOWN, size = 4096)))
                !structured && cardId != null -> listOf(ToolContent.Markdown("Created card $cardId"))
                else -> emptyList()
            },
        ),
    )

    @Test
    fun `decodes superseded and revoked workflow suggestion answers from host JSON`() {
        val supersededJson = """
            {
              "id": "wfs-aaaaaaaaaaaa",
              "sessionId": "sess-1",
              "purpose": "start",
              "source": { "kind": "library", "workflowId": "wf-1" },
              "workflow": { "name": "Deploy", "steps": [] },
              "answer": { "kind": "superseded", "replacedBy": "wfs-bbbbbbbbbbbb", "at": 1700000100000 },
              "createdAt": 1700000000000
            }
        """.trimIndent()
        val revokedJson = """
            {
              "id": "wfs-bbbbbbbbbbbb",
              "sessionId": "sess-1",
              "purpose": "start",
              "source": { "kind": "library", "workflowId": "wf-1" },
              "workflow": { "name": "Deploy", "steps": [] },
              "answer": { "kind": "revoked", "by": "user", "reason": "Closed on desktop", "at": 1700000200000 },
              "createdAt": 1700000100000
            }
        """.trimIndent()

        val superseded = KettuJson.decodeFromString<WorkflowSuggestion>(supersededJson)
        assertEquals(
            WorkflowSuggestion.Answer.Superseded(replacedBy = "wfs-bbbbbbbbbbbb", at = 1_700_000_100_000.0),
            superseded.answer,
        )

        val revoked = KettuJson.decodeFromString<WorkflowSuggestion>(revokedJson)
        assertEquals(
            WorkflowSuggestion.Answer.Revoked(by = "user", reason = "Closed on desktop", at = 1_700_000_200_000.0),
            revoked.answer,
        )
    }

    @Test
    fun `extracts workflow suggestion card id from structured output or markdown fallback`() {
        val structured = suggestToolEntry(cardId = "wfs-abcdefghijkl", structured = true).entry
        assertEquals("wfs-abcdefghijkl", structured.workflowSuggestionCardId())

        val markdown = suggestToolEntry(cardId = "wfs-mnopqrstuvwx", structured = false).entry
        assertEquals("wfs-mnopqrstuvwx", markdown.workflowSuggestionCardId())

        val plain = ToolEntry(id = "tool-plain", title = "read_file", content = listOf(ToolContent.Markdown("ok")))
        assertNull(plain.workflowSuggestionCardId())
    }

    @Test
    fun `activeWaitingSuggestions drops waiting cards passed by a later user turn`() {
        val card = sampleSuggestion(id = "wfs-abcdefghijkl", createdAt = 1_000.0)
        val entriesBeforeFollowUp = listOf(
            userEntry("u1", "start", at = 900.0),
            suggestToolEntry("t1", cardId = card.id),
            userEntry("u-approval", "approved", at = 1_050.0, approval = true),
            userEntry("u-divider", "", at = 1_060.0, divider = true),
        )
        assertEquals(listOf(card), WorkflowSessionSync.activeWaitingSuggestions(listOf(card), entriesBeforeFollowUp))

        val entriesAfterFollowUp = entriesBeforeFollowUp + userEntry("u2", "actually let's just chat", at = 2_000.0)
        assertTrue(WorkflowSessionSync.activeWaitingSuggestions(listOf(card), entriesAfterFollowUp).isEmpty())
    }

    @Test
    fun `activeWaitingSuggestions drops older paged-out cards once a user turn appears in current slice`() {
        val card = sampleSuggestion(id = "wfs-abcdefghijkl", createdAt = 1_000.0)
        val entries = listOf(
            userEntry("u10", "follow-up turn", at = 5_000.0),
            ThreadEntry.Agent(AgentEntry(id = "a10", markdown = "Sure, continuing.")),
        )
        assertTrue(
            WorkflowSessionSync.activeWaitingSuggestions(
                suggestions = listOf(card),
                entries = entries,
                hasOlder = true,
            ).isEmpty(),
        )
    }

    @Test
    fun `activeWaitingSuggestions preserves waiting card when current turn has digested suggest tool`() {
        val card = sampleSuggestion(id = "wfs-abcdefghijkl", createdAt = 5_100.0)
        val entries = listOf(
            userEntry("u10", "propose a workflow", at = 5_000.0),
            suggestToolEntry("t10", cardId = null, structured = false, digested = true),
        )
        assertEquals(
            listOf(card),
            WorkflowSessionSync.activeWaitingSuggestions(
                suggestions = listOf(card),
                entries = entries,
                hasOlder = true,
            ),
        )
    }

    @Test
    fun `activeSessionSuggestions keeps only active running started workflow and clears closed archived or deleted ones`() {
        val runningCard = sampleSuggestion(
            id = "wfs-aaaaaaaaaaaa",
            answer = WorkflowSuggestion.Answer.Started("task-running", emptyList()),
        )
        val archivedCard = sampleSuggestion(
            id = "wfs-bbbbbbbbbbbb",
            answer = WorkflowSuggestion.Answer.Started("task-archived", emptyList()),
        )
        val cancelledCard = sampleSuggestion(
            id = "wfs-cccccccccccc",
            answer = WorkflowSuggestion.Answer.Started("task-cancelled", emptyList()),
        )
        val doneCard = sampleSuggestion(
            id = "wfs-dddddddddddd",
            answer = WorkflowSuggestion.Answer.Started("task-done", emptyList()),
        )
        val deletedCard = sampleSuggestion(
            id = "wfs-eeeeeeeeeeee",
            answer = WorkflowSuggestion.Answer.Started("task-deleted", emptyList()),
        )
        val deliveredCard = sampleSuggestion(
            id = "wfs-ffffffffffff",
            answer = WorkflowSuggestion.Answer.Started("task-delivered", emptyList()),
        )
        val revokedCard = sampleSuggestion(
            id = "wfs-gggggggggggg",
            answer = WorkflowSuggestion.Answer.Revoked(by = "user", at = 2_000.0),
        )
        val supersededCard = sampleSuggestion(
            id = "wfs-hhhhhhhhhhhh",
            answer = WorkflowSuggestion.Answer.Superseded(replacedBy = "wfs-aaaaaaaaaaaa", at = 2_000.0),
        )
        val declinedCard = sampleSuggestion(
            id = "wfs-iiiiiiiiiiii",
            answer = WorkflowSuggestion.Answer.Declined,
        )

        val tasksById = mapOf(
            "task-running" to sampleTask("task-running", status = TaskStatus.RUNNING, archivedAt = null),
            "task-archived" to sampleTask("task-archived", status = TaskStatus.RUNNING, archivedAt = 2_500.0),
            "task-cancelled" to sampleTask(
                "task-cancelled",
                status = TaskStatus.CANCELLED,
                end = null,
                archivedAt = 2_600.0,
            ),
            "task-done" to sampleTask("task-done", status = TaskStatus.DONE, end = TaskEnd.DONE),
        )
        val entries = listOf(
            ThreadEntry.TaskDelivery(
                TaskDeliveryEntry(
                    id = "del-1",
                    taskId = "task-delivered",
                    title = "Delivered task",
                    status = TaskDeliveryEntry.Status.CANCELLED,
                ),
            ),
        )

        val active = WorkflowSessionSync.activeSessionSuggestions(
            suggestions = listOf(
                runningCard,
                archivedCard,
                cancelledCard,
                doneCard,
                deletedCard,
                deliveredCard,
                revokedCard,
                supersededCard,
                declinedCard,
            ),
            entries = entries,
            tasksById = tasksById,
            tasksAuthoritative = true,
        )

        assertEquals(listOf(runningCard), active)
    }

    @Test
    fun `activeSessionSuggestions drops task in removedTaskIds even before authoritative tasks list loads`() {
        val removedCard = sampleSuggestion(
            id = "wfs-aaaaaaaaaaaa",
            answer = WorkflowSuggestion.Answer.Started("task-removed", emptyList()),
        )
        val active = WorkflowSessionSync.activeSessionSuggestions(
            suggestions = listOf(removedCard),
            entries = emptyList(),
            tasksById = emptyMap(),
            tasksAuthoritative = false,
            removedTaskIds = setOf("task-removed"),
        )
        assertTrue(active.isEmpty())
    }

    @Test
    fun `SwarmSnapshot isClearedInEvent detects explicit null swarm updates for matching session`() {
        val clearedTop = buildJsonObject {
            put("type", "session.update")
            put("sessionId", "sess-1")
            put("swarm", JsonNull)
        }
        val clearedPatch = buildJsonObject {
            put("type", "session.patch")
            put("sessionId", "sess-1")
            put("patch", buildJsonObject { put("swarm", JsonNull) })
        }
        val otherSession = buildJsonObject {
            put("type", "session.update")
            put("sessionId", "sess-2")
            put("swarm", JsonNull)
        }
        val unrelatedPatch = buildJsonObject {
            put("type", "session.patch")
            put("sessionId", "sess-1")
            put("patch", buildJsonObject { put("title", "hello") })
        }

        assertTrue(SwarmSnapshot.isClearedInEvent(clearedTop, "sess-1"))
        assertTrue(SwarmSnapshot.isClearedInEvent(clearedPatch, "sess-1"))
        assertFalse(SwarmSnapshot.isClearedInEvent(otherSession, "sess-1"))
        assertFalse(SwarmSnapshot.isClearedInEvent(unrelatedPatch, "sess-1"))
    }
}
