package sh.kettu.kit.model

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

class TaskNeedKindsTest {

    private fun task(
        needKinds: List<String>?,
        needsYou: Boolean = true,
        status: TaskStatus = TaskStatus.RUNNING,
        archivedAt: Double? = null,
    ): TaskSummary = TaskSummary(
        id = "task-1",
        projectPath = "/work/app",
        title = "Ship feature",
        workflowId = "wf-1",
        workflowName = "Feature flow",
        status = status,
        needsYou = needsYou,
        needKinds = needKinds,
        archivedAt = archivedAt,
    )

    @Test
    fun `asking-only defers when step session waits or is loaded, and stays when unloaded`() {
        val t = task(needKinds = listOf("asking"))
        assertFalse(t.hasOwnBlockingTaskNeed(stepSessionWaits = true, hasUnloadedNeedsYouStep = false))
        assertFalse(t.hasOwnBlockingTaskNeed(stepSessionWaits = true, hasUnloadedNeedsYouStep = true))
        assertFalse(t.hasOwnBlockingTaskNeed(stepSessionWaits = false, hasUnloadedNeedsYouStep = false))
        assertTrue(t.hasOwnBlockingTaskNeed(stepSessionWaits = false, hasUnloadedNeedsYouStep = true))
        assertTrue(t.hasOwnBlockingTaskNeed(stepSessionWaits = false))
    }

    @Test
    fun `non-asking and unknown needKinds keep task own need regardless of step session`() {
        val cases = listOf(
            listOf("asking", "question"),
            listOf("asking", "review"),
            listOf("question"),
            listOf("review"),
            listOf("person"),
            listOf("blocked"),
            listOf("stuck"),
            listOf("future_kind"),
        )
        for (kinds in cases) {
            val t = task(needKinds = kinds)
            assertTrue(t.hasOwnBlockingTaskNeed(stepSessionWaits = true, hasUnloadedNeedsYouStep = false), kinds.toString())
            assertTrue(t.hasOwnBlockingTaskNeed(stepSessionWaits = false, hasUnloadedNeedsYouStep = false), kinds.toString())
        }
    }

    @Test
    fun `null or empty needKinds falls back to whether a step session waits`() {
        for (kinds in listOf(null, emptyList(), listOf("  "))) {
            val t = task(needKinds = kinds)
            assertFalse(t.hasOwnBlockingTaskNeed(stepSessionWaits = true), kinds.toString())
            assertTrue(t.hasOwnBlockingTaskNeed(stepSessionWaits = false), kinds.toString())
        }
    }

    @Test
    fun `inactive, archived, or non-waiting tasks never have an own blocking need`() {
        assertFalse(task(needKinds = listOf("review"), needsYou = false).hasOwnBlockingTaskNeed(stepSessionWaits = false))
        assertFalse(task(needKinds = listOf("review"), status = TaskStatus.DONE).hasOwnBlockingTaskNeed(stepSessionWaits = false))
        assertFalse(task(needKinds = listOf("review"), archivedAt = 100.0).hasOwnBlockingTaskNeed(stepSessionWaits = false))
    }
}
