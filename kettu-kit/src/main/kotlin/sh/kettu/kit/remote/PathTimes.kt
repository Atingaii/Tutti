// Adapted from https://github.com/KettuAI/android/tree/v0.0.36
package sh.kettu.kit.remote

/**
 * A path to a host as ranking knows it: its unique key, whether it goes through a relay,
 * and an optional server-reported load penalty in milliseconds for relay paths.
 */
data class PathRef(
    val key: String,
    val relay: Boolean,
    val penaltyMs: Int = 0,
) {
    constructor(reach: HostReach, penaltyMs: Int = 0) : this(
        key = reach.pathKey,
        relay = reach.isRelay,
        penaltyMs = if (reach.isRelay) penaltyMs else 0,
    )
}

/**
 * Tracks round-trip latency samples and recent failures per path to a host, and decides ranking
 * and path switches using composite stability scoring:
 * - Each path's base latency is the median of its last 5 RTT samples (compressed inside the 150 ms
 *   sweet spot by 0.35x and linear above 150 ms);
 * - Jitter (`max - median` above 80 ms) adds `0.5 * (jitter - 80)` capped at 300 ms;
 * - Relay paths include server-reported `penaltyMs`;
 * - Recent failures within 10 minutes add fixed-step penalties (1 -> +120, 2 -> +240, 3+ -> +480)
 *   and trigger a 90 s single-drop cooldown or 15 min repeated-failure cooldown (>= 2 in 10 min);
 * - Direct paths divide composite score by `1.2` so direct wins when close to a relay;
 * - Healthy switches require both `toScore <= fromScore * 0.7` and `fromScore - toScore >= 25.0`.
 */
class PathTimes(
    private val nowMs: () -> Long = { System.nanoTime() / 1_000_000L },
) {
    private val times = HashMap<String, ArrayDeque<Double>>()
    private val failures = HashMap<String, MutableList<Long>>()
    private val repeatedCooldownUntil = HashMap<String, Long>()

    /** Records an RTT sample (ms) for [key]; returns true when it exceeds 2x the prior median. */
    fun sample(key: String, rttMs: Double): Boolean {
        if (!rttMs.isFinite() || rttMs < 0.0) return false
        val before = rtt(key)
        val kept = times.getOrPut(key) { ArrayDeque(SAMPLES) }
        kept.addLast(rttMs)
        if (kept.size > SAMPLES) kept.removeFirst()
        return before != null && rttMs > before * SLOW_RATIO
    }

    /** Records a path drop, failure, or timeout at [atMs], updating drop and repeated cooldowns. */
    fun failed(key: String, atMs: Long = nowMs()) {
        val existingUntil = repeatedCooldownUntil[key]
        if (existingUntil != null && atMs >= existingUntil) {
            repeatedCooldownUntil.remove(key)
        }
        val kept = retainedFailures(key, atMs).toMutableList()
        kept.add(atMs)
        failures[key] = kept
        val inWindow = kept.count { recorded ->
            val age = atMs - recorded
            age in 0L..FAILURE_WINDOW_MS
        }
        if (inWindow >= 2) {
            val until = atMs + REPEATED_FAILURE_COOLDOWN_MS
            val prev = repeatedCooldownUntil[key]
            repeatedCooldownUntil[key] = if (prev != null) maxOf(prev, until) else until
        }
    }

    /** Clears recorded path failures and cooldowns (e.g. after a network change or manual retry). */
    fun clearFailures() {
        failures.clear()
        repeatedCooldownUntil.clear()
    }

    /** Returns the median of recent RTT samples (ms) for [key], or null before the first sample. */
    fun rtt(key: String): Double? {
        val kept = times[key]
        if (kept.isNullOrEmpty()) return null
        val sorted = kept.sorted()
        val mid = sorted.size / 2
        return if (sorted.size % 2 == 1) sorted[mid] else (sorted[mid - 1] + sorted[mid]) / 2.0
    }

    /** Returns the jitter penalty derived from recent RTT samples on [key]. */
    fun jitterPenalty(key: String): Double {
        val kept = times[key]
        if (kept.isNullOrEmpty()) return 0.0
        return Companion.jitterPenalty(kept)
    }

    /** Returns the number of failures recorded for [key] within [FAILURE_WINDOW_MS] (10 min). */
    fun recentFailureCount(key: String, atMs: Long = nowMs()): Int =
        retainedFailures(key, atMs).count { recorded ->
            val age = atMs - recorded
            age in 0L..FAILURE_WINDOW_MS
        }

    /** Returns true when >= 2 failures within [FAILURE_WINDOW_MS] keep a 15-minute cooldown active. */
    fun isRepeatedFailureCoolingDown(key: String, atMs: Long = nowMs()): Boolean {
        val until = repeatedCooldownUntil[key] ?: return false
        return atMs < until
    }

    /**
     * Returns true when [key] should be deprioritized on reconnect: within 90 s of its last failure,
     * or within 15 min of a repeated failure (>= 2 failures within 10 min).
     */
    fun isCoolingDown(key: String, atMs: Long = nowMs()): Boolean {
        if (isRepeatedFailureCoolingDown(key, atMs)) return true
        val last = retainedFailures(key, atMs).lastOrNull() ?: return false
        val age = atMs - last
        return age in 0L until RECENT_DROP_COOLDOWN_MS
    }

    /** Computes the composite stability score (lower is better), or null when [path] has no samples. */
    fun score(path: PathRef, atMs: Long = nowMs()): Double? {
        val baseRtt = rtt(path.key) ?: return null
        val base = effectiveRtt(baseRtt) +
            jitterPenalty(path.key) +
            failurePenalty(recentFailureCount(path.key, atMs))
        if (path.relay) {
            val loadPenalty = if (path.penaltyMs > 0) path.penaltyMs.toDouble() else 0.0
            return base + loadPenalty
        }
        return base / NO_RELAY_MARGIN
    }

    /** Orders [paths] from best composite score to worst; unmeasured paths come last in input order. */
    fun rank(paths: List<PathRef>, atMs: Long = nowMs()): List<PathRef> {
        data class Entry(val path: PathRef, val order: Int, val score: Double?)
        return paths.mapIndexed { order, path -> Entry(path, order, score(path, atMs)) }
            .sortedWith { a, b ->
                when {
                    a.score != null && b.score != null && a.score != b.score -> a.score.compareTo(b.score)
                    a.score == null && b.score != null -> 1
                    a.score != null && b.score == null -> -1
                    else -> a.order.compareTo(b.order)
                }
            }
            .map { it.path }
    }

    /**
     * Returns whether to switch from [from] to [to]: always switch off a failing path, or switch
     * between healthy paths only when composite score improves by both [MOVE_RATIO] and [MIN_MOVE_GAIN].
     */
    fun shouldMove(from: PathRef, to: PathRef, failing: Boolean, atMs: Long = nowMs()): Boolean {
        if (to.key == from.key) return false
        if (failing) return true
        val toScore = score(to, atMs) ?: return false
        val fromScore = score(from, atMs) ?: return true
        return toScore <= fromScore * MOVE_RATIO && (fromScore - toScore) >= MIN_MOVE_GAIN
    }

    private fun retainedFailures(key: String, atMs: Long): List<Long> =
        (failures[key] ?: emptyList()).filter { recorded ->
            val age = atMs - recorded
            age in 0L..REPEATED_FAILURE_COOLDOWN_MS
        }

    companion object {
        const val SAMPLES: Int = 5
        const val SWEET_SPOT_RTT_MS: Double = 150.0
        const val SWEET_SPOT_SLOPE: Double = 0.35
        const val JITTER_THRESHOLD_MS: Double = 80.0
        const val JITTER_WEIGHT: Double = 0.5
        const val MAX_JITTER_PENALTY_MS: Double = 300.0
        const val FAILURE_WINDOW_MS: Long = 600_000L
        const val MAX_DOUBLINGS: Int = 3
        const val FAILURE_BASE_PENALTY_MS: Double = 120.0
        const val RECENT_DROP_COOLDOWN_MS: Long = 90_000L
        const val REPEATED_FAILURE_COOLDOWN_MS: Long = 900_000L
        const val NO_RELAY_MARGIN: Double = 1.2
        const val MOVE_RATIO: Double = 0.7
        const val MIN_MOVE_GAIN: Double = 25.0
        const val SLOW_RATIO: Double = 2.0
        /** Minimum cooldown between slow-ping path comparisons (2 minutes). */
        const val SLOW_COMPARE_GAP_MS: Long = 120_000L

        /** Compresses latency differences inside the 150 ms sweet spot, leaving higher RTT linear. */
        fun effectiveRtt(ms: Double): Double {
            val clamped = maxOf(0.0, ms)
            return if (clamped <= SWEET_SPOT_RTT_MS) {
                clamped * SWEET_SPOT_SLOPE
            } else {
                SWEET_SPOT_RTT_MS * SWEET_SPOT_SLOPE + (clamped - SWEET_SPOT_RTT_MS)
            }
        }

        /** Fixed-step failure penalty: 0 -> 0, 1 -> 120, 2 -> 240, 3+ -> 480. */
        fun failurePenalty(count: Int): Double {
            if (count <= 0) return 0.0
            return FAILURE_BASE_PENALTY_MS * (1 shl (minOf(MAX_DOUBLINGS, count) - 1)).toDouble()
        }

        /** Jitter penalty from recent RTT samples: half of `(max - median - 80)`, capped at 300. */
        fun jitterPenalty(samples: Collection<Double>): Double {
            if (samples.isEmpty()) return 0.0
            val sorted = samples.sorted()
            val mid = sorted.size / 2
            val median = if (sorted.size % 2 == 1) sorted[mid] else (sorted[mid - 1] + sorted[mid]) / 2.0
            val maxSample = sorted.last()
            val jitter = maxOf(0.0, maxSample - median)
            return if (jitter > JITTER_THRESHOLD_MS) {
                minOf(MAX_JITTER_PENALTY_MS, (jitter - JITTER_THRESHOLD_MS) * JITTER_WEIGHT)
            } else {
                0.0
            }
        }

        /**
         * Returns the cooldown delay (ms) before running a path compare triggered by a slow ping:
         * waits until [gapMs] has elapsed since [lastCompareAtMs], or 0 ms when ready.
         */
        fun slowCompareDelayMs(
            lastCompareAtMs: Long?,
            nowMs: Long,
            gapMs: Long = SLOW_COMPARE_GAP_MS,
        ): Long {
            val last = lastCompareAtMs ?: return 0L
            return maxOf(0L, last + gapMs - nowMs)
        }
    }
}
