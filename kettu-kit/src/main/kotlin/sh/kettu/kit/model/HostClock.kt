package sh.kettu.kit.model

import sh.kettu.kit.core.str

/** A smaller gap is a request's own delay or ordinary drift, so it is not corrected for. */
const val CLOCK_SKEW_MS: Long = 2_000L

/**
 * How far this phone's clock is ahead of a computer's, read from a session snapshot asked for at
 * [sentAtMs] and received at [receivedAtMs], both by the phone's clock. Add it to one of the
 * computer's times to get the phone's.
 *
 * [current] is kept while the snapshot agrees with it, so a slow answer does not move the durations
 * on screen. A session that is not live gives no time and changes nothing; a running one without a
 * time comes from a computer that does not send it, and nothing is corrected.
 */
fun clockOffsetAfter(
    current: Long,
    snapshot: SessionSnapshot,
    sentAtMs: Long,
    receivedAtMs: Long,
): Long {
    val hostNow = snapshot.hostNow?.takeIf { it.isFinite() && it > 0.0 }?.toLong()
    if (hostNow == null) {
        val status = snapshot.session.str("status")
        val running = status == SessionStatus.RUNNING.rawValue ||
            status == SessionStatus.AWAITING_PERMISSION.rawValue
        return if (running) 0L else current
    }
    // The computer read its clock at some moment between the two.
    val least = sentAtMs - hostNow
    val most = maxOf(receivedAtMs - hostNow, least)
    fun agrees(offset: Long) = offset > least - CLOCK_SKEW_MS && offset < most + CLOCK_SKEW_MS
    return when {
        agrees(0L) -> 0L
        agrees(current) -> current
        else -> least
    }
}
