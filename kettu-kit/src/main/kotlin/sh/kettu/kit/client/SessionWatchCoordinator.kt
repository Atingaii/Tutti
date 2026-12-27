package sh.kettu.kit.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.UUID

/**
 * Coordinates `sessions.watch` / `sessions.unwatch` across concurrent session screens and
 * secondary observers (such as Worker-view Swarm panels and standalone Swarm screens):
 * - Reference-counts active consumers per session ID by token (`UUID`) so overlapping screens
 *   never send duplicate `sessions.watch` calls or prematurely `sessions.unwatch` a session
 *   still needed by another view.
 * - Cooperates with `SessionModel`'s 1-RTT `watchAndOpen` via [claimExternalWatch] and
 *   [releaseExternalWatch] so normal session opens keep single-round-trip latency while still
 *   participating in reference counting.
 * - Serializes RPC calls per session ID so concurrent transitions never reorder watch/unwatch
 *   state on the host.
 * - Re-subscribes managed watchers on fresh non-resume reconnects while preserving host watch
 *   state across resumed connections (reconciling any offline changes or failed RPCs).
 */
class SessionWatchCoordinator(
    private val client: HostClient,
    private val scope: CoroutineScope,
) {
    private sealed class Synced {
        data object Unknown : Synced()
        data class Sent(val watching: Boolean) : Synced()
    }

    private class SessionEntry {
        val managedConsumers = LinkedHashSet<UUID>()
        val externalConsumers = LinkedHashSet<UUID>()
        var synced: Synced = Synced.Sent(false)
        var generation: Int = 0
        var syncTail: Job? = null

        val hasAnyConsumer: Boolean
            get() = managedConsumers.isNotEmpty() || externalConsumers.isNotEmpty()
    }

    private val lock = Any()
    private val entries = LinkedHashMap<String, SessionEntry>()
    private var connected = false

    /** True while at least one managed or external consumer claims [sessionId]. */
    fun isWatching(sessionId: String): Boolean = synchronized(lock) {
        entries[sessionId]?.hasAnyConsumer == true
    }

    /** Number of active claims (managed + external) currently retaining [sessionId]. */
    fun consumerCount(sessionId: String): Int = synchronized(lock) {
        val entry = entries[sessionId] ?: return@synchronized 0
        entry.managedConsumers.size + entry.externalConsumers.size
    }

    /** Registers [token] as a managed watcher of [sessionId] and sends `sessions.watch` if needed. */
    fun retain(token: UUID, sessionId: String) {
        if (sessionId.isBlank()) return
        synchronized(lock) {
            val entry = entries.getOrPut(sessionId) { SessionEntry() }
            entry.managedConsumers.add(token)
            syncIfNeededLocked(sessionId, entry)
        }
    }

    /** Releases [token]'s managed watch claim and sends `sessions.unwatch` once no claims remain. */
    fun release(token: UUID, sessionId: String) {
        if (sessionId.isBlank()) return
        synchronized(lock) {
            val entry = entries[sessionId] ?: return
            if (!entry.managedConsumers.remove(token)) return
            syncIfNeededLocked(sessionId, entry)
            pruneIfIdleLocked(sessionId)
        }
    }

    /**
     * Registers an external watch claim (such as `SessionModel.watchAndOpen`) that sends
     * `sessions.watch` itself in a combined round trip.
     *
     * Returns any in-flight watch/unwatch [Job] for [sessionId] so the caller can `join()` it
     * before sending `watchAndOpen`, preventing an earlier `unwatch` from overtaking the open.
     */
    fun claimExternalWatch(token: UUID, sessionId: String): Job? {
        if (sessionId.isBlank()) return null
        return synchronized(lock) {
            val entry = entries.getOrPut(sessionId) { SessionEntry() }
            entry.externalConsumers.add(token)
            val previous = entry.syncTail?.takeIf { it.isActive }
            if (connected) {
                entry.synced = Synced.Sent(true)
                entry.generation += 1
            } else if (entry.synced == Synced.Sent(false)) {
                entry.synced = Synced.Unknown
            }
            previous
        }
    }

    /**
     * Marks an external watch attempt as failed so managed consumers (if any) re-establish
     * `sessions.watch` on the host instead of assuming the external watch succeeded.
     */
    fun onExternalWatchFailed(token: UUID, sessionId: String) {
        if (sessionId.isBlank()) return
        synchronized(lock) {
            val entry = entries[sessionId] ?: return
            if (token !in entry.externalConsumers) return
            entry.synced = Synced.Unknown
            if (entry.managedConsumers.isNotEmpty()) {
                syncIfNeededLocked(sessionId, entry)
            }
        }
    }

    /** Releases an external watch claim and sends `sessions.unwatch` once no claims remain. */
    fun releaseExternalWatch(token: UUID, sessionId: String) {
        if (sessionId.isBlank()) return
        synchronized(lock) {
            val entry = entries[sessionId] ?: return
            if (!entry.externalConsumers.remove(token)) return
            syncIfNeededLocked(sessionId, entry)
            pruneIfIdleLocked(sessionId)
        }
    }

    /** Clears synced host state when the host reports [sessionId] was deleted. */
    fun onSessionRemoved(sessionId: String) {
        if (sessionId.isBlank()) return
        synchronized(lock) {
            val entry = entries[sessionId] ?: return
            entry.synced = Synced.Sent(false)
            entry.generation += 1
            pruneIfIdleLocked(sessionId)
        }
    }

    /** Pauses sending while the host connection is down until reconnect or resume. */
    fun disconnected() {
        synchronized(lock) {
            connected = false
        }
    }

    /**
     * Called on a fresh non-resume host connection where the host starts with no active watches:
     * resets synced state to `false` and immediately re-sends `sessions.watch` for sessions held
     * by managed consumers without an active external `watchAndOpen` owner.
     */
    fun reconnected() {
        synchronized(lock) {
            connected = true
            val ids = entries.keys.toList()
            for (sessionId in ids) {
                val entry = entries[sessionId] ?: continue
                entry.synced = Synced.Sent(false)
                entry.generation += 1
                when {
                    !entry.hasAnyConsumer -> pruneIfIdleLocked(sessionId)
                    entry.externalConsumers.isEmpty() -> syncIfNeededLocked(sessionId, entry)
                }
            }
        }
    }

    /**
     * Called when an existing connection resumes: keeps preserved host watch state unless claims
     * changed while offline or a prior RPC failed.
     */
    fun resumed() {
        synchronized(lock) {
            connected = true
            val ids = entries.keys.toList()
            for (sessionId in ids) {
                val entry = entries[sessionId] ?: continue
                if (!entry.hasAnyConsumer || entry.externalConsumers.isEmpty()) {
                    syncIfNeededLocked(sessionId, entry)
                    pruneIfIdleLocked(sessionId)
                }
            }
        }
    }

    /** Suspends until all queued watch/unwatch RPCs for [sessionId] settle. */
    suspend fun flush(sessionId: String) {
        while (true) {
            val tail = synchronized(lock) { entries[sessionId]?.syncTail } ?: break
            tail.join()
            if (synchronized(lock) { entries[sessionId]?.syncTail === tail }) break
        }
    }

    /** Suspends until all queued watch/unwatch RPCs across all sessions settle. */
    suspend fun flush() {
        while (true) {
            val tails = synchronized(lock) {
                entries.values.mapNotNull { it.syncTail?.takeIf { job -> job.isActive } }
            }
            if (tails.isEmpty()) break
            for (tail in tails) {
                tail.join()
            }
        }
    }

    private fun syncIfNeededLocked(sessionId: String, entry: SessionEntry) {
        if (!connected) return
        val wantWatching = entry.hasAnyConsumer
        val desired = Synced.Sent(wantWatching)
        if (entry.synced == desired) return
        entry.synced = desired
        entry.generation += 1
        val currentGen = entry.generation
        val previous = entry.syncTail
        val job = scope.launch {
            val self = coroutineContext[Job]
            previous?.join()
            try {
                if (wantWatching) {
                    client.watch(sessionId)
                } else {
                    client.unwatch(sessionId)
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                synchronized(lock) {
                    val cur = entries[sessionId]
                    if (cur != null && cur.generation == currentGen) {
                        cur.synced = Synced.Unknown
                    }
                }
            } finally {
                synchronized(lock) {
                    val cur = entries[sessionId]
                    if (cur != null && cur.syncTail === self) {
                        cur.syncTail = null
                    }
                    pruneIfIdleLocked(sessionId)
                }
            }
        }
        if (!job.isCompleted) {
            entry.syncTail = job
        } else {
            if (entry.syncTail === previous && previous?.isActive != true) {
                entry.syncTail = null
            }
            pruneIfIdleLocked(sessionId)
        }
    }

    private fun pruneIfIdleLocked(sessionId: String) {
        val entry = entries[sessionId] ?: return
        if (!entry.hasAnyConsumer &&
            entry.synced == Synced.Sent(false) &&
            entry.syncTail?.isActive != true
        ) {
            entries.remove(sessionId)
        }
    }
}
