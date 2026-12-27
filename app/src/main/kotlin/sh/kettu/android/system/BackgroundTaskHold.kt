package cn.sparkon.tutti.system

/**
 * How long the app stays connected in the background only for tasks that agents left running.
 *
 * A computer counts a development server or a file watcher like any other command, so such tasks may
 * never end. The time is therefore limited, added up over all sessions until the app is opened again.
 */
internal class BackgroundTaskHold(private val limitMs: Long = LIMIT_MS) {
    companion object {
        /** As long as an active card lives without news. */
        const val LIMIT_MS = LiveUpdateReducer.ACTIVE_STALE_TIMEOUT_MS
    }

    /** A session that waits on background tasks. */
    data class Waiting(
        val hostId: String,
        /** The agent keeps its turn open meanwhile, so its end is still to be told. */
        val turnOpen: Boolean,
        /** Its Live Update card is on and was not read or put away. */
        val hasCard: Boolean,
    )

    private var heldMs = 0L
    private var heldSinceMs: Long? = null

    /** What is left of the limit, or null while nothing is held in the background. */
    val remainingMs: Long?
        get() = heldSinceMs?.let { (limitMs - heldMs).coerceAtLeast(0L) }

    /**
     * The computers to stay connected to for [waiting]. [allowed] is false when notifications or the
     * background connection are off or were stopped; [nowMs] is a clock that also runs in sleep.
     */
    fun hosts(waiting: List<Waiting>, allowed: Boolean, inBackground: Boolean, nowMs: Long): Set<String> {
        heldSinceMs?.let { heldMs += (nowMs - it).coerceAtLeast(0L) }
        heldSinceMs = null
        if (!inBackground) heldMs = 0L
        if (!allowed || heldMs >= limitMs) return emptySet()
        val hosts = waiting.filter { it.turnOpen || it.hasCard }.mapTo(LinkedHashSet()) { it.hostId }
        if (inBackground && hosts.isNotEmpty()) heldSinceMs = nowMs
        return hosts
    }
}
