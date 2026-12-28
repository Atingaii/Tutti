package sh.kettu.kit.model

import java.net.URLDecoder

// The sessions a sent message references. The composer writes each one's quoted title in the text
// and lists them in a block at its end, which the agent reads and the thread draws as chips.
// Mirrors `splitSessionMentionsPrompt` in desktop's `src/shared/bot-session-mentions.ts`.

private const val MENTION_TOOLS_PLAIN =
    "read them with get_session / read_session_history and message them with send_message"
private const val MENTION_TOOLS_CODE =
    "read them with `get_session` / `read_session_history` and message them with `send_message`"
private const val LEGACY_MENTION_HINT =
    "(use `get_session`, `read_session_history`, or `send_message` with exact `id`):"

private val MENTION_HEADERS = setOf(
    "Referenced sessions (the user picked these; $MENTION_TOOLS_PLAIN, using the exact id):",
    "Referenced sessions (the user picked these; $MENTION_TOOLS_CODE, using the exact id):",
    "Referenced project session $LEGACY_MENTION_HINT",
    "Referenced project sessions $LEGACY_MENTION_HINT",
)

private val MENTION_LINE_REGEX = Regex(
    """- \[(.+)]\(kettu://session/([^)\s]+)\) \(`sessionId`: `([^`\r\n]+)`, `project`: `([^`\r\n]+)`""" +
        """(?:, `host`: `([^`\r\n]+)`)?(?:, `hostName`: `([^`\r\n]+)`)?(?:, `status`: `([^`\r\n]+)`)?\)""",
)
private val ESCAPED_LABEL_REGEX = Regex("""\\([\[\]\\])""")
private val MENTION_WHITESPACE_REGEX = Regex("""\s+""")

/** A session a sent message references. */
data class SessionMention(
    val sessionId: String,
    /** The computer as the thread's own host names it; null for that host itself. */
    val hostId: String?,
    val hostName: String?,
    /** Empty for a session outside any project. */
    val projectPath: String,
    val title: String,
) {
    /** What the composer wrote in the text where the reference stood. */
    internal val marker: String
        get() = "\"${title.replace(MENTION_WHITESPACE_REGEX, " ").trim().ifEmpty { sessionId }}\""
}

/** A sent message without its block, and the sessions the block listed. */
data class SessionMentionsPrompt(val text: String, val sessions: List<SessionMention>)

/**
 * Takes the block of referenced sessions off a sent message, or returns null when it has none or
 * any line of it is not in the known format, so that nothing of the message is lost.
 */
fun splitSessionMentionsPrompt(text: String): SessionMentionsPrompt? {
    if ("Referenced " !in text) return null
    val lines = text.replace("\r\n", "\n").trimEnd().split('\n')
    val header = lines.indexOfLast { it in MENTION_HEADERS }
    if (header < 0 || header == lines.lastIndex) return null
    if (header > 0 && lines[header - 1].isNotEmpty()) return null

    val sessions = LinkedHashMap<String, SessionMention>()
    for (line in lines.subList(header + 1, lines.size)) {
        val match = MENTION_LINE_REGEX.matchEntire(line) ?: return null
        val (label, encodedId, sessionId, project, hostId, hostName) = match.destructured
        // URLDecoder reads "+" as a space, which encodeURIComponent never writes.
        val decodedId = runCatching { URLDecoder.decode(encodedId.replace("+", "%2B"), "UTF-8") }.getOrNull()
        if (decodedId != sessionId) return null
        sessions.getOrPut(sessionId) {
            SessionMention(
                sessionId = sessionId,
                hostId = hostId.ifEmpty { null },
                hostName = hostName.ifEmpty { null },
                projectPath = if (project == "none") "" else project,
                title = ESCAPED_LABEL_REGEX.replace(label) { it.groupValues[1] },
            )
        }
    }
    return SessionMentionsPrompt(
        text = lines.subList(0, header).joinToString("\n").trimEnd(),
        sessions = sessions.values.toList(),
    )
}

/** A stretch of a sent message: its words, or a session referenced between them. */
sealed interface SessionMentionPart {
    data class Text(val text: String) : SessionMentionPart
    data class Mention(val session: SessionMention) : SessionMentionPart
}

/**
 * Puts each session back where its quoted title stands in the text, longest title first. Every
 * session takes one occurrence, in order, so equal titles all keep their own chip and further
 * occurrences stay text. A session whose title is not in the text follows it.
 */
fun SessionMentionsPrompt.parts(): List<SessionMentionPart> {
    val waiting = LinkedHashMap<String, ArrayDeque<SessionMention>>()
    for (session in sessions) waiting.getOrPut(session.marker) { ArrayDeque() }.addLast(session)
    val out = ArrayList<SessionMentionPart>()
    var cursor = 0
    if (text.isNotEmpty() && waiting.isNotEmpty()) {
        val pattern = waiting.keys.sortedByDescending { it.length }.joinToString("|") { Regex.escape(it) }
        for (hit in Regex(pattern).findAll(text)) {
            val session = waiting[hit.value]?.removeFirstOrNull() ?: continue
            if (hit.range.first > cursor) out += SessionMentionPart.Text(text.substring(cursor, hit.range.first))
            out += SessionMentionPart.Mention(session)
            cursor = hit.range.last + 1
        }
    }
    if (cursor < text.length) out += SessionMentionPart.Text(text.substring(cursor))
    val unplaced = sessions.filter { session -> waiting.values.any { session in it } }
    unplaced.forEachIndexed { index, session ->
        val gap = if (index > 0) " " else if (text.isNotEmpty()) "\n" else ""
        if (gap.isNotEmpty()) out += SessionMentionPart.Text(gap)
        out += SessionMentionPart.Mention(session)
    }
    return out
}

/** A sent message as its thread shows it in plain text, without the blocks written for the agent. */
fun visibleUserText(raw: String): String {
    val sessionSplit = splitSessionMentionsPrompt(raw)
    val afterSessions = sessionSplit?.text ?: raw
    val afterHosts = readableHostMentionsText(afterSessions)
    if (sessionSplit != null && afterHosts.isEmpty()) {
        return sessionSplit.sessions.joinToString(" ") { it.marker }
    }
    return afterHosts
}
