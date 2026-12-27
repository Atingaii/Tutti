package sh.kettu.kit.terminal

import sh.kettu.kit.model.TerminalTabs

/**
 * Coordinates a terminal surface's [TerminalTabs], per-terminal [TerminalStreamCoordinator]s,
 * and device terminal-port lifecycle (`terminals.restarted`, `host_restarted`, non-resume
 * reconnects).
 */
class TerminalSurfaceTracker(
    val tabs: TerminalTabs = TerminalTabs(),
) {
    private val coordinators = HashMap<String, TerminalStreamCoordinator>()

    /** True after the host's device terminal port closed/restarted; cleared on reopen or reconnect. */
    var portEnded: Boolean = false
        private set

    fun coordinatorOf(
        id: String,
        initialCols: Int = TerminalEmulator.DEFAULT_COLS,
        initialRows: Int = TerminalEmulator.DEFAULT_ROWS,
    ): TerminalStreamCoordinator = coordinators.getOrPut(id) {
        TerminalStreamCoordinator(initialCols = initialCols, initialRows = initialRows)
    }

    fun coordinatorOrNull(id: String): TerminalStreamCoordinator? = coordinators[id]

    /**
     * Handles `ChannelMessage.TerminalsRestarted`: marks every known tab in [ids] as ended
     * (stale), records that the device's terminal port closed, and invalidates all active
     * coordinators so `replayed` resets to `false` for re-attachment on next use.
     */
    fun onTerminalsRestarted(ids: List<String>) {
        tabs.restarted(ids)
        portEnded = true
        invalidateAllAttachments()
    }

    /**
     * Records that a terminal RPC failed with `host_restarted`, resetting active coordinators so
     * the next use reopens the port and re-attaches.
     */
    fun onPortEnded() {
        portEnded = true
        invalidateAllAttachments()
    }

    /**
     * Handles a fresh non-resume host connection: clears [portEnded] and invalidates all active
     * coordinators so surviving terminals re-attach with a fresh replay.
     */
    fun onReconnected() {
        portEnded = false
        invalidateAllAttachments()
    }

    /** Clears [portEnded] before issuing `terminals.list` to reopen the device terminal port. */
    fun beginPortReopen() {
        portEnded = false
    }

    /** Removes a closed or replaced terminal from both [tabs] and the coordinator map. */
    fun remove(id: String) {
        tabs.remove(id)
        coordinators.remove(id)
    }

    private fun invalidateAllAttachments() {
        for (coord in coordinators.values) {
            coord.invalidateAttach()
        }
    }
}
