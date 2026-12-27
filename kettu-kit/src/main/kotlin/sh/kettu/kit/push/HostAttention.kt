package sh.kettu.kit.push

import kotlinx.serialization.json.JsonElement
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.int
import sh.kettu.kit.core.obj
import sh.kettu.kit.core.str
import sh.kettu.kit.model.KettuNotificationSoundScenario
import sh.kettu.kit.model.PermissionRisk

/**
 * What a host says needs the user in one of its sessions, as its own window notifies it. Every
 * owner's device hears it as the `attention` event, with the title and body the host wrote.
 */
data class HostAttention(
    val kind: Kind,
    val sessionId: String,
    val title: String,
    val body: String,
    /** The request a notification may allow once by itself, and the option that does it. */
    val allowOnce: AllowOnce? = null,
    /** Host-reported permission risk level when present on the attention payload. */
    val risk: PermissionRisk? = null,
    /** Request id used for Deny actions even when Allow once is withheld (e.g. destructive). */
    val denyRequestId: String? = allowOnce?.requestId,
    /** Optional notification sound scenario override reported by the host (`approval`, `turnEnded`, `bot`, `subtask`, `error`). */
    val soundScenario: KettuNotificationSoundScenario? = null,
    /** How many background tasks still run after the turn that ended. */
    val backgroundTasks: Int = 0,
    /** What [title] and [body] are made of; null where only they are known. */
    val parts: AttentionParts? = null,
) {
    val isDestructive: Boolean
        get() = risk == PermissionRisk.DESTRUCTIVE

    enum class Kind(val rawValue: String) {
        PERMISSION("permission"),
        TURN_ENDED("turn-ended"),
        ERROR("error"),
        ROUTINE_ENDED("routine-ended"),
    }

    data class AllowOnce(val requestId: String, val optionId: String)

    companion object {
        const val MAX_TITLE: Int = 120
        const val MAX_BODY: Int = 400
        private const val MAX_ID = 200

        /**
         * A session's notice from an `attention` event, its text held to what a notification
         * shows; null for any other event, for kinds that are not a session's, or a malformed one.
         */
        fun fromEvent(json: JsonElement?): HostAttention? {
            if (json.str("type") != "attention") return null
            val attention = json.obj("attention") ?: return null
            val kind = Kind.entries.firstOrNull { it.rawValue == attention.str("kind") } ?: return null
            val sessionId = attention.str("sessionId")?.takeIf(::isId) ?: return null
            val title = attention.str("title") ?: return null
            val body = attention.str("body") ?: return null
            val allow = attention.obj("allowOnce")
            val requestId = allow.str("requestId")?.takeIf(::isId)
            val optionId = allow.str("optionId")?.takeIf(::isId)
            val reqObj = attention.obj("request")
            val parsedRisk = PermissionRisk.fromRaw(attention.str("risk"))
                ?: PermissionRisk.fromRaw(reqObj.str("risk"))
                ?: if (attention.bool("destructive") == true || reqObj.bool("destructive") == true) {
                    PermissionRisk.DESTRUCTIVE
                } else {
                    null
                }
            val parsedAllowOnce = if (requestId != null && optionId != null) AllowOnce(requestId, optionId) else null
            val resolvedDenyId = parsedAllowOnce?.requestId
                ?: reqObj.str("id")?.takeIf(::isId)
                ?: attention.str("requestId")?.takeIf(::isId)
            val parsedSoundScenario = KettuNotificationSoundScenario.fromWire(attention.str("soundScenario"))
            val parsedParts = AttentionParts.fromJson(attention["parts"])?.takeIf {
                when (it) {
                    is AttentionParts.Request -> kind == Kind.PERMISSION
                    is AttentionParts.TurnEnded -> kind == Kind.TURN_ENDED
                }
            }
            return HostAttention(
                kind = kind,
                sessionId = sessionId,
                title = clip(title, MAX_TITLE),
                body = clip(body, MAX_BODY),
                allowOnce = parsedAllowOnce,
                risk = parsedRisk,
                denyRequestId = resolvedDenyId,
                soundScenario = parsedSoundScenario,
                backgroundTasks = if (kind == Kind.TURN_ENDED) {
                    attention.int("backgroundTasks")?.coerceAtLeast(0)
                        ?: (parsedParts as? AttentionParts.TurnEnded)?.backgroundTasks
                        ?: 0
                } else {
                    0
                },
                parts = parsedParts,
            )
        }

        private fun isId(value: String): Boolean = value.isNotEmpty() && value.length <= MAX_ID

        private fun clip(text: String, max: Int): String {
            if (text.length <= max) return text
            var end = max - 1
            // Never split a surrogate pair at the cut.
            if (text[end - 1].isHighSurrogate()) end -= 1
            return text.substring(0, end) + "…"
        }
    }
}
