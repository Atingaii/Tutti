package cn.sparkon.tutti.ui.common

import androidx.compose.runtime.Composable
import androidx.compose.runtime.Immutable
import androidx.compose.runtime.remember
import androidx.compose.ui.hapticfeedback.HapticFeedback
import androidx.compose.ui.hapticfeedback.HapticFeedbackType
import androidx.compose.ui.platform.LocalHapticFeedback

/**
 * Semantic haptic feedback wrapper over Compose 1.8 [HapticFeedbackType] primitives, tuned for
 * linear resonant actuators (X-axis motors) while degrading cleanly on standard motors.
 */
@Immutable
class KettuHaptics(
    private val feedback: HapticFeedback,
) {
    fun toggle(on: Boolean) {
        feedback.performHapticFeedback(
            if (on) HapticFeedbackType.ToggleOn else HapticFeedbackType.ToggleOff,
        )
    }

    fun segmentTick() {
        feedback.performHapticFeedback(HapticFeedbackType.SegmentTick)
    }

    fun segmentFrequentTick() {
        feedback.performHapticFeedback(HapticFeedbackType.SegmentFrequentTick)
    }

    fun threshold() {
        feedback.performHapticFeedback(HapticFeedbackType.GestureThresholdActivate)
    }

    fun confirm() {
        feedback.performHapticFeedback(HapticFeedbackType.Confirm)
    }

    fun reject() {
        feedback.performHapticFeedback(HapticFeedbackType.Reject)
    }

    fun contextClick() {
        feedback.performHapticFeedback(HapticFeedbackType.ContextClick)
    }

    fun longPress() {
        feedback.performHapticFeedback(HapticFeedbackType.LongPress)
    }
}

/** Remembers a [KettuHaptics] instance backed by [LocalHapticFeedback]. */
@Composable
fun rememberKettuHaptics(): KettuHaptics {
    val feedback = LocalHapticFeedback.current
    return remember(feedback) { KettuHaptics(feedback) }
}

private val REJECT_REQUEST_DECISIONS = setOf(
    "reject",
    "reject_once",
    "reject_always",
    "deny",
    "decline",
    "skip",
    "skipped",
    "later",
    "keep",
    "not_save",
    "cancel",
    "cancelled",
    "stop",
)

/**
 * Returns true when a request answer [decision] represents a rejection, denial, deferral, or
 * dismissal so callers can emit [KettuHaptics.reject] instead of [KettuHaptics.confirm].
 */
internal fun isRejectRequestDecision(decision: String): Boolean {
    val normalized = decision.trim().lowercase()
    return normalized in REJECT_REQUEST_DECISIONS ||
        normalized.startsWith("reject") ||
        normalized.startsWith("deny") ||
        normalized.startsWith("decline")
}
