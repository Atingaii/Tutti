package cn.sparkon.tutti.app

import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary

class StoppedWorkflowBannerStoreTest {
    private class InMemoryBackend : StoppedWorkflowBannerBackend {
        private var stored: Set<String> = emptySet()
        override fun readDismissedKeys(): Set<String> = stored.toSet()
        override fun writeDismissedKeys(keys: Set<String>) {
            stored = keys.toSet()
        }
    }

    private fun task(id: String, status: TaskStatus) = TaskSummary(
        id = id,
        projectPath = "/work/app",
        title = "Ship feature",
        workflowId = "wf-1",
        workflowName = "Feature flow",
        status = status,
        createdAt = 1_000.0,
        updatedAt = 2_000.0,
    )

    @Test
    fun `stopped task dismissal persists across app restarts and resets once the task runs again`() {
        val backend = InMemoryBackend()
        val storeBeforeRestart = StoppedWorkflowBannerStore(backend)

        assertFalse(storeBeforeRestart.isDismissed("host-a", "task-1"))
        storeBeforeRestart.dismiss("host-a", "task-1")
        assertTrue(storeBeforeRestart.isDismissed("host-a", "task-1"))
        // Scoped per computer and task
        assertFalse(storeBeforeRestart.isDismissed("host-b", "task-1"))
        assertFalse(storeBeforeRestart.isDismissed("host-a", "task-2"))

        // Simulate app restart with a fresh store reading the same persisted backend.
        val storeAfterRestart = StoppedWorkflowBannerStore(backend)
        assertTrue(storeAfterRestart.isDismissed("host-a", "task-1"))

        // Staying cancelled keeps the dismissal intact.
        storeAfterRestart.onTaskChanged("host-a", task("task-1", TaskStatus.CANCELLED))
        assertTrue(storeAfterRestart.isDismissed("host-a", "task-1"))

        // Once the task runs again, forget the dismissal so a later stop shows the card again.
        storeAfterRestart.onTaskChanged("host-a", task("task-1", TaskStatus.RUNNING))
        assertFalse(storeAfterRestart.isDismissed("host-a", "task-1"))

        // Persisted state also reflects the reset after another restart.
        val storeAfterSecondRestart = StoppedWorkflowBannerStore(backend)
        assertFalse(storeAfterSecondRestart.isDismissed("host-a", "task-1"))

        // Stopped again later -> card shows (not dismissed).
        storeAfterSecondRestart.onTaskChanged("host-a", task("task-1", TaskStatus.CANCELLED))
        assertFalse(storeAfterSecondRestart.isDismissed("host-a", "task-1"))
    }

    @Test
    fun `reconcileHostTasks forgets dismissed stopped task when live tasks list reports it running`() {
        val backend = InMemoryBackend()
        val store = StoppedWorkflowBannerStore(backend)
        store.dismiss("host-a", "task-1")
        store.dismiss("host-a", "task-2")

        store.reconcileHostTasks(
            hostId = "host-a",
            liveTasks = mapOf(
                "task-1" to task("task-1", TaskStatus.RUNNING),
                "task-2" to task("task-2", TaskStatus.CANCELLED),
            ),
        )

        assertFalse(store.isDismissed("host-a", "task-1"))
        assertTrue(store.isDismissed("host-a", "task-2"))

        // Survives restart cleanly
        val restarted = StoppedWorkflowBannerStore(backend)
        assertFalse(restarted.isDismissed("host-a", "task-1"))
        assertTrue(restarted.isDismissed("host-a", "task-2"))
    }
}
