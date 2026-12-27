// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package cn.sparkon.tutti.app

import kotlinx.coroutines.CoroutineScope
import kotlinx.coroutines.CoroutineStart
import kotlinx.coroutines.Job
import kotlinx.coroutines.delay
import kotlinx.coroutines.launch

/**
 * Filters raw `ConnectivityManager.NetworkCallback` events so initial registration callbacks,
 * duplicate `onAvailable` calls for the same network handle, unchanged `LinkProperties` renewals,
 * and stale `onLost` callbacks for superseded networks do not evict HTTP pools or interrupt
 * cold-start relay dials.
 *
 * Link-property changes that arrive inside the post-transition debounce window (for example a VPN
 * tunnel or DNS switch right after Wi-Fi recovery) are coalesced into a single deferred retry
 * instead of overwriting the baseline and getting dropped. Cold-start DHCP address/DNS completion
 * on the initial network within the first debounce window updates the baseline quietly so startup
 * dials are never disrupted.
 */
internal class NetworkTransitionFilter(
    private val initialNetworkHandle: Long?,
    initialCellularOnly: Boolean,
    private val debounceMs: Long = DEFAULT_DEBOUNCE_MS,
) {
    enum class Transition {
        /** No real network transition occurred; callers must leave connections intact. */
        NONE,

        /** The active default network was lost. */
        LOST,

        /** The active default network's transport or link properties materially changed. */
        CHANGED,

        /** A new default network became available (initial offline recovery or network handoff). */
        RECOVERED,
    }

    data class Decision(
        val transition: Transition,
        val cellularOnly: Boolean,
        /** Delay before polling [onDebounceElapsed], or null when no deferred flush is needed. */
        val retryAfterMs: Long? = null,
    )

    private var activeNetworkHandle: Long? = initialNetworkHandle
    private var sawInitialAvailable: Boolean = false
    private var inInitialRegistrationWindow: Boolean = initialNetworkHandle != null
    private var lastCellularOnly: Boolean = initialCellularOnly
    private var lastNotifyAtMs: Long? = null
    private var lastLinkFingerprint: String? = null

    private var pendingChange: Boolean = false
    private var pendingLinkFingerprint: String? = null
    private var pendingCellularOnly: Boolean = initialCellularOnly
    private var pendingNotifyAtMs: Long = 0L

    fun hasPendingChange(): Boolean = synchronized(this) { pendingChange }

    fun onAvailable(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (!sawInitialAvailable && initialNetworkHandle != null && networkHandle == initialNetworkHandle) {
            sawInitialAvailable = true
            lastCellularOnly = cellularOnly
            lastNotifyAtMs = nowMs
            inInitialRegistrationWindow = true
            return@synchronized Decision(Transition.NONE, cellularOnly)
        }
        sawInitialAvailable = true
        if (activeNetworkHandle == networkHandle) {
            val flipped = cellularOnly != lastCellularOnly
            if (flipped) {
                if (pendingChange && pendingLinkFingerprint != null) {
                    lastLinkFingerprint = pendingLinkFingerprint
                }
                clearPendingLocked()
                lastCellularOnly = cellularOnly
                lastNotifyAtMs = nowMs
                inInitialRegistrationWindow = false
                return@synchronized Decision(Transition.CHANGED, cellularOnly)
            }
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        clearPendingLocked()
        activeNetworkHandle = networkHandle
        lastLinkFingerprint = null
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        inInitialRegistrationWindow = false
        Decision(Transition.RECOVERED, cellularOnly)
    }

    fun onLost(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (activeNetworkHandle != null && activeNetworkHandle != networkHandle) {
            // Stale onLost for a previously superseded network must not disrupt the new active network.
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        sawInitialAvailable = true
        clearPendingLocked()
        activeNetworkHandle = null
        lastLinkFingerprint = null
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        inInitialRegistrationWindow = false
        Decision(Transition.LOST, cellularOnly)
    }

    fun onCapabilitiesChanged(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (activeNetworkHandle != null && activeNetworkHandle != networkHandle) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (cellularOnly == lastCellularOnly) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (pendingChange && pendingLinkFingerprint != null) {
            lastLinkFingerprint = pendingLinkFingerprint
        }
        clearPendingLocked()
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        inInitialRegistrationWindow = false
        Decision(Transition.CHANGED, cellularOnly)
    }

    fun onLinkPropertiesChanged(
        networkHandle: Long,
        linkFingerprint: String?,
        cellularOnly: Boolean,
        nowMs: Long,
    ): Decision = synchronized(this) {
        if (activeNetworkHandle != null && activeNetworkHandle != networkHandle) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (lastLinkFingerprint == null && linkFingerprint != null) {
            // First LinkProperties callback after registration or handoff establishes the baseline.
            lastLinkFingerprint = linkFingerprint
            clearPendingLocked()
            val flipped = cellularOnly != lastCellularOnly
            lastCellularOnly = cellularOnly
            if (flipped) {
                lastNotifyAtMs = nowMs
                inInitialRegistrationWindow = false
                return@synchronized Decision(Transition.CHANGED, cellularOnly)
            }
            if (lastNotifyAtMs == null && inInitialRegistrationWindow) {
                lastNotifyAtMs = nowMs
            }
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (linkFingerprint != null && linkFingerprint == lastLinkFingerprint && cellularOnly == lastCellularOnly) {
            // Link reverted back to the last notified state; cancel any deferred retry.
            clearPendingLocked()
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        val lastAt = lastNotifyAtMs
        if (lastAt != null && (nowMs - lastAt) in 0L until debounceMs) {
            if (inInitialRegistrationWindow &&
                initialNetworkHandle != null &&
                activeNetworkHandle == initialNetworkHandle &&
                cellularOnly == lastCellularOnly
            ) {
                // Cold-start DHCP/IPv6 completion on the initial network only refines the baseline.
                if (linkFingerprint != null) lastLinkFingerprint = linkFingerprint
                clearPendingLocked()
                return@synchronized Decision(Transition.NONE, lastCellularOnly)
            }
            pendingChange = true
            pendingLinkFingerprint = linkFingerprint
            pendingCellularOnly = cellularOnly
            pendingNotifyAtMs = lastAt + debounceMs
            val retryAfterMs = (pendingNotifyAtMs - nowMs).coerceAtLeast(1L)
            return@synchronized Decision(Transition.NONE, lastCellularOnly, retryAfterMs = retryAfterMs)
        }
        clearPendingLocked()
        if (linkFingerprint != null) lastLinkFingerprint = linkFingerprint
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        inInitialRegistrationWindow = false
        Decision(Transition.CHANGED, cellularOnly)
    }

    /**
     * Evaluates a previously debounced link change once its scheduled debounce delay elapses.
     * Emits [Transition.CHANGED] only if the pending link fingerprint or cellular flag still
     * differs from the last notified state.
     */
    fun onDebounceElapsed(nowMs: Long): Decision = synchronized(this) {
        if (!pendingChange) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (nowMs < pendingNotifyAtMs) {
            val remainingMs = (pendingNotifyAtMs - nowMs).coerceAtLeast(1L)
            return@synchronized Decision(Transition.NONE, lastCellularOnly, retryAfterMs = remainingMs)
        }
        val fp = pendingLinkFingerprint
        val cellular = pendingCellularOnly
        val linkChanged = fp == null || fp != lastLinkFingerprint
        val cellularChanged = cellular != lastCellularOnly
        clearPendingLocked()
        if (!linkChanged && !cellularChanged) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (fp != null) lastLinkFingerprint = fp
        lastCellularOnly = cellular
        lastNotifyAtMs = nowMs
        inInitialRegistrationWindow = false
        Decision(Transition.CHANGED, cellular)
    }

    private fun clearPendingLocked() {
        pendingChange = false
        pendingLinkFingerprint = null
        pendingCellularOnly = lastCellularOnly
        pendingNotifyAtMs = 0L
    }

    companion object {
        const val DEFAULT_DEBOUNCE_MS: Long = 1_500L
    }
}

/**
 * Serializes [NetworkTransitionFilter] callback updates with its deferred debounce flush coroutine
 * so ConnectivityManager binder callbacks and delayed retries never race.
 */
internal class NetworkTransitionCoordinator(
    private val filter: NetworkTransitionFilter,
    private val scope: CoroutineScope,
    private val clockMs: () -> Long,
    private val onDecision: (NetworkTransitionFilter.Decision) -> Unit,
    private val delayFn: suspend (Long) -> Unit = { delay(it) },
) {
    private val lock = Any()
    private var pendingRetryJob: Job? = null

    fun onAvailable(networkHandle: Long, cellularOnly: Boolean) {
        dispatch { nowMs -> filter.onAvailable(networkHandle, cellularOnly, nowMs) }
    }

    fun onLost(networkHandle: Long, cellularOnly: Boolean) {
        dispatch { nowMs -> filter.onLost(networkHandle, cellularOnly, nowMs) }
    }

    fun onCapabilitiesChanged(networkHandle: Long, cellularOnly: Boolean) {
        dispatch { nowMs -> filter.onCapabilitiesChanged(networkHandle, cellularOnly, nowMs) }
    }

    fun onLinkPropertiesChanged(networkHandle: Long, linkFingerprint: String?, cellularOnly: Boolean) {
        dispatch { nowMs -> filter.onLinkPropertiesChanged(networkHandle, linkFingerprint, cellularOnly, nowMs) }
    }

    private fun dispatch(step: (Long) -> NetworkTransitionFilter.Decision) {
        val decision = synchronized(lock) {
            val result = step(clockMs())
            syncRetryLocked(result.retryAfterMs)
            result
        }
        onDecision(decision)
    }

    private fun syncRetryLocked(retryAfterMs: Long?) {
        if (retryAfterMs != null) {
            pendingRetryJob?.cancel()
            lateinit var scheduledJob: Job
            scheduledJob = scope.launch(start = CoroutineStart.LAZY) {
                delayFn(retryAfterMs)
                val decision = synchronized(lock) {
                    if (pendingRetryJob !== scheduledJob) return@launch
                    pendingRetryJob = null
                    val next = filter.onDebounceElapsed(clockMs())
                    if (next.retryAfterMs != null) {
                        syncRetryLocked(next.retryAfterMs)
                    }
                    next
                }
                if (decision.transition != NetworkTransitionFilter.Transition.NONE) {
                    onDecision(decision)
                }
            }
            pendingRetryJob = scheduledJob
            scheduledJob.start()
        } else if (!filter.hasPendingChange()) {
            pendingRetryJob?.cancel()
            pendingRetryJob = null
        }
    }
}
