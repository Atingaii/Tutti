package sh.kettu.kit.client

import kotlinx.coroutines.CancellationException
import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.Job
import kotlinx.coroutines.launch
import java.util.UUID

/**
 * Coordinates on-demand host device list polling (`devices.watchList` / `devices.unwatchList`)
 * across one or more foreground screens:
 * - Reference-counts active consumers by token (`UUID`) so overlapping transitions never send a
 *   premature `devices.unwatchList`.
 * - Serializes RPC calls so concurrent coroutines never reorder watch/unwatch state on the host.
 * - Re-sends `devices.watchList` after `devices.restarted` or a new non-resume connection while
 *   at least one consumer is still on screen.
 * - Preserves host watch state across a resumed connection unless visibility changed while offline
 *   or a previous sync failed.
 */
class MobileDeviceListWatcher(
    private val devices: MobileDeviceClient,
    private val scope: CoroutineScope,
) {
    private sealed class Synced {
        data object Unknown : Synced()
        data class Sent(val watching: Boolean) : Synced()
    }

    private val lock = Any()
    private val consumers = LinkedHashSet<UUID>()
    private var connected = false
    private var synced: Synced = Synced.Sent(false)
    private var generation = 0
    private var syncTail: Job? = null

    /** True while at least one foreground screen is retaining the host's device list. */
    val isWatching: Boolean get() = synchronized(lock) { consumers.isNotEmpty() }

    /** Registers [token] as an active device list consumer and sends `devices.watchList` if needed. */
    fun retain(token: UUID) {
        synchronized(lock) {
            consumers.add(token)
            syncIfNeededLocked()
        }
    }

    /** Releases [token]'s claim and sends `devices.unwatchList` once no consumers remain. */
    fun release(token: UUID) {
        synchronized(lock) {
            consumers.remove(token)
            syncIfNeededLocked()
        }
    }

    /** Pauses sending while the host connection is down until reconnect or resume. */
    fun disconnected() {
        synchronized(lock) {
            connected = false
        }
    }

    /**
     * Called on a fresh non-resume host connection where the host starts with list watching off:
     * resets the synced state to `false` and immediately re-sends `devices.watchList` if watched.
     */
    fun reconnected() {
        synchronized(lock) {
            connected = true
            synced = Synced.Sent(false)
            syncIfNeededLocked()
        }
    }

    /**
     * Called when an existing connection resumes:
     * keeps the host's preserved watch state unless visibility changed while offline or a prior
     * watch/unwatch RPC failed.
     */
    fun resumed() {
        synchronized(lock) {
            connected = true
            syncIfNeededLocked()
        }
    }

    /**
     * Called when the host emits `devices.restarted`, indicating the device port reset and dropped
     * its watch registration: re-sends `devices.watchList` if any screen is currently watching.
     */
    fun onDevicesRestarted() {
        synchronized(lock) {
            synced = Synced.Sent(false)
            syncIfNeededLocked()
        }
    }

    /** Suspends until all queued `devices.watchList` / `devices.unwatchList` RPCs settle. */
    suspend fun flush() {
        while (true) {
            val tail = synchronized(lock) { syncTail } ?: break
            tail.join()
            if (synchronized(lock) { syncTail === tail }) break
        }
    }

    private fun syncIfNeededLocked() {
        if (!connected) return
        val wantWatching = consumers.isNotEmpty()
        val desired = Synced.Sent(wantWatching)
        if (synced == desired) return
        synced = desired
        generation += 1
        val currentGen = generation
        val previous = syncTail
        val job = scope.launch {
            previous?.join()
            try {
                if (wantWatching) {
                    devices.watchList()
                } else {
                    devices.unwatchList()
                }
            } catch (e: CancellationException) {
                throw e
            } catch (_: Throwable) {
                synchronized(lock) {
                    if (generation == currentGen) {
                        synced = Synced.Unknown
                    }
                }
            }
        }
        syncTail = job
    }
}
