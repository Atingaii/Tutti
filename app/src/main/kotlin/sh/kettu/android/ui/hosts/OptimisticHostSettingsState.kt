package cn.sparkon.tutti.ui.hosts

/**
 * Single in-flight optimistic mutation entry applied on top of an authoritative host snapshot.
 */
internal data class OptimisticOverlayEntry<T>(
    val key: String,
    val token: Long,
    val apply: (T) -> T,
)

/**
 * Immutable per-key optimistic overlay state over an authoritative [serverValue].
 *
 * Allows host settings screens to apply switch and option changes immediately without disabling
 * sibling controls (preventing gray-out flashes during RPC round-trips), while safely reconciling
 * concurrent mutations, out-of-band `HostAdminEvent` snapshots, and per-key error rollbacks.
 */
internal data class OptimisticOverlayState<T>(
    val serverValue: T,
    val nextToken: Long = 1L,
    val pending: List<OptimisticOverlayEntry<T>> = emptyList(),
) {
    /** Effective UI snapshot: [serverValue] with all in-flight overlays applied in order. */
    val effective: T
        get() = effectiveOver(serverValue)

    /** True when any key currently has an in-flight mutation. */
    val hasPending: Boolean
        get() = pending.isNotEmpty()

    /** True when [key] currently has an in-flight mutation. */
    fun isPending(key: String): Boolean = pending.any { it.key == key }

    /** Applies all in-flight overlays in insertion order onto [baseValue]. */
    fun effectiveOver(baseValue: T): T {
        var value = baseValue
        for (entry in pending) {
            value = entry.apply(value)
        }
        return value
    }

    /**
     * Records a new optimistic mutation for [key], superseding any prior overlay for the same key
     * and moving it to the tail so newer user intent wins over overlapping keys (such as toggling
     * an individual alert after toggling a master switch).
     */
    fun begin(
        key: String,
        apply: (T) -> T,
    ): Pair<OptimisticOverlayState<T>, Long> {
        val token = nextToken
        val updatedPending = ArrayList<OptimisticOverlayEntry<T>>(pending.size + 1)
        for (entry in pending) {
            if (entry.key != key) updatedPending.add(entry)
        }
        updatedPending.add(OptimisticOverlayEntry(key = key, token = token, apply = apply))
        return copy(nextToken = token + 1L, pending = updatedPending) to token
    }

    /**
     * Updates the authoritative [serverValue] from an out-of-band event without discarding
     * still-in-flight local overlays.
     */
    fun onServerSnapshot(snapshot: T): OptimisticOverlayState<T> =
        copy(serverValue = snapshot)

    /**
     * Commits a successful mutation for [key] and [token], updating [serverValue] and removing
     * [key]'s overlay only if no newer mutation for [key] has superseded [token].
     */
    fun commit(
        key: String,
        token: Long,
        updatedServerValue: T = serverValue,
    ): OptimisticOverlayState<T> {
        val updatedPending = pending.filterNot { it.key == key && it.token == token }
        return copy(serverValue = updatedServerValue, pending = updatedPending)
    }

    /**
     * Rolls back a failed mutation for [key] and [token] without touching unrelated in-flight
     * overlays or superseding newer mutations on [key].
     */
    fun rollback(
        key: String,
        token: Long,
    ): OptimisticOverlayState<T> {
        val updatedPending = pending.filterNot { it.key == key && it.token == token }
        return copy(pending = updatedPending)
    }

    /** Replaces [serverValue] and discards all pending overlays (e.g. full manual reload). */
    fun reset(snapshot: T): OptimisticOverlayState<T> =
        copy(serverValue = snapshot, pending = emptyList())
}
