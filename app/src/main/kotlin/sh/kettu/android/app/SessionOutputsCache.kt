package cn.sparkon.tutti.app

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.launch
import sh.kettu.kit.model.SessionOutputs

/**
 * Per-host reactive cache of [SessionOutputs] shared by Overview, OverviewDetail,
 * top-bar/sidebar Overview badges, Home greeting counts, and request/live-digest fetches.
 *
 * Tracks `(sessionUpdatedAt, fetchedAtMs)` stamps per session and coalesces concurrent
 * in-flight fetches so every surface observes the same deliverable state without duplicate RPCs.
 */
internal class SessionOutputsCache(
    private val maxEntries: Int = MAX_ENTRIES,
    private val nowMs: () -> Long = { System.currentTimeMillis() },
) {
    companion object {
        internal const val MAX_ENTRIES = 200
    }

    private data class Entry(
        val outputs: SessionOutputs,
        val sessionUpdatedAt: Double,
        val fetchedAtMs: Long,
    )

    private val lock = Any()
    private val entries = LinkedHashMap<String, Entry>()
    private val inFlight = HashMap<String, CompletableDeferred<SessionOutputs?>>()
    private val _outputs = MutableStateFlow<Map<String, SessionOutputs>>(emptyMap())
    val outputs: StateFlow<Map<String, SessionOutputs>> = _outputs.asStateFlow()

    /** Returns true when [sessionId] has a cached entry matching [sessionUpdatedAt] (and within [maxAgeMs] if given). */
    fun isFresh(
        sessionId: String,
        sessionUpdatedAt: Double,
        maxAgeMs: Long? = null,
    ): Boolean = synchronized(lock) {
        isFreshLocked(sessionId, sessionUpdatedAt, maxAgeMs)
    }

    /** Records one fetched [SessionOutputs] snapshot, emitting only when the cached map value changes. */
    fun put(
        sessionId: String,
        outputs: SessionOutputs,
        sessionUpdatedAt: Double,
    ) {
        val snapshot = synchronized(lock) {
            putLocked(sessionId, outputs, sessionUpdatedAt)
        }
        if (snapshot != null) {
            _outputs.value = snapshot
        }
    }

    /**
     * Fetches [SessionOutputs] for [sessionId] via [loader] when stale or [force] is true,
     * coalescing concurrent in-flight requests for the same session.
     *
     * When [scope] is supplied, the load runs on [scope] so caller screen transitions do not abort
     * an in-flight RPC needed by the destination screen.
     */
    suspend fun fetchIfNeeded(
        sessionId: String,
        sessionUpdatedAt: Double,
        force: Boolean = false,
        maxAgeMs: Long? = null,
        scope: CoroutineScope? = null,
        loader: suspend () -> SessionOutputs,
    ): SessionOutputs? {
        var owned: CompletableDeferred<SessionOutputs?>? = null
        val waitOn: CompletableDeferred<SessionOutputs?> = synchronized(lock) {
            if (!force && isFreshLocked(sessionId, sessionUpdatedAt, maxAgeMs)) {
                return _outputs.value[sessionId]
            }
            inFlight[sessionId] ?: CompletableDeferred<SessionOutputs?>().also { created ->
                inFlight[sessionId] = created
                owned = created
            }
        }
        val created = owned
        if (created != null) {
            val runLoad: suspend () -> Unit = {
                try {
                    val loaded = loader()
                    val snapshot = synchronized(lock) {
                        if (inFlight[sessionId] !== created) {
                            null
                        } else {
                            inFlight.remove(sessionId)
                            putLocked(sessionId, loaded, sessionUpdatedAt)
                        }
                    }
                    if (snapshot != null) {
                        _outputs.value = snapshot
                    }
                    created.complete(loaded)
                } catch (e: CancellationException) {
                    synchronized(lock) {
                        if (inFlight[sessionId] === created) inFlight.remove(sessionId)
                    }
                    created.complete(null)
                    throw e
                } catch (_: Throwable) {
                    synchronized(lock) {
                        if (inFlight[sessionId] === created) inFlight.remove(sessionId)
                    }
                    created.complete(_outputs.value[sessionId])
                }
            }
            if (scope != null) {
                val job = scope.launch { runLoad() }
                job.invokeOnCompletion {
                    if (!created.isCompleted) {
                        synchronized(lock) {
                            if (inFlight[sessionId] === created) inFlight.remove(sessionId)
                        }
                        created.complete(null)
                    }
                }
            } else {
                runLoad()
            }
        }
        return waitOn.await()
    }

    /**
     * Marks all cached stamps stale while retaining their last known [SessionOutputs] values,
     * preventing flicker across reconnects while allowing subsequent checks to reconcile changes.
     */
    fun invalidateStamps() {
        synchronized(lock) {
            if (entries.isEmpty()) return
            for (key in entries.keys.toList()) {
                val current = entries[key] ?: continue
                entries[key] = current.copy(
                    sessionUpdatedAt = Double.NaN,
                    fetchedAtMs = Long.MIN_VALUE,
                )
            }
        }
    }

    /** Removes a deleted session from both the cached map and any in-flight tracking. */
    fun remove(sessionId: String) {
        val snapshot = synchronized(lock) {
            inFlight.remove(sessionId)
            if (entries.remove(sessionId) == null) null else buildSnapshotLocked()
        }
        if (snapshot != null) {
            _outputs.value = snapshot
        }
    }

    /** Removes all deleted sessions in [sessionIds]. */
    fun removeAll(sessionIds: Collection<String>) {
        if (sessionIds.isEmpty()) return
        val snapshot = synchronized(lock) {
            var changed = false
            for (sid in sessionIds) {
                inFlight.remove(sid)
                if (entries.remove(sid) != null) changed = true
            }
            if (changed) buildSnapshotLocked() else null
        }
        if (snapshot != null) {
            _outputs.value = snapshot
        }
    }

    /** Retains only cached entries whose session ID is still present in [liveSessionIds]. */
    fun retainAll(liveSessionIds: Set<String>) {
        val snapshot = synchronized(lock) {
            inFlight.keys.retainAll(liveSessionIds)
            if (entries.keys.retainAll(liveSessionIds)) buildSnapshotLocked() else null
        }
        if (snapshot != null) {
            _outputs.value = snapshot
        }
    }

    /** Clears all cached outputs and cancels write-back for any previously in-flight requests. */
    fun clear() {
        val hadEntries = synchronized(lock) {
            inFlight.clear()
            val nonEmpty = entries.isNotEmpty()
            entries.clear()
            nonEmpty
        }
        if (hadEntries) {
            _outputs.value = emptyMap()
        }
    }

    private fun isFreshLocked(
        sessionId: String,
        sessionUpdatedAt: Double,
        maxAgeMs: Long?,
    ): Boolean {
        val entry = entries[sessionId] ?: return false
        if (entry.sessionUpdatedAt != sessionUpdatedAt) return false
        if (maxAgeMs != null && (nowMs() - entry.fetchedAtMs) >= maxAgeMs) return false
        return true
    }

    private fun putLocked(
        sessionId: String,
        outputs: SessionOutputs,
        sessionUpdatedAt: Double,
    ): Map<String, SessionOutputs>? {
        val existing = entries[sessionId]
        entries.remove(sessionId)
        entries[sessionId] = Entry(
            outputs = outputs,
            sessionUpdatedAt = sessionUpdatedAt,
            fetchedAtMs = nowMs(),
        )
        var evicted = false
        while (entries.size > maxEntries) {
            val oldest = entries.keys.firstOrNull() ?: break
            entries.remove(oldest)
            evicted = true
        }
        return if (!evicted && existing != null && existing.outputs == outputs) {
            null
        } else {
            buildSnapshotLocked()
        }
    }

    private fun buildSnapshotLocked(): Map<String, SessionOutputs> {
        if (entries.isEmpty()) return emptyMap()
        val snapshot = LinkedHashMap<String, SessionOutputs>(entries.size)
        for ((k, v) in entries) {
            snapshot[k] = v.outputs
        }
        return snapshot
    }
}
