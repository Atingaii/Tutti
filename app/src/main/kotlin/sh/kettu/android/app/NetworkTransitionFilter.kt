// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package cn.sparkon.tutti.app

/**
 * Filters raw `ConnectivityManager.NetworkCallback` events so initial registration callbacks,
 * duplicate `onAvailable` calls for the same network handle, unchanged `LinkProperties` renewals,
 * and stale `onLost` callbacks for superseded networks do not evict HTTP pools or interrupt
 * cold-start relay dials.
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
    )

    private var activeNetworkHandle: Long? = initialNetworkHandle
    private var sawInitialAvailable: Boolean = false
    private var lastCellularOnly: Boolean = initialCellularOnly
    private var lastNotifyAtMs: Long = 0L
    private var lastLinkFingerprint: String? = null

    fun onAvailable(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (!sawInitialAvailable && initialNetworkHandle != null && networkHandle == initialNetworkHandle) {
            sawInitialAvailable = true
            lastCellularOnly = cellularOnly
            lastNotifyAtMs = nowMs
            return@synchronized Decision(Transition.NONE, cellularOnly)
        }
        sawInitialAvailable = true
        if (activeNetworkHandle == networkHandle) {
            val flipped = cellularOnly != lastCellularOnly
            lastCellularOnly = cellularOnly
            if (flipped) {
                lastNotifyAtMs = nowMs
                return@synchronized Decision(Transition.CHANGED, cellularOnly)
            }
            return@synchronized Decision(Transition.NONE, cellularOnly)
        }
        activeNetworkHandle = networkHandle
        lastLinkFingerprint = null
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        Decision(Transition.RECOVERED, cellularOnly)
    }

    fun onLost(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (activeNetworkHandle != null && activeNetworkHandle != networkHandle) {
            // Stale onLost for a previously superseded network must not disrupt the new active network.
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        sawInitialAvailable = true
        activeNetworkHandle = null
        lastLinkFingerprint = null
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        Decision(Transition.LOST, cellularOnly)
    }

    fun onCapabilitiesChanged(networkHandle: Long, cellularOnly: Boolean, nowMs: Long): Decision = synchronized(this) {
        if (activeNetworkHandle != null && activeNetworkHandle != networkHandle) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (cellularOnly == lastCellularOnly) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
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
            val flipped = cellularOnly != lastCellularOnly
            lastCellularOnly = cellularOnly
            if (flipped) {
                lastNotifyAtMs = nowMs
                return@synchronized Decision(Transition.CHANGED, cellularOnly)
            }
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (linkFingerprint != null && linkFingerprint == lastLinkFingerprint && cellularOnly == lastCellularOnly) {
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (lastNotifyAtMs != 0L && (nowMs - lastNotifyAtMs) < debounceMs) {
            if (linkFingerprint != null) lastLinkFingerprint = linkFingerprint
            lastCellularOnly = cellularOnly
            return@synchronized Decision(Transition.NONE, lastCellularOnly)
        }
        if (linkFingerprint != null) lastLinkFingerprint = linkFingerprint
        lastCellularOnly = cellularOnly
        lastNotifyAtMs = nowMs
        Decision(Transition.CHANGED, cellularOnly)
    }

    companion object {
        const val DEFAULT_DEBOUNCE_MS: Long = 1_500L
    }
}
