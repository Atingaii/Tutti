package sh.kettu.kit.push

import kotlinx.serialization.json.JsonElement
import kotlinx.serialization.json.JsonObject
import sh.kettu.kit.core.primOrNull
import sh.kettu.kit.core.str

/**
 * What a notice's text is made of, which newer computers send next to the text so that the app can
 * write Kettu's own words in its own language. The command, the file, the reply and the title are
 * the ones the text has. They say nothing of what may be allowed: the computer decides that.
 */
sealed interface AttentionParts {
    /** What a request asks for. */
    sealed interface Request : AttentionParts

    /**
     * A command: its first line, and how many more follow. Without [command] the agent did not give
     * it, and [agentWords] is what it says of it, which may be anything but the command.
     */
    data class Run(val command: String?, val moreLines: Int = 0, val agentWords: String? = null) : Request

    /** A change of files: the first one, and how many more; [agentWords] as in [Run]. */
    data class Files(
        val change: Change,
        val file: String?,
        val moreFiles: Int = 0,
        val agentWords: String? = null,
    ) : Request

    enum class Change { EDIT, DELETE, MOVE }

    /** Any other tool, by the name the text gives it. */
    data class Use(val tool: String) : Request

    data class Ask(val question: String) : Request

    /** A request that says nothing about itself. */
    data object Permission : Request

    /** A turn that ended. With neither [reply] nor [reason], only the text has the reply. */
    data class TurnEnded(
        val session: String,
        val done: Boolean = false,
        val reply: String? = null,
        val reason: Reason? = null,
        val changedFiles: Int = 0,
        val backgroundTasks: Int = 0,
    ) : AttentionParts

    enum class Reason(val rawValue: String) {
        END_TURN("end_turn"),
        MAX_TOKENS("max_tokens"),
        MAX_TURN_REQUESTS("max_turn_requests"),
        REFUSAL("refusal"),
        CANCELLED("cancelled"),
    }

    companion object {
        /**
         * Null for a kind this version does not know, and as soon as a field it knows is malformed:
         * words made of the rest would say less than the text next to them.
         */
        fun fromJson(json: JsonElement?): AttentionParts? {
            val raw = json as? JsonObject ?: return null
            return try {
                when (raw.str("kind")) {
                    "run" -> {
                        val command = raw.text("command")
                        Run(command, if (command != null) raw.count("moreLines") else 0, raw.text("agentWords"))
                    }
                    "edit" -> files(raw, Change.EDIT)
                    "delete" -> files(raw, Change.DELETE)
                    "move" -> files(raw, Change.MOVE)
                    "use" -> raw.text("tool")?.let(::Use)
                    "ask" -> raw.text("question")?.let(::Ask)
                    "permission" -> Permission
                    "turn-ended" -> raw.text("session")?.let { session ->
                        TurnEnded(
                            session = session,
                            done = raw["done"].primOrNull()?.takeIf { !it.isString }?.content == "true",
                            reply = raw.text("reply"),
                            reason = raw.text("reason")?.let { reason ->
                                Reason.entries.firstOrNull { it.rawValue == reason } ?: throw Malformed()
                            },
                            changedFiles = raw.count("changedFiles"),
                            backgroundTasks = raw.count("backgroundTasks"),
                        )
                    }
                    else -> null
                }
            } catch (_: Malformed) {
                null
            }
        }

        private fun files(raw: JsonObject, change: Change): Files {
            val file = raw.text("file")
            return Files(change, file, if (file != null) raw.count("moreFiles") else 0, raw.text("agentWords"))
        }

        private class Malformed : Exception()

        private fun JsonObject.text(key: String): String? {
            if (key !in this) return null
            return str(key)?.takeIf { it.isNotEmpty() && it.length <= HostAttention.MAX_BODY } ?: throw Malformed()
        }

        private fun JsonObject.count(key: String): Int {
            if (key !in this) return 0
            return this[key].primOrNull()?.takeIf { !it.isString }?.content?.toIntOrNull()?.takeIf { it > 0 }
                ?: throw Malformed()
        }
    }
}
