package cn.sparkon.tutti.app

import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import sh.kettu.kit.model.TaskStatus
import sh.kettu.kit.model.TaskSummary

/** Persistence backend for dismissed stopped-workflow session banners across app restarts. */
interface StoppedWorkflowBannerBackend {
    fun readDismissedKeys(): Set<String>
    fun writeDismissedKeys(keys: Set<String>)
}

/**
 * Remembers which user-stopped (`CANCELLED`) workflow task cards have been dismissed inside a
 * session, scoped per `(hostId, taskId)`.
 *
 * - Persists across app restarts via [StoppedWorkflowBannerBackend].
 * - Automatically forgets a dismissed entry once that task runs again (`TaskStatus.RUNNING`) or is
 *   removed, so if the task is stopped again later its card appears again.
 */
class StoppedWorkflowBannerStore(
    private val backend: StoppedWorkflowBannerBackend,
) {
    private val lock = Any()
    private val _dismissedKeys = MutableStateFlow(backend.readDismissedKeys().toSet())
    val dismissedKeys: StateFlow<Set<String>> = _dismissedKeys.asStateFlow()

    fun isDismissed(hostId: String, taskId: String): Boolean =
        key(hostId, taskId) in _dismissedKeys.value

    fun dismiss(hostId: String, taskId: String) {
        val k = key(hostId, taskId)
        synchronized(lock) {
            val cur = _dismissedKeys.value
            if (k in cur) return
            val next = cur + k
            _dismissedKeys.value = next
            backend.writeDismissedKeys(next)
        }
    }

    /** Forgets the dismissal when the task starts running again so a later stop shows the card. */
    fun onTaskChanged(hostId: String, task: TaskSummary) {
        if (task.status == TaskStatus.RUNNING) {
            forget(hostId, task.id)
        }
    }

    /** Cleans up stored dismissal state if the task is deleted from the host. */
    fun onTaskRemoved(hostId: String, taskId: String) {
        forget(hostId, taskId)
    }

    /** Reconciles stored dismissals against an authoritative live `tasks.list` snapshot. */
    fun reconcileHostTasks(hostId: String, liveTasks: Map<String, TaskSummary>) {
        synchronized(lock) {
            val cur = _dismissedKeys.value
            if (cur.isEmpty()) return
            var next = cur
            for ((taskId, summary) in liveTasks) {
                if (summary.status == TaskStatus.RUNNING) {
                    val k = key(hostId, taskId)
                    if (k in next) next = next - k
                }
            }
            if (next !== cur) {
                _dismissedKeys.value = next
                backend.writeDismissedKeys(next)
            }
        }
    }

    private fun forget(hostId: String, taskId: String) {
        val k = key(hostId, taskId)
        synchronized(lock) {
            val cur = _dismissedKeys.value
            if (k !in cur) return
            val next = cur - k
            _dismissedKeys.value = next
            backend.writeDismissedKeys(next)
        }
    }

    companion object {
        internal fun key(hostId: String, taskId: String): String = "$hostId/$taskId"
    }
}
