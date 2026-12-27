package sh.kettu.kit.model

import kotlinx.serialization.json.JsonArray
import kotlinx.serialization.json.JsonNull
import kotlinx.serialization.json.JsonObject
import sh.kettu.kit.core.bool
import sh.kettu.kit.core.str

// A turn that ended normally though the agent gave nothing: no words, no tool call and nothing else
// to show for it. The same rule as the desktop app's `empty-reply.ts`, read off the entries as the
// computer sent them: anything that may count as an answer, or cannot be told, is no empty reply.

/** An empty reply, by the `turn_end` entry it ended at. */
data class EmptyReply(
    val endId: String,
    /** Its message can be sent again: the user's own, of the latest turn. */
    val retryable: Boolean,
)

/** The turns of this thread that ended with an empty reply, by the id of their `turn_end`. */
fun ThreadState.emptyReplies(): Map<String, EmptyReply> {
    var found: LinkedHashMap<String, EmptyReply>? = null
    val order = orderView
    for (at in order.indices) {
        val end = rawEntry(order[at]) ?: continue
        if (end.str("kind") != "turn_end" || end.str("stopReason") != "end_turn") continue
        val prompt = emptyReplyPrompt(at) ?: continue
        // The latest turn is still open while its background work runs, and can go on with a reply.
        if (session.waitingBackground == true && isLatestPrompt(prompt)) continue
        val replies = found ?: LinkedHashMap<String, EmptyReply>().also { found = it }
        replies[order[at]] = EmptyReply(order[at], retryable = canSendAgain(prompt, at))
    }
    return found.orEmpty()
}

/** The message whose turn ended at [at] with an empty reply; null when it is not empty or not loaded. */
private fun ThreadState.emptyReplyPrompt(at: Int): JsonObject? {
    val order = orderView
    var prompt: JsonObject? = null
    var i = at - 1
    while (i >= 0 && prompt == null) {
        val entry = rawEntry(order[i]) ?: return null
        // A round background work set off ends after the turn's own end, so it finds that end here.
        if (entry.startsTurn) prompt = entry else if (!entry.saysNothing) return null
        i--
    }
    if (prompt == null || prompt.bool("approval") == true || prompt.bool("shown") == true || prompt.isCommand) return null
    // The agent went on by itself after the end, as when its background work was over.
    for (next in at + 1 until order.size) {
        val entry = rawEntry(order[next]) ?: continue
        if (entry.startsTurn) break
        when (entry.str("kind")) {
            "turn_end", "git" -> continue
            "notice" -> if (entry.isSet("backgroundEnded")) return null
            else -> return null
        }
    }
    return prompt
}

/** Only the user's own message of the latest turn: an older one would go out of its order. */
private fun ThreadState.canSendAgain(prompt: JsonObject, at: Int): Boolean {
    if (session.origin == SessionOrigin.SUBAGENT || session.origin == SessionOrigin.BOT_WORK) return false
    // An answer to a channel's message goes back to its chat, which one sent from here would not.
    if (listOf("from", "approval", "kettu", "channel").any { prompt.has(it) }) return false
    for (i in orderView.lastIndex downTo at + 1) {
        val entry = rawEntry(orderView[i]) ?: continue
        // A failure after the turn has a retry of its own.
        if (entry.str("kind") == "user" || (entry.str("kind") == "notice" && entry.str("severity") == "error")) return false
    }
    return true
}

private fun ThreadState.isLatestPrompt(prompt: JsonObject): Boolean =
    orderView.asReversed().firstNotNullOfOrNull { id -> rawEntry(id)?.takeIf { it.startsTurn } } === prompt

private val JsonObject.startsTurn: Boolean
    get() = str("kind") == "user" && bool("steered") != true

/** Whether an entry inside a turn says nothing of what the agent did or answered. */
private val JsonObject.saysNothing: Boolean
    get() = when (str("kind")) {
        "thought" -> true
        "agent" -> str("markdown")?.isBlank() == true && (this["attachments"] as? JsonArray).isNullOrEmpty()
        // About the session's setup, which can come at the start of any turn.
        "notice" -> isSet("configWarning") || isSet("restarted") || isSet("runsOn")
        else -> false
    }

/** A command's turn often ends with no reply, as `/compact` does. */
private val JsonObject.isCommand: Boolean
    get() {
        val text = (this["content"] as? JsonArray)?.firstOrNull { (it as? JsonObject)?.str("type") == "text" } as? JsonObject
        return text != null && (text.has("command") || STARTS_WITH_COMMAND.containsMatchIn(text.str("text").orEmpty()))
    }

/** A path such as `/tmp/a` is no command. */
private val STARTS_WITH_COMMAND = Regex("""^\s*/[^\s/]+(?=\s|$)""")

private fun JsonObject.has(key: String): Boolean = this[key].let { it != null && it !is JsonNull }

private fun JsonObject.isSet(key: String): Boolean = has(key) && bool(key) != false
