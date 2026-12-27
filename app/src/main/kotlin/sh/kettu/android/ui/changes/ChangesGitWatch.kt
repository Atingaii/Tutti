package cn.sparkon.tutti.ui.changes

import androidx.compose.runtime.Composable
import androidx.compose.runtime.DisposableEffect
import androidx.compose.runtime.remember
import java.util.UUID
import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.Job
import cn.sparkon.tutti.app.HostModel
import sh.kettu.kit.model.GitStatus

/**
 * Owns a single Changes-panel `(host, projectPath, watcherId)` watch lease.
 *
 * All `git.status` watch refreshes and `git.unwatch` cleanup calls are routed through [HostModel]'s
 * long-lived host scope so screen disposal or target switches still deliver `git.unwatch` after
 * the page's `rememberCoroutineScope()` has been cancelled, and stale post-dispose refreshes
 * cannot re-register a watcher after cleanup.
 */
internal class ChangesGitWatchHandle(
    val host: HostModel,
    val projectPath: String,
    val watcherId: String,
) {
    private val lock = Any()
    private var disposed = false

    val isDisposed: Boolean
        get() = synchronized(lock) { disposed }

    /**
     * Fetches `git.status` with this handle's [watcherId] on [host]'s scope, refusing to start a
     * new watch once [dispose] has run.
     */
    suspend fun loadStatus(): GitStatus {
        val deferred = synchronized(lock) {
            if (disposed) {
                throw CancellationException("Changes watcher already disposed")
            }
            host.watchGitStatusAsync(
                projectPath = projectPath,
                watcher = watcherId,
                shouldSend = { !isDisposed },
            )
        }
        return deferred.await().getOrThrow()
    }

    /**
     * Marks this handle disposed and dispatches `git.unwatch` on [host]'s non-cancelled scope.
     * Safe to invoke multiple times; subsequent calls are no-ops.
     */
    fun dispose(): Job? = synchronized(lock) {
        if (disposed) return null
        disposed = true
        host.unwatchGit(projectPath, watcher = watcherId)
    }
}

/**
 * Remembers a [ChangesGitWatchHandle] keyed by `(host, projectPath)` and releases the host-side
 * Git watcher on [HostModel]'s scope whenever the composable leaves composition or switches target.
 */
@Composable
internal fun rememberChangesGitWatch(
    host: HostModel,
    projectPath: String,
    watcherIdFactory: () -> String = { "android-changes-${UUID.randomUUID()}" },
): ChangesGitWatchHandle {
    val handle = remember(host, projectPath) {
        ChangesGitWatchHandle(
            host = host,
            projectPath = projectPath,
            watcherId = watcherIdFactory(),
        )
    }
    DisposableEffect(handle) {
        onDispose {
            handle.dispose()
        }
    }
    return handle
}
