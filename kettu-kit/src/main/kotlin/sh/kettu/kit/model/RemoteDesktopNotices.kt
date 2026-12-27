package sh.kettu.kit.model

/** The notices that only end earlier ones, and which ones they end. */
private val NOTICE_ENDS = mapOf(
    "uipi_cleared" to setOf("uipi_blocked"),
    "screen_saver_cleared" to setOf("screen_saver_view_only", "screen_saver_protected", "screen_saver_active"),
    "screen_unlocked" to setOf("screen_locked"),
    "display_ready" to setOf("display_waiting"),
)

/** The notices this app has words of its own for, whatever message they come with. */
private val NOTICES_WITH_WORDS = NOTICE_ENDS.values.flatten().toSet() + setOf("permission_lost", "encoder_fallback")

/** What a viewer does with the notice it shows once another arrives. */
enum class RemoteDesktopNoticeEffect {
    SHOW,

    /** Shown in general words, and taken away after [UNKNOWN_REMOTE_DESKTOP_NOTICE_MS]. */
    SHOW_BRIEFLY,
    CLEAR,
    KEEP,
}

/** How long a notice this version does not know stays: it cannot tell which later one ends it. */
const val UNKNOWN_REMOTE_DESKTOP_NOTICE_MS = 10_000L

/** Whether a picture shown after it ends the notice too, as the one that ends it may never come. */
fun remoteDesktopNoticeEndsWithPicture(code: String?): Boolean = code == "display_waiting"

fun remoteDesktopNoticeEffect(shown: String?, code: String, message: String): RemoteDesktopNoticeEffect {
    NOTICE_ENDS[code]?.let { ended ->
        return if (shown in ended) RemoteDesktopNoticeEffect.CLEAR else RemoteDesktopNoticeEffect.KEEP
    }
    return when {
        code in NOTICES_WITH_WORDS -> RemoteDesktopNoticeEffect.SHOW
        // One this version does not know: without a message it most likely ends another. With one it
        // says something, but not more than a notice the user can read.
        message.isBlank() || shown in NOTICES_WITH_WORDS -> RemoteDesktopNoticeEffect.KEEP
        else -> RemoteDesktopNoticeEffect.SHOW_BRIEFLY
    }
}
